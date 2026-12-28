import std/[math, os, strutils]
import pixie, silky
import painting, editor, controls, capture
when defined(windows): import winicons

type
  Command = enum None, NewFile, OpenFile, Save, SaveAs, Quit
  Panel = enum Closed, CanvasSize, NewCanvasSize, InkColor, DiscardChanges, Error
  Studio = ref object
    e: Editor
    window: Window
    sk: Silky
    panel: Panel
    command, pending: Command
    done, sizing, hand: bool
    zoom: float32
    pan, lastPanPoint: Vec2
    panButton: Button
    texture: uint32
    dimensions: IVec2
    fields: array[2,string]
    message, dropped: string
    sidebarScroll: float32

proc dirtyTitle(e: Editor): string =
  (if e.dirty: "• " else: "") & e.name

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

proc chooseTool(s: Studio, tool: Tool) =
  s.hand = false
  s.e.changeTool(tool)

proc showSize(s: Studio, kind: Panel) =
  s.fields = [$s.e.image.width, $s.e.image.height]
  s.message = ""
  s.panel = kind

proc dispatch(s: Studio, cmd: Command, confirmed = false) =
  let e = s.e
  if cmd in {NewFile, OpenFile, Quit} and e.dirty and not confirmed:
    s.pending = cmd
    s.panel = DiscardChanges
    return
  try:
    case cmd
    of None: discard
    of Quit: s.done = true
    of NewFile: s.showSize(NewCanvasSize)
    of OpenFile:
      var path = s.dropped
      s.dropped = ""
      if path.len == 0:
        path = openFileDialog("Open image", @[FileDialogFilter(name: "Images",
          extensions: "*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.qoi;*.ppm;*.webp")])
      if path.len > 0:
        e.replace(loadCanvas(path), path)
        s.resetView()
    of Save, SaveAs:
      var path = e.path
      if cmd == SaveAs or not path.toLowerAscii.endsWith(".png"):
        let suggested = if path.len > 0: path.extractFilename.changeFileExt("png") else: "Untitled.png"
        path = saveFileDialog("Save PNG", @[FileDialogFilter(name: "PNG", extensions: "*.png")],
          defaultPath = path.parentDir, defaultName = suggested)
        if path.len == 0: return
        if not path.toLowerAscii.endsWith(".png"):
          let png = path & ".png"
          if fileExists(png):
            raise newException(ValueError, "Choose the existing PNG in Save As to replace it.")
          path = png
      e.image.savePng(path)
      e.markSaved(path)
      e.notice = "Saved " & path.extractFilename
  except CatchableError as ex:
    s.message = ex.msg
    s.panel = Error

proc frameCanvas(s: Studio, r: Area) =
  s.e.setFrame(r)
  s.resetView()

proc hotkeys(s: Studio) =
  let w = s.window
  let e = s.e
  if s.panel != Closed: return
  if w.buttonPressed[KeyEscape]:
    if e.gesture != Idle: e.cancel() else: e.selection = Area()
    return
  if e.gesture != Idle: return
  let
    modifier = when defined(macosx): w.buttonDown[KeyLeftSuper] or w.buttonDown[KeyRightSuper]
               else: w.buttonDown[KeyLeftControl] or w.buttonDown[KeyRightControl]
    shift = w.buttonDown[KeyLeftShift] or w.buttonDown[KeyRightShift]
  if modifier:
    if w.buttonPressed[KeyO]: s.command = OpenFile
    elif w.buttonPressed[KeyN]: s.command = NewFile
    elif w.buttonPressed[KeyS]: s.command = if shift: SaveAs else: Save
    elif w.buttonPressed[KeyZ]:
      if shift: e.redo() else: e.undo()
    elif w.buttonPressed[KeyY]: e.redo()
    elif w.buttonPressed[KeyA]:
      s.chooseTool(Select)
      e.selection = area(0, 0, e.image.width, e.image.height)
  else:
    if w.buttonPressed[KeyH]: s.hand = not s.hand
    const keys = [KeyB, KeyL, KeyI, KeyC, KeyS, KeyV]
    for tool in Tool:
      if w.buttonPressed[keys[tool.ord]]: s.chooseTool(tool)
    if w.buttonPressed[KeyLeftBracket]: e.diameter = max(1, e.diameter - 1)
    if w.buttonPressed[KeyRightBracket]: e.diameter = min(MaxBrush, e.diameter + 1)
    if w.buttonPressed[KeyEnter] and e.tool == Select and e.selection.w > 0:
      s.frameCanvas(e.selection)

