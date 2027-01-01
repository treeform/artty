import std/[options, os, tempfiles, unittest]
import ../src/artty
import ../src/artty/editor
import ../src/artty/selectionoutline
import ../src/artty/pickervalue
from pixie import rect
from vmath import `+`

const
  red = rgbx(255,0,0,255)
  blue = rgbx(0,0,255,255)

suite "Foreground color formats":
  test "CSS alpha round-trips without losing the straight RGB channels":
    var draft = readColor(red)
    for a in 0..255:
      check draft.edit(CssFormat,0,"rgb(19 127 229 / " & $(a.float / 255) & ")")
      let css = draft.fieldValues(CssFormat)[0]
      var copy = readColor(blue)
      check copy.edit(CssFormat,0,css)
      check copy.fieldValues(RgbFormat) == draft.fieldValues(RgbFormat)
      check copy.alpha.int == a
    check draft.edit(CssFormat,0,"#3690")
    check draft.color == Clear
    check draft.fieldValues(HexFormat)[0] == "#336699"
    check draft.edit(HexFormat,3,"100%")
    check draft.color == rgbx(51,102,153,255)

  test "HSL and HSB keep hue through black and incomplete CSS stays in the field":
    var draft = readColor(blue)
    check draft.edit(HsbFormat,2,"0")
    check draft.edit(HsbFormat,0,"120")
    check draft.edit(HsbFormat,2,"100")
    check draft.color == rgbx(0,255,0,255)
    check draft.edit(HslFormat,2,"100")
    check draft.edit(HslFormat,0,"240")
    check draft.edit(HslFormat,2,"50")
    check draft.color == blue
    for invalid in ["", "#xyz", "rgba()", "rgb(1 2 3 / NaN)", "hsl(7, 80%, )"]:
      check not draft.edit(CssFormat,0,invalid)
      check draft.color == blue
    check draft.edit(CssFormat,0,"hsl(180deg 100% 50% / 50%)")
    check draft.color == rgbx(0,128,128,128)

suite "Painting library":
  test "brush endpoints, width, and a connected diagonal":
    let img = newCanvas(40,40)
    img.paintLine(vec2(5.5,5.5), vec2(5.5,5.5), red, 1)
    check img[5,5].r == 255 and img[5,5].b < 140
    img.paintLine(vec2(4,12), vec2(28,36), blue, 6)
    for i in 0..24: check img[4+i,12+i] == blue
    check img[4,24] == White

  test "crop and grow with negative origin, transparent pixels and no overlap":
    let img = newCanvas(3,2,blue)
    img[1,0] = Clear
    let pad = img.reframe(area(-2,-1,6,4),red)
    check pad[0,0] == red and pad[2,1] == blue and pad[3,1] == Clear
    check pad.reframe(area(2,1,3,2)).data == img.data
    check img.reframe(area(100,0,3,2))[2,1] == Clear
    expect ValueError: discard img.reframe(area(0,0,0,2))

  test "clone reads the original even when strokes overlap":
    let img = newCanvas(12,1,blue)
    img[1,0] = red
    let original = img.copy()
    img.retouch(vec2(2.5,0.5),vec2(2.5,0.5),1,Clone,original,vec2(-1,0))
    img.retouch(vec2(2.5,0.5),vec2(8.5,0.5),1,Clone,original,vec2(-1,0))
    check img[2,0] == red and img[3,0] == blue
    check original[2,0] == blue

  test "smudge carries paint in either direction":
    for dir in [-1,1]:
      let img = newCanvas(32,12,blue)
      for y in 0..<12:
        for i in 0..15: img[if dir == 1: i else: 31-i,y] = red
      img.retouch(vec2(15.5,6.5),vec2(15.5+dir.float32*7,6.5),10,Smudge)
      let mixed = img[if dir == 1: 17 else: 14,6]
      check mixed.r > 0 and mixed.b > 0 and mixed.a == 255

  test "moving and resampling a selection preserves the old image":
    let img = newCanvas(8,8,blue)
    for y in 1..3:
      for x in 1..3: img[x,y] = red
    let moved = img.transformArea(area(1,1,3,3),area(2,2,5,5))
    check moved[1,1] == Clear and moved[4,4] == red
    check moved[7,7] == blue and img[1,1] == red
    expect ValueError: discard img.transformArea(area(6,6,3,3),area(0,0,1,1))

  test "PNG round-trip and replace an existing PNG":
    let (file,dest) = createTempFile("artty-test-", ".png", getEnv("ARTTY_TEST_TMP",getTempDir()))
    file.close()
    defer: removeFile(dest)
    let img = newCanvas(6,4,Clear)
    img[1,1] = red
    img.savePng(dest)
    img[2,3] = blue
    img.savePng(dest)
    check loadCanvas(dest).data == img.data

