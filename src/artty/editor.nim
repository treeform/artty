import std/[math, options, os]
import pixie
import painting
from palette import dominantColors

type
  Tool* = enum Brush, Line, Eyedropper, CloneBrush, SmudgeBrush, Select, Eraser, Bucket, Wand, DragTool, HandTool
  SelectionHandle* = enum NoHandle, ResizeHandle, RotationHandle
  Gesture* = enum Idle, Stroke, Marquee, MoveArea, ScaleArea, Pan, DragPixels, RotatePixels, WandSelect
  Snapshot = object
    image: Image
    region: Region
    lineFrom: Option[Vec2]
    version: int
  FloatingSelection = ref object
    source: LiftedSelection
    start: Snapshot
    previousTool: Tool
    pasted: bool
    origin, pose: Mat3
    savedPose: Option[Mat3]
    past, future: seq[Mat3]
  Editor* = ref object
    image*: Image  ## Background canvas. Use composite() for the visible result.
    region*, initial: Region
    additive: bool
    wandTolerance*: int
    floating*: Image
    layer: FloatingSelection
    gesturePose: Mat3
    hadLayer: bool
    stroke: BrushStroke
    opacity*, hardness*, tolerance*: int
    tool*: Tool
    gesture*: Gesture
    ink*: ColorRGBX
    imageColors*: seq[ColorRGBX]
    showStandardColors*: bool
    diameter*: int
    path*, notice*: string
    start*, last*, anchor*: Vec2
    hasAnchor*: bool
    lineFrom*: Option[Vec2]
    before: Snapshot
    undoStack, redoStack: seq[Snapshot]
    version, savedVersion, serial: int
    refresh*: bool

const
  Names*: array[Tool, string] = ["Brush", "Line", "Eyedropper", "Clone", "Smudge", "Box select", "Eraser", "Fill bucket", "Magic wand", "Drag", "Hand"]
  Shortcuts*: array[Tool, string] = ["B", "L", "I", "C", "S", "V", "E", "G", "W", "M", "H"]
  Directions*: array[Tool, string] = [
    "Drag to paint", "Left-click to start a line", "Click a pixel to pick its color",
    "Right-click a source, then left-click or drag to clone", "Drag through color to blend it",
    "Drag a rectangle · Shift to add", "Drag to erase to transparency",
    "Click to fill connected colors", "Drag to widen the color match · Shift to add",
    "Drag inside to move · Pull the corner to resize or the circle to rotate",
    when defined(macosx) and not defined(ios):
      "Drag or use two fingers to pan · Pinch or use the wheel to zoom"
    else: "Drag to pan · Scroll to zoom"]

proc selection*(e: Editor): Area = e.region.bounds

proc replace*(e: Editor, image: Image, path = "") =
  e.imageColors = if path.len > 0: image.dominantColors() else: @[]
  e.showStandardColors = e.imageColors.len == 0
  e.image = image
  e.path = path
  e.region = Region()
  e.gesture = Idle
  e.stroke = nil
  e.layer = nil
  e.before = Snapshot()
  e.floating = nil
  e.initial = Region()
  e.undoStack.setLen(0)
  e.redoStack.setLen(0)
  e.hasAnchor = false
  e.lineFrom = none(Vec2)
  e.version = 0
  e.savedVersion = 0
  e.refresh = true
  e.notice = ""

proc newEditor*(image: Image = nil): Editor =
  result = Editor(ink: rgbx(42, 58, 55, 255), diameter: 16, opacity: 100, hardness: 100, tolerance: 24)
  result.replace(if image == nil: newCanvas(960, 640) else: image)
  if image != nil: result.imageColors = image.dominantColors()

proc name*(e: Editor): string =
  if e.path.len == 0: "Untitled" else: e.path.extractFilename

proc windowTitle*(e: Editor): string =
  if e.path.len == 0: return "Artty"
  var path = e.path
  if not path.isAbsolute:
    try: path = absolutePath(path)
    except OSError: return "Artty " & path
  path.normalizePath()
  var home = getHomeDir().normalizedPath()
  if home.isAbsolute and not home.isRootDir:
    home.normalizePathEnd(trailingSep = true)
    if path.len > home.len and cmpPaths(path[0..<home.len], home) == 0:
      path = "~" / path[home.len..^1]
  "Artty " & path
proc hasFloating*(e: Editor): bool = e.layer != nil
proc layerChanged(e: Editor): bool =
  e.hasFloating and (e.layer.pasted or e.layer.pose != e.layer.origin)
proc dirty*(e: Editor): bool =
  if e.hasFloating and e.layer.savedPose.isSome: e.layer.pose != e.layer.savedPose.get
  else: e.version != e.savedVersion or e.gesture == Stroke or e.layerChanged
