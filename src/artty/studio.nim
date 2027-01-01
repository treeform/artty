import std/[algorithm, math, options, os, strutils]
import pixie, silky
from silky/frames import frameMilliseconds
import painting, editor, controls, selectionoutline, colorpicker
from palette import colorFamily, compareSwatches

const MacTrackpad = defined(macosx) and not defined(ios) and
  not defined(emscripten) and not defined(silkyTesting)
when MacTrackpad: import macgestures

type
  Command = enum None, NewFile, OpenFile, Save, SaveAs, Quit, UndoEdit, RedoEdit,
    SelectAll, ResizeCanvas, CropSelection, ChooseHand, ZoomIn, ZoomOut, FitView,
    CutPixels, CopyPixels, PastePixels, PlaceSelection, CancelSelection, TransformSelection, TogglePalette
  AppMenu = enum NoMenu, FileMenu, EditMenu, ImageMenu, ViewMenu
  Panel = enum Closed, CanvasSize, NewCanvasSize, InkColor, DiscardChanges, Error, BrushSettings
  Studio* = ref object
    embedded, keyboard: bool
    e: Editor
    window: Window
    sk: Silky
    panel: Panel
    command, pending: Command
    done, sizing: bool
    zoom: float32
    pan, lastPanPoint: Vec2
    panButton: Button
    when MacTrackpad or defined(silkyTesting):
      trackpadCanvas: Rect
    when MacTrackpad:
      monitor: GestureMonitor
    texture: uint32
    overlayTexture: uint32
    overlaySource: Image
    outline: SelectionOutline
    outlineTexture: uint32
    outlineRegion: Region
    outlineRect, outlineView: Rect
    dimensions: IVec2
    tipDrag, tipFocus: int
    firstSwatch: int
    fields: array[2,string]
    picker: ColorPicker
    message, dropped: string
    menu: AppMenu
    menuIndex: int
    armed: Command
    hint, titledPath: string

proc resetView(s: Studio) =
  s.zoom = 1
  s.pan = vec2(0)

const
  MinZoom = 0.25'f
  MaxZoom = 16'f
  ZoomStep = 1.25'f

proc zoomAt(s: Studio, factor: float32, fromCenter: Vec2) =
  ## Keep the same image point underneath the zoom anchor.
  let previous = s.zoom
  s.zoom = clamp(previous * factor, MinZoom, MaxZoom)
  s.pan = fromCenter + (s.pan - fromCenter) * (s.zoom / previous)

when MacTrackpad or defined(silkyTesting):
  proc trackpadGesture*(s: Studio, position, delta: Vec2, magnification: float32): bool =
    ## AppKit delivers points, while the host can zoom its UI independently
    ## of the window's backing scale. Use the last interactive canvas bounds.
    let canvas = s.trackpadCanvas
    if s.sk == nil or canvas.w <= 0 or not s.window.focused or
        s.e.gesture != Idle or s.panel != Closed or s.menu != NoMenu or s.sizing:
      return false
    let
      units = s.window.contentScale / s.sk.uiScale
      anchor = position * units
    if not anchor.overlaps(canvas): return false
    if magnification != 0:
      s.zoomAt(1 + magnification, anchor - (canvas.xy + canvas.wh/2))
    s.pan += delta * units
    if magnification != 0 or delta != vec2(0):
      s.sk.requestFrame()
    true

when MacTrackpad:
  proc onTrackpad(context: pointer, x, y, dx, dy, magnification: cfloat): cint {.cdecl.} =
    let s = cast[Studio](context)
    cint(s.trackpadGesture(vec2(x, y), vec2(dx, dy), magnification))

proc showSize(s: Studio, kind: Panel) =
  s.fields = [$s.e.image.width, $s.e.image.height]
  s.message = ""
  s.panel = kind

proc frameCanvas(s: Studio, r: Area) =
  s.e.setFrame(r)
  s.resetView()

proc dispatch(s: Studio, cmd: Command, confirmed = false) =
  let e = s.e
  if s.embedded and cmd in {NewFile, OpenFile, Save, SaveAs, Quit}: return
  if cmd in {NewFile, OpenFile, Quit} and e.dirty and not confirmed:
    s.pending = cmd
    s.panel = DiscardChanges
    return
  try:
    case cmd
    of None: discard
    of CutPixels, CopyPixels:
      let piece = e.copyPixels()
      when declared(setClipboardImage): setClipboardImage(piece)
      else: return
      if cmd == CutPixels: e.clearPixels()
      e.notice = if cmd == CutPixels: "Cut to clipboard" else: "Copied to clipboard"
    of PastePixels:
      when declared(getClipboardImage): e.startPaste(getClipboardImage())
    of PlaceSelection: e.placeFloating()
    of CancelSelection: e.cancelFloating()
    of TransformSelection: e.changeTool(DragTool)
    of UndoEdit: e.undo()
    of RedoEdit: e.redo()
    of ResizeCanvas: s.showSize(CanvasSize)
    of CropSelection:
      if e.selection.w > 0: s.frameCanvas(e.selection)
    of SelectAll: e.selectAll()
    of ChooseHand: e.changeTool(HandTool)
    of TogglePalette:
      if e.imageColors.len > 0:
        e.showStandardColors = not e.showStandardColors
        s.firstSwatch = 0
    of ZoomIn: s.zoomAt(ZoomStep, vec2(0))
    of ZoomOut: s.zoomAt(1 / ZoomStep, vec2(0))
    of FitView: s.resetView()
    of Quit: s.done = true
    of NewFile: s.showSize(NewCanvasSize)
    of OpenFile:
      var path = s.dropped
      s.dropped = ""
      if path.len == 0:
        when declared(openFileDialog): path = openFileDialog("Open image", @[FileDialogFilter(name: "Images",
          extensions: "*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.qoi;*.ppm;*.webp")])
      if path.len > 0:
        e.replace(loadCanvas(path), path)
        s.firstSwatch = 0
        s.resetView()
    of Save, SaveAs:
      var path = e.path
      if cmd == SaveAs or not path.toLowerAscii.endsWith(".png"):
        let suggested = if path.len > 0: path.extractFilename.changeFileExt("png") else: "Untitled.png"
        when declared(saveFileDialog): path = saveFileDialog("Save PNG", @[FileDialogFilter(name: "PNG", extensions: "*.png")],
          defaultPath = path.parentDir, defaultName = suggested)
        else: return
        if path.len == 0: return
        if not path.toLowerAscii.endsWith(".png"):
          let png = path & ".png"
          if fileExists(png):
            raise newException(ValueError, "Choose the existing PNG in Save As to replace it.")
          path = png
      e.composite().savePng(path)
      e.markSaved(path)
      e.notice = "Saved " & path.extractFilename
  except CatchableError as ex:
    s.message = ex.msg
    s.panel = Error

