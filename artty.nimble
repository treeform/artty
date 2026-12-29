version = "0.2.2"
author = "treeform"
description = "A small raster paint studio and an embeddable Nim painting library."
license = "MIT"
srcDir = "src"
binDir = "bin"
bin = @["artty"]
installDirs = @["artty"]
requires "nim >= 2.2.4", "pixie >= 6.1.0", "silky >= 0.2.0", "windy >= 0.5.0"
