import std/math
import pixie, silky
import editor

const
  Paper* = rgbx(32, 36, 45, 255)
  Ink* = rgbx(231, 235, 241, 255)
  Muted* = rgbx(169, 179, 195, 255)
  Edge* = rgbx(61, 68, 80, 255)
  Wash* = rgbx(48, 55, 66, 255)
  Forest* = rgbx(146, 220, 193, 255)
  Mint* = rgbx(51, 77, 72, 255)
  Stage* = rgbx(23, 26, 32, 255)
  Orange* = rgbx(253, 164, 114, 255)
  Palette* = ["#2A3A37", "#000000", "#A2B29C", "#D2DFC0", "#FFFFFF",
    "#A74932", "#D96A46", "#E7A960", "#EBCD75", "#EAC2AD",
    "#373B59", "#4B788C", "#85ABB0", "#AE8B9D", "#CFC4D5"]
  Header* = 30'f
  Bar* = 40'f
  Footer* = 26'f

proc barHeight*(width: float32): float32 =
  if width < 420: Bar * 3 elif width < 680: Bar * 2 else: Bar

proc swatchRect*(origin: Vec2, index: int, scale: float32): Rect =
  ## Lay out the palette in device pixels so fractional DPI keeps a 1 px gutter.
  let
    cell = floor(vec2(20, 15) * scale + vec2(0.5))
    grid = floor(origin * scale + vec2(0.5))
    pos = grid + vec2((index mod 8).float32, (index div 8).float32) * (cell + vec2(1))
  rect(pos / scale, cell / scale)

proc assets*(): AtlasSources =
  result = newAtlasSources(1024, 2)
  const fontBytes = staticRead("../../data/Rubik-Regular.ttf")
  let font = parseTtf(fontBytes)
  for (name, size) in [("Default",14), ("Small",12), ("Title",18)]:
    result.addFont(font, name, size.float32, dynamic = true)
  let round = "<svg viewBox='0 0 18 18'><rect width='18' height='18' rx='5' fill='white'/></svg>"
  result.addSvg("round.9patch", round)
  result.addSvg("textbox.9patch", "<svg viewBox='0 0 18 18'><rect width='18' height='18' fill='#343c47'/></svg>")
  const mark = staticRead("../../data/mark.svg")
  result.addSvg("mark", mark, vec2(19))
  const paths = [
    "M8 16L16 5Q18 2 20 4Q22 6 19 9L10 18Z M8 16Q4 15 4 19Q4 21 2 21Q8 24 10 18",
    "M5 19L19 5 M3 18L6 21L8 18L5 16Z M16 5L19 2L22 5L19 8Z",
    "M6 15L15 6L18 9L9 18L5 19Z M13 5L19 11 M16 7L19 4Q21 2 22 5L19 8",
    "M5 14H19L21 18H3Z M5 21H19 M9 13Q11 10 9 7C6 1 18 1 15 7Q13 10 15 13",
    "M4 18Q9 13 12 6Q14 2 16 4Q17 5 15 9L13 13L17 8Q19 6 20 8L17 14Q14 20 9 21 M3 14L6 11 M2 10L5 7",
    "M3 8V3H8 M11 3H15 M18 3H21V8 M21 11V15 M21 18V21H16 M13 21H9 M6 21H3V16 M3 13V11",
    "M3 14L14 3L22 11L12 21H9Z M8 9L16 17 M12 21H22",
    "M3 13L12 4L21 13L12 21Z M5 12H20 M6 2L13 9 M20 17Q24 22 20 22Q17 22 20 17Z",
    "M3 21L15 9L17 11L5 23Z M12 12L14 14 M17 2V6 M21 6H23 M7 6H10 M18 16L20 18"]
  proc glyph(d: string): string =
    "<svg viewBox='0 0 24 24'><path fill='none' stroke='white' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round' d='" & d & "'/></svg>"
  for tool in Tool:
    result.addSvg($tool, glyph(paths[tool.ord]), vec2(18))
  for (name, path) in [
    ("chevron", "M7 10L12 15L17 10"),
    ("save", "M4 3H17L21 7V21H3V3Z M7 3V10H16V3 M7 21V14H17V21"),
    ("undo", "M8 4L3 9L8 14 M4 9H14C23 9 23 20 14 20H10"),
    ("redo", "M16 4L21 9L16 14 M20 9H10C1 9 1 20 10 20H14"),
    ("canvas", "M3 10V3H10 M14 3H21V10 M21 14V21H14 M10 21H3V14 M8 16L16 8 M11 8H16V13"),
    ("crop", "M6 2V17H22 M2 6H17V22"),
    ("hand", "M7 12V6Q7 3 10 5V11V4Q11 1 13 4V11V5Q14 2 16 5V12V7Q18 5 19 8V14Q19 21 14 22H11Q8 22 6 19L2 13Q1 10 4 11L7 14Z"),
    ("fit", "M3 9V3H9 M15 3H21V9 M21 15V21H15 M9 21H3V15 M8 8H16V16H8Z")
  ]:
    result.addSvg(name, glyph(path), vec2(16))