proc hotkeys(s: Studio) =
  let w = s.window
  let e = s.e
  if s.panel != Closed: return
  if w.buttonPressed[KeyEscape]:
    if e.gesture != Idle: e.cancel()
    elif e.hasFloating: e.cancelFloating()
    elif e.lineFrom.isSome: e.lineFrom = none(Vec2)
    else: e.selection = Area()
    return
  if e.gesture != Idle or s.sizing: return
  let
    modifier = when defined(macosx): w.buttonDown[KeyLeftSuper] or w.buttonDown[KeyRightSuper]
               else: w.buttonDown[KeyLeftControl] or w.buttonDown[KeyRightControl]
    shift = w.buttonDown[KeyLeftShift] or w.buttonDown[KeyRightShift]
  if modifier:
    if w.buttonPressed[KeyO]: s.command = OpenFile
    elif w.buttonPressed[KeyN]: s.command = NewFile
    elif w.buttonPressed[KeyS]: s.command = if shift: SaveAs else: Save
    elif w.buttonPressed[KeyC]: s.command = CopyPixels
    elif w.buttonPressed[KeyX]: s.command = CutPixels
    elif w.buttonPressed[KeyV]: s.command = PastePixels
    elif w.buttonPressed[KeyZ]:
      if shift: e.redo() else: e.undo()
    elif w.buttonPressed[KeyY]: e.redo()
    elif w.buttonPressed[KeyA]: e.selectAll()
  else:
    const keys: array[Tool, Button] = [KeyB, KeyL, KeyI, KeyC, KeyS, KeyV, KeyE, KeyG, KeyW, KeyM, KeyH]
    for tool in Tool:
      if w.buttonPressed[keys[tool]]: e.changeTool(tool)
    if w.buttonPressed[KeyLeftBracket]: e.diameter = max(1, e.diameter - 1)
    if w.buttonPressed[KeyRightBracket]: e.diameter = min(MaxBrush, e.diameter + 1)
    if w.buttonPressed[KeyEnter]:
      if e.hasFloating: e.placeFloating()
      elif e.tool == Select and e.selection.w > 0: s.frameCanvas(e.selection)

const
  MenuNames: array[AppMenu, string] = ["", "File", "Edit", "Image", "View"]
  MenuItems: array[AppMenu, seq[Command]] = [
    @[], @[NewFile, OpenFile, Save, SaveAs, Quit], @[UndoEdit, RedoEdit, CutPixels, CopyPixels, PastePixels, SelectAll, TransformSelection, PlaceSelection, CancelSelection],
    @[ResizeCanvas, CropSelection], @[ChooseHand, ZoomIn, ZoomOut, FitView, TogglePalette]]
  ModKey = when defined(macosx): "Cmd+" else: "Ctrl+"
  Titles: array[Command, string] = ["", "New…", "Open…", "Save", "Save As…", "Quit",
    "Undo", "Redo", "Select All", "Canvas Size…", "Crop Selection", "Hand",
    "Zoom In", "Zoom Out", "Fit Canvas", "Cut", "Copy", "Paste", "Place Selection", "Cancel Selection", "Drag / Rotate", "Use Image Colors"]
  Keys: array[Command, string] = ["", ModKey & "N", ModKey & "O", ModKey & "S",
    ModKey & "Shift+S", "", ModKey & "Z", ModKey & "Shift+Z", ModKey & "A",
    "", "Enter", "H", "+", "−", "0", ModKey & "X", ModKey & "C", ModKey & "V", "Enter", "Esc", "M", ""]

proc available(s: Studio, command: Command): bool =
  case command
  of TogglePalette: s.e.imageColors.len > 0
  of PlaceSelection, CancelSelection: s.e.hasFloating
  of UndoEdit: s.e.canUndo
  of RedoEdit: s.e.canRedo
  of TransformSelection: s.e.selection.w > 0
  of CropSelection: s.e.selection.w > 0
  of ZoomIn: s.zoom < MaxZoom
  of ZoomOut: s.zoom > MinZoom
  else: true

proc caption(command: Command): string =
  if Keys[command].len > 0: Titles[command] & " (" & Keys[command] & ")"
  else: Titles[command]

proc icon(s: Studio, r: Rect, name: string, command: Command, active: bool) =
  let
    sk = s.sk
    hover = active and sk.mousePos.overlaps(r)
    enabled = s.available(command)
  if hover:
    s.hint = caption(command)
    if enabled: sk.cursor = Cursor(kind: PointerCursor)
  if hover and enabled: sk.drawRect(r.xy, r.wh, Wash)
  sk.drawImage("artty." & name, floor(r.xy + (r.wh - vec2(16))/2),
    if enabled: Ink else: Edge)
  if hover and enabled and sk.buttonPressed[MouseLeft]: s.command = command

proc openMenu(s: Studio, menu: AppMenu) =
  s.menu = menu
  s.menuIndex = -1
  s.armed = None