suite "Image swatches":
  test "flat artwork keeps exact shades in hue and lightness order":
    let img = newCanvas(9,1,Clear)
    let darkRed = rgbx(128,0,0,255)
    let nearRed = rgbx(129,0,0,255)
    let gray = rgbx(72,72,72,255)
    for i, c in [blue, red, White, gray, darkRed, nearRed, Clear, rgbx(0,0,64,64), red]:
      img[i,0] = c
    check img.dominantColors() == @[gray, White, darkRed, nearRed, red, blue]
    check newCanvas(1,1,Clear).dominantColors().len == 0

  test "texture yields representative source colors, independent of pixel order":
    let img = newCanvas(128,64,red)
    let accent = rgbx(6,150,180,255)
    for y in 0..<img.height:
      for x in 0..<img.width:
        if x < 32: img[x,y] = accent
        elif x < 80:
          let level = ((x + y*7) mod 160).uint8
          img[x,y] = rgbx(level,level,level,255)
    img[127,0] = rgbx(252,3,3,255)
    img[127,1] = rgbx(0,1,0,1)
    let colors = img.dominantColors()
    check colors.len in 3..40
    check red in colors and accent in colors
    check rgbx(0,255,0,255) notin colors
    for i, c in colors:
      check c in img.data
      check colors.find(c) == i
    let reversed = newCanvas(img.width,img.height)
    for i, c in img.data: reversed.data[img.data.high-i] = c
    check reversed.dominantColors() == colors

  test "a wide color range fits the dock and retains its dominant color":
    let img = newCanvas(32,32,red)
    for i in 0..<512:
      img.data[i] = rgbx(((i shr 6)*32).uint8, (((i shr 3) and 7)*32).uint8,
        ((i and 7)*32).uint8, 255)
    let colors = img.dominantColors()
    check colors.len == 40 and red in colors
    for c in colors: check c in img.data

  test "opening replaces the palette and editing keeps it stable":
    let e = newEditor()
    check e.showStandardColors
    e.replace(newCanvas(4,4,blue), "blue.png")
    check e.imageColors == @[blue] and not e.showStandardColors
    e.image[0,0] = red
    e.markSaved("copy.png")
    check e.imageColors == @[blue]
    e.showStandardColors = true
    e.replace(newCanvas(2,1,red), "red.png")
    check e.imageColors == @[red] and not e.showStandardColors
    e.replace(newCanvas(2,1,Clear), "transparent.png")
    check e.imageColors.len == 0 and e.showStandardColors
    e.replace(newCanvas(4,4))
    check e.imageColors.len == 0 and e.showStandardColors

