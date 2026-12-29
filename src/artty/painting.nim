## Artty uses Pixie's premultiplied RGBA images. Coordinates are pixels.
import std/[math, os, tempfiles]
import pixie, pixie/blends
export Image, ColorRGBX, rgbx, Vec2, vec2, `[]`, `[]=`, copy

const
  MaxSide* = 4096
  MaxBrush* = 256
  Clear* = rgbx(0, 0, 0, 0)
  White* = rgbx(255, 255, 255, 255)

type
  Area* = object
    ## Integer rectangle. Right and bottom edges are exclusive.
    x*, y*, w*, h*: int
  PixelMask* = ref object
    width, height: int
    bits: seq[uint8]
  Region* = object
    ## Empty bounds mean unrestricted painting. A nil mask is a rectangle.
    bounds*: Area
    mask*: PixelMask
  LiftedSelection* = ref object
    region: Region
    backdrop, pixels, stencil: Image
  BrushTip* = object
    diameter*: int = 16
    opacity*, hardness*: float32 = 1
  BrushStroke* = ref object
    original: Image
    coverage: seq[uint8]
  RetouchMode* = enum Clone, Smudge

func area*(x, y, w, h: int): Area =
  Area(x: x, y: y, w: w, h: h)

proc checkSize*(w, h: int) =
  if w notin 1..MaxSide or h notin 1..MaxSide:
    raise newException(ValueError, "Each side must be between 1 and 4096 pixels.")

proc newCanvas*(w, h: int, background = White): Image =
  checkSize(w, h)
  result = newImage(w, h)
  result.fill(background)

proc loadCanvas*(path: string): Image =
  let bytes = readFile(path)
  let size = decodeImageDimensions(bytes)
  checkSize(size.width, size.height)
  decodeImage(bytes)

proc savePng*(img: Image, path: string) =
  ## Finish encoding before replacing the destination.
  let
    bytes = img.encodeImage(PngFormat)
    (file, temporary) = createTempFile(".artty-", ".tmp", absolutePath(path).parentDir)
  try:
    try: file.write(bytes)
    finally: file.close()
    moveFile(temporary, path)
  finally:
    if fileExists(temporary): removeFile(temporary)

proc requireInside(img: Image, r: Area) =
  checkSize(r.w, r.h)
  if r.x < 0 or r.y < 0 or r.x > img.width - r.w or r.y > img.height - r.h:
    raise newException(ValueError, "The selection must fit on the canvas.")

proc reframe*(img: Image, frame: Area, background = Clear): Image =
  ## Crop or expand. The frame origin is expressed in the old canvas.
  result = newCanvas(frame.w, frame.h, background)
  if frame.x >= img.width or frame.y >= img.height or
      frame.x <= -frame.w or frame.y <= -frame.h: return
  for y in max(0, -frame.y)..<min(frame.h, img.height - frame.y):
    let
      start = max(0, -frame.x)
      finish = min(frame.w, img.width - frame.x)
    for x in start..<finish:
      result[x, y] = img[x + frame.x, y + frame.y]

proc transformArea*(img: Image, source, target: Area, exposed = Clear): Image =
  ## Lift the source, resize it and composite it at the target.
  img.requireInside(source)
  img.requireInside(target)
  if source == target: return img.copy()
  var piece = img.subImage(source.x, source.y, source.w, source.h)
  if source.w != target.w or source.h != target.h:
    piece = piece.resize(target.w, target.h)
  result = img.copy()
  for y in source.y..<source.y + source.h:
    for x in source.x..<source.x + source.w:
      result[x, y] = exposed
  result.draw(piece, translate(vec2(target.x.float32, target.y.float32)))

proc paintLine*(img: Image, a, b: Vec2, ink: ColorRGBX, diameter: int) =
  ## A round-ended brush segment. Equal endpoints paint a single dab.
  let
    d = clamp(diameter, 1, MaxBrush).float32
    path = newPath()
  if a == b:
    path.circle(a.x, a.y, d / 2)
    img.fillPath(path, ink)
  else:
    path.moveTo(a)
    path.lineTo(b)
    img.strokePath(path, ink, strokeWidth = d, lineCap = RoundCap)

func contains*(r: Region, x, y: int): bool =
  let b = r.bounds
  if b.w == 0: return true
  let dx = x - b.x
  let dy = y - b.y
  if dx < 0 or dy < 0 or dx >= b.w or dy >= b.h: return false
  if r.mask == nil: return true
  let mx = dx * r.mask.width div b.w
  let my = dy * r.mask.height div b.h
  r.mask.bits[my * r.mask.width + mx] != 0

