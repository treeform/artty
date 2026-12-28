## Artty uses Pixie's premultiplied RGBA images. Coordinates are pixels.
import std/[math, os, tempfiles]
import pixie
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

proc retouch*(img: Image, a, b: Vec2, diameter: int, mode: RetouchMode,
    source: Image = nil, offset = vec2(0)): void =
  ## For Clone, supply a pre-stroke copy and source-minus-destination offset.
  ## Smudge pulls nearby pixels in the direction of travel.
  if mode == Clone and source == nil:
    raise newException(ValueError, "Clone needs a source image.")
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
        if dist >= radius + 0.5 or not sample.inside(x + dx, y + dy): continue
        var strength = clamp(radius + 0.5 - dist, 0'f, 1'f)
        if mode == Smudge: strength *= 0.88 * max(0'f, 1 - dist / (radius + 0.5))
        img[x, y] = mix(img[x, y], sample[x + dx, y + dy], strength)
