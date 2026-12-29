## Pick reusable paint colors from the visible pixels of a Pixie image.
import std/[algorithm, sets]
import pixie

const MaxImageSwatches* = 40

type ColorFamily* {.pure.} = enum
  Neutral, Red, Orange, Yellow, Green, Cyan, Blue, Violet, Pink

proc colorFamily*(c: ColorRGBX): ColorFamily =
  if max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b)) <= 12: return Neutral
  let hue = c.color.hsl.h
  if hue < 16 or hue >= 345: Red
  elif hue < 48: Orange
  elif hue < 70: Yellow
  elif hue < 165: Green
  elif hue < 195: Cyan
  elif hue < 255: Blue
  elif hue < 290: Violet
  else: Pink

proc sortKey(c: ColorRGBX): tuple[family: ColorFamily, light, r, g, b: int] =
  (c.colorFamily, 299*c.r.int + 587*c.g.int + 114*c.b.int, c.r.int, c.g.int, c.b.int)

proc compareSwatches*(a, b: ColorRGBX): int = cmp(a.sortKey, b.sortKey)

proc opaque(pixel: ColorRGBX): ColorRGBX {.inline.} =
  if pixel.a == 255: return pixel
  let c = pixel.rgba
  rgbx(c.r, c.g, c.b, 255)

proc distance(a, b: ColorRGBX): int {.inline.} =
  let
    r = a.r.int - b.r.int
    g = a.g.int - b.g.int
    blue = a.b.int - b.b.int
  2*r*r + 4*g*g + blue*blue

proc binIndex(c: ColorRGBX): int {.inline.} =
  ((c.r.int shr 4) shl 8) or ((c.g.int shr 4) shl 4) or (c.b.int shr 4)

proc meanChannel(sum, weight: int64): uint8 =
  ((sum + weight div 2) div weight).uint8

proc dominantColors*(image: Image): seq[ColorRGBX] =
  ## Up to 40 opaque colors, grouped by hue family and ordered dark to light.
  ## Transparent pixels contribute nothing. Flat artwork keeps its exact colors.
  var exact: HashSet[ColorRGBX]
  for pixel in image.data:
    if pixel.a != 0:
      exact.incl(pixel.opaque)
      if exact.len > MaxImageSwatches: break
  if exact.len <= MaxImageSwatches:
    for c in exact: result.add(c)
  else:
    # Group similar pixels by their high four bits per channel. Retain an
    # actual image color nearest each bin's opacity-weighted mean.
    type Bin = object
      weight, redSum, greenSum, blueSum: int64
      mean, sample: ColorRGBX
      centerDistance, nearest: int
    var bins = newSeq[Bin](4096)
    for pixel in image.data:
      if pixel.a == 0: continue
      let
        c = pixel.opaque
        key = c.binIndex
        weight = pixel.a.int64
      bins[key].weight += weight
      bins[key].redSum += weight*c.r.int64
      bins[key].greenSum += weight*c.g.int64
      bins[key].blueSum += weight*c.b.int64

    var occupied: seq[int]
    var peak = 0'i64
    for key, bin in bins.mpairs:
      if bin.weight > 0:
        occupied.add(key)
        bin.mean = rgbx(meanChannel(bin.redSum, bin.weight), meanChannel(bin.greenSum, bin.weight),
          meanChannel(bin.blueSum, bin.weight), 255)
        bin.centerDistance = high(int)
        bin.nearest = 7*255*255
        peak = max(peak, bin.weight)
    for pixel in image.data:
      if pixel.a == 0: continue
      let
        c = pixel.opaque
        key = c.binIndex
        d = distance(c, bins[key].mean)
        prev = bins[key].sample
      if d < bins[key].centerDistance or
          (d == bins[key].centerDistance and (c.r,c.g,c.b) < (prev.r,prev.g,prev.b)):
        bins[key].sample = c
        bins[key].centerDistance = d

    # First take the most prevalent bin. Each later choice balances coverage
    # against distance from colors already selected so accents get a place.
    for _ in 0..<MaxImageSwatches:
      var best = -1
      var bestScore = 0'i64
      for key in occupied:
        let bin = bins[key]
        # Skip near-duplicates and bins below 0.1% of the most prevalent bin.
        if bin.nearest < 7*16*16 or bin.weight*1000 < peak: continue
        let score = bin.weight * bin.nearest.int64
        if score > bestScore:
          bestScore = score
          best = key
      if best < 0: break
      let color = bins[best].sample
      result.add(color)
      for key in occupied:
        bins[key].nearest = min(bins[key].nearest, distance(bins[key].sample, color))
  result.sort(compareSwatches)