proc maskOutline*(m: PixelMask): Image =
  ## Only the edge pixels are drawn over the image, including interior holes.
  result = newImage(m.width, m.height)
  for y in 0..<m.height:
    for x in 0..<m.width:
      let i = y * m.width + x
      if m.bits[i] != 0 and (x == 0 or x == m.width-1 or y == 0 or y == m.height-1 or
          m.bits[i-1] == 0 or m.bits[i+1] == 0 or m.bits[i-m.width] == 0 or m.bits[i+m.width] == 0):
        result[x,y] = if (x+y) mod 6 < 3: White else: rgbx(21,47,42,255)

proc unionSelection*(a, b: Region): Region =
  ## Join selected pixels, treating an empty selection as contributing no pixels.
  if a.bounds.w == 0: return b
  if b.bounds.w == 0: return a
  let
    left = min(a.bounds.x, b.bounds.x)
    top = min(a.bounds.y, b.bounds.y)
    right = max(a.bounds.x+a.bounds.w, b.bounds.x+b.bounds.w)
    bottom = max(a.bounds.y+a.bounds.h, b.bounds.y+b.bounds.h)
    bounds = area(left, top, right-left, bottom-top)
  if (a.mask == nil and bounds == a.bounds) or (b.mask == nil and bounds == b.bounds):
    return Region(bounds: bounds)
  checkSize(bounds.w, bounds.h)
  let mask = PixelMask(width: bounds.w, height: bounds.h, bits: newSeq[uint8](bounds.w*bounds.h))
  for region in [a,b]:
    let r = region.bounds
    for y in r.y..<r.y+r.h:
      let row = (y-top)*bounds.w
      for x in r.x..<r.x+r.w:
        if region.mask == nil or region.contains(x,y): mask.bits[row+x-left] = 1
  result.bounds = bounds
  if 0'u8 in mask.bits: result.mask = mask

proc connectedRegion*(img: Image, x, y, tolerance: int, limit = Region()): Region =
  ## Four-connected pixels within tolerance (0..255 per RGBA channel) of the seed.
  if not img.inside(x,y) or not limit.contains(x,y): return
  let seed = img[x,y]
  let threshold = clamp(tolerance, 0, 255)
  if threshold == 255 and limit.bounds.w == 0:
    return Region(bounds: area(0,0,img.width,img.height))
  var visited = newSeq[uint8](img.data.len)
  var pending = @[int32(y*img.width+x)]
  visited[pending[0]] = 1
  var left = x
  var right = x
  var top = y
  var bottom = y
  var count = 0
  while pending.len > 0:
    let i = pending.pop().int
    let px = i mod img.width
    let py = i div img.width
    left = min(left, px)
    right = max(right, px)
    top = min(top, py)
    bottom = max(bottom, py)
    inc count
    for (nx,ny) in [(px-1,py),(px+1,py),(px,py-1),(px,py+1)]:
      if not img.inside(nx,ny): continue
      let n = ny*img.width + nx
      if visited[n] != 0: continue
      visited[n] = 2
      let c = img.data[n]
      if limit.contains(nx,ny) and abs(c.r.int-seed.r.int) <= threshold and
          abs(c.g.int-seed.g.int) <= threshold and abs(c.b.int-seed.b.int) <= threshold and
          abs(c.a.int-seed.a.int) <= threshold:
        visited[n] = 1
        pending.add(n.int32)
  result.bounds = area(left,top,right-left+1,bottom-top+1)
  if count == result.bounds.w * result.bounds.h: return
  let m = PixelMask(width: result.bounds.w, height: result.bounds.h)
  m.bits = newSeq[uint8](m.width*m.height)
  for row in 0..<m.height:
    for col in 0..<m.width:
      m.bits[row*m.width+col] = uint8(visited[(top+row)*img.width+left+col] == 1)
  result.mask = m

proc fillRegion*(img: Image, region: Region, color: ColorRGBX) =
  ## Replace pixels of a nonempty region.
  let b = region.bounds
  if b.w == 0: return
  img.requireInside(b)
  for y in b.y..<b.y+b.h:
    for x in b.x..<b.x+b.w:
      if region.contains(x,y): img[x,y] = color

proc extractRegion*(img: Image, region: Region): Image =
  if region.bounds.w == 0: return img.copy()
  let b = region.bounds
  img.requireInside(b)
  result = img.subImage(b.x,b.y,b.w,b.h)
  if region.mask != nil:
    for y in 0..<b.h:
      for x in 0..<b.w:
        if not region.contains(b.x+x,b.y+y): result[x,y] = Clear

