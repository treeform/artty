## Foreground color dialog. The draft is committed by the caller on Apply.
import std/[math, strutils]
import pixie, silky
import controls

type
  Channel = enum Hue, Saturation, Value, Red, Green, Blue, Hex
  DragPart = enum NoDrag, HueRing, ShadeSquare
  ColorPicker* = object
    hsv: ColorHSV
    color*: ColorRGBX
    fields: array[Channel,string]
    invalid: set[Channel]
    drag: DragPart
  PickerAction* = enum Picking, ApplyColor, CancelColor

const
  FieldIds = ["artty.h","artty.s","artty.v","artty.r","artty.g","artty.b","artty.hex"]
  Captions = ["H°","S%","V%","R","G","B","Hex"]
  Limits = [360,100,100,255,255,255,0]

proc readRgb(p: var ColorPicker, c: ColorRGBX) =
  let previous = p.hsv
  p.color = c
  p.hsv = c.color.hsv
  # Hue is undefined on gray, and both hue and saturation are undefined at black.
  if p.hsv.s == 0: p.hsv.h = previous.h
  if p.hsv.v == 0: p.hsv.s = previous.s

proc syncFields(p: var ColorPicker, exceptIndex = -1) =
  let values = [$round(p.hsv.h).int, $round(p.hsv.s).int, $round(p.hsv.v).int,
    $p.color.r, $p.color.g, $p.color.b, p.color.color.toHtmlHex]
  for ch in Channel:
    if ch.ord == exceptIndex or ch in p.invalid: continue
    let value = values[ch.ord]
    p.fields[ch] = value
    let id = FieldIds[ch.ord]
    if id in textBoxStates and not textBoxStates[id].sameText(value):
      textBoxStates[id].setText(value, preserveSelection=true)

proc newColorPicker*(current: ColorRGBX): ColorPicker =
  let c = current.rgba
  result.readRgb(rgbx(c.r,c.g,c.b,255))
  result.syncFields()

proc clearPickerFields*() =
  for id in FieldIds: textBoxStates.del(id)

proc editField(p: var ColorPicker, ch: Channel) =
  var text = p.fields[ch].strip
  if ch == Hex:
    text.removePrefix("#")
    if text.len != 6 or text.find(AllChars-HexDigits) >= 0:
      p.invalid.incl(ch)
      return
    p.readRgb(parseHtmlHex("#" & text).rgbx)
  else:
    if text.len notin 1..3 or text.find(AllChars-Digits) >= 0:
      p.invalid.incl(ch)
      return
    let n = parseInt(text)
    if n > Limits[ch.ord]:
      p.invalid.incl(ch)
      return
    if ch in {Hue,Saturation,Value}:
      case ch
      of Hue: p.hsv.h = (n mod 360).float32
      of Saturation: p.hsv.s = n.float32
      else: p.hsv.v = n.float32
      p.color = p.hsv.color.rgbx
    else:
      var c = p.color
      case ch
      of Red: c.r = n.uint8
      of Green: c.g = n.uint8
      else: c.b = n.uint8
      p.readRgb(c)
  p.invalid.excl(ch)
  p.syncFields(ch.ord)

proc quad(sk: Silky, a,b,c,d: Vec2, ca,cb,cc,cd: ColorRGBX) =
  let tile = sk.atlas.entries[WhiteTileKey]
  let uv = vec2(tile.x.float32+1, tile.y.float32+1)
  sk.drawTriangle([a,b,c],[uv,uv,uv],[ca,cb,cc])
  sk.drawTriangle([c,d,a],[uv,uv,uv],[cc,cd,ca])

proc hueDirection(h: float32): Vec2 =
  let angle = degToRad(h)
  vec2(sin(angle), -cos(angle))

