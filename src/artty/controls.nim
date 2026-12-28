import std/math
import pixie, silky
import editor

const
  Paper* = rgbx(250, 249, 245, 255)
  Ink* = rgbx(33, 47, 43, 255)
  Muted* = rgbx(90, 102, 94, 255)
  Edge* = rgbx(209, 212, 202, 255)
  Wash* = rgbx(234, 237, 228, 255)
  Forest* = rgbx(44, 83, 66, 255)
  Mint* = rgbx(225, 236, 218, 255)
  Stage* = rgbx(228, 228, 220, 255)
  Orange* = rgbx(207, 92, 55, 255)
  Palette* = ["#2A3A37", "#000000", "#A2B29C", "#D2DFC0", "#FFFFFF",
    "#A74932", "#D96A46", "#E7A960", "#EBCD75", "#EAC2AD",
    "#373B59", "#4B788C", "#85ABB0", "#AE8B9D", "#CFC4D5"]
  Rail* = 210'f
  Header* = 60'f
  Bar* = 49'f
  Footer* = 31'f

proc assets*(): AtlasSources =
  result = newAtlasSources(1024, 2)
  const fontBytes = staticRead("../../data/Rubik-Regular.ttf")
  let font = parseTtf(fontBytes)
  for (name, size) in [("Default",14), ("Small",12), ("Title",18), ("Brand",27)]:
    result.addFont(font, name, size.float32, dynamic = true)
  let round = "<svg viewBox='0 0 18 18'><rect width='18' height='18' rx='5' fill='white'/></svg>"
  result.addSvg("round.9patch", round)
  result.addSvg("textbox.9patch", round)
  const mark = staticRead("../../data/mark.svg")
  result.addSvg("mark", mark)
  const paths = [
    "M8 16L16 5Q18 2 20 4Q22 6 19 9L10 18Z M8 16Q4 15 4 19Q4 21 2 21Q8 24 10 18",
    "M5 19L19 5 M3 18L6 21L8 18L5 16Z M16 5L19 2L22 5L19 8Z",
    "M6 15L15 6L18 9L9 18L5 19Z M13 5L19 11 M16 7L19 4Q21 2 22 5L19 8",
    "M5 14H19L21 18H3Z M5 21H19 M9 13Q11 10 9 7C6 1 18 1 15 7Q13 10 15 13",
    "M4 18Q9 13 12 6Q14 2 16 4Q17 5 15 9L13 13L17 8Q19 6 20 8L17 14Q14 20 9 21 M3 14L6 11 M2 10L5 7",
    "M3 8V3H8 M11 3H15 M18 3H21V8 M21 11V15 M21 18V21H16 M13 21H9 M6 21H3V16 M3 13V11"]
  for tool in Tool:
    result.addSvg($tool, "<svg viewBox='0 0 24 24'><path fill='none' stroke='white' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round' d='" & paths[tool.ord] & "'/></svg>")

proc fill(sk: Silky, r: Rect, c: ColorRGBX) = sk.drawRect(r.xy, r.wh, c)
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
  sk.box(r, if chosen: Forest elif hover: Muted else: Edge)
  sk.box(rect(r.x+1,r.y+1,r.w-2,r.h-2),
    if chosen: Mint elif hover: Wash else: Paper)
  sk.drawImage($tool, r.xy + vec2(9,6), color)
  sk.label(rect(r.x+4,r.y+27,r.w-8,24), Names[tool], color, "Small", CenterAlign)
  sk.label(rect(r.x+r.w-22,r.y+4,16,18), Shortcuts[tool], Muted, "Small", CenterAlign)
  hover and sk.buttonPressed[MouseLeft]
