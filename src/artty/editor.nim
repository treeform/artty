import std/[math, options, os]
import pixie
import painting

type
  Tool* = enum Brush, Line, Eyedropper, CloneBrush, SmudgeBrush, Select, Eraser, Bucket, Wand, DragTool
  Gesture* = enum Idle, Stroke, Marquee, MoveArea, ScaleArea, Pan, DragPixels, RotatePixels
  Snapshot = object
    image: Image
    region: Region
    lineFrom: Option[Vec2]
    version: int
  Editor* = ref object
    image*: Image
    region*, initial: Region
    floating*: Image
    pasteStart: Snapshot
    previousTool: Tool
    stroke: BrushStroke
    lifted: LiftedSelection
    opacity*, hardness*, tolerance*: int
    tool*: Tool
    gesture*: Gesture
    ink*: ColorRGBX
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
  Names*: array[Tool, string] = ["Brush", "Line", "Eyedropper", "Clone", "Smudge", "Select", "Eraser", "Fill bucket", "Magic wand", "Drag / Rotate"]
  Shortcuts*: array[Tool, string] = ["B", "L", "I", "C", "S", "V", "E", "G", "W", "M"]
  Directions*: array[Tool, string] = [
    "Drag to paint", "Left-click to start a line", "Click a pixel to pick its color",
    "Right-click a source, then left-click or drag to clone", "Drag through color to blend it",
    "Drag a rectangle, then move it or resize its corner", "Drag to erase to transparency",
    "Click to fill connected colors", "Click to select connected colors",
    "Drag inside to move · Drag the round handle to rotate"]

proc selection*(e: Editor): Area = e.region.bounds
proc `selection=`*(e: Editor, r: Area) = e.region = Region(bounds: r)

proc replace*(e: Editor, image: Image, path = "") =
  e.image = image
  e.path = path
  e.selection = Area()
  e.gesture = Idle
  e.stroke = nil
  e.lifted = nil
  e.before = Snapshot()
  e.pasteStart = Snapshot()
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

proc newEditor*(): Editor =
  result = Editor(ink: rgbx(42, 58, 55, 255), diameter: 16, opacity: 100, hardness: 100, tolerance: 24)
  result.replace(newCanvas(960, 640))

proc name*(e: Editor): string =
  if e.path.len == 0: "Untitled" else: e.path.extractFilename
proc dirty*(e: Editor): bool = e.version != e.savedVersion or e.gesture == Stroke or e.floating != nil
proc markSaved*(e: Editor, path: string) =
  e.savedVersion = e.version
  e.path = path
proc canUndo*(e: Editor): bool = e.undoStack.len > 0
proc canRedo*(e: Editor): bool = e.redoStack.len > 0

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

proc cancel*(e: Editor) =
  case e.gesture
  of Stroke, DragPixels, RotatePixels: e.restore(e.before)
  of Marquee, MoveArea, ScaleArea: e.region = e.initial
  else: discard
  e.gesture = Idle
  e.stroke = nil
  e.lifted = nil
  e.before = Snapshot()

proc cancelPaste*(e: Editor) =
  if e.floating == nil: return
  e.cancel()
  e.region = e.pasteStart.region
  e.tool = e.previousTool
  e.floating = nil
  e.pasteStart = Snapshot()

proc commitPaste*(e: Editor) =
  if e.floating == nil: return
  let next = e.image.copy()
  next.placeImage(e.floating,e.selection)
  e.image = next
  e.commit(e.pasteStart)
  e.floating = nil
  e.pasteStart = Snapshot()
  e.gesture = Idle

proc startPaste*(e: Editor, piece: Image) =
  if piece == nil: raise newException(ValueError, "The clipboard has no image.")
  checkSize(piece.width,piece.height)
  e.cancel()
  e.commitPaste()
  e.pasteStart = e.snapshot
  e.previousTool = e.tool
  e.lineFrom = none(Vec2)
  let
    scale = min(1'f,min(e.image.width.float32/piece.width.float32,
      e.image.height.float32/piece.height.float32))
    w = max(1,round(piece.width.float32*scale).int)
    h = max(1,round(piece.height.float32*scale).int)
    old = e.selection
    x = if old.w > 0: clamp(old.x,0,e.image.width-w) else: (e.image.width-w) div 2
    y = if old.h > 0: clamp(old.y,0,e.image.height-h) else: (e.image.height-h) div 2
  e.floating = piece.copy()
  e.selection = area(x,y,w,h)
  e.tool = Select
  e.notice = ""

proc copyPixels*(e: Editor): Image =
  if e.floating != nil: return e.floating.resize(e.selection.w,e.selection.h)
  e.image.extractRegion(e.region)