proc markSaved*(e: Editor, path: string) =
  e.savedVersion = if e.layerChanged: -1 else: e.version
  if e.hasFloating: e.layer.savedPose = some(e.layer.pose)
  e.path = path
proc canUndo*(e: Editor): bool =
  e.undoStack.len > 0 or (e.hasFloating and (e.layer.past.len > 0 or e.layer.pasted))
proc canRedo*(e: Editor): bool =
  (e.hasFloating and e.layer.future.len > 0) or (not e.layerChanged and e.redoStack.len > 0)

proc snapshot(e: Editor): Snapshot =
  Snapshot(image: e.image, region: e.region, version: e.version, lineFrom: e.lineFrom)

proc restore(e: Editor, s: Snapshot) =
  e.image = s.image
  e.region = s.region
  e.version = s.version
  if e.lineFrom.isSome: e.lineFrom = s.lineFrom
  e.refresh = true

proc commit(e: Editor, old: Snapshot) =
  e.undoStack.add(old)
  e.redoStack.setLen(0)
  inc e.serial
  e.version = e.serial
  e.refresh = true
  var pixels = 0
  for i in countdown(e.undoStack.high, 0):
    pixels += e.undoStack[i].image.data.len
    if pixels > 32 * 1024 * 1024 or e.undoStack.len - i > 40:
      e.undoStack = e.undoStack[i + 1..^1]
      break

proc origin(r: Area): Vec2 = vec2(r.x.float32, r.y.float32)
proc size(r: Area): Vec2 = vec2(r.w.float32, r.h.float32)

proc preview(e: Editor, pose: Mat3) =
  (e.floating, e.region) = e.layer.source.project(pose)
  e.layer.pose = pose

proc discardLayer(e: Editor) =
  e.restore(e.layer.start)
  e.floating = nil
  e.layer = nil

proc cancel*(e: Editor) =
  case e.gesture
  of Stroke: e.restore(e.before)
  of DragPixels, RotatePixels, MoveArea, ScaleArea:
    if e.hasFloating:
      if not e.hadLayer: e.discardLayer()
      elif e.layer.pose != e.gesturePose: e.preview(e.gesturePose)
  of Marquee, WandSelect: e.region = e.initial
  else: discard
  e.gesture = Idle
  e.initial = Region()
  e.stroke = nil
  e.before = Snapshot()

proc cancelFloating*(e: Editor) =
  if not e.hasFloating: return
  if e.layer.pasted: e.tool = e.layer.previousTool
  e.discardLayer()
  e.gesture = Idle

proc composite*(e: Editor): Image =
  ## Visible canvas for export. The returned image should be treated as read-only.
  if e.floating == nil: return e.image
  result = e.image.copy()
  result.placeImage(e.floating, e.selection)

proc placeFloating*(e: Editor) =
  if not e.hasFloating: return
  if e.layerChanged:
    let saved = e.layer.savedPose == some(e.layer.pose)
    e.image = e.composite()
    e.commit(e.layer.start)
    if saved: e.savedVersion = e.version
  else:
    e.restore(e.layer.start)
  e.floating = nil
  e.layer = nil
  e.gesture = Idle

proc cancelPaste*(e: Editor) = e.cancelFloating()
proc commitPaste*(e: Editor) = e.placeFloating()

proc `selection=`*(e: Editor, r: Area) =
  e.placeFloating()
  e.region = Region(bounds: r)

proc startPaste*(e: Editor, piece: Image) =
  if piece == nil: raise newException(ValueError, "The clipboard has no image.")
  checkSize(piece.width,piece.height)
  e.cancel()
  e.placeFloating()
  let
    fit = min(1'f,min(e.image.width.float32/piece.width.float32,
      e.image.height.float32/piece.height.float32))
    w = max(1,round(piece.width.float32*fit).int)
    h = max(1,round(piece.height.float32*fit).int)
    old = e.selection
    x = if old.w > 0: clamp(old.x,0,e.image.width-w) else: (e.image.width-w) div 2
    y = if old.h > 0: clamp(old.y,0,e.image.height-h) else: (e.image.height-h) div 2
  let pose = translate(vec2(x.float32,y.float32)) *
    scale(vec2(w.float32/piece.width.float32, h.float32/piece.height.float32))
  e.layer = FloatingSelection(source: e.image.floatingPaste(piece), start: e.snapshot,
    pasted: true, previousTool: e.tool, origin: pose)
  e.lineFrom = none(Vec2)
  e.preview(pose)
  e.tool = DragTool
  e.notice = ""

