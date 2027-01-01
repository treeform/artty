## Run with -d:silkyTesting. Check canvas navigation without a display.
import std/importutils
import pixie, silky
import ../src/artty/[controls, editor, studio]

privateAccess(Studio)

proc testTrackpad() =
  var h = newTestHarness(assets().build().atlas, 1600, 1200)
  let
    w = h.window
    s = newStudio(newImage(640, 360))
    bounds = rect(0, 0, 800, 600)
    canvas = bounds.canvasBounds(2)
    center = canvas.xy + canvas.wh/2
    offset = vec2(80, -40)
    anchor = center + offset
  w.contentScale = 2
  h.sk.uiScale = 2
  h.sk.renderMode = OnDemandRender
  defer: s.close()

  proc frame() =
    h.beginFrame()
    s.drawStudio(h.sk, w, bounds)
    h.endFrame()
    w.resetInputState()

  frame()
  frame()
  doAssert not h.sk.needsFrame(w)
  doAssert not s.trackpadGesture(vec2(400, 560), vec2(10), 0) # Palette
  doAssert not h.sk.needsFrame(w)
  doAssert s.trackpadGesture(anchor, vec2(0), 1)
  doAssert h.sk.needsFrame(w)
  doAssert s.zoom == 2 and s.pan == -offset
  doAssert s.trackpadGesture(anchor, vec2(0), -0.5)
  doAssert s.zoom == 1 and s.pan == vec2(0)

  # Preserve sub-point and momentum deltas between draws, with no wheel zoom.
  for step in 1..4:
    doAssert s.trackpadGesture(center, vec2(0.25, -0.5), 0)
  frame()
  doAssert s.zoom == 1 and s.pan == vec2(1, -2)
  doAssert not s.editor.canUndo and not s.editor.dirty

  w.moveMouse(800, 600)
  w.scrollDelta = vec2(0, 1)
  frame()
  doAssert s.zoom == 1.2'f
  w.pressButton(MouseLeft)
  frame()
  doAssert s.editor.gesture == Stroke
  doAssert not s.trackpadGesture(center, vec2(30), 1)
  doAssert s.editor.gesture == Stroke and s.zoom == 1.2'f
  w.releaseButton(MouseLeft)
  frame()
  doAssert s.trackpadGesture(center, vec2(0), 100)
  doAssert s.zoom == 16
  doAssert s.trackpadGesture(center, vec2(0), -1)
  doAssert s.zoom == 0.25'f
  s.close()
  doAssert not s.trackpadGesture(center, vec2(2), 0)

testTrackpad()
echo "Trackpad pan, pinch, frame invalidation and wheel input passed."
