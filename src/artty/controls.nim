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
  Palette* = [
    ("Black", "#000000"), ("Graphite", "#525252"), ("Slate", "#373B59"), ("Umber", "#644431"),
    ("Brick", "#A74932"), ("Crimson", "#B62D48"), ("Red", "#FF2E2E"), ("Terracotta", "#D96A46"),
    ("Orange", "#F38923"), ("Yellow", "#FFD52F"), ("Olive", "#848B37"), ("Leaf", "#57A541"),
    ("Green", "#17864D"), ("Pine", "#2A3A37"), ("Teal", "#087F80"), ("Cyan", "#0DA5CA"),
    ("Steel blue", "#4B788C"), ("Blue", "#275DCF"), ("Violet", "#6945A5"), ("Magenta", "#BA3988"),
    ("White", "#FFFFFF"), ("Silver", "#B8B8B8"), ("Lilac gray", "#CFC4D5"), ("Sand", "#C5A486"),
    ("Peach", "#EAC2AD"), ("Rose", "#EDA3B2"), ("Salmon", "#FF9384"), ("Apricot", "#F8B18A"),
    ("Amber", "#E7A960"), ("Wheat", "#EBCD75"), ("Pistachio", "#D2DFC0"), ("Lime", "#B2DD93"),
    ("Mint", "#8ACBA0"), ("Sage", "#A2B29C"), ("Sea glass", "#85ABB0"), ("Ice", "#A1E4ED"),
    ("Mist", "#ACCEDC"), ("Sky", "#9FBDF4"), ("Lavender", "#BDA8E4"), ("Mauve", "#AE8B9D")]
  Header* = 30'f
  Bar* = 40'f
  Footer* = 26'f

const
  ToolCount = ord(high(Tool)) + 1
  ToolPitch = 27

proc toolColumns(width: float32): int =
  clamp((width.int - 8) div ToolPitch, 1, ToolCount)

proc toolRect*(tool: Tool, width: float32): Rect =
  let columns = toolColumns(width)
  rect(5 + ((tool.ord mod columns)*ToolPitch).float32,
    Header + (tool.ord div columns).float32*Bar + 5, 26, 29)

proc settingsOrigin*(width: float32): Vec2 =
  const afterTools = (ToolCount*ToolPitch + 20).float32
  if width >= afterTools + 150: return vec2(afterTools, Header)
  let columns = toolColumns(width)
  vec2(10, Header + ((ToolCount+columns-1) div columns).float32 * Bar)

proc barHeight*(width: float32): float32 = settingsOrigin(width).y - Header + Bar

type PaletteLayout* = object
  panel*, foreground*: Rect
  columns, gridX, gridY, gridWidth, rowHeight: int
  imageColors: bool
  scale: float32

proc paletteLayout*(size: Vec2, scale: float32, imageColorCount = 0): PaletteLayout =
  ## Align the dock to physical pixels, including its one-pixel gutters.
  const pairs = Palette.len div 2
  let
    maxColumns = if size.x >= 640: pairs else: pairs div 2
    count = if imageColorCount > 0: imageColorCount else: Palette.len
    rows = (count + maxColumns - 1) div maxColumns
    columns = (count + rows - 1) div rows
    pad = max(1, round(6 * scale).int)
    gridX = round((if size.x >= 500: 135'f else: 52'f) * scale).int
    width = round(size.x * scale).int
    bottom = round((size.y - Footer) * scale).int
    ideal = if size.x >= 640: 30'f else: 24'f
    rowHeight = max(1, floor(min(ideal, size.y * 0.28 / rows.float32) * scale).int)
    gridHeight = rows * rowHeight + rows - 1
    height = gridHeight + 2 * pad + 1
    gridY = bottom - height + 1 + pad
    available = max(0, width-gridX-pad)
    gridWidth = if imageColorCount > 0: min(available, columns * round(88*scale).int) else: available
  result = PaletteLayout(
    panel: rect(0, (bottom-height).float32/scale, size.x, height.float32/scale),
    foreground: rect(pad.float32/scale, gridY.float32/scale,
      (gridX-2*pad).float32/scale, gridHeight.float32/scale),
    columns: columns, gridX: gridX, gridY: gridY,
    gridWidth: gridWidth, rowHeight: rowHeight, scale: scale, imageColors: imageColorCount > 0)