proc copyPixels*(e: Editor): Image =
  if e.hasFloating:
    if e.floating == nil: raise newException(ValueError, "The selection is outside the canvas.")
    return e.floating.copy()
  e.image.extractRegion(e.region)

proc clearPixels*(e: Editor) =
  if e.hasFloating:
    if e.layer.pasted:
      e.cancelFloating()
    else:
      # Cutting a lifted selection removes just the foreground.
      let old = e.layer.start
      e.layer = nil
      e.floating = nil
      if e.image.data != old.image.data: e.commit(old)
    return
  let old = e.snapshot
  var region = e.region
  if region.bounds.w == 0: region.bounds = area(0,0,e.image.width,e.image.height)
  e.image = e.image.copy()
  e.image.fillRegion(region,Clear)
  if old.image.data != e.image.data: e.commit(old)

proc undo*(e: Editor) =
  e.cancel()
  if e.hasFloating:
    if e.layer.past.len > 0:
      e.layer.future.add(e.layer.pose)
      e.preview(e.layer.past.pop())
      return
    let pasted = e.layer.pasted
    if not pasted and e.undoStack.len == 0: return
    e.cancelFloating()
    if pasted: return
  if e.undoStack.len > 0:
    e.redoStack.add(e.snapshot)
    e.restore(e.undoStack.pop())
    e.hasAnchor = false

proc redo*(e: Editor) =
  e.cancel()
  if e.hasFloating:
    if e.layer.future.len > 0:
      e.layer.past.add(e.layer.pose)
      e.preview(e.layer.future.pop())
      return
    if e.layerChanged or e.redoStack.len == 0: return
    e.cancelFloating()
  if e.redoStack.len > 0:
    e.undoStack.add(e.snapshot)
    e.restore(e.redoStack.pop())
    e.hasAnchor = false

proc setFrame*(e: Editor, frame: Area) =
  e.placeFloating()
  if frame == area(0, 0, e.image.width, e.image.height): return
  let old = e.snapshot
  e.image = e.image.reframe(frame)
  e.selection = Area()
  e.hasAnchor = false
  e.lineFrom = none(Vec2)
  e.commit(old)

proc finish*(e: Editor)

proc changeTool*(e: Editor, tool: Tool) =
  if e.gesture == WandSelect: e.finish()
  else: e.cancel()
  if tool notin {Select, Wand, DragTool, HandTool}: e.placeFloating()
  if e.tool != tool: e.lineFrom = none(Vec2)
  e.tool = tool
  e.notice = ""

proc selectAll*(e: Editor) =
  e.changeTool(Select)
  e.selection = area(0, 0, e.image.width, e.image.height)

proc applySegment(e: Editor, a,b: Vec2) =
  let tip = BrushTip(diameter: e.diameter, opacity: e.opacity.float32/100,
    hardness: e.hardness.float32/100)
  case e.tool
  of Brush, Line, Eraser:
    e.image.brushSegment(e.stroke,a,b,tip,e.ink,e.region,e.tool == Eraser)
  of CloneBrush, SmudgeBrush:
    e.image.retouch(a,b,e.diameter,if e.tool == CloneBrush: Clone else: Smudge,
      e.before.image,e.anchor-e.start,e.region,tip.opacity,tip.hardness,e.stroke)
  else: discard

proc secondaryDown*(e: Editor, p: Vec2) =
  if e.gesture != Idle: return
  case e.tool
  of CloneBrush:
    e.anchor = p
    e.hasAnchor = true
    e.notice = ""
  of Line:
    e.lineFrom = none(Vec2)
  else: discard

proc previewSelection(e: Editor, candidate: Region) =
  e.region = if e.additive: unionSelection(e.initial, candidate) else: candidate

proc previewWand(e: Editor, tolerance: int) =
  e.wandTolerance = tolerance
  e.previewSelection(e.image.connectedRegion(floor(e.start.x).int, floor(e.start.y).int, tolerance))

