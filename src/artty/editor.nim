import std/[math, os]
import pixie
import painting

type
  Tool* = enum Brush, Line, Eyedropper, CloneBrush, SmudgeBrush, Select
  Gesture* = enum Idle, Stroke, Marquee, MoveArea, ScaleArea, Pan
  Snapshot = object
    image: Image
    selection: Area
    version: int
  Editor* = ref object
    image*: Image
    selection*, initial*: Area
    tool*: Tool
    gesture*: Gesture
    ink*: ColorRGBX
    diameter*: int
    path*, notice*: string
    start*, last*, anchor*: Vec2
    hasAnchor*: bool
    before: Snapshot
    undoStack, redoStack: seq[Snapshot]
    version, savedVersion, serial: int
    refresh*: bool

const
  Names*: array[Tool, string] = ["Brush", "Line", "Eyedropper", "Clone", "Smudge", "Select"]
  Shortcuts*: array[Tool, string] = ["B", "L", "I", "C", "S", "V"]
  Directions*: array[Tool, string] = [
    "Drag to paint", "Drag between two points", "Click a pixel to pick its color",
    "Alt-click a source, then drag to clone", "Drag through color to blend it",
    "Drag a rectangle, then move it or resize its corner"]

proc replace*(e: Editor, image: Image, path = "") =
  e.image = image
  e.path = path
  e.selection = Area()
  e.gesture = Idle
  e.before = Snapshot()
  e.undoStack.setLen(0)
  e.redoStack.setLen(0)
  e.hasAnchor = false
  e.version = 0
  e.savedVersion = 0
  e.refresh = true
  e.notice = ""

proc newEditor*(): Editor =
  result = Editor(ink: rgbx(42, 58, 55, 255), diameter: 16)
  result.replace(newCanvas(960, 640))

proc name*(e: Editor): string =
  if e.path.len == 0: "Untitled" else: e.path.extractFilename
proc dirty*(e: Editor): bool = e.version != e.savedVersion or e.gesture == Stroke
proc markSaved*(e: Editor, path: string) =
  e.savedVersion = e.version
  e.path = path
proc canUndo*(e: Editor): bool = e.undoStack.len > 0
proc canRedo*(e: Editor): bool = e.redoStack.len > 0

proc snapshot(e: Editor): Snapshot =
  Snapshot(image: e.image, selection: e.selection, version: e.version)

proc restore(e: Editor, s: Snapshot) =
  e.image = s.image
  e.selection = s.selection
  e.version = s.version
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
  of Stroke: e.restore(e.before)
  of Marquee, MoveArea, ScaleArea: e.selection = e.initial
  else: discard
  e.gesture = Idle
  e.before = Snapshot()

proc undo*(e: Editor) =
  e.cancel()
  if e.canUndo:
    e.redoStack.add(e.snapshot)
    e.restore(e.undoStack.pop())
    e.hasAnchor = false

proc redo*(e: Editor) =
  e.cancel()
  if e.canRedo:
    e.undoStack.add(e.snapshot)
    e.restore(e.redoStack.pop())
    e.hasAnchor = false

proc setFrame*(e: Editor, frame: Area) =
  if frame == area(0, 0, e.image.width, e.image.height): return
  let old = e.snapshot
  e.image = e.image.reframe(frame)
  e.selection = Area()
  e.hasAnchor = false
  e.commit(old)

proc changeTool*(e: Editor, tool: Tool) =
  e.cancel()
  if tool != Select: e.selection = Area()
  e.tool = tool
  e.notice = ""

proc down*(e: Editor, p: Vec2, alt, handle: bool) =
  e.notice = ""
  e.start = p
  e.last = p
  let x = floor(p.x).int
  let y = floor(p.y).int
  if e.tool == Select:
    e.initial = e.selection
    if handle: e.gesture = ScaleArea
    elif x in e.initial.x..<e.initial.x + e.initial.w and
        y in e.initial.y..<e.initial.y + e.initial.h:
      e.gesture = MoveArea
    else:
      e.gesture = Marquee
      e.selection = area(x,y,1,1)
  elif e.tool == Eyedropper:
    e.ink = e.image[x, y]
    e.changeTool(Brush)
  elif e.tool == CloneBrush and alt:
    e.anchor = p
    e.hasAnchor = true
  elif e.tool == CloneBrush and not e.hasAnchor:
    e.notice = "Alt-click the pixels you want to copy first."
  else:
    e.before = e.snapshot
    e.image = e.image.copy()
    e.gesture = Stroke
    case e.tool
    of Brush, Line: e.image.paintLine(p, p, e.ink, e.diameter)
    of CloneBrush: e.image.retouch(p, p, e.diameter, Clone, e.before.image, e.anchor - p)
    else: discard
    e.refresh = true

proc drag*(e: Editor, p: Vec2) =
  if p == e.last: return
  let
    x = floor(p.x).int
    y = floor(p.y).int
    sx = floor(e.start.x).int
    sy = floor(e.start.y).int
    r = e.initial
  case e.gesture
  of Marquee: e.selection = area(min(x,sx), min(y,sy), abs(x-sx)+1, abs(y-sy)+1)
  of MoveArea:
    e.selection = area(clamp(r.x + x - sx, 0, e.image.width - r.w),
      clamp(r.y + y - sy, 0, e.image.height - r.h), r.w, r.h)
  of ScaleArea:
    e.selection = area(r.x, r.y, clamp(r.w + x - sx, 1, e.image.width - r.x),
      clamp(r.h + y - sy, 1, e.image.height - r.y))
  of Stroke:
    case e.tool
    of Brush: e.image.paintLine(e.last, p, e.ink, e.diameter)
    of Line:
      e.image = e.before.image.copy()
      e.image.paintLine(e.start, p, e.ink, e.diameter)
    of CloneBrush:
      e.image.retouch(e.last, p, e.diameter, Clone, e.before.image, e.anchor - e.start)
    of SmudgeBrush: e.image.retouch(e.last, p, e.diameter, Smudge)
    else: discard
    e.refresh = true
  else: discard
  e.last = p

proc finish*(e: Editor) =
  case e.gesture
  of Stroke:
    if e.before.image.data != e.image.data: e.commit(e.before)
  of MoveArea, ScaleArea:
    if e.selection != e.initial:
      var old = e.snapshot
      old.selection = e.initial
      e.image = e.image.transformArea(e.initial, e.selection)
      e.commit(old)
  else: discard
  e.gesture = Idle
  e.before = Snapshot()
