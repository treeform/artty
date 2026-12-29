## Screen-space marching ants for rectangular and masked selections.
import std/math
import pixie
import painting

const
  Dash = 4
  Period* = Dash * 2
  StepMs* = 120
  Light = rgbx(247, 247, 247, 255)
  Dark = rgbx(42, 45, 48, 255)

type SelectionOutline* = ref object
  origin*: Vec2
  image*: Image
  steps: array[Period, seq[int32]]
  phase: int

proc setPhase*(outline: SelectionOutline, phase: int): bool =
  ## Recolor just the perimeter. The canvas and selection mask are read-only.
  let next = phase mod Period
  if next == outline.phase: return false
  for step, pixels in outline.steps:
    let color = if (step - next + Period) mod Period < Dash: Light else: Dark
    for index in pixels: outline.image.data[index] = color
  outline.phase = next
  true

proc buildOutline*(region: Region, projected, viewport: Rect): SelectionOutline =
  ## Keep line weight and dash length in screen units across canvas zoom levels.
  result = SelectionOutline(phase: -1)
  if region.bounds.w == 0 or projected.w <= 0 or projected.h <= 0: return
  let
    x0 = round(projected.x).int
    y0 = round(projected.y).int
    x1 = max(x0 + 1, round(projected.x + projected.w).int)
    y1 = max(y0 + 1, round(projected.y + projected.h).int)
    left = max(x0, floor(viewport.x).int)
    top = max(y0, floor(viewport.y).int)
    right = min(x1, ceil(viewport.x + viewport.w).int)
    bottom = min(y1, ceil(viewport.y + viewport.h).int)
    width = right - left
    height = bottom - top
    outline = result
  if width <= 0 or height <= 0: return
  outline.origin = vec2(left.float32, top.float32)

  proc mark(x, y, distance: int) =
    if x < left or x >= right or y < top or y >= bottom: return
    if outline.image == nil: outline.image = newImage(width, height)
    let i = (y - top) * width + x - left
    if outline.image.data[i].a == 0:
      outline.image.data[i] = Dark
      outline.steps[distance mod Period].add(i.int32)

  if region.mask == nil:
    # Walk clockwise, preserving dash positions where an edge leaves the viewport.
    let w = x1 - x0
    let h = y1 - y0
    if y0 >= top:
      for x in left..<right: mark(x, y0, x - x0)
    if x1 <= right:
      for y in top..<bottom: mark(x1-1, y, w + y - y0)
    if y1 <= bottom:
      for x in countdown(right-1, left): mark(x, y1-1, w + h + x1-1 - x)
    if x0 >= left:
      for y in countdown(bottom-1, top): mark(x0, y, 2*w + h + y1-1 - y)
    return

  # Sample a one-pixel halo so viewport clipping never introduces a border.
  # A second, empty ring lets the contour walker inspect neighbors at the edges.
  let stride = width + 4
  var cells = newSeq[uint8](stride * (height + 4))
  var columns = newSeq[int](width + 2)
  let b = region.bounds
  for col in 0..<columns.len:
    let x = left + col - 1
    if x >= x0 and x < x1:
      columns[col] = b.x + clamp(floor((x.float32 + 0.5 - projected.x) *
        b.w.float32 / projected.w).int, 0, b.w-1)
    else: columns[col] = -1
  for row in 0..<height+2:
    let y = top + row - 1
    if y < y0 or y >= y1: continue
    let sy = b.y + clamp(floor((y.float32 + 0.5 - projected.y) *
      b.h.float32 / projected.h).int, 0, b.h-1)
    for col, sx in columns:
      if sx >= 0 and region.contains(sx, sy): cells[(row+1)*stride + col+1] = 1

  # Every closed boundary, including a hole, has a rightward top edge.
  # Follow it with selected pixels on the right. Mark visited top edges as 2.
  let directions = [1, stride, -1, -stride]
  for i in stride..<cells.len-stride:
    if cells[i] != 1 or cells[i-stride] != 0: continue
    var pixel = i
    var direction = 0
    var distance = 0
    while true:
      mark(left + pixel mod stride - 2, top + pixel div stride - 2, distance)
      if direction == 0: cells[pixel] = 2
      let
        ahead = pixel + directions[direction]
        turnLeft = (direction + 3) mod 4
        diagonal = ahead + directions[turnLeft]
      if cells[ahead] == 0:
        direction = (direction + 1) mod 4
      elif cells[diagonal] != 0:
        pixel = diagonal
        direction = turnLeft
      else:
        pixel = ahead
      inc distance
      if pixel == i and direction == 0: break
