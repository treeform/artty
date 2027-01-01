## A main-thread AppKit event monitor owned by one studio.
{.compile("macgestures.m", "-fobjc-arc").}
{.passL: "-framework AppKit".}

type
  GestureHandler = proc(context: pointer, x, y, dx, dy, magnification: cfloat): cint
    {.cdecl.}
  GestureMonitor* = object
    token, window: pointer

proc start(window, context: pointer, handler: GestureHandler): pointer
  {.importc: "arttyMonitorGestures".}
proc stop(token: pointer) {.importc: "arttyStopGestures", raises: [].}

proc close*(monitor: var GestureMonitor) {.raises: [].} =
  if monitor.token != nil:
    stop(monitor.token)
    monitor.token = nil
    monitor.window = nil

proc `=destroy`(monitor: GestureMonitor) =
  if monitor.token != nil: stop(monitor.token)

proc `=copy`(dest: var GestureMonitor, source: GestureMonitor) {.error.}

proc observe*(monitor: var GestureMonitor, window, context: pointer,
    handler: GestureHandler) =
  if window != monitor.window:
    monitor.close()
    monitor.window = window
    monitor.token = start(window, context, handler)