proc wheel(p: var ColorPicker, sk: Silky, w: Window, center: Vec2, radius: float32) =
  let
    inner = radius * 0.81'f
    half = floor(inner * 0.66'f)
    square = rect(center-vec2(half), vec2(half*2))
    delta = sk.mousePos - center
    distance = delta.length
    onRing = distance >= inner and distance <= radius
    onSquare = sk.mousePos.overlaps(square)
  if onRing or onSquare or p.drag != NoDrag: sk.cursor = Cursor(kind: CrosshairCursor)
  if sk.buttonPressed[MouseLeft]:
    p.drag = if onRing: HueRing elif onSquare: ShadeSquare else: NoDrag
  if p.drag != NoDrag or (onRing and w.scrollDelta.y != 0):
    let before = p.hsv
    case p.drag
    of HueRing:
      if distance > 0.1: p.hsv.h = (radToDeg(arctan2(delta.x, -delta.y)) + 360) mod 360
    of ShadeSquare:
      p.hsv.s = 100 * clamp((sk.mousePos.x-square.x)/square.w,0'f,1'f)
      p.hsv.v = 100 * clamp(1-(sk.mousePos.y-square.y)/square.h,0'f,1'f)
    of NoDrag:
      p.hsv.h = floorMod(p.hsv.h + w.scrollDelta.y, 360'f)
    if before != p.hsv or p.invalid != {}:
      p.color = p.hsv.color.rgbx
      p.invalid = {}
      p.syncFields()
      sk.requestFrame()
  if not w.buttonDown[MouseLeft]: p.drag = NoDrag

  const segments = 96
  let feather = 0.5'f/sk.uiScale
  let clear = rgbx(0,0,0,0)
  var prevDir = hueDirection(0)
  var prevColor = hsv(0,100,100).color.rgbx
  for i in 1..segments:
    let h = i.float32 * 360 / segments
    let dir = hueDirection(h)
    let c = hsv(h,100,100).color.rgbx
    template band(outer, inside: float32, a,b,c,d: ColorRGBX) =
      sk.quad(center+prevDir*outer,center+dir*outer,center+dir*inside,center+prevDir*inside,a,b,c,d)
    band(radius+feather,radius-feather,clear,clear,c,prevColor)
    band(radius-feather,inner+feather,prevColor,c,c,prevColor)
    band(inner+feather,inner-feather,prevColor,c,clear,clear)
    prevDir = dir
    prevColor = c
  let
    a = square.xy
    b = a+vec2(square.w,0)
    c = a+square.wh
    d = a+vec2(0,square.h)
    hue = hsv(p.hsv.h,100,100).color.rgbx
    white = rgbx(255,255,255,255)
    black = rgbx(0,0,0,255)
  sk.quad(a,b,c,d,white,hue,hue,white)
  sk.quad(a,b,c,d,clear,clear,black,black)
  sk.brushRing(center + hueDirection(p.hsv.h)*((radius+inner)/2), 5)
  sk.brushRing(a+vec2(square.w*p.hsv.s/100,square.h*(1-p.hsv.v/100)), 4)

proc channelField(p: var ColorPicker, sk: Silky, w: Window, ch: Channel, r: Rect) =
  let id = FieldIds[ch.ord]
  sk.label(rect(r.x,r.y-15,r.w,15),Captions[ch.ord],Muted,"Small")
  let previous = p.fields[ch]
  sk.at = r.xy
  let oldPadding = sk.theme.padding
  sk.theme.padding = clamp(floor((r.h-sk.atlas.fonts[sk.textStyle].lineHeight)/2).int,0,4)
  sk.textBox(w,id,p.fields[ch],r.w,r.h,false,singleLine=true,centerVertically=true)
  sk.theme.padding = oldPadding
  if p.fields[ch] != previous:
    p.editField(ch)
    sk.requestFrame()
  sk.outline(r, if ch in p.invalid: Orange elif textBoxStates[id].focused: Forest else: Edge)

proc previewChip(sk: Silky, r: Rect, c: ColorRGBX, label: string) =
  sk.drawRect(r.xy,r.wh,c)
  sk.outline(r,Edge)
  let ink = if 299*c.r.int+587*c.g.int+114*c.b.int >= 125000: rgbx(8,11,14,255) else: rgbx(255,255,255,255)
  sk.label(r,label,ink,"Small",CenterAlign)

proc drawColorPicker*(p: var ColorPicker, sk: Silky, w: Window, current: ColorRGBX): PickerAction =
  let
    size = min(vec2(480,302), sk.size-vec2(8))
    panel = rect(sk.pos + floor((sk.size-size)/2),size)
    pad = min(18'f, floor(size.x*0.04'f))
    left = panel.x+pad
    right = panel.x+panel.w-pad
    contentTop = panel.y+43
    footer = panel.y+panel.h-50
    bodyHeight = max(1'f, footer-contentTop-8)
    diameter = min(198'f,min(floor((right-left-14)*0.47'f),bodyHeight))
    center = floor(vec2(left+diameter/2,contentTop+bodyHeight/2))
    fieldX = left+diameter+14
    fieldWidth = (right-fieldX-8)/3
    step = min(68'f, bodyHeight/2.75'f)
    inputH = clamp(step-34,16'f,28'f)
    fieldTop = floor(contentTop+(bodyHeight-(2*step+15+inputH))/2)
  sk.drawRect(sk.pos,sk.size,rgbx(12,15,20,100))
  sk.box(rect(panel.xy-vec2(1),panel.wh+vec2(2)),Edge)
  sk.box(panel,Paper)
  sk.label(rect(left,panel.y+4,right-left,34),"Foreground color",Ink,"Heading")
  sk.drawRect(vec2(panel.x,panel.y+39),vec2(panel.w,1),Edge)
  for group, title in ["HSV","RGB"]:
    let top = fieldTop + group.float32*step
    sk.label(rect(fieldX,top,right-fieldX,17),title,Ink)
    for col in 0..2:
      let ch = Channel(group*3+col)
      p.channelField(sk,w,ch,rect(fieldX+col.float32*(fieldWidth+4),top+32,fieldWidth,inputH))
  p.channelField(sk,w,Hex,rect(fieldX,fieldTop+2*step+15,right-fieldX,inputH))
  if w.buttonPressed[KeyTab]:
    let backwards = w.buttonDown[KeyLeftShift] or w.buttonDown[KeyRightShift]
    var index = if backwards: 0 else: -1
    for i,id in FieldIds:
      if textBoxStates[id].focused: index = i
    let id = FieldIds[(index + (if backwards: FieldIds.len-1 else: 1)) mod FieldIds.len]
    textBoxStates[id].focus(sk,w,id)
    textBoxStates[id].selectAll()
  p.wheel(sk,w,center,max(1'f,diameter/2))

  sk.drawRect(vec2(panel.x,footer),vec2(panel.w,1),Edge)
  let
    buttonW = min(74'f, floor((right-left)*0.21'f))
    apply = rect(right-buttonW,footer+9,buttonW,31)
    cancel = rect(apply.x-buttonW-6,apply.y,buttonW,31)
    chipW = min(62'f, floor((cancel.x-left-10)/2))
    original = current.rgba
  sk.previewChip(rect(left,apply.y,chipW,31),rgbx(original.r,original.g,original.b,255),"Current")
  sk.previewChip(rect(left+chipW,apply.y,chipW,31),p.color,"New")
  for ch in p.invalid:
    let message = if ch == Hex: "Enter six hex digits" else: Captions[ch.ord] & " must be 0–" & $Limits[ch.ord]
    sk.label(rect(left+126,panel.y+4,right-left-126,34),message,Orange,"Small",RightAlign)
    break
  if sk.button(cancel,"Cancel") or w.buttonPressed[KeyEscape]: return CancelColor
  let valid = p.invalid == {}
  if sk.button(apply,"Apply",Primary,enabled=valid) or (valid and w.buttonPressed[KeyEnter]): return ApplyColor
  Picking
