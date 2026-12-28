when defined(windows):
  import std/os
  switch("app", "gui")
  if getCommand() in ["c", "cc", "cpp", "compile", "r"]:
    let
      assets = thisDir().parentDir / "data"
      script = assets / "artty.rc"
    mkDir(nimcacheDir())
    when defined(vcc):
      let obj = nimcacheDir() / "artty-icon.res"
      exec quoteShellCommand(["rc", "/nologo", "/i", assets, "/fo", obj, script])
    else:
      let obj = nimcacheDir() / "artty-icon.o"
      exec quoteShellCommand(["windres", "-I", assets, "-i", script, "-O", "coff", "-o", obj])
    switch("link", obj)
