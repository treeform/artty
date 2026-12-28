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
