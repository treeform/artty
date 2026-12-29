import std/[os, tempfiles, unittest]
import ../src/artty
import ../src/artty/editor

const
  red = rgbx(255,0,0,255)
  blue = rgbx(0,0,255,255)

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

suite "Editor gestures":
  test "line preview is reversible and one stroke is one undo step":
    let e = newEditor()
    e.replace(newCanvas(20,20))
    e.changeTool(Line)
    e.diameter = 2
    e.down(vec2(2,2),false,false)
    e.drag(vec2(2,17))
    e.drag(vec2(17,2))
    check e.image[2,16] == White
    e.finish()
    e.markSaved("test.png")
    check not e.dirty
    e.undo()
    check e.image[6,2] == White and e.dirty
    e.redo()
    check e.image[6,2] != White and not e.dirty
    e.down(vec2(1,1),false,false)
    e.drag(vec2(10,17))
    e.cancel()
    check not e.dirty and e.image[10,16] == White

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
    e.down(vec2(7,7),false,false)
    e.drag(vec2(17,12))
    e.finish()
    check e.selection == area(15,10,8,10) and e.image[5,5] == Clear
    e.setFrame(e.selection)
    check e.image.width == 8 and e.image.height == 10
    e.undo()
    check e.selection == area(15,10,8,10) and e.image.width == 30

  test "eyedropper and clone source setup":
    let e = newEditor()
    e.replace(newCanvas(24,24,red))
    e.changeTool(Eyedropper)
    e.down(vec2(5,5),false,false)
    check e.ink == red and e.tool == Brush
    e.changeTool(CloneBrush)
    e.down(vec2(5,5),false,false)
    check e.gesture == Idle and not e.canUndo
    e.down(vec2(5,5),true,false)
    check e.anchor == vec2(5,5) and e.hasAnchor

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
      if tool == CloneBrush: e.down(vec2(16.5,8.5),true,false)
      e.down(vec2(1.5,8.5),false,false)
      e.drag(vec2(21.5,8.5))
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
    e.tolerance = 5
    e.down(vec2(1.5,1.5),false,false)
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
    e.down(vec2(3,3),false,false)
    e.drag(vec2(9,6))
    e.finish()
    check e.selection == area(7,5,4,4) and e.image.data == img.data
    e.down(vec2(11,9),false,true)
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