proc swatchRect*(layout: PaletteLayout, index: int): Rect =
  const pairs = Palette.len div 2
  let
    hue = index mod pairs
    col = if layout.imageColors: index mod layout.columns else: hue mod layout.columns
    row = if layout.imageColors: index div layout.columns else: (hue div layout.columns) * 2 + index div pairs
    # Split remaining pixels evenly while keeping each light/dark pair aligned.
    pitch = layout.gridWidth + 1
    left = col * pitch div layout.columns
    right = (col + 1) * pitch div layout.columns - 1
  rect((layout.gridX+left).float32/layout.scale,
    (layout.gridY+row*(layout.rowHeight+1)).float32/layout.scale,
    max(0,right-left).float32/layout.scale, layout.rowHeight.float32/layout.scale)

proc assets*(): AtlasSources =
  result = newAtlasSources(1024, 2)
  const fontBytes = staticRead("../../data/Rubik-Regular.ttf")
  let font = parseTtf(fontBytes)
  for (name, size) in [("Default",14), ("Small",12), ("Title",18)]:
    result.addFont(font, name, size.float32, dynamic = true)
  let round = "<svg viewBox='0 0 18 18'><rect width='18' height='18' rx='5' fill='white'/></svg>"
  result.addSvg("round.9patch", round)
  result.addSvg("textbox.9patch", "<svg viewBox='0 0 18 18'><rect width='18' height='18' fill='#343c47'/></svg>")
  const paths: array[Tool, string] = [
    "M8 16L16 5Q18 2 20 4Q22 6 19 9L10 18Z M8 16Q4 15 4 19Q4 21 2 21Q8 24 10 18",
    "M5 19L19 5 M3 18L6 21L8 18L5 16Z M16 5L19 2L22 5L19 8Z",
    "M6 15L15 6L18 9L9 18L5 19Z M13 5L19 11 M16 7L19 4Q21 2 22 5L19 8",
    "M5 14H19L21 18H3Z M5 21H19 M9 13Q11 10 9 7C6 1 18 1 15 7Q13 10 15 13",
    "M4 18Q9 13 12 6Q14 2 16 4Q17 5 15 9L13 13L17 8Q19 6 20 8L17 14Q14 20 9 21 M3 14L6 11 M2 10L5 7",
    "M3 8V3H8 M11 3H15 M18 3H21V8 M21 11V15 M21 18V21H16 M13 21H9 M6 21H3V16 M3 13V11",
    "M3 14L14 3L22 11L12 21H9Z M8 9L16 17 M12 21H22",
    "M3 13L12 4L21 13L12 21Z M5 12H20 M6 2L13 9 M20 17Q24 22 20 22Q17 22 20 17Z",
    "M3 21L15 9L17 11L5 23Z M12 12L14 14 M17 2V6 M21 6H23 M7 6H10 M18 16L20 18",
    "M12 2V22 M2 12H22 M8 6L12 2L16 6 M8 18L12 22L16 18 M6 8L2 12L6 16 M18 8L22 12L18 16",
    "M7 12V6Q7 3 10 5V11V4Q11 1 13 4V11V5Q14 2 16 5V12V7Q18 5 19 8V14Q19 21 14 22H11Q8 22 6 19L2 13Q1 10 4 11L7 14Z"]
  proc glyph(d: string): string =
    "<svg viewBox='0 0 24 24'><path fill='none' stroke='white' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round' d='" & d & "'/></svg>"
  for tool in Tool:
    result.addSvg($tool, glyph(paths[tool]), vec2(18))
  for (name, path) in [
    ("selected-color", "M4 12L9 17L20 6"),
    ("edit-color", "M4 16L15 5L19 9L8 20L3 21Z M13 7L17 11"),
    ("chevron", "M7 10L12 15L17 10"),
    ("undo", "M8 4L3 9L8 14 M4 9H14C23 9 23 20 14 20H10"),
    ("redo", "M16 4L21 9L16 14 M20 9H10C1 9 1 20 10 20H14"),
    ("canvas", "M3 10V3H10 M14 3H21V10 M21 14V21H14 M10 21H3V14 M8 16L16 8 M11 8H16V13"),
    ("crop", "M6 2V17H22 M2 6H17V22"),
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