proc down*(e: Editor, p: Vec2, alt: bool, handle: SelectionHandle, shift = false) =
  e.notice = ""
  e.start = p
  e.last = p
  let x = floor(p.x).int
  let y = floor(p.y).int
  if e.tool == HandTool: return
  if e.tool == DragTool:
    if e.selection.w == 0: return
    case handle
    of RotationHandle: e.gesture = RotatePixels
    of ResizeHandle: e.gesture = ScaleArea
    of NoHandle:
      if not e.region.contains(x,y): return
      e.gesture = DragPixels
  elif e.tool == Select and handle == ResizeHandle and e.selection.w > 0 and not shift:
    e.gesture = ScaleArea
  elif e.tool in {Select,Wand}:
    e.placeFloating()
    e.initial = e.region
    e.additive = shift
    if e.tool == Wand:
      e.gesture = WandSelect
      e.previewWand(1)
    else:
      e.gesture = Marquee
      e.previewSelection(Region(bounds: area(x,y,1,1)))
  elif e.tool == Bucket:
    let connected = e.image.connectedRegion(x,y,e.tolerance,e.region)
    if connected.bounds.w > 0:
      let old = e.snapshot
      e.image = e.image.copy()
      e.image.fillRegion(connected,e.ink)
      if old.image.data != e.image.data: e.commit(old)
  elif e.tool == Eyedropper:
    e.ink = e.image[x, y]
    e.changeTool(Brush)
  elif e.tool == CloneBrush and alt:
    e.secondaryDown(p)
  elif e.tool == CloneBrush and not e.hasAnchor:
    e.notice = "Right-click the pixels you want to copy first."
  elif e.tool == Line:
    if e.lineFrom.isSome and e.lineFrom.get != p:
      let old = e.snapshot
      e.image = e.image.copy()
      e.applySegment(e.lineFrom.get, p)
      if old.image.data != e.image.data: e.commit(old)
    e.lineFrom = some(p)
  else:
    e.before = e.snapshot
    e.image = e.image.copy()
    e.gesture = Stroke
    if e.tool in {Brush, Eraser, CloneBrush}: e.stroke = newBrushStroke(e.before.image)
    e.applySegment(p,p)
    e.refresh = true
  if e.gesture in {MoveArea, DragPixels, RotatePixels, ScaleArea}:
    e.initial = e.region
    e.hadLayer = e.hasFloating
    e.gesturePose = if e.hadLayer: e.layer.pose else: translate(e.selection.origin)

proc down*(e: Editor, p: Vec2, alt, handle: bool, shift = false) =
  let hit = if not handle: NoHandle elif e.tool == DragTool: RotationHandle else: ResizeHandle
  e.down(p, alt, hit, shift)

proc dragSelection(e: Editor, p: Vec2) =
  let b = e.initial.bounds
  let delta = floor(p) - floor(e.start)
  var transform = mat3()
  case e.gesture
  of RotatePixels:
    let center = b.origin + b.size/2
    let a = e.start - center
    let v = p - center
    if v.lengthSq < 0.0001: return
    let angle = arctan2(a.x*v.y - a.y*v.x, dot(a,v))
    if abs(angle) >= 0.00001:
      transform = translate(center) * rotate(angle) * translate(-center)
  of ScaleArea:
    let room = vec2(e.image.width.float32,e.image.height.float32) - b.origin
    let newSize = clamp(b.size + delta, vec2(1), room)
    transform = translate(b.origin) * scale(newSize / b.size) * translate(-b.origin)
  else:
    let room = vec2(e.image.width.float32,e.image.height.float32) - b.origin - b.size
    transform = translate(clamp(delta, -b.origin, room))
  let pose = transform * e.gesturePose
  if not e.hasFloating:
    if pose == e.gesturePose: return
    let source = e.image.liftSelection(e.initial)
    e.layer = FloatingSelection(source: source, start: e.snapshot, origin: e.gesturePose)
    e.image = source.background
    e.refresh = true
  elif pose == e.layer.pose: return
  e.preview(pose)

proc drag*(e: Editor, p: Vec2, viewScale = 1'f) =
  if p == e.last: return
  let
    x = floor(p.x).int
    y = floor(p.y).int
    sx = floor(e.start.x).int
    sy = floor(e.start.y).int
  case e.gesture
  of MoveArea, DragPixels, RotatePixels, ScaleArea: e.dragSelection(p)
  of Marquee:
    if x != floor(e.last.x).int or y != floor(e.last.y).int:
      e.previewSelection(Region(bounds: area(min(x,sx), min(y,sy), abs(x-sx)+1, abs(y-sy)+1)))
  of WandSelect:
    let threshold = 1 + min(254'f, (p-e.start).length * viewScale).int
    if threshold != e.wandTolerance: e.previewWand(threshold)
  of Stroke:
    e.applySegment(e.last,p)
    e.refresh = true
  else: discard
  e.last = p

proc finish*(e: Editor) =
  case e.gesture
  of MoveArea, DragPixels, RotatePixels, ScaleArea:
    if e.hasFloating and e.layer.pose != e.gesturePose:
      e.layer.past.add(e.gesturePose)
      e.layer.future.setLen(0)
    elif e.hasFloating and not e.hadLayer:
      e.discardLayer()
  of Stroke:
    if e.before.image.data != e.image.data: e.commit(e.before)
  else: discard
  e.gesture = Idle
  e.initial = Region()
  e.stroke = nil
  e.before = Snapshot()