proc placeImage*(img, piece: Image, target: Area) =
  img.requireInside(target)
  let scaled = if target.w == piece.width and target.h == piece.height: piece
               else: piece.resize(target.w,target.h)
  img.draw(scaled, translate(vec2(target.x.float32,target.y.float32)))

proc liftSelection*(img: Image, region: Region): LiftedSelection =
  ## Lift once, keeping the background and original samples separate until placement.
  let b = region.bounds
  img.requireInside(b)
  result = LiftedSelection(region: region, backdrop: img.copy(),
    pixels: img.extractRegion(region), stencil: newImage(b.w, b.h))
  result.backdrop.fillRegion(region, Clear)
  if region.mask == nil:
    result.stencil.fill(White)
  else:
    for y in 0..<b.h:
      for x in 0..<b.w:
        if region.contains(b.x+x, b.y+y): result.stencil[x,y] = White

proc floatingPaste*(img, piece: Image): LiftedSelection =
  let bounds = area(0, 0, piece.width, piece.height)
  LiftedSelection(region: Region(bounds: bounds), backdrop: img,
    pixels: piece.copy(), stencil: newCanvas(bounds.w, bounds.h))

proc background*(lift: LiftedSelection): Image = lift.backdrop

proc project*(lift: LiftedSelection, transform: Mat3): tuple[pixels: Image, region: Region] =
  ## Render only the transformed foreground, including its transparent holes.
  let
    b = lift.region.bounds
    half = vec2(b.w.float32, b.h.float32) / 2
    origin = transform * vec2(0)
    center = transform * half
    canvasSize = vec2(lift.backdrop.width.float32, lift.backdrop.height.float32)
  if transform[0,1] == 0 and transform[1,0] == 0 and transform[0,0] > 0 and transform[1,1] > 0:
    let size = transform * (half*2) - origin
    let w = round(size.x).int
    let h = round(size.y).int
    let x = round(origin.x).int
    let y = round(origin.y).int
    if w > 0 and h > 0 and x >= 0 and y >= 0 and x+w <= lift.backdrop.width and
        y+h <= lift.backdrop.height and (origin-vec2(x.float32,y.float32)).lengthSq < 0.000001 and
        (size-vec2(w.float32,h.float32)).lengthSq < 0.000001 and
        (lift.region.mask == nil or (w == b.w and h == b.h)):
      result.region = Region(bounds: area(x,y,w,h), mask: lift.region.mask)
      result.pixels = if w == b.w and h == b.h: lift.pixels else: lift.pixels.resize(w,h)
      return
  let
    extent = abs(transform * vec2(half.x,0) - origin) + abs(transform * vec2(0,half.y) - origin)
    lo = clamp(floor(center - extent) - vec2(1), vec2(0), canvasSize)
    hi = clamp(ceil(center + extent) + vec2(1), vec2(0), canvasSize)
  if hi.x <= lo.x or hi.y <= lo.y:
    return
  # Resample the geometric stencil separately so selected transparent pixels
  # and holes follow the same transformation as the paint.
  let stencil = newImage((hi.x-lo.x).int, (hi.y-lo.y).int)
  stencil.draw(lift.stencil, translate(-lo) * transform)
  let trim = stencil.opaqueBounds()
  if trim.w == 0: return
  let bounds = area((lo.x+trim.x).int, (lo.y+trim.y).int, trim.w.int, trim.h.int)
  result.region.bounds = bounds
  result.pixels = newImage(bounds.w, bounds.h)
  result.pixels.draw(lift.pixels, translate(-vec2(bounds.x.float32, bounds.y.float32)) * transform)
  let mask = PixelMask(width: bounds.w, height: bounds.h,
    bits: newSeq[uint8](bounds.w*bounds.h))
  var solid = true
  for y in 0..<bounds.h:
    for x in 0..<bounds.w:
      let selected = stencil[x+trim.x.int,y+trim.y.int].a != 0
      mask.bits[y*bounds.w+x] = uint8(selected)
      if not selected: solid = false
  if not solid: result.region.mask = mask

proc transformed*(lift: LiftedSelection, dx, dy: int, radians: float32):
    tuple[image: Image, region: Region] =
  ## Rotate around the selection center, translate in pixels, and clip to the canvas.
  let
    b = lift.region.bounds
    half = vec2(b.w.float32, b.h.float32) / 2
    center = vec2((b.x+dx).float32, (b.y+dy).float32) + half
    projected = lift.project(translate(center) * rotate(radians) * translate(-half))
  result.image = lift.backdrop.copy()
  result.region = projected.region
  if projected.pixels != nil:
    result.image.placeImage(projected.pixels, result.region.bounds)

