import windy/platforms/macos/macdefs

objc:
  proc setApplicationIconImage(self: NSApplication, x: NSImage)

proc installDockIcon*() =
  const embeddedPng = staticRead("../../data/app-icon.png")
  let png = embeddedPng
  let data = NSData.dataWithBytes(png[0].unsafeAddr, png.len)
  let icon = NSImage.alloc().initWithData(data)
  NSApplication.sharedApplication().setApplicationIconImage(icon)
  icon.ID.release()