proc header(s: Studio, active: bool) =
  let
    sk = s.sk
    w = sk.size.x
  sk.drawRect(vec2(0), vec2(w, Header), Paper)
  sk.drawImage("mark", vec2(17, 13))
  sk.label(rect(58,0,104,Header), "Artty", Ink, "Brand")
  sk.drawRect(vec2(147,17), vec2(1,26), Edge)
  sk.label(rect(168,0,max(0'f,w-470),Header), dirtyTitle(s.e))
  if sk.button(rect(w-281,13,53,34), "New", Quiet, active=active): s.command = NewFile
  if sk.button(rect(w-224,13,57,34), "Open", Quiet, active=active): s.command = OpenFile
  if sk.button(rect(w-161,13,76,34), "Save as", Bordered, active=active): s.command = SaveAs
  if sk.button(rect(w-77,13,61,34), "Save", Primary, active=active): s.command = Save
  sk.drawRect(vec2(0,Header-1), vec2(w,1), Edge)

proc sidebar(s: Studio, active: bool) =
  let
    sk = s.sk
    e = s.e
    h = sk.size.y - Footer - Header
    panel = rect(0, Header, Rail, max(1'f,h))
    inside = sk.mousePos.overlaps(panel)
    enabled = active and inside
  if enabled and s.window.scrollDelta.y != 0:
    s.sidebarScroll -= s.window.scrollDelta.y * 28
  s.sidebarScroll = clamp(s.sidebarScroll, 0'f, max(0'f, 504 - h))
  let y = Header - s.sidebarScroll
  sk.pushClipRect(panel)
  sk.drawRect(panel.xy, panel.wh, Paper)
  sk.label(rect(18,y+9,170,32), "Tools", Ink, "Title")
  for tool in Tool:
    let r = rect(16'f+(tool.ord mod 2).float32*91, y+45+(tool.ord div 2).float32*59, 85,53)
    if sk.toolTile(r, tool, e.tool, enabled, not s.hand): s.chooseTool(tool)
  sk.drawRect(vec2(16,y+232), vec2(Rail-32,1), Edge)
  sk.label(rect(17,y+241,105,31), "Brush size")
  sk.label(rect(118,y+241,75,31), $e.diameter & " px", Muted,"Small",RightAlign)
  let
    track = rect(21,y+281,Rail-42,4)
    k = sqrt((e.diameter-1).float32 / (MaxBrush-1).float32)
    scrub = rect(15,y+271,Rail-30,25)
  sk.box(track, Edge)
  sk.drawRect(track.xy, vec2(k*track.w,track.h), Forest)
  sk.box(rect(track.x+k*track.w-6,track.y-5,12,14), Forest)
  if enabled and sk.mousePos.overlaps(scrub):
    sk.cursor = Cursor(kind: ResizeLeftRightCursor)
    if sk.buttonPressed[MouseLeft]: s.sizing = true
  if s.sizing:
    let t = clamp((sk.mousePos.x-track.x)/track.w,0'f,1'f)
    e.diameter = 1 + round(t*t*(MaxBrush-1).float32).int
    if not sk.buttonDown[MouseLeft]: s.sizing = false
  sk.drawRect(vec2(16,y+308), vec2(Rail-32,1), Edge)
  sk.label(rect(17,y+316,120,34), "Color",Ink,"Title")
  let hex = e.ink.color.toHtmlHex
  if sk.button(rect(17,y+356,175,32),hex,active=enabled):
    s.fields[0] = hex
    s.panel = InkColor
    s.message = ""
  sk.box(rect(23,y+362,21,20),e.ink)
  for i, value in Palette:
    let r = rect(17'f+(i mod 5).float32*36, y+400+(i div 5).float32*31,31,26)
    if value == hex:
      sk.box(r, Ink)
      sk.box(rect(r.x+2,r.y+2,r.w-4,r.h-4),Paper)
    sk.box(rect(r.x+4,r.y+4,r.w-8,r.h-8),parseHtmlHex(value).rgbx)
    if enabled and sk.mousePos.overlaps(r):
      sk.cursor = Cursor(kind: PointerCursor)
      if sk.buttonPressed[MouseLeft]: e.ink = parseHtmlHex(value).rgbx
  sk.popClipRect()
  sk.drawRect(vec2(Rail-1,Header), vec2(1,h), Edge)

proc toolbar(s: Studio, active: bool) =
  let
    sk = s.sk
    e = s.e
    x = Rail + 12
    y = Header + 9
  sk.drawRect(vec2(Rail,Header), vec2(sk.size.x-Rail,Bar), Paper)
  if sk.button(rect(x,y,55,30),"Undo",Quiet,e.canUndo,active): e.undo()
  if sk.button(rect(x+56,y,55,30),"Redo",Quiet,e.canRedo,active): e.redo()
  sk.drawRect(vec2(x+119,y+5),vec2(1,20),Edge)
  if sk.button(rect(x+129,y,97,30),"Canvas size",Quiet,active=active):
    s.showSize(CanvasSize)
  if sk.button(rect(x+227,y,114,30),"Crop selection",Quiet,
      e.tool == Select and e.selection.w > 0,active):
    s.frameCanvas(e.selection)
  sk.drawRect(vec2(Rail,Header+Bar-1),vec2(sk.size.x-Rail,1),Edge)

proc upload(s: Studio) =
  let img = s.e.image
  let size = ivec2(img.width.int32,img.height.int32)
  if size != s.dimensions:
    if s.texture != 0: s.sk.deleteTexture(s.texture)
    s.texture = s.sk.allocateTexture(img.width,img.height)
    s.dimensions = size
  s.sk.uploadTextureRows(s.texture,img,0,img.height)
  s.e.refresh = false

const NavWidth = 220'f

proc navigation(s: Studio, fit: float32, active: bool) =
  let
    sk = s.sk
    w = s.window
    x = sk.size.x - NavWidth
    y = sk.size.y - Footer + 3
    h = Footer - 6
  if sk.button(rect(x, y, 49, h), "Pan", if s.hand: Primary else: Bordered, active = active):
    s.hand = not s.hand
  let
    minus = sk.button(rect(x+56, y, 28, h), "−", Bordered, s.zoom > MinZoom, active)
    percent = sk.button(rect(x+85, y, 56, h), $round(fit*s.zoom*100).int & "%", Quiet, active = active)
    plus = sk.button(rect(x+142, y, 28, h), "+", Bordered, s.zoom < MaxZoom, active)
    reset = sk.button(rect(x+173, y, 40, h), "Fit", Quiet, active = active)
  if not active: return
  if reset or percent or w.buttonPressed[Key0] or w.buttonPressed[Numpad0]: s.resetView()
  elif plus or w.buttonPressed[KeyEqual] or w.buttonPressed[NumpadAdd]: s.zoomAt(ZoomStep, vec2(0))
  elif minus or w.buttonPressed[KeyMinus] or w.buttonPressed[NumpadSubtract]: s.zoomAt(1/ZoomStep, vec2(0))

proc board(s: Studio, active: bool) =
  let
    sk = s.sk
    w = s.window
    e = s.e
    board = rect(Rail, Header+Bar, max(1'f,sk.size.x-Rail),
      max(1'f,sk.size.y-Header-Bar-Footer))
    inside = sk.mousePos.overlaps(board)
    pixels = vec2(e.image.width.float32,e.image.height.float32)
    fit = max(0.001'f,min((board.w-48)/pixels.x,(board.h-48)/pixels.y))
    foot = sk.size.y - Footer
    handDrag = s.hand or w.buttonDown[KeySpace]
  sk.drawRect(vec2(0,foot),vec2(sk.size.x,Footer),Paper)
  sk.drawRect(vec2(0,foot),vec2(sk.size.x,1),Edge)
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
  proc grip(r: Rect): Rect = rect(r.xy+r.wh-vec2(5),vec2(10))
  let
    onSheet = inside and sk.mousePos.overlaps(sheet)
    handle = e.tool == Select and e.selection.w > 0 and sk.mousePos.overlaps(grip(selectionRect()))
    raw = (sk.mousePos-origin)/scale
    point = clamp(raw,vec2(0.5),pixels-vec2(0.5))
  if active:
    if panning: sk.cursor = Cursor(kind: ClosedHandCursor)
    elif inside and handDrag: sk.cursor = Cursor(kind: OpenHandCursor)
    elif onSheet: sk.cursor = Cursor(kind: CrosshairCursor)
    if not panning and e.gesture == Idle and
        (onSheet or (inside and handle)) and sk.buttonPressed[MouseLeft]:
      e.down(point, w.buttonDown[KeyLeftAlt] or w.buttonDown[KeyRightAlt], handle)
    if e.gesture notin {Idle, Pan}:
      e.drag(point)
      if sk.buttonReleased[MouseLeft] or not w.buttonDown[MouseLeft]:
        e.finish()
  sk.pushClipRect(board)
  sk.drawRect(board.xy,board.wh,Stage)
  sk.drawRect(origin+vec2(2,4),size+vec2(1),rgbx(201,204,193,255))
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
      sk.drawRect(origin+vec2(x.float32,y.float32)*cell,vec2(cell),Wash)
  if e.refresh: s.upload()
  sk.drawTexture(s.texture,origin,size,pixels)
  sk.popClipRect()
  if e.selection.w > 0 and e.tool == Select:
    let r = selectionRect()
    sk.outline(rect(r.xy-vec2(1),r.wh+vec2(2)),Paper)
    sk.outline(r,Forest)
    let g = grip(r)
    sk.drawRect(g.xy,g.wh,Forest)
    sk.drawRect(g.xy+vec2(2),g.wh-vec2(4),Paper)
  if e.tool == CloneBrush and e.hasAnchor:
    let pos = origin + e.anchor*scale
    sk.drawRect(pos-vec2(6,1), vec2(13,2), Orange)
    sk.drawRect(pos-vec2(1,6), vec2(2,13), Orange)
  if active and onSheet and e.tool in {Brush, Line, CloneBrush, SmudgeBrush} and
      not handDrag and not panning:
    sk.brushRing(sk.mousePos, e.diameter.float32 * scale / 2)
  sk.popClipRect()
  sk.label(rect(17,foot,max(0'f,min(Rail-24, sk.size.x-NavWidth-20)),Footer), $e.image.width & " × " & $e.image.height & " px", Muted,"Small")
  let msg = if s.hand: "Drag to pan · Scroll to zoom"
    elif e.notice.len > 0: e.notice
    elif e.tool == Select and e.selection.w > 0:
      $e.selection.w & " × " & $e.selection.h & " px   ·   Drag to move or pull the corner"
    else: Directions[e.tool]
  sk.label(rect(Rail+12,foot,max(0'f,sk.size.x-Rail-NavWidth-20),Footer),msg,Muted,"Small")

proc closePanel(s: Studio) =
  s.panel = Closed
  s.message = ""
  for field in ["value0", "value1"]:
    if field in textBoxStates: textBoxStates.del(field)
  s.window.runeInputEnabled = false

proc dialog(s: Studio) =
  let
    sk = s.sk
    w = s.window
    kind = s.panel
    width = min(390'f,sk.size.x-20)
    x = floor((sk.size.x-width)/2)
    y = floor((sk.size.y-218)/2)
  sk.drawRect(vec2(0),sk.size,rgbx(17,24,19,80))
  sk.box(rect(x+2,y+4,width,218),rgbx(93,100,89,255))
  sk.box(rect(x,y,width,218),Paper)
  let title = case kind
    of CanvasSize: "Canvas size"
    of NewCanvasSize: "New canvas"
    of InkColor: "Custom color"
    of DiscardChanges: "Discard unsaved changes?"
    of Error: "Artty"
    else: ""
  sk.label(rect(x+20,y+12,width-40,35),title,Ink,"Title")
  case kind
  of InkColor, CanvasSize, NewCanvasSize:
    let count = if kind == InkColor: 1 else: 2
    let fw = (width-40-(count-1).float32*12)/count.float32
    for i in 0..<count:
      let fx = x+20+i.float32*(fw+12)
      let name = if kind == InkColor: "Hex color" elif i == 0: "Width (px)" else: "Height (px)"
      sk.label(rect(fx,y+51,fw,20),name,Muted,"Small")
      sk.box(rect(fx,y+74,fw,37),Edge)
      sk.at = vec2(fx+1,y+75)
      sk.textBox(w,"value" & $i,s.fields[i],fw-2,35,false,singleLine=true,centerVertically=true)
    let hint = if s.message.len > 0: s.message
      elif kind == CanvasSize: "Adds or trims pixels on the right and bottom."
      elif kind == NewCanvasSize: "Each side can be 1 to 4096 pixels."
      else: "Enter six hexadecimal digits, for example #D96A46."
    sk.label(rect(x+20,y+115,width-40,42),hint,if s.message.len>0: Orange else: Muted,"Small")
    if sk.button(rect(x+width-194,y+166,79,34),"Cancel") or w.buttonPressed[KeyEscape]:
      s.closePanel()
    elif sk.button(rect(x+width-104,y+166,84,34),if kind == NewCanvasSize: "Create" else: "Apply",Primary) or w.buttonPressed[KeyEnter]:
      try:
        if kind == InkColor:
          var hex = s.fields[0].strip
          hex.removePrefix("#")
          if hex.len != 6 or hex.find(AllChars - HexDigits) >= 0:
            raise newException(ValueError,"Enter a six-digit hex color.")
          s.e.ink = parseHtmlHex("#" & hex).rgbx
        else:
          let width = parseInt(s.fields[0].strip)
          let height = parseInt(s.fields[1].strip)
          checkSize(width,height)
          if kind == CanvasSize:
            s.frameCanvas(area(0,0,width,height))
          else:
            s.e.replace(newCanvas(width,height))
            s.resetView()
        s.closePanel()
      except ValueError:
        s.message = if kind == InkColor: "Enter a six-digit hex color." else: "Enter a width and height from 1 to 4096."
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

proc draw(s: Studio) =
  let sk = s.sk
  sk.uiScale = max(1'f,s.window.contentScale)
  sk.beginUi(s.window,s.window.size)
  sk.clearScreen(Stage)
  s.hotkeys()
  let closed = s.panel == Closed
  let controlsActive = closed and s.e.gesture == Idle
  s.header(controlsActive)
  s.sidebar(controlsActive)
  s.toolbar(controlsActive)
  s.board(closed and s.panel == Closed and not s.sizing)
  if not closed: s.dialog()
  sk.endUi()
  s.window.title = dirtyTitle(s.e) & " — Artty"

proc runStudio*() =
  var path, screenshot: string
  for arg in commandLineParams():
    if arg in ["-h","--help"]:
      echo "Usage: artty [image] [--screenshot=window.png]"
      return
    elif arg.startsWith("--screenshot="): screenshot = arg.split('=',1)[1]
    elif path.len == 0 and not arg.startsWith("-"): path = arg
    else: quit("Usage: artty [image] [--screenshot=window.png]",1)
  let s = Studio(e: newEditor(), zoom: 1)
  if path.len > 0:
    try: s.e.replace(loadCanvas(path),path)
    except CatchableError as ex:
      if screenshot.len > 0: quit(ex.msg,1)
      s.panel = Error
      s.message = ex.msg
  s.window = newWindow("Artty",ivec2(1080,700),visible=screenshot.len==0,vsync=false)
  let w = s.window
  defer: w.close()
  when defined(windows):
    let icons = w.installIcons()
    defer: icons.close()
  w.size = (vec2(1080,700)*max(1'f,w.contentScale)).ivec2
  w.makeContextCurrent()
  loadExtensions()
  s.sk = newSilky(w,assets(),max(1'f,w.contentScale))
  defer:
    if s.texture != 0: s.sk.deleteTexture(s.texture)
  s.sk.theme.textColor = Ink
  s.sk.theme.frameFocusColor = Mint
  s.sk.theme.textboxPatch = 6
  s.sk.renderMode = OnDemandRender
  if screenshot.len > 0:
    if path.len > 0 and fileExists(screenshot) and sameFile(path,screenshot):
      quit("Choose separate image and screenshot files.",1)
    capture(w.size,screenshot,proc() = s.draw())
    return
  w.onFileDropPaths = proc(paths: seq[string]) =
    if paths.len > 0 and s.panel == Closed:
      s.e.cancel()
      s.dropped = paths[0]
      s.command = OpenFile
      s.sk.requestFrame()
  w.onCloseRequest = proc() =
    w.closeRequested = false
    s.e.cancel()
    s.closePanel()
    s.command = Quit
    s.sk.requestFrame()
  var busy = false
  w.onFrame = proc() =
    if busy or s.done: return
    busy = true
    defer: busy = false
    if not w.minimized and s.sk.needsFrame(w):
      s.draw()
      w.swapBuffers()
    if s.command != None:
      let cmd = s.command
      s.command = None
      s.dispatch(cmd)
      s.sk.requestFrame()
  while not s.done:
    waitEvents(if w.minimized: 100 else: s.sk.nextFrameDelay(w))