proc newBrushStroke*(image: Image): BrushStroke =
  ## Store the surface at mouse-down so overlapping segments respect opacity.
  BrushStroke(original: image.copy(), coverage: newSeq[uint8](image.data.len))

func falloff(distance, radius, hardness: float32): float32 =
  let edge = clamp(radius + 0.5'f - distance, 0'f, 1'f)
  let feather = radius * (1 - clamp(hardness, 0'f, 1'f))
  if feather == 0: edge
  else: min(edge, clamp((radius + 0.5'f - distance)/(feather + 0.5'f), 0'f, 1'f))

proc brushSegment*(img: Image, stroke: BrushStroke, a,b: Vec2, tip: BrushTip,
    ink: ColorRGBX, region = Region(), erase = false) =
  ## Pass nil for a standalone segment, or reuse one stroke for a continuous drag.
  if stroke != nil and (stroke.original.width != img.width or stroke.original.height != img.height):
    raise newException(ValueError, "Stroke and canvas dimensions must match.")
  let
    radius = clamp(tip.diameter,1,MaxBrush).float32 / 2
    ab = b-a
    lengthSq = dot(ab,ab)
    lo = max(vec2(0), floor(min(a,b) - vec2(radius+1))).ivec2
    hi = min(vec2(img.width.float32,img.height.float32), ceil(max(a,b) + vec2(radius+1))).ivec2
    opacity = clamp(tip.opacity, 0'f, 1'f)
  for y in lo.y..<hi.y:
    for x in lo.x..<hi.x:
      if not region.contains(x,y): continue
      let
        pos = vec2(x.float32+0.5, y.float32+0.5)
        t = if lengthSq == 0: 0'f else: clamp(dot(pos-a, ab)/lengthSq, 0'f, 1'f)
        dist = (pos - (a + t*ab)).length
        coverage = round(falloff(dist,radius,tip.hardness)*opacity*255).uint8
        i = y.int*img.width+x.int
      if coverage == 0: continue
      var original = img.data[i]
      if stroke != nil:
        if coverage <= stroke.coverage[i]: continue
        stroke.coverage[i] = coverage
        original = stroke.original.data[i]
      img.data[i] = if erase: original * (255'u8-coverage)
                    else: blendNormal(original, ink * coverage)

proc retouch*(img: Image, a, b: Vec2, diameter: int, mode: RetouchMode,
    source: Image = nil, offset = vec2(0), region = Region(), opacity = 1'f,
    hardness = 1'f, stroke: BrushStroke = nil): void =
  ## For Clone, supply a pre-stroke copy and source-minus-destination offset.
  ## Smudge pulls nearby pixels in the direction of travel.
  if mode == Clone and source == nil:
    raise newException(ValueError, "Clone needs a source image.")
  if stroke != nil and (stroke.original.width != img.width or stroke.original.height != img.height):
    raise newException(ValueError, "Stroke and canvas dimensions must match.")
  let
    radius = clamp(diameter, 1, MaxBrush).float32 / 2
    distance = (b - a).length
    steps = max(1, ceil(distance / max(1'f, radius * 0.23)).int)
  var previous = a
  for step in 1..steps:
    let
      center = a + (b - a) * (step.float32 / steps.float32)
      delta = if mode == Clone: offset else: previous - center
      dx = round(delta.x).int
      dy = round(delta.y).int
      left = max(0, floor(center.x - radius).int)
      top = max(0, floor(center.y - radius).int)
      right = min(img.width - 1, ceil(center.x + radius).int)
      bottom = min(img.height - 1, ceil(center.y + radius).int)
      sample = if mode == Clone: source else: img
    previous = center
    # Walk away from the sample so a smudge reads each original neighbor.
    for row in top..bottom:
      let y = if dy < 0: bottom - (row - top) else: row
      for col in left..right:
        let x = if dx < 0: right - (col - left) else: col
        let dist = (vec2(x.float32 + 0.5, y.float32 + 0.5) - center).length
        if not region.contains(x,y): continue
        if dist >= radius + 0.5 or not sample.inside(x + dx, y + dy): continue
        var strength = falloff(dist,radius,hardness) * clamp(opacity,0'f,1'f)
        if mode == Smudge: strength *= 0.88 * max(0'f, 1 - dist / (radius + 0.5))
        var base = img[x,y]
        if mode == Clone and stroke != nil:
          let i = img.dataIndex(x,y)
          let coverage = round(strength*255).uint8
          if coverage <= stroke.coverage[i]: continue
          stroke.coverage[i] = coverage
          base = stroke.original.data[i]
        img[x, y] = mix(base, sample[x + dx, y + dy], strength)
