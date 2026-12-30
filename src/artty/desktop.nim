## Standalone window lifecycle.
import capture
when defined(windows): import winicons
elif defined(macosx): import macicons

proc draw(s: Studio) =
  let sk = s.sk
  sk.uiScale = max(1'f,s.window.contentScale)
  sk.beginUi(s.window,s.window.size)
  sk.clearScreen(Stage)
  s.drawContents(true,true)
  sk.endUi()
  if s.titledPath != s.e.path:
    s.window.title = s.e.windowTitle()
    s.titledPath = s.e.path

proc runStudio*() =
  var path, screenshot: string
  for arg in commandLineParams():
    if arg in ["-h","--help"]:
      echo "Usage: artty [image] [--screenshot=window.png]"
      return
    elif arg.startsWith("--screenshot="): screenshot = arg.split('=',1)[1]
    elif path.len == 0 and not arg.startsWith("-"): path = arg
    else: quit("Usage: artty [image] [--screenshot=window.png]",1)
  let s = Studio(e: newEditor(), zoom: 1)
  if path.len > 0:
    try: s.e.replace(loadCanvas(path),path)
    except CatchableError as ex:
      if screenshot.len > 0: quit(ex.msg,1)
      s.panel = Error
      s.message = ex.msg
  s.window = newWindow(s.e.windowTitle(),ivec2(1080,700),visible=screenshot.len==0,vsync=false)
  s.titledPath = s.e.path
  let w = s.window
  defer: w.close()
  when defined(windows):
    let icons = w.installIcons()
    defer: icons.close()
  elif defined(macosx):
    installDockIcon()
  else:
    const embeddedPng = staticRead("../../data/app-icon.png")
    w.icon = decodeImage(embeddedPng)
  w.size = (vec2(1080,700)*max(1'f,w.contentScale)).ivec2
  w.makeContextCurrent()
  loadExtensions()
  s.sk = newSilky(w,assets(),max(1'f,w.contentScale))
  defer: s.close()
  s.sk.theme.textColor = Ink
  s.sk.theme.frameFocusColor = rgbx(194,247,224,255)
  s.sk.theme.textboxPatch = 6
  s.sk.renderMode = OnDemandRender
  if screenshot.len > 0:
    if path.len > 0 and fileExists(screenshot) and sameFile(path,screenshot):
      quit("Choose separate image and screenshot files.",1)
    capture(w.size,screenshot,proc() = s.draw())
    return
  w.onFileDropPaths = proc(paths: seq[string]) =
    if paths.len > 0 and s.panel == Closed:
      s.e.cancel()
      s.openMenu(NoMenu)
      s.dropped = paths[0]
      s.command = OpenFile
      s.sk.requestFrame()
  w.onCloseRequest = proc() =
    w.closeRequested = false
    s.e.cancel()
    s.openMenu(NoMenu)
    s.closePanel()
    s.command = Quit
    s.sk.requestFrame()
  w.onFocusChange = proc() =
    if not w.focused:
      if s.e.gesture in {Marquee,WandSelect}: s.e.cancel()
      s.openMenu(NoMenu)
      s.sk.requestFrame()
  var busy = false
  w.onFrame = proc() =
    if busy or s.done: return
    busy = true
    defer: busy = false
    if not w.minimized and s.sk.needsFrame(w):
      s.draw()
      w.swapBuffers()
    if s.command != None:
      let cmd = s.command
      s.command = None
      s.dispatch(cmd)
      s.sk.requestFrame()
  while not s.done:
    waitEvents(if w.minimized: 100 else: s.sk.nextFrameDelay(w))