proc fill(sk: Silky, r: Rect, c: ColorRGBX) = sk.drawRect(r.xy, r.wh, c)

proc lineGuide*(sk: Silky, a, b: Vec2) =
  let delta = b - a
  if delta.length < 1: return
  let
    normal = vec2(-delta.y, delta.x) / delta.length
    tile = sk.atlas.entries[WhiteTileKey]
    white = vec2(tile.x.float32 + 1, tile.y.float32 + 1)
    uvs = [white, white, white]
  for (halfWidth, color) in [(1.5'f, Paper), (0.5'f, Ink)]:
    let offset = normal * halfWidth
    let colors = [color, color, color]
    sk.drawTriangle([a-offset, b-offset, b+offset], uvs, colors)
    sk.drawTriangle([b+offset, a+offset, a-offset], uvs, colors)

proc brushRing*(sk: Silky, center: Vec2, radius: float32) =
  ## Keep the brush footprint visible on both light and dark pixels.
  let
    tile = sk.atlas.entries[WhiteTileKey]
    white = vec2(tile.x.float32 + 1, tile.y.float32 + 1)
    uvs = [white, white, white]
    segments = clamp(ceil(radius * 1.2'f).int, 16, 128)
  for band in 0..1:
    let
      outer = max(2'f, radius) + 1 - band.float32
      inner = outer - 1
      ink = if band == 0: rgbx(30, 35, 30, 200) else: rgbx(240, 240, 240, 240)
      colors = [ink, ink, ink]
    var prev = vec2(1, 0)
    for i in 1..segments:
      let
        angle = (2 * PI * i.float / segments.float).float32
        next = vec2(cos(angle), sin(angle))
        a = center + prev * outer
        b = center + next * outer
        c = center + next * inner
        d = center + prev * inner
      sk.drawTriangle([a,b,c], uvs, colors)
      sk.drawTriangle([c,d,a], uvs, colors)
      prev = next
proc box*(sk: Silky, r: Rect, c: ColorRGBX) =
  sk.draw9Patch("round.9patch", 6, r.xy, r.wh, c)
proc outline*(sk: Silky, r: Rect, c: ColorRGBX, d = 1'f) =
  sk.fill(rect(r.x, r.y, r.w, d), c)
  sk.fill(rect(r.x, r.y + r.h - d, r.w, d), c)
  sk.fill(rect(r.x, r.y, d, r.h), c)
  sk.fill(rect(r.x + r.w - d, r.y, d, r.h), c)
proc label*(sk: Silky, r: Rect, s: string, c = Ink, style = "Default",
    align = LeftAlign) =
  discard sk.drawText(style, s, r.xy, c, maxWidth = r.w, maxHeight = r.h,
    hAlign = align, vAlign = MiddleAlign, wordWrap = false)

type Face* = enum Quiet, Bordered, Primary
proc button*(sk: Silky, r: Rect, title: string, face = Bordered,
    enabled = true, active = true): bool =
  let hover = enabled and active and sk.mousePos.overlaps(r)
  if hover: sk.cursor = Cursor(kind: PointerCursor)
  case face
  of Primary: sk.box(r, if hover: Ink else: Forest)
  of Bordered:
    sk.box(r, Edge)
    sk.box(rect(r.x+1,r.y+1,r.w-2,r.h-2), if hover: Wash else: Paper)
  of Quiet:
    if hover: sk.box(r, Wash)
  sk.label(r, title, if not enabled: Edge elif face == Primary: Paper else: Ink,
    align = CenterAlign)
  hover and sk.buttonPressed[MouseLeft]

proc toolTile*(sk: Silky, r: Rect, tool, selected: Tool, active: bool,
    highlight = true): bool =
  let
    hover = active and sk.mousePos.overlaps(r)
    chosen = highlight and selected == tool
    color = if chosen: Forest else: Ink
  if hover: sk.cursor = Cursor(kind: PointerCursor)
  if chosen or hover:
    sk.fill(r, if chosen: Mint else: Wash)
  sk.drawImage($tool, floor(r.xy + (r.wh - vec2(18))/2), color)
  if chosen: sk.fill(rect(r.x+4,r.y+r.h-2,r.w-8,2), Forest)
  hover and sk.buttonPressed[MouseLeft]