proc clearPixels*(e: Editor) =
  if e.floating != nil:
    e.cancelPaste()
    return
  let old = e.snapshot
  var region = e.region
  if region.bounds.w == 0: region.bounds = area(0,0,e.image.width,e.image.height)
  e.image = e.image.copy()
  e.image.fillRegion(region,Clear)
  if old.image.data != e.image.data: e.commit(old)

proc undo*(e: Editor) =
  if e.floating != nil:
    e.cancelPaste()
    return
  e.cancel()
  if e.canUndo:
    e.redoStack.add(e.snapshot)
    e.restore(e.undoStack.pop())
    e.hasAnchor = false

proc redo*(e: Editor) =
  e.cancelPaste()
  e.cancel()
  if e.canRedo:
    e.undoStack.add(e.snapshot)
    e.restore(e.redoStack.pop())
    e.hasAnchor = false

proc setFrame*(e: Editor, frame: Area) =
  e.commitPaste()
  if frame == area(0, 0, e.image.width, e.image.height): return
  let old = e.snapshot
  e.image = e.image.reframe(frame)
  e.selection = Area()
  e.hasAnchor = false
  e.lineFrom = none(Vec2)
  e.commit(old)

proc changeTool*(e: Editor, tool: Tool) =
  e.cancel()
  e.commitPaste()
  if e.tool != tool: e.lineFrom = none(Vec2)
  e.tool = tool
  e.notice = ""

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

proc down*(e: Editor, p: Vec2, alt, handle: bool) =
  e.notice = ""
  e.start = p
  e.last = p
  let x = floor(p.x).int
  let y = floor(p.y).int
  if e.tool == DragTool:
    if e.selection.w == 0 or (not handle and not e.region.contains(x,y)): return
    e.before = e.snapshot
    e.gesture = if handle: RotatePixels else: DragPixels
  elif e.tool == Select:
    e.initial = e.region
    if handle: e.gesture = ScaleArea
    elif e.selection.w > 0 and e.region.contains(x,y):
      e.gesture = MoveArea
    elif e.floating != nil:
      return
    else:
      e.gesture = Marquee
      e.selection = area(x,y,1,1)
  elif e.tool == Wand:
    e.region = e.image.connectedRegion(x,y,e.tolerance)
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

proc drag*(e: Editor, p: Vec2) =
  if p == e.last: return
  let
    x = floor(p.x).int
    y = floor(p.y).int
    sx = floor(e.start.x).int
    sy = floor(e.start.y).int
    r = e.initial.bounds
  case e.gesture
  of DragPixels, RotatePixels:
    let b = e.before.region.bounds
    var dx, dy: int
    var angle: float32
    if e.gesture == RotatePixels:
      let center = vec2(b.x.float32+b.w.float32/2, b.y.float32+b.h.float32/2)
      let a = e.start - center
      let v = p - center
      if v.lengthSq < 0.0001: return
      angle = arctan2(a.x*v.y - a.y*v.x, dot(a,v))
    else:
      dx = clamp(x-sx, -b.x, e.image.width-b.x-b.w)
      dy = clamp(y-sy, -b.y, e.image.height-b.y-b.h)
    if dx == 0 and dy == 0 and abs(angle) < 0.00001:
      e.restore(e.before)
    else:
      if e.lifted == nil: e.lifted = e.before.image.liftSelection(e.before.region)
      (e.image, e.region) = e.lifted.transformed(dx, dy, angle)
      e.refresh = true
  of Marquee: e.selection = area(min(x,sx), min(y,sy), abs(x-sx)+1, abs(y-sy)+1)
  of MoveArea:
    e.region.bounds = area(clamp(r.x + x - sx, 0, e.image.width - r.w),
      clamp(r.y + y - sy, 0, e.image.height - r.h), r.w, r.h)
  of ScaleArea:
    e.region.bounds = area(r.x, r.y, clamp(r.w + x - sx, 1, e.image.width - r.x),
      clamp(r.h + y - sy, 1, e.image.height - r.y))
  of Stroke:
    e.applySegment(e.last,p)
    e.refresh = true
  else: discard
  e.last = p

proc finish*(e: Editor) =
  case e.gesture
  of DragPixels, RotatePixels:
    if e.region != e.before.region or e.before.image.data != e.image.data:
      e.commit(e.before)
  of Stroke:
    if e.before.image.data != e.image.data: e.commit(e.before)
  of MoveArea, ScaleArea:
    if e.floating == nil and e.selection != e.initial.bounds:
      var old = e.snapshot
      old.region = e.initial
      let piece = e.image.extractRegion(e.initial)
      e.image = e.image.copy()
      e.image.fillRegion(e.initial,Clear)
      e.image.placeImage(piece,e.selection)
      e.commit(old)
  else: discard
  e.gesture = Idle
  e.stroke = nil
  e.lifted = nil
  e.before = Snapshot()