suite "Selection outlines":
  test "box and wand share marching dashes around outside edges and holes":
    let img = newCanvas(10,10,red)
    img[5,5] = blue
    let original = img.copy()
    let wand = img.connectedRegion(0,0,0)
    let box = Region(bounds: wand.bounds)
    for size in [20, 40]:
      let r = rect(0, 0, size.float32, size.float32)
      let border = buildOutline(box, r, r)
      let shape = buildOutline(wand, r, r)
      check border.setPhase(0) and shape.setPhase(0)
      let frame = shape.image.copy()
      for phase in 1..Period:
        check border.setPhase(phase) and shape.setPhase(phase)
        for i in 0..<size:
          check shape.image[i,0] == border.image[i,0]
          check shape.image[size-1,i] == border.image[size-1,i]
          check shape.image[i,size-1] == border.image[i,size-1]
          check shape.image[0,i] == border.image[0,i]
        check shape.image[1,1] == Clear and shape.image[size div 2,size div 2] == Clear
        check shape.image[size div 2,size div 2-1].a == 255
        check shape.image[size div 2,size div 2-2] == Clear
        if phase == 1:
          check shape.image[4,0] == frame[3,0] and shape.image[4,0] != frame[4,0]
        if phase == Period div 2:
          check shape.image[size div 2,size div 2-1] != frame[size div 2,size div 2-1]
      check shape.image.data == frame.data
      check not shape.setPhase(0)
    check original.data == img.data

  test "panning across the outline does not create a border at the viewport edge":
    let img = newCanvas(10,10,red)
    img[1,1] = blue
    for region in [img.connectedRegion(0,0,0), Region(bounds: area(0,0,10,10))]:
      let projected = rect(0,0,100,100)
      check buildOutline(region, projected, rect(30,30,20,20)).image == nil
      let clipped = buildOutline(region, projected, rect(70,70,60,60))
      check clipped.image.width == 30 and clipped.image.height == 30
      check clipped.image[0,0] == Clear and clipped.image[0,18] == Clear
      check clipped.image[29,18].a == 255 and clipped.image[18,29].a == 255
    check buildOutline(Region(), rect(0,0,0,0), rect(0,0,20,20)).image == nil

  test "thin wand branches and diagonal contacts keep their exact boundary":
    let img = newCanvas(8,6,blue)
    let rows = ["xxxx....", "x..xxx..", "xx.x.x..", ".xx..xxx", "..xxxx.x", ".....xxx"]
    for y, row in rows:
      for x, c in row:
        if c == 'x': img[x,y] = red
    let wand = img.connectedRegion(0,0,0)
    let outline = buildOutline(wand, rect(0,0,8,6), rect(0,0,8,6))
    for y in 0..<6:
      for x in 0..<8:
        let edge = wand.contains(x,y) and not (wand.contains(x-1,y) and
          wand.contains(x+1,y) and wand.contains(x,y-1) and wand.contains(x,y+1))
        check (outline.image[x,y].a != 0) == edge
    let single = buildOutline(Region(bounds: area(0,0,1,1)), rect(2,2,0.3,0.3), rect(0,0,8,6))
    check single.image.width == 1 and single.image.height == 1 and single.image[0,0].a == 255