proc stepItem(s: Studio, delta: int) =
  let items = MenuItems[s.menu]
  if s.menuIndex < 0 and delta < 0: s.menuIndex = 0
  for i in 0..<items.len:
    s.menuIndex = (s.menuIndex + items.len + delta) mod items.len
    if s.available(items[s.menuIndex]): return
  s.menuIndex = -1

proc menuBar(s: Studio, active: bool): bool =
  ## Consume the dismissing click as well as clicks on the open menu.
  let
    sk = s.sk
    w = s.window
    pressed = sk.buttonPressed[MouseLeft]
    released = sk.buttonReleased[MouseLeft]
    width = sk.size.x
  result = s.menu != NoMenu
  sk.drawRect(sk.pos, vec2(width, Header), Paper)
  if not active:
    s.openMenu(NoMenu)
  elif s.keyboard and (w.buttonDown[KeyLeftAlt] or w.buttonDown[KeyRightAlt]):
    for i, key in [KeyF, KeyE, KeyI, KeyV]:
      if w.buttonPressed[key] and (not s.embedded or i > 0): s.openMenu(AppMenu(i+1))
  if s.menu != NoMenu and s.keyboard:
    result = true
    if w.buttonPressed[KeyEscape]: s.openMenu(NoMenu)
    elif w.buttonPressed[KeyLeft] or w.buttonPressed[KeyRight]:
      let first = if s.embedded: EditMenu.ord else: FileMenu.ord
      let count = ViewMenu.ord-first+1
      let delta = if w.buttonPressed[KeyRight]: 1 else: count-1
      s.openMenu(AppMenu(first+(s.menu.ord-first+delta) mod count))
      s.stepItem(1)
    elif w.buttonPressed[KeyDown]: s.stepItem(1)
    elif w.buttonPressed[KeyUp]: s.stepItem(-1)
    elif w.buttonPressed[KeyEnter] and s.menuIndex >= 0:
      s.command = MenuItems[s.menu][s.menuIndex]
      s.openMenu(NoMenu)

  var x = sk.pos.x+2
  var popupX = x
  var onRoot = false
  for menu in FileMenu..ViewMenu:
    if s.embedded and menu == FileMenu: continue
    let
      title = MenuNames[menu]
      box = rect(x, sk.pos.y+1, ceil(sk.getTextSize("Default",title).x)+16, Header-2)
      hover = active and sk.mousePos.overlaps(box)
    if hover:
      onRoot = true
      if pressed:
        s.openMenu(if s.menu == menu: NoMenu else: menu)
        result = true
      elif s.menu != NoMenu and s.menu != menu and sk.mouseDelta != vec2(0):
        s.openMenu(menu)
    if s.menu == menu: popupX = x
    if hover or s.menu == menu: sk.drawRect(box.xy,box.wh,Wash)
    sk.label(box,title,Ink,"Default",CenterAlign)
    x += box.w
  sk.drawRect(sk.pos+vec2(0,Header-1),vec2(width,1),Edge)
  if s.menu == NoMenu: return
  result = true
  let
    items = MenuItems[s.menu]
    pw = min(216'f,width)
    pop = rect(min(popupX,sk.pos.x+width-pw), sk.pos.y+Header-1, pw, 4+26*items.len.float32)
  sk.pushLayer(PopupsLayer)
  sk.drawRect(pop.xy,pop.wh,Wash)
  sk.outline(pop,Edge)
  for i, cmd in items:
    let
      r = rect(pop.x+2,pop.y+2+26*i.float32,pw-4,26)
      enabled = s.available(cmd)
      hover = sk.mousePos.overlaps(r)
    if hover and (sk.mouseDelta != vec2(0) or pressed):
      s.menuIndex = if enabled: i else: -1
    if i == s.menuIndex and enabled: sk.drawRect(r.xy,r.wh,Edge)
    let title = if cmd == TogglePalette and not s.e.showStandardColors: "Use Standard Colors" else: Titles[cmd]
    sk.label(rect(r.x+8,r.y,r.w-16,r.h),title,if enabled: Ink else: Muted)
    sk.label(rect(r.x,r.y,r.w-9,r.h),Keys[cmd],Muted,"Small",RightAlign)
    if hover and enabled:
      if pressed: s.armed = cmd
      if released and s.armed == cmd:
        s.command = cmd
        s.openMenu(NoMenu)
  sk.popLayer()
  if released: s.armed = None
  if pressed and not onRoot and not sk.mousePos.overlaps(pop): s.openMenu(NoMenu)

proc toolbar(s: Studio, active: bool) =
  let
    sk = s.sk
    e = s.e
    width = sk.size.x
    height = barHeight(width)
  sk.drawRect(sk.pos+vec2(0,Header),vec2(width,height),Paper)
  sk.drawRect(sk.pos+vec2(0,Header+height-1),vec2(width,1),Edge)
  for tool in Tool:
    let tile = tool.toolRect(width)
    let r = rect(sk.pos+tile.xy,tile.wh)
    if active and sk.mousePos.overlaps(r):
      s.hint = Names[tool] & " (" & Shortcuts[tool] & ")"
    if sk.toolTile(r,tool,e.tool,active): e.changeTool(tool)
  let
    settings = sk.pos+settingsOrigin(width)
    settingsX = settings.x
    settingsY = settings.y
    canvasX = settingsX + 153
  if settingsY == sk.pos.y+Header: sk.drawRect(vec2(settingsX-10,settingsY+7),vec2(1,25),Edge)
  if sk.pos.x+width >= canvasX+66:
    sk.drawRect(vec2(canvasX-6,settingsY+7),vec2(1,25),Edge)
    s.icon(rect(canvasX,settingsY+5,29,29),"canvas",ResizeCanvas,active)
    s.icon(rect(canvasX+30,settingsY+5,29,29),"crop",CropSelection,active)
  if e.tool == Wand:
    let readout = rect(settingsX,settingsY+4,140,32)
    let tolerance = if e.gesture == WandSelect: e.wandTolerance else: 1
    sk.label(readout,"Tolerance " & $tolerance,Ink)
    if active and sk.mousePos.overlaps(readout):
      s.hint = "Click at tolerance 1 · Drag farther to include more colors"
    return
  let
    matching = e.tool == Bucket
    track = rect(settingsX,settingsY+20,63,2)
    scrub = rect(settingsX-5,settingsY+4,73,32)
    k = if matching: e.tolerance.float32/255
        else: sqrt((e.diameter-1).float32 / (MaxBrush-1).float32)
    readout = rect(settingsX+70,settingsY+4,70,32)
  sk.drawRect(track.xy,track.wh,Edge)
  sk.drawRect(track.xy,vec2(k*track.w,2),Forest)
  sk.drawRect(vec2(track.x+k*track.w-2,track.y-5),vec2(5,12),Ink)
  if matching:
    sk.label(readout,"Tol " & $e.tolerance,Ink,"Small")
  else:
    if sk.button(readout,$e.diameter & " px  ",Quiet,active=active):
      s.tipDrag = 0
      s.tipFocus = 0
      s.panel = BrushSettings
      s.message = ""
    sk.drawImage("artty.chevron", vec2(readout.x+readout.w-16,readout.y+8), Muted)
  if active and sk.mousePos.overlaps(readout):
    s.hint = if matching: "Color tolerance (0–255)" else: "Brush size, opacity and hardness"
  if active and sk.mousePos.overlaps(scrub):
    s.hint = if matching: "Color tolerance (0–255)" else: "Brush size ([ / ])"
    sk.cursor = Cursor(kind: ResizeLeftRightCursor)
    if sk.buttonPressed[MouseLeft]: s.sizing = true
  if s.sizing:
    let t = clamp((sk.mousePos.x-track.x)/track.w,0'f,1'f)
    if matching: e.tolerance = round(t*255).int
    else: e.diameter = 1 + round(t*t*(MaxBrush-1).float32).int
    if not sk.buttonDown[MouseLeft]: s.sizing = false

type Preset = tuple[name: string, color: ColorRGBX]

let presets = block:
  var entries: array[Palette.len, Preset]
  for i, entry in Palette: entries[i] = (entry[0], parseHtmlHex(entry[1]).rgbx)
  entries.sort(proc(a,b: Preset): int = compareSwatches(a.color,b.color))
  entries

proc markColor(color: ColorRGBX): ColorRGBX =
  if 299*color.r.int + 587*color.g.int + 114*color.b.int >= 145000: Stage else: White

proc paletteDock(s: Studio, layout: PaletteLayout, count: int, active: bool) =
  let sk = s.sk
  let e = s.e
  template placed(r: Rect): Rect = rect(sk.pos+r.xy,r.wh)
  sk.drawRect(sk.pos+layout.panel.xy,layout.panel.wh,Paper)
  sk.drawRect(sk.pos+layout.panel.xy,vec2(layout.panel.w,1/sk.uiScale),Edge)
  let lastStart = count - layout.visibleCount
  s.firstSwatch = clamp(s.firstSwatch, 0, lastStart)
  if lastStart > 0:
    let scroll = s.window.scrollDelta
    if active and sk.mousePos.overlaps(placed(layout.panel)):
      let delta = if scroll.x != 0: scroll.x else: -scroll.y
      if delta != 0:
        s.firstSwatch = clamp(s.firstSwatch + (if delta > 0: 1 else: -1), 0, lastStart)
    if sk.button(placed(layout.previous), "‹", Quiet, s.firstSwatch > 0, active):
      s.firstSwatch = max(0, s.firstSwatch-layout.visibleCount)
    if sk.button(placed(layout.next), "›", Quiet, s.firstSwatch < lastStart, active):
      s.firstSwatch = min(lastStart, s.firstSwatch+layout.visibleCount)
    if active and sk.mousePos.overlaps(placed(layout.previous)): s.hint = "Previous colors"
    if active and sk.mousePos.overlaps(placed(layout.next)): s.hint = "Next colors"
  var selected = -1
  for slot in 0..<layout.visibleCount:
    let
      i = s.firstSwatch + slot
      color = if e.showStandardColors: presets[i].color else: e.imageColors[i]
      r = placed(layout.swatchRect(slot))
      local = sk.mousePos - r.xy
      hover = active and local.x >= 0 and local.x < r.w and local.y >= 0 and local.y < r.h
    if hover:
      let name = if e.showStandardColors: presets[i].name else: $color.colorFamily
      s.hint = name & "  " & color.color.toHtmlHex
      sk.cursor = Cursor(kind: PointerCursor)
      if sk.buttonPressed[MouseLeft]: e.ink = color
    if color == e.ink: selected = slot
    sk.drawRect(r.xy,r.wh,color)
    if hover:
      sk.outline(rect(r.xy+vec2(1),r.wh-vec2(2)),markColor(color))
  if selected >= 0:
    let r = placed(layout.swatchRect(selected))
    sk.outline(rect(r.xy+vec2(1),r.wh-vec2(2)),markColor(e.ink))
    sk.drawImage("artty.selected-color",floor(r.xy+(r.wh-vec2(16))/2),markColor(e.ink))
  let
    chip = placed(layout.foreground)
    hex = e.ink.color.toHtmlHex
    side = min(40'f, min(chip.w,chip.h))
    tile = rect(floor(vec2(chip.x,chip.y+(chip.h-side)/2)),vec2(side))
    hover = active and sk.mousePos.overlaps(chip)
  if hover:
    sk.drawRect(chip.xy,chip.wh,Wash)
    s.hint = "Edit foreground color  " & hex
    sk.cursor = Cursor(kind: PointerCursor)
    if sk.buttonPressed[MouseLeft]:
      s.picker = newColorPicker(e.ink)
      s.panel = InkColor
      s.message = ""
  sk.drawRect(tile.xy,tile.wh,e.ink)
  sk.outline(tile,if hover: Ink else: Muted)
  sk.drawImage("artty.edit-color", tile.xy+tile.wh-vec2(19),markColor(e.ink))
  if chip.w > side+65:
    let labelX = tile.x+side+8
    let labelY = chip.y+chip.h/2
    sk.label(rect(labelX,labelY-18,chip.w-side-8,17),"Foreground",Muted,"Small")
    sk.label(rect(labelX,labelY,chip.w-side-8,19),hex,Ink)

proc upload(s: Studio) =
  let img = s.e.image
  let size = ivec2(img.width.int32,img.height.int32)
  if size != s.dimensions:
    if s.texture != 0: s.sk.deleteTexture(s.texture)
    s.texture = s.sk.allocateTexture(img.width,img.height)
    s.dimensions = size
  s.sk.uploadTextureRows(s.texture,img,0,img.height)
  s.e.refresh = false

proc drawFloating(s: Studio, destination: Rect) =
  let src = s.e.floating
  if src != s.overlaySource:
    if s.overlayTexture != 0: s.sk.deleteTexture(s.overlayTexture)
    s.overlayTexture = 0
    if src != nil:
      s.overlayTexture = s.sk.allocateTexture(src.width,src.height)
      s.sk.uploadTextureRows(s.overlayTexture,src,0,src.height)
    s.overlaySource = src
  if src != nil:
    s.sk.drawTexture(s.overlayTexture,destination.xy,destination.wh,
      vec2(src.width.float32,src.height.float32))

proc drawSelection(s: Studio, destination, viewport: Rect) =
  let region = s.e.region
  if s.outlineRegion != region or s.outlineRect != destination or s.outlineView != viewport:
    s.outlineRegion = region
    s.outlineRect = destination
    s.outlineView = viewport
    let previous = if s.outline == nil: nil else: s.outline.image
    s.outline = buildOutline(region, destination, viewport)
    let img = s.outline.image
    if s.outlineTexture != 0 and
        (img == nil or img.width != previous.width or img.height != previous.height):
      s.sk.deleteTexture(s.outlineTexture)
      s.outlineTexture = 0
    if img != nil and s.outlineTexture == 0:
      s.outlineTexture = s.sk.allocateTexture(img.width, img.height, nearest = true)
  if s.outlineTexture == 0: return
  let
    img = s.outline.image
    now = frameMilliseconds()
    phase = ((now div StepMs) mod Period).int
  if s.outline.setPhase(phase):
    s.sk.uploadTextureRows(s.outlineTexture, img, 0, img.height)
  let size = vec2(img.width.float32, img.height.float32)
  s.sk.drawTexture(s.outlineTexture, s.outline.origin, size, size)
  s.sk.requestFrame(StepMs - (now mod StepMs).int)

const NavWidth = 136'f

proc navigation(s: Studio, fit: float32, active: bool) =
  let
    sk = s.sk
    w = s.window
    x = sk.pos.x + sk.size.x - NavWidth
    y = sk.pos.y + sk.size.y - Footer + 1
    h = Footer - 2
  let
    minus = sk.button(rect(x, y, 23, h), "−", Quiet, s.zoom > MinZoom, active)
    percent = sk.button(rect(x+23, y, 53, h), $round(fit*s.zoom*100).int & "%", Quiet, active = active)
    plus = sk.button(rect(x+77, y, 23, h), "+", Quiet, s.zoom < MaxZoom, active)
  s.icon(rect(x+103,y,26,h),"fit",FitView,active)
  if not active: return
  if percent or (s.keyboard and (w.buttonPressed[Key0] or w.buttonPressed[Numpad0])): s.resetView()
  elif plus or (s.keyboard and (w.buttonPressed[KeyEqual] or w.buttonPressed[NumpadAdd])): s.zoomAt(ZoomStep, vec2(0))
  elif minus or (s.keyboard and (w.buttonPressed[KeyMinus] or w.buttonPressed[NumpadSubtract])): s.zoomAt(1/ZoomStep, vec2(0))

proc board(s: Studio, active: bool, paletteTop: float32) =
  let
    sk = s.sk
    w = s.window
    e = s.e
    topEdge = sk.pos.y + Header + barHeight(sk.size.x)
    board = rect(sk.pos.x, topEdge, max(1'f,sk.size.x), max(1'f,paletteTop-topEdge))
    inside = sk.mousePos.overlaps(board)
    pixels = vec2(e.image.width.float32,e.image.height.float32)
    fit = max(0.001'f,min((board.w-20)/pixels.x,(board.h-20)/pixels.y))
    foot = sk.pos.y + sk.size.y - Footer
    handDrag = e.tool == HandTool or w.buttonDown[KeySpace]
  when MacTrackpad or defined(silkyTesting):
    s.trackpadCanvas = if active: board else: Rect()
  when MacTrackpad:
    s.monitor.observe(cast[pointer](w.nativeWindow()), cast[pointer](s), onTrackpad)
  sk.drawRect(vec2(sk.pos.x,foot),vec2(sk.size.x,Footer),Paper)
  sk.drawRect(vec2(sk.pos.x,foot),vec2(sk.size.x,1),Edge)
  if active and inside and e.gesture == Idle and w.scrollDelta.y != 0:
    s.zoomAt(pow(1.2'f, w.scrollDelta.y), sk.mousePos - (board.xy + board.wh/2))
  s.navigation(fit, active and e.gesture == Idle)
  if active and inside and e.gesture == Idle:
    let middle = sk.buttonPressed[MouseMiddle]
    if middle or (handDrag and sk.buttonPressed[MouseLeft]):
      e.gesture = Pan
      s.panButton = if middle: MouseMiddle else: MouseLeft
      s.lastPanPoint = sk.mousePos
  let panning = e.gesture == Pan
  if panning:
    s.pan += sk.mousePos - s.lastPanPoint
    s.lastPanPoint = sk.mousePos
    if sk.buttonReleased[s.panButton] or not w.buttonDown[s.panButton]:
      e.finish()
  let scale = fit*s.zoom
  let size = pixels*scale
  let reach = max(vec2(0), (size + board.wh)/2 - min(vec2(24), min(size, board.wh)))
  s.pan = clamp(s.pan, -reach, reach)
  let origin = floor(board.xy+(board.wh-size)/2+s.pan)
  let sheet = rect(origin,size)
  proc selectionRect(): Rect =
    let r = e.selection
    rect(origin+vec2(r.x.float32,r.y.float32)*scale,vec2(r.w.float32,r.h.float32)*scale)
  proc grip(r: Rect): Rect = rect(r.xy+r.wh,vec2(9))
  proc rotationKnob(r: Rect): Vec2 =
    if e.gesture == RotatePixels: return origin + e.last*scale
    let above = r.y - 17
    let below = r.y + r.h + 17
    let y = if above >= board.y + 7: above
            elif below <= board.y + board.h - 7: below
            else: board.y + 9
    vec2(clamp(r.x + r.w/2, board.x+8, board.x+board.w-8), y)
  let
    onSheet = inside and sk.mousePos.overlaps(sheet)
    shift = w.buttonDown[KeyLeftShift] or w.buttonDown[KeyRightShift]
    selectedRect = selectionRect()
    rotateHandle = e.tool == DragTool and e.selection.w > 0 and selectedRect.overlaps(board) and
      (sk.mousePos - rotationKnob(selectedRect)).length <= 9
    handle = if rotateHandle: RotationHandle
             elif (e.tool == DragTool or (e.tool == Select and not shift)) and e.selection.w > 0 and sk.mousePos.overlaps(grip(selectedRect)): ResizeHandle
             else: NoHandle
    raw = (sk.mousePos-origin)/scale
    point = clamp(raw,vec2(0.5),pixels-vec2(0.5))
  if active:
    if panning: sk.cursor = Cursor(kind: ClosedHandCursor)
    elif inside and handDrag: sk.cursor = Cursor(kind: OpenHandCursor)
    elif e.gesture in {RotatePixels, DragPixels}: sk.cursor = Cursor(kind: ClosedHandCursor)
    elif rotateHandle or (onSheet and e.tool == DragTool and e.selection.w > 0 and
        e.region.contains(floor(raw.x).int, floor(raw.y).int)): sk.cursor = Cursor(kind: OpenHandCursor)
    elif onSheet: sk.cursor = Cursor(kind: CrosshairCursor)
    if not panning and not handDrag and inside and sk.buttonPressed[MouseRight] and
        (onSheet or e.tool == Line):
      e.secondaryDown(point)
    elif not panning and e.gesture == Idle and
        (onSheet or (inside and handle != NoHandle)) and sk.buttonPressed[MouseLeft]:
      let start = if e.tool == Wand: clamp(raw,vec2(0),pixels-vec2(0.001))
                  elif e.tool == DragTool: raw else: point
      e.down(start, w.buttonDown[KeyLeftAlt] or w.buttonDown[KeyRightAlt], handle, shift)
    if e.gesture notin {Idle, Pan}:
      e.drag(if e.tool in {DragTool,Wand}: raw else: point, scale)
      if sk.buttonReleased[MouseLeft] or not w.buttonDown[MouseLeft]:
        e.finish()
  sk.pushClipRect(board)
  sk.drawRect(board.xy,board.wh,Stage)
  sk.drawRect(origin+vec2(2,3),size+vec2(1),rgbx(14,16,20,255))
  sk.drawRect(origin-vec2(1),size+vec2(2),Edge)
  sk.drawRect(origin,size,White)
  let cell = 14'f
  let left = max(0,floor((board.x-origin.x)/cell).int)
  let top = max(0,floor((board.y-origin.y)/cell).int)
  let right = ceil((min(board.x+board.w,origin.x+size.x)-origin.x)/cell).int
  let bottom = ceil((min(board.y+board.h,origin.y+size.y)-origin.y)/cell).int
  sk.pushClipRect(sheet)
  for y in top..<bottom:
    for x in countup(left + ((left+y) mod 2),right-1,2):
      sk.drawRect(origin+vec2(x.float32,y.float32)*cell,vec2(cell),rgbx(219,222,225,255))
  if e.refresh: s.upload()
  sk.drawTexture(s.texture,origin,size,pixels)
  if active and e.tool == Line and e.lineFrom.isSome and not handDrag and not panning:
    let fromPoint = origin + e.lineFrom.get * scale
    if onSheet: sk.lineGuide(fromPoint, origin + point * scale)
    sk.outline(rect(fromPoint - vec2(3), vec2(7)), Paper)
    sk.outline(rect(fromPoint - vec2(2), vec2(5)), Ink)
  sk.popClipRect()
  let selected = selectionRect()
  s.drawFloating(selected)
  s.drawSelection(selected, board)
  if e.tool == DragTool and e.selection.w > 0 and selected.overlaps(board):
    let knob = rotationKnob(selected)
    let towards = selected.xy + selected.wh/2 - knob
    if towards.length > 8:
      let unit = towards / towards.length
      sk.lineGuide(knob + unit*5, knob + unit*min(17'f,towards.length))
    sk.brushRing(knob, 5)
  if e.selection.w > 0 and e.tool in {Select, DragTool}:
    let g = grip(selected)
    sk.drawRect(g.xy,g.wh,Forest)
    sk.drawRect(g.xy+vec2(2),g.wh-vec2(4),Paper)
  if e.tool == CloneBrush and e.hasAnchor:
    let pos = origin + e.anchor*scale
    sk.drawRect(pos-vec2(6,1), vec2(13,2), Orange)
    sk.drawRect(pos-vec2(1,6), vec2(2,13), Orange)
  if active and onSheet and e.tool in {Brush, Line, CloneBrush, SmudgeBrush, Eraser} and
      not handDrag and not panning:
    sk.brushRing(sk.mousePos, e.diameter.float32 * scale / 2)
  sk.popClipRect()
  let showDimensions = sk.size.x >= 500 or s.hint.len == 0
  if showDimensions:
    let mark = if e.dirty: "• " else: ""
    sk.label(rect(sk.pos.x+8,foot,max(0'f,min(112'f, sk.size.x-NavWidth-12)),Footer), mark & $e.image.width & " × " & $e.image.height & " px", Muted,"Small")
  let msg = if s.hint.len > 0: s.hint
    elif e.gesture == WandSelect: "Wand tolerance " & $e.wandTolerance & " · Release to select"
    elif e.tool == HandTool: Directions[HandTool]
    elif e.hasFloating: "Floating selection · Enter to place · Esc to cancel"
    elif e.notice.len > 0: e.notice
    elif e.tool == DragTool and e.selection.w == 0: "Select an area with the box (V) or wand (W)"
    elif e.tool == Line and e.lineFrom.isSome:
      "Line  ·  Left-click to extend · Right-click to end"
    elif e.tool in {Select,Wand} and e.selection.w > 0:
      $e.selection.w & " × " & $e.selection.h & " px   ·   Shift to add · M to move"
    else: Names[e.tool] & "  ·  " & Directions[e.tool]
  let messageX = if showDimensions: 126'f else: 8'f
  sk.label(rect(sk.pos.x+messageX,foot,max(0'f,sk.size.x-NavWidth-messageX-10),Footer),msg,Muted,"Small")

proc clearPanelFields(s: Studio) =
  if s.panel == InkColor: clearPickerFields()
  for field in ["artty.value0", "artty.value1"]:
    if field in textBoxStates: textBoxStates.del(field)

proc closePanel(s: Studio) =
  s.clearPanelFields()
  s.panel = Closed
  s.message = ""
  if not s.embedded: s.window.runeInputEnabled = false

proc brushPopup(s: Studio) =
  let
    sk = s.sk
    w = s.window
    width = min(246'f, sk.size.x)
    anchor = settingsOrigin(sk.size.x) + vec2(68,Bar)
    pos = sk.pos+vec2(clamp(anchor.x,0'f,sk.size.x-width), min(anchor.y, max(0'f,sk.size.y-114)))
    panel = rect(pos,vec2(width,114))
  sk.drawRect(panel.xy,panel.wh,Paper)
  sk.outline(panel,Edge)
  if w.buttonPressed[KeyEscape] or w.buttonPressed[KeyEnter] or
      (sk.buttonPressed[MouseLeft] and not sk.mousePos.overlaps(panel)):
    s.closePanel()
    return
  if w.buttonPressed[KeyTab]: s.tipFocus = (s.tipFocus+1) mod 3
  sk.label(rect(pos.x+10,pos.y+3,width-20,20),"Brush settings",Ink,"Small")
  for i, label in ["Size", "Opacity", "Hardness"]:
    let
      row = rect(pos.x+8,pos.y+25+i.float32*28,width-16,28)
      track = rect(row.x+65,row.y+13,max(1'f,row.w-118),3)
      lo = if i == 0: 1 else: 0
      hi = if i == 0: MaxBrush else: 100
    var value = [s.e.diameter,s.e.opacity,s.e.hardness][i]
    if sk.mousePos.overlaps(row):
      sk.cursor = Cursor(kind: ResizeLeftRightCursor)
      if sk.buttonPressed[MouseLeft]:
        s.tipDrag = i+1
        s.tipFocus = i
    if s.tipDrag == i+1:
      let t = clamp((sk.mousePos.x-track.x)/track.w,0'f,1'f)
      value = lo + round(t*(hi-lo).float32).int
      if not w.buttonDown[MouseLeft]: s.tipDrag = 0
    if s.tipFocus == i:
      if w.buttonPressed[KeyLeft]: value = max(lo,value-1)
      if w.buttonPressed[KeyRight]: value = min(hi,value+1)
    case i
    of 0: s.e.diameter = value
    of 1: s.e.opacity = value
    else: s.e.hardness = value
    let filled = track.w*(value-lo).float32/(hi-lo).float32
    sk.label(row,label,if s.tipFocus == i: Ink else: Muted,"Small")
    sk.drawRect(track.xy,track.wh,Edge)
    sk.drawRect(track.xy,vec2(filled,track.h),Forest)
    sk.drawRect(vec2(track.x+filled-2,track.y-4),vec2(4,11),Ink)
    sk.label(row,$value & (if i == 0: " px" else: "%"),Ink,"Small",RightAlign)

proc dialog(s: Studio) =
  if s.panel == InkColor:
    case s.picker.drawColorPicker(s.sk,s.window,s.e.ink)
    of ApplyColor:
      s.e.ink = s.picker.color
      s.closePanel()
    of CancelColor: s.closePanel()
    of Picking: discard
    return
  if s.panel == BrushSettings:
    s.brushPopup()
    return
  let
    sk = s.sk
    w = s.window
    kind = s.panel
    width = min(390'f,sk.size.x-20)
    x = sk.pos.x+floor((sk.size.x-width)/2)
    y = sk.pos.y+floor((sk.size.y-218)/2)
  sk.drawRect(sk.pos,sk.size,rgbx(17,24,19,80))
  sk.box(rect(x-1,y-1,width+2,220),Edge)
  sk.box(rect(x,y,width,218),Paper)
  let title = case kind
    of CanvasSize: "Canvas size"
    of NewCanvasSize: "New canvas"
    of DiscardChanges: "Discard unsaved changes?"
    of Error: "Artty"
    else: ""
  sk.label(rect(x+20,y+12,width-40,35),title,Ink,"Heading")
  case kind
  of CanvasSize, NewCanvasSize:
    const count = 2
    let fw = (width-40-(count-1).float32*12)/count.float32
    for i in 0..<count:
      let fx = x+20+i.float32*(fw+12)
      let name = if i == 0: "Width (px)" else: "Height (px)"
      sk.label(rect(fx,y+51,fw,20),name,Muted,"Small")
      sk.box(rect(fx,y+74,fw,37),Edge)
      sk.at = vec2(fx+1,y+75)
      sk.textBox(w,"artty.value" & $i,s.fields[i],fw-2,35,false,singleLine=true,centerVertically=true)
    let hint = if s.message.len > 0: s.message
      elif kind == CanvasSize: "Adds or trims pixels on the right and bottom."
      else: "Each side can be 1 to 4096 pixels."
    sk.label(rect(x+20,y+115,width-40,42),hint,if s.message.len>0: Orange else: Muted,"Small")
    if sk.button(rect(x+width-194,y+166,79,34),"Cancel") or w.buttonPressed[KeyEscape]:
      s.closePanel()
    elif sk.button(rect(x+width-104,y+166,84,34),if kind == NewCanvasSize: "Create" else: "Apply",Primary) or w.buttonPressed[KeyEnter]:
      try:
        let width = parseInt(s.fields[0].strip)
        let height = parseInt(s.fields[1].strip)
        checkSize(width,height)
        if kind == CanvasSize:
          s.frameCanvas(area(0,0,width,height))
        else:
          s.e.replace(newCanvas(width,height))
          s.firstSwatch = 0
          s.resetView()
        s.closePanel()
      except ValueError:
        s.message = "Enter a width and height from 1 to 4096."
  of DiscardChanges:
    sk.label(rect(x+20,y+55,width-40,54),"Changes to " & s.e.name & " will be lost.")
    if sk.button(rect(x+width-233,y+166,116,34),"Keep editing") or w.buttonPressed[KeyEscape]:
      s.dropped = ""
      s.closePanel()
    elif sk.button(rect(x+width-106,y+166,86,34),"Discard",Primary):
      s.closePanel()
      s.dispatch(s.pending,true)
  of Error:
    discard sk.drawText("Default",s.message,vec2(x+20,y+56),Ink,maxWidth=width-40,maxHeight=100,wordWrap=true)
    if sk.button(rect(x+width-102,y+166,82,34),"Close") or w.buttonPressed[KeyEscape]:
      s.closePanel()
  else: discard

proc drawContents(s: Studio, interactive, keyboard: bool) =
  let sk = s.sk
  s.keyboard = keyboard
  let closed = s.panel == Closed
  s.hint = ""
  let menuCaptured = s.menuBar(interactive and closed and s.e.gesture == Idle and not s.sizing)
  if interactive and keyboard and not menuCaptured: s.hotkeys()
  s.toolbar(interactive and closed and not menuCaptured and s.e.gesture == Idle)
  let count = if s.e.showStandardColors: presets.len else: s.e.imageColors.len
  let palette = paletteLayout(sk.size,sk.uiScale,count)
  let active = interactive and closed and s.panel == Closed and not menuCaptured and not s.sizing
  let paletteActive = active and s.e.gesture == Idle
  s.paletteDock(palette,count,paletteActive)
  s.board(active and s.panel == Closed, sk.pos.y+palette.panel.y)
  if not closed and interactive: s.dialog()

proc newStudio*(image: Image): Studio =
  ## Opens an in-memory image with copy-on-write edit history.
  Studio(e: newEditor(image), embedded: true, zoom: 1)

proc editor*(s: Studio): Editor = s.e

proc takesEscape*(s: Studio): bool =
  s != nil and (s.panel != Closed or s.menu != NoMenu or s.e.gesture != Idle or
    s.e.hasFloating or s.e.lineFrom.isSome or s.e.selection.w > 0)

proc canvasBounds*(bounds: Rect, scale: float32): Rect =
  let top = Header + barHeight(bounds.w)
  let bottom = paletteLayout(bounds.wh, scale).panel.y
  rect(bounds.x, bounds.y+top, bounds.w, max(1'f, bottom-top))

proc transformView*(s: Studio, canvas: Rect, previous, current: Vec2, factor: float32) =
  s.e.cancel()
  if factor > 0:
    s.zoomAt(factor, previous - (canvas.xy + canvas.wh/2))
    s.pan += current - previous

proc drawStudio*(s: Studio, sk: Silky, window: Window, bounds: Rect,
    interactive = true, keyboard = true) =
  ## Draws into an existing frame. The host owns the window and document lifecycle.
  s.sk = sk
  s.window = window
  sk.pushLayout(bounds.xy, bounds.wh)
  sk.pushClipRect(bounds)
  defer:
    sk.popClipRect()
    sk.popLayout()
  if not interactive and s.e.gesture != Idle: s.e.finish()
  if s.panel != Closed and sk.buttonPressed[MouseLeft] and not sk.mousePos.overlaps(bounds):
    s.closePanel()
  s.drawContents(interactive, keyboard)
  if s.command != None:
    let cmd = s.command
    s.command = None
    s.dispatch(cmd)
    sk.requestFrame()

proc close*(s: Studio) {.raises: [].} =
  if s == nil or s.sk == nil: return
  when MacTrackpad:
    s.monitor.close()
  s.clearPanelFields()
  for texture in [s.texture, s.overlayTexture, s.outlineTexture]:
    if texture != 0:
      # The graphics context can be gone when the host window closes.
      try:
        when declared(GLerror):
          try: s.sk.deleteTexture(texture)
          except GLerror: discard
        else: s.sk.deleteTexture(texture)
      except CatchableError: discard
  s.texture = 0
  s.overlayTexture = 0
  s.outlineTexture = 0
  s.sk = nil

# The legacy standalone entry point uses the desktop OpenGL backend.
when not defined(silkyTesting) and not defined(ios) and not defined(emscripten) and
    not defined(useMetal4) and not defined(useDirectX) and not defined(useVulkan) and
    not defined(useCpu):
  include desktop
