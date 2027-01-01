## Editable foreground color. Keep straight RGB and alpha until the paint boundary.
import std/[math, strutils]
import chroma

type
  ColorFormat* = enum HexFormat = "Hex", RgbFormat = "RGB", CssFormat = "CSS",
    HslFormat = "HSL", HsbFormat = "HSB"
  PickerValue* = object
    rgb*: ColorRGB
    hsv*: ColorHSV
    hsl*: ColorHSL
    alpha*: uint8

proc color*(v: PickerValue): ColorRGBX =
  rgba(v.rgb.r, v.rgb.g, v.rgb.b, v.alpha).rgbx

proc setRgb(v: var PickerValue, c: Color) =
  let oldHue = v.hsv.h
  let oldSaturation = v.hsv.s
  let oldHslSat = v.hsl.s
  v.rgb = c.rgb
  v.hsv = c.hsv
  v.hsl = c.hsl
  if v.hsv.s == 0:
    v.hsv.h = oldHue
    v.hsl.h = oldHue
  if v.hsv.v == 0: v.hsv.s = oldSaturation
  if v.hsl.l == 0 or v.hsl.l == 100: v.hsl.s = oldHslSat

proc setHsv*(v: var PickerValue, hsv: ColorHSV) =
  v.setRgb(hsv.color)
  v.hsv = hsv
  v.hsl.h = hsv.h

proc readColor*(c: ColorRGBX): PickerValue =
  result.setRgb(c.rgba.color)
  result.alpha = c.a

proc shortDecimal(n: float32): string =
  formatFloat(n, ffDecimal, 3).strip(leading=false, chars={'0'}).strip(leading=false, chars={'.'})

proc channelCount*(format: ColorFormat): int =
  if format in {HexFormat, CssFormat}: 1 else: 3

proc channelLabel*(format: ColorFormat, i: int): string =
  case format
  of HexFormat: "Hex color"
  of CssFormat: "CSS color"
  of RgbFormat: ["R", "G", "B"][i]
  of HslFormat: ["H°", "S%", "L%"][i]
  of HsbFormat: ["H°", "S%", "B%"][i]

proc fieldValues*(v: PickerValue, format: ColorFormat): array[4,string] =
  case format
  of HexFormat: result[0] = v.rgb.color.toHtmlHex
  of CssFormat:
    result[0] = "rgb(" & $v.rgb.r & " " & $v.rgb.g & " " & $v.rgb.b
    if v.alpha < 255: result[0].add(" / " & shortDecimal(v.alpha.float32/255))
    result[0].add(")")
  of RgbFormat:
    (result[0],result[1],result[2]) = ($v.rgb.r, $v.rgb.g, $v.rgb.b)
  of HslFormat:
    (result[0],result[1],result[2]) = ($round(v.hsl.h).int, $round(v.hsl.s).int, $round(v.hsl.l).int)
  of HsbFormat:
    (result[0],result[1],result[2]) = ($round(v.hsv.h).int, $round(v.hsv.s).int, $round(v.hsv.v).int)
  result[3] = $round(v.alpha.float32*100/255).int

proc number(text: string, limit: float32): float32 =
  result = parseFloat(text.strip).float32
  if not (result >= 0 and result <= limit): raise newException(ValueError, "Out of range")

proc parseHexValue(text: string, css: bool): ColorRGBA =
  var digits = text
  digits.removePrefix("#")
  if digits.len notin [3,4,6,8] or digits.find(AllChars-HexDigits) >= 0:
    raise newException(ValueError, "Invalid hex digits")
  if not css and digits.len in [4,8]:
    raise newException(ValueError, "Use the opacity field for alpha")
  if digits.len <= 4:
    var expanded: string
    for c in digits:
      expanded.add(c)
      expanded.add(c)
    digits = expanded
  if digits.len == 6: digits.add("FF")
  parseHexAlpha(digits).rgba

proc component(text: string, maxValue: float32): float32 =
  if text.endsWith("%"): number(text[0..^2],100) / 100
  else: number(text,maxValue) / maxValue

proc cssColor(text: string): ColorRGBA =
  let raw = text.strip.toLowerAscii
  if raw.startsWith("#"): return parseHexValue(raw,true)
  if raw == "transparent": return rgba(0,0,0,0)
  let open = raw.find('(')
  if open < 0: return parseHtmlName(raw).rgba
  if not raw.endsWith(")"): raise newException(ValueError, "Incomplete CSS color")
  let name = raw[0..<open]
  let body = raw[open+1..^2]
  var channels: seq[string]
  var alpha = 1'f
  if ',' in body:
    channels = body.split(',')
    if channels.len == 4: alpha = component(channels.pop.strip,1)
  else:
    let parts = body.split('/')
    if parts.len > 2: raise newException(ValueError, "Invalid alpha")
    if parts.len == 2: alpha = component(parts[1].strip,1)
    channels = parts[0].splitWhitespace
  if channels.len != 3: raise newException(ValueError, "Expected three channels")
  var c: Color
  case name
  of "rgb", "rgba":
    c = color(component(channels[0].strip,255), component(channels[1].strip,255),
      component(channels[2].strip,255))
  of "hsl", "hsla":
    var hue = channels[0].strip
    hue.removeSuffix("deg")
    let degrees = parseFloat(hue)
    if degrees.classify in {fcNan,fcInf,fcNegInf}: raise newException(ValueError,"Invalid hue")
    let sat = channels[1].strip
    let light = channels[2].strip
    if not sat.endsWith("%") or not light.endsWith("%"):
      raise newException(ValueError,"Expected percentages")
    c = hsl(floorMod(degrees,360.0).float32, number(sat[0..^2],100),number(light[0..^2],100)).color
  else: raise newException(ValueError, "Unsupported CSS function")
  c.a = alpha
  c.rgba

proc edit*(v: var PickerValue, format: ColorFormat, i: int, input: string): bool =
  let text = input.strip
  if text.len == 0: return false
  try:
    if i == 3:
      var percent = text
      percent.removeSuffix("%")
      v.alpha = round(number(percent,100)*255/100).uint8
    else:
      case format
      of HexFormat: v.setRgb(parseHexValue(text,false).color)
      of CssFormat:
        let c = cssColor(text)
        v.setRgb(c.color)
        v.alpha = c.a
      of RgbFormat:
        var c = v.rgb
        let value = round(number(text,255)).uint8
        case i
        of 0: c.r = value
        of 1: c.g = value
        else: c.b = value
        v.setRgb(c.color)
      of HslFormat, HsbFormat:
        var str = text
        str.removeSuffix(if i == 0: "°" else: "%")
        let value = number(str,if i == 0: 360 else: 100)
        if format == HsbFormat:
          var c = v.hsv
          case i
          of 0: c.h = value
          of 1: c.s = value
          else: c.v = value
          v.setHsv(c)
        else:
          var c = v.hsl
          case i
          of 0: c.h = value
          of 1: c.s = value
          else: c.l = value
          v.setRgb(c.color)
          v.hsl = c
          v.hsv.h = c.h
    result = true
  except ValueError:
    result = false