suite "Editor gestures":
  test "native title uses the opened or saved path and shortens the home directory":
    let e = newEditor()
    check e.windowTitle == "Artty"
    let file = "Paintings" / "Coast 2.png"
    let home = getHomeDir().normalizedPath()
    if home.isAbsolute and not home.isRootDir:
      e.markSaved(home / file)
      check e.windowTitle == "Artty " & ("~" / file)
      e.markSaved((home & "-other") / file)
      check e.windowTitle == "Artty " & e.path
    e.markSaved("other.png")
    let fromRelative = e.windowTitle
    e.markSaved(absolutePath("other.png"))
    check e.windowTitle == fromRelative
    e.replace(newCanvas(1,1))
    check e.windowTitle == "Artty"

  test "wand distance expands and contracts around the original color at each zoom":
    let e = newEditor()
    let img = newCanvas(5,1)
    for x, v in [40,41,47,56,255]: img[x,0] = rgbx(v.uint8,0,0,255)
    e.replace(img)
    e.changeTool(Wand)
    let seed = vec2(0.5,0.5)
    for zoom in [0.5'f,1'f,4'f]:
      e.down(seed,false,NoHandle)
      check e.wandTolerance == 1 and e.selection == area(0,0,2,1)
      e.drag(seed + vec2(0,-6/zoom), zoom)
      check e.wandTolerance == 7 and e.selection == area(0,0,3,1)
      e.drag(seed + vec2(300/zoom,0), zoom)
      check e.wandTolerance == 255 and e.selection == area(0,0,5,1)
      e.drag(seed + vec2(9/zoom,12/zoom), zoom)
      check e.wandTolerance == 16 and e.selection == area(0,0,4,1)
      e.drag(seed, zoom)
      e.finish()
      check e.selection == area(0,0,2,1) and not e.dirty and e.tolerance == 24

  test "shift combines wand islands and boxes without filling holes or accumulating drag previews":
    let e = newEditor()
    let img = newCanvas(14,8,blue)
    for y in 1..4:
      for x in 1..4: img[x,y] = red
    img[2,2] = blue
    img[8,1] = red
    img[9,1] = rgbx(250,0,0,255)
    e.replace(img)
    e.changeTool(Wand)
    e.down(vec2(1,1),false,false)
    e.finish()
    let island = e.region
    e.down(vec2(8,1),false,NoHandle,shift=true)
    e.drag(vec2(8,5))
    check e.region.contains(1,1) and e.region.contains(9,1)
    e.drag(vec2(8,1))
    e.finish()
    check e.region.contains(8,1) and not e.region.contains(9,1)
    check not e.region.contains(2,2) and not e.region.contains(6,1)
    let both = e.region
    e.down(vec2(2,2),false,NoHandle,shift=true)
    e.cancel()
    check e.region == both
    e.changeTool(Select)
    e.down(vec2(9,4),false,ResizeHandle,shift=true)
    e.drag(vec2(12,7))
    e.drag(vec2(10,5))
    e.finish()
    check e.region.contains(10,5) and not e.region.contains(12,7)
    check e.region.contains(8,1) and not e.region.contains(2,2)
    check not e.dirty and not e.canUndo
    let combined = e.region
    e.changeTool(DragTool)
    e.down(vec2(8,1),false,NoHandle)
    e.drag(vec2(9,2))
    e.finish()
    check e.region.contains(2,2) and e.region.contains(9,2) and e.region.contains(11,6)
    check not e.region.contains(3,3)
    e.cancelFloating()
    check e.region == combined and e.image.data == img.data
    e.changeTool(Wand)
    e.down(vec2(1,1),false,false)
    e.finish()
    check e.selection == island.bounds and not e.region.contains(8,1)

  test "releasing and picking up a selection restores every intermediate background":
    let e = newEditor()
    let img = newCanvas(20,10,blue)
    for x in 0..<img.width:
      for y in 0..<img.height: img[x,y] = rgbx(uint8(7*x),uint8(13*y),80,255)
    img[3,3] = rgbx(60,0,0,100)
    img[4,3] = Clear
    let source = area(2,2,4,3)
    let piece = img.extractRegion(Region(bounds: source))
    let background = img.copy()
    background.fillRegion(Region(bounds: source),Clear)
    e.replace(img)
    e.changeTool(Select)
    e.down(vec2(2,2), false, NoHandle)
    e.drag(vec2(5,4))
    e.finish()
    check e.selection == source
    e.changeTool(DragTool)
    var previous = source
    for target in [area(4,3,4,3), area(13,5,4,3), source]:
      e.down(vec2(previous.x.float32+0.5,previous.y.float32+0.5),false,false)
      e.drag(vec2(target.x.float32+0.5,target.y.float32+0.5))
      e.finish()
      let expected = background.copy()
      expected.placeImage(piece,target)
      check e.hasFloating and e.selection == target
      check e.image.data == background.data and e.composite().data == expected.data
      check e.copyPixels().data == piece.data
      previous = target
    check e.composite().data == img.data and not e.dirty
    e.placeFloating()
    check not e.hasFloating and not e.canUndo and e.image.data == img.data

  test "resize, rotate, move and cut share a single floating foreground":
    let e = newEditor()
    let img = newCanvas(28,20,blue)
    for y in 2..5:
      for x in 2..6: img[x,y] = red
    img[4,4] = blue
    let selected = img.connectedRegion(2,2,0)
    let background = img.copy()
    background.fillRegion(selected, Clear)
    e.replace(img)
    e.region = selected
    e.changeTool(Select)
    e.down(vec2(7,6),false,true)
    e.drag(vec2(12,10))
    e.finish()
    e.changeTool(DragTool)
    let b = e.selection
    let center = vec2(b.x.float32+b.w.float32/2,b.y.float32+b.h.float32/2)
    e.down(center+vec2(0,-7),false,true)
    e.drag(center+vec2(7,-2))
    e.finish()
    let rotated = e.composite()
    let rotatedPiece = e.copyPixels()
    check e.image.data == background.data
    for c in rotatedPiece.data: check c.b == 0
    var found = false
    for y in 0..<img.height:
      for x in 0..<img.width:
        if not found and e.region.contains(x,y):
          let p = vec2(x.float32+0.5,y.float32+0.5)
          e.down(p,false,false)
          e.drag(p+vec2(12,2))
          e.finish()
          found = true
    check found and e.copyPixels().data == rotatedPiece.data
    e.undo()
    check e.hasFloating and e.composite().data == rotated.data
    e.redo()
    e.clearPixels()
    check not e.hasFloating and e.image.data == background.data
    e.undo()
    check e.image.data == img.data and e.region == selected

  test "saved floating paste can move again, be canceled, or be placed and undone":
    let e = newEditor()
    let img = newCanvas(18,12,blue)
    let piece = newCanvas(3,3,rgbx(60,0,0,100))
    e.replace(img)
    e.startPaste(piece)
    e.changeTool(DragTool)
    let b = e.selection
    let p = vec2(b.x.float32+0.5,b.y.float32+0.5)
    let saved = e.composite()
    e.markSaved("test.png")
    check e.hasFloating and not e.dirty
    e.down(p,false,false)
    e.drag(p+vec2(6,0))
    e.finish()
    check e.dirty and e.composite()[b.x,b.y] == blue and e.image.data == img.data
    e.undo()
    check not e.dirty and e.composite().data == saved.data
    e.placeFloating()
    check not e.hasFloating and not e.dirty and e.image.data == saved.data
    e.undo()
    check e.image.data == img.data and e.dirty
    e.redo()
    check e.image.data == saved.data and not e.dirty
    e.startPaste(piece)
    e.cancelFloating()
    check not e.hasFloating and e.image.data == saved.data

  test "a rotated wand keeps its hole and clips at the canvas edge":
    let img = newCanvas(9,9,blue)
    for y in 0..2:
      for x in 1..7: img[x,y] = red
    img[5,1] = blue
    let selected = img.connectedRegion(1,0,0)
    let rotated = img.liftSelection(selected).transformed(0,0,1.5707963268'f)
    check rotated.region.bounds == area(3,0,3,5)
    check rotated.image[4,2] == Clear and not rotated.region.contains(4,2)
    check rotated.image[5,1] == red and rotated.region.contains(5,1)
    check rotated.image[0,0] == blue and rotated.image[4,4] == red

  test "drag moves only a wand selection and undo restores the cutout":
    let e = newEditor()
    let img = newCanvas(20,12,blue)
    for y in 2..6:
      for x in 2..6: img[x,y] = red
    img[4,4] = blue
    e.replace(img)
    e.changeTool(Wand)
    e.down(vec2(2.5,2.5),false,false)
    e.finish()
    e.changeTool(DragTool)
    e.down(vec2(4.5,4.5),false,false)
    check e.gesture == Idle
    e.down(vec2(2.5,2.5),false,false)
    e.drag(vec2(10.5,3.5))
    let preview = e.composite()
    check preview[2,2] == Clear and preview[10,3] == red
    check preview[4,4] == blue and preview[12,5] == blue
    check not e.region.contains(12,5)
    e.finish()
    e.undo()
    check e.composite().data == img.data and not e.region.contains(4,4) and not e.canUndo
    e.redo()
    check e.selection == area(10,3,5,5)

  test "rotation previews from original samples and stays floating after release":
    let e = newEditor()
    let img = newCanvas(12,12,Clear)
    img[4,5] = red
    img[6,5] = blue
    e.replace(img)
    e.selection = area(4,5,3,1)
    e.changeTool(DragTool)
    e.down(vec2(5.5,1.5),false,true)
    e.drag(vec2(8.5,2.5))
    let oblique = e.composite()
    var soft = false
    for c in oblique.data:
      if c.a > 0 and c.a < 255: soft = true
    check soft
    e.drag(vec2(9.5,5.5))
    let upright = e.composite()
    check upright[5,4] == red and upright[5,6] == blue
    check e.selection == area(5,4,1,3) and e.region.contains(5,5)
    e.drag(vec2(8.5,2.5))
    check e.composite().data == oblique.data
    e.cancel()
    check e.image.data == img.data and e.selection == area(4,5,3,1) and not e.canUndo
    e.down(vec2(5.5,1.5),false,true)
    e.drag(vec2(8.5,2.5))
    e.finish()
    check e.composite().data == oblique.data and e.dirty and e.hasFloating
    e.undo()
    check e.composite().data == img.data and not e.canUndo
    e.redo()
    check e.composite().data == oblique.data

  test "left clicks extend a line and right click starts a separate chain":
    let e = newEditor()
    let blank = newCanvas(30,30)
    e.replace(blank)
    e.changeTool(Line)
    e.diameter = 1
    e.ink = red
    proc click(x, y: int) =
      e.down(vec2(x.float32+0.5, y.float32+0.5),false,false)
      e.finish()
    click(2,2)
    e.drag(vec2(2.5,17.5))
    check not e.dirty and not e.canUndo and e.image.data == blank.data
    click(17,2)
    click(17,13)
    check e.image[9,2] == red and e.image[17,8] == red
    check e.image[9,8] == White
    e.undo()
    check e.lineFrom == some(vec2(17.5,2.5))
    check e.image[9,2] == red and e.image[17,8] == White
    e.redo()
    check e.lineFrom == some(vec2(17.5,13.5)) and e.image[17,8] == red
    e.markSaved("test.png")
    e.secondaryDown(vec2(8.5,20.5))
    click(3,25)
    check not e.dirty and e.image[3,25] == White
    click(15,25)
    check e.image[10,25] == red and e.image[10,19] == White
    e.undo()
    check not e.dirty and e.image[10,25] == White

  test "line and clone keep separate points and new canvases start fresh":
    let e = newEditor()
    e.replace(newCanvas(24,24))
    e.changeTool(CloneBrush)
    e.secondaryDown(vec2(4.5,7.5))
    e.changeTool(Line)
    e.down(vec2(18.5,12.5),false,false)
    check not e.dirty and e.anchor == vec2(4.5,7.5)
    e.changeTool(Brush)
    e.changeTool(Line)
    check e.lineFrom.isNone
    e.down(vec2(1.5,1.5),false,false)
    e.replace(newCanvas(3,3))
    check e.lineFrom.isNone and not e.hasAnchor

  test "select backwards, scale, move, crop, undo":
    let e = newEditor()
    e.replace(newCanvas(30,30,blue))
    e.changeTool(Select)
    e.down(vec2(9,9),false,false)
    e.drag(vec2(5,5))
    e.finish()
    check e.selection == area(5,5,5,5)
    e.down(vec2(10,10),false,true)
    e.drag(vec2(13,15))
    e.finish()
    check e.selection == area(5,5,8,10)
    e.changeTool(DragTool)
    e.down(vec2(7,7),false,false)
    e.drag(vec2(17,12))
    e.finish()
    check e.selection == area(15,10,8,10) and e.image[5,5] == Clear
    e.setFrame(e.selection)
    check e.image.width == 8 and e.image.height == 10
    e.undo()
    check e.selection == area(15,10,8,10) and e.image.width == 30

  test "box select can start inside a selection and hand keeps floating pixels in place":
    let e = newEditor()
    e.replace(newCanvas(24,24,red))
    e.selectAll()
    e.down(vec2(4,5), false, NoHandle)
    e.drag(vec2(7,8))
    e.finish()
    check e.selection == area(4,5,4,4) and not e.dirty and not e.hasFloating
    e.changeTool(DragTool)
    e.down(vec2(5,6), false, NoHandle)
    e.drag(vec2(9,10))
    e.finish()
    let pixels = e.composite()
    e.changeTool(HandTool)
    e.down(vec2(9,10), false, NoHandle)
    e.drag(vec2(13,13))
    e.finish()
    check e.hasFloating and e.selection == area(8,9,4,4)
    check e.composite().data == pixels.data
    e.changeTool(DragTool)
    e.undo()
    check e.selection == area(4,5,4,4)

  test "clone samples on right click and stamps the sampled pixels on each left click":
    let e = newEditor()
    e.replace(newCanvas(24,24,red))
    e.changeTool(Eyedropper)
    e.down(vec2(5,5),false,false)
    check e.ink == red and e.tool == Brush
    e.changeTool(CloneBrush)
    e.down(vec2(5,5),false,false)
    check e.gesture == Idle and not e.canUndo
    e.diameter = 1
    e.image[5,5] = blue
    e.secondaryDown(vec2(5.5,5.5))
    check e.hasAnchor and not e.dirty and not e.canUndo
    for (x, y) in [(12,8), (17,14)]:
      e.down(vec2(x.float32+0.5, y.float32+0.5),false,false)
      e.finish()
      check e.image[x,y] == blue
    e.undo()
    check e.image[17,14] == red and e.image[12,8] == blue
    e.secondaryDown(vec2(2.5,2.5))
    e.down(vec2(12.5,8.5),false,false)
    e.finish()
    check e.image[12,8] == red

suite "Brushes, selections and clipboard operations":
  test "opacity is per stroke and erasing attenuates premultiplied color":
    let e = newEditor()
    e.replace(newCanvas(25,15,Clear))
    e.ink = red
    e.opacity = 50
    e.diameter = 7
    e.down(vec2(4.5,7.5),false,false)
    e.drag(vec2(18.5,7.5))
    e.drag(vec2(4.5,7.5))
    e.finish()
    let center = e.image[10,7]
    check center.r == center.a and center.a in 127'u8..128'u8
    e.changeTool(Eraser)
    e.down(vec2(10.5,7.5),false,false)
    e.finish()
    check e.image[10,7].a in 63'u8..64'u8
    check e.image[10,7].r == e.image[10,7].a
    e.opacity = 100
    e.down(vec2(10.5,7.5),false,false)
    e.finish()
    check e.image[10,7] == Clear
    e.undo()
    check e.image[10,7].a in 63'u8..64'u8

  test "hardness softens the edge and zero opacity leaves no undo item":
    let e = newEditor()
    e.replace(newCanvas(25,25,Clear))
    e.diameter = 16
    e.hardness = 0
    e.opacity = 0
    e.down(vec2(12.5,12.5),false,false)
    e.finish()
    check not e.dirty and not e.canUndo
    e.opacity = 100
    e.down(vec2(12.5,12.5),false,false)
    e.finish()
    check e.image[12,12].a == 255
    check e.image[12,12].a > e.image[16,12].a
    check e.image[16,12].a > e.image[19,12].a
    check e.image[21,12] == Clear

  test "rectangle constrains stroke, line, eraser, clone and smudge":
    for tool in [Brush,Line,Eraser,CloneBrush,SmudgeBrush]:
      let e = newEditor()
      e.replace(newCanvas(24,16,red))
      for y in 0..<16:
        for x in 12..<24: e.image[x,y] = blue
      let before = e.image.copy()
      e.selection = area(6,4,11,8)
      e.changeTool(tool)
      e.diameter = 10
      if tool == CloneBrush: e.secondaryDown(vec2(16.5,8.5))
      e.down(vec2(1.5,8.5),false,false)
      if tool == Line: e.down(vec2(21.5,8.5),false,false)
      else: e.drag(vec2(21.5,8.5))
      e.finish()
      check e.selection == area(6,4,11,8)
      check e.image.data != before.data
      for y in 0..<16:
        for x in 0..<24:
          if not e.region.contains(x,y): check e.image[x,y] == before[x,y]

  test "bucket and wand use seed tolerance, four-way connectivity and alpha":
    let e = newEditor()
    let img = newCanvas(6,5,Clear)
    img[1,1] = red
    img[2,1] = rgbx(250,0,0,255)
    img[3,1] = rgbx(244,0,0,255)
    img[1,2] = rgbx(250,0,0,250)
    img[2,3] = red
    img[0,1] = rgbx(240,0,0,240)
    e.replace(img)
    e.changeTool(Wand)
    e.down(vec2(1.5,1.5),false,false)
    e.drag(vec2(5.5,1.5))
    e.finish()
    check not e.dirty
    check e.selection == area(1,1,2,2)
    check e.region.contains(2,1) and e.region.contains(1,2)
    check not e.region.contains(2,2) and not e.region.contains(2,3)
    let piece = e.copyPixels()
    check piece[1,1] == Clear and piece[1,0] == img[2,1]
    e.changeTool(Bucket)
    e.ink = blue
    e.tolerance = 255
    e.down(vec2(1,1),false,false)
    check e.image[1,2] == blue and e.image[2,1] == blue
    check e.image[2,2] == Clear and e.image[2,3] == red
    check e.image[0,1] == img[0,1] and e.image[3,1] == img[3,1]
    e.undo()
    check e.image.data == img.data and not e.region.contains(2,2)
    e.changeTool(Brush)
    e.ink = blue
    e.down(vec2(1.5,1.5),false,false)
    e.finish()
    check e.image[2,1] == blue and e.image[2,2] == Clear

  test "cut clears only the wand shape including holes and is undoable":
    let e = newEditor()
    e.replace(newCanvas(3,3,red))
    e.image[1,1] = blue
    e.changeTool(Wand)
    e.down(vec2(0,0),false,false)
    e.finish()
    check e.copyPixels()[1,1] == Clear
    e.clearPixels()
    check e.image[1,1] == blue and e.image[1,0] == Clear
    e.undo()
    check e.image[1,1] == blue and e.image[1,0] == red
    e.selection = Area()
    check e.copyPixels().data == e.image.data

  test "paste previews move and resize, cancel restores selection, commit is one edit":
    let e = newEditor()
    let img = newCanvas(16,16,blue)
    let piece = newCanvas(4,4,red)
    piece[0,0] = Clear
    e.replace(img)
    e.selection = area(1,2,3,3)
    e.startPaste(piece)
    check e.tool == DragTool
    e.down(vec2(3,3),false,false)
    e.drag(vec2(9,6))
    e.finish()
    check e.selection == area(7,5,4,4) and e.image.data == img.data
    e.down(vec2(11,9),false,ResizeHandle)
    e.drag(vec2(13,12))
    e.finish()
    check e.selection == area(7,5,6,7) and e.floating != nil
    e.cancelPaste()
    check e.selection == area(1,2,3,3) and not e.dirty and not e.canUndo
    e.startPaste(piece)
    e.commitPaste()
    check e.image[1,2] == blue and e.image[2,3] == red
    e.undo()
    check e.image.data == img.data and not e.canUndo
    e.redo()
    check e.image[2,3] == red
    e.startPaste(newCanvas(40,20))
    check e.selection.w == 16 and e.selection.h == 8
    e.undo()
    check e.floating == nil and e.image[2,3] == red

  test "clone opacity stays steady where dabs overlap":
    let e = newEditor()
    e.replace(newCanvas(20,12,blue))
    for y in 0..4:
      for x in 0..<20: e.image[x,y] = red
    e.changeTool(CloneBrush)
    e.opacity = 50
    e.diameter = 3
    e.down(vec2(3.5,2.5),true,false)
    e.down(vec2(3.5,8.5),false,false)
    e.drag(vec2(12.5,8.5))
    e.drag(vec2(3.5,8.5))
    e.finish()
    let center = e.image[8,8]
    check center.r in 127'u8..128'u8 and center.b in 127'u8..128'u8
    check center.a == 255
