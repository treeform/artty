## Raster editing primitives for Pixie images.
import artty/painting
from artty/palette import dominantColors
export painting, dominantColors

when isMainModule and not defined(nimdoc):
  import artty/studio
  runStudio()
