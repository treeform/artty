## Native foreground color dialog. All controls edit the same draft.
import std/math
import pixie, silky
import controls, pickervalue
from editor import Eyedropper
export pickervalue

type
  DragPart = enum NoDrag, ShadeSquare, HueTrack, AlphaTrack
  ColorPicker* = object
    value*: PickerValue
    format*: ColorFormat
    fields: array[4,string]
    invalid: set[0..3]
    drag: DragPart
    menuOpen, formatFocus: bool
    menuIndex: int
  PickerAction* = enum Picking, ApplyColor, CancelColor, SampleColor

const FieldIds = ["artty.channel1","artty.channel2","artty.channel3","artty.alpha"]
const WhiteInk = rgbx(255,255,255,255)
const Clear = rgbx(0,0,0,0)

proc syncFields(p: var ColorPicker, exceptIndex = -1) =
  let values = p.value.fieldValues(p.format)
  for i,id in FieldIds:
    if i == exceptIndex or i in p.invalid: continue
    p.fields[i] = values[i]
    if id in textBoxStates and not textBoxStates[id].sameText(values[i]):
      textBoxStates[id].setText(values[i],preserveSelection=true)

proc newColorPicker*(v: PickerValue, format: ColorFormat): ColorPicker =
  result.value = v
  result.format = format
  result.syncFields()

proc clearPickerFields*() =
  for id in FieldIds: textBoxStates.del(id)

proc sample*(p: var ColorPicker, c: ColorRGBX) =
  p.value = readColor(c)
  p.invalid = {}
  p.syncFields()

proc gradient(sk: Silky, r: Rect, tl,tr,br,bl: ColorRGBX) =
  let
    tile = sk.atlas.entries[WhiteTileKey]
    uv = vec2(tile.x.float32+1,tile.y.float32+1)
    a = r.xy
    b = a + vec2(r.w,0)
    c = a + r.wh
    d = a + vec2(0,r.h)
  sk.drawTriangle([a,b,c],[uv,uv,uv],[tl,tr,br])
  sk.drawTriangle([c,d,a],[uv,uv,uv],[br,bl,tl])

proc checker*(sk: Silky, r: Rect) =
  const cell = 5
  sk.drawRect(r.xy,r.wh,rgbx(146,155,165,255))
  for y in countup(0,ceil(r.h).int-1,cell):
    for x in countup((y div cell mod 2)*cell,ceil(r.w).int-1,2*cell):
      sk.drawRect(r.xy+vec2(x.float32,y.float32),
        min(vec2(cell.float32),r.wh-vec2(x.float32,y.float32)),rgbx(205,212,219,255))

proc field(p: var ColorPicker, sk: Silky, w: Window, i: int, r: Rect, active: bool) =
  let id = FieldIds[i]
  let previous = p.fields[i]
  if active:
    sk.at = r.xy
    let padding = sk.theme.padding
    sk.theme.padding = 3
    sk.textBox(w,id,p.fields[i],r.w,r.h,false,singleLine=true,centerVertically=true)
    sk.theme.padding = padding
    if p.fields[i] != previous:
      if p.value.edit(p.format,i,p.fields[i]):
        p.invalid.excl(i)
        p.syncFields(i)
      else:
        p.invalid.incl(i)
      sk.requestFrame()
  else:
    sk.drawRect(r.xy,r.wh,Wash)
    sk.label(rect(r.x+3,r.y,r.w-6,r.h),p.fields[i])
  sk.outline(r,if i in p.invalid: Orange
    elif active and id in textBoxStates and textBoxStates[id].focused: Forest else: Edge)

proc visualControls(p: var ColorPicker, sk: Silky, w: Window, shade,hue,alpha: Rect, active: bool) =
  let pos = sk.mousePos
  let
    overHue = pos.overlaps(rect(hue.x-3,hue.y-5,hue.w+6,hue.h+10))
    overAlpha = pos.overlaps(rect(alpha.x-3,alpha.y-4,alpha.w+6,alpha.h+8))
  if active:
    if pos.overlaps(shade) or overHue or overAlpha: sk.cursor = Cursor(kind: CrosshairCursor)
    if sk.buttonPressed[MouseLeft]:
      p.drag = if pos.overlaps(shade): ShadeSquare elif overHue: HueTrack elif overAlpha: AlphaTrack else: NoDrag
    var c = p.value.hsv
    case p.drag
    of ShadeSquare:
      c.s = 100 * clamp((pos.x-shade.x)/shade.w,0'f,1'f)
      c.v = 100 * clamp(1-(pos.y-shade.y)/shade.h,0'f,1'f)
    of HueTrack: c.h = 360 * clamp((pos.x-hue.x)/hue.w,0'f,1'f)
    of AlphaTrack: p.value.alpha = round(255 * clamp((pos.x-alpha.x)/alpha.w,0'f,1'f)).uint8
    of NoDrag:
      if overHue and w.scrollDelta.y != 0: c.h = floorMod(c.h+w.scrollDelta.y,360'f)
    if p.drag != NoDrag or c != p.value.hsv:
      if c != p.value.hsv: p.value.setHsv(c)
      p.invalid = {}
      p.syncFields()
      sk.requestFrame()
  if not w.buttonDown[MouseLeft]: p.drag = NoDrag

  let
    hsv = p.value.hsv
    pure = chroma.hsv(hsv.h,100,100).color.rgbx
    black = rgbx(0,0,0,255)
    opaque = p.value.rgb.color.rgbx
  sk.gradient(shade,WhiteInk,pure,pure,WhiteInk)
  sk.gradient(shade,Clear,Clear,black,black)
  sk.outline(shade,Edge)
  sk.brushRing(shade.xy+vec2(shade.w*hsv.s/100,shade.h*(1-hsv.v/100)),6)
  for step in 0..<6:
    let start = chroma.hsv(float32(step*60),100,100).color.rgbx
    let stop = chroma.hsv(float32((step+1)*60),100,100).color.rgbx
    sk.gradient(rect(hue.x+hue.w*step.float32/6,hue.y,hue.w/6,hue.h), start,stop,stop,start)
  sk.checker(alpha)
  sk.gradient(alpha,Clear,opaque,opaque,Clear)
  for (track,position) in [(hue,hsv.h/360),(alpha,p.value.alpha.float32/255)]:
    let x = round(track.x+track.w*position)
    sk.drawRect(vec2(x-3,track.y-2),vec2(6,track.h+4),Paper)
    sk.outline(rect(x-2,track.y-1,4,track.h+2),WhiteInk)

proc formatMenu(p: var ColorPicker, sk: Silky, w: Window, anchor: Rect) =
  let height = 25'f
  let menu = rect(anchor.x,anchor.y-height*5-6,94,height*5+4)
  sk.box(rect(menu.xy-vec2(1),menu.wh+vec2(2)),Edge)
  sk.box(menu,Paper)
  var choice = -1
  for format in ColorFormat:
    let row = rect(menu.x+2,menu.y+2+format.ord.float32*height,menu.w-4,height)
    let hover = sk.mousePos.overlaps(row)
    if hover or format.ord == p.menuIndex: sk.box(row,if hover: Wash else: Mint)
    if format == p.format: sk.drawImage("artty.selected-color",row.xy+vec2(4,4),Forest)
    sk.label(rect(row.x+25,row.y,row.w-25,row.h),$format)
    if hover:
      sk.cursor = Cursor(kind: PointerCursor)
      if sk.buttonPressed[MouseLeft]: choice = format.ord
  if w.buttonPressed[KeyDown]: p.menuIndex = (p.menuIndex+1) mod 5
  if w.buttonPressed[KeyUp]: p.menuIndex = (p.menuIndex+4) mod 5
  if w.buttonPressed[KeyEnter]: choice = p.menuIndex
  if choice >= 0:
    p.format = ColorFormat(choice)
    p.invalid = {}
    p.syncFields()
  if choice >= 0 or w.buttonPressed[KeyEscape] or sk.buttonPressed[MouseLeft]:
    p.menuOpen = false
    sk.requestFrame()

proc drawColorPicker*(p: var ColorPicker, sk: Silky, w: Window, current: ColorRGBX): PickerAction =
  let
    width = min(308'f,sk.size.x-8)
    side = max(1'f,min(width-28,sk.size.y-201))
    size = vec2(width,side+193)
    panel = rect(sk.pos+floor((sk.size-size)/2),size)
    left = panel.x+14
    right = panel.x+width-14
    shade = rect(floor(panel.x+(width-side)/2),panel.y+38,side,side)
    below = shade.y+side
    hue = rect(left+52,below+11,right-left-57,11)
    alpha = rect(hue.x,below+37,hue.w-51,11)
    alphaInput = rect(right-44,below+30,34,25)
    selector = rect(left,below+78,65,28)
    fieldX = left+73
    count = p.format.channelCount
    channelW = (right-fieldX-(count-1).float32*4)/count.float32
    footer = below+115
    active = not p.menuOpen
  sk.drawRect(sk.pos,sk.size,rgbx(12,15,20,100))
  sk.box(rect(panel.xy-vec2(1),panel.wh+vec2(2)),Edge)
  sk.box(panel,Paper)
  sk.label(rect(left,panel.y+3,width-90,30),"Foreground color",Ink,"Heading")
  let pair = rect(right-48,panel.y+9,48,18)
  sk.checker(pair)
  sk.drawRect(pair.xy,vec2(24,18),current)
  sk.drawRect(pair.xy+vec2(24,0),vec2(24,18),p.value.color)
  sk.outline(pair,Edge)
  sk.drawRect(pair.xy+vec2(23,0),vec2(1,18),Paper)
  sk.label(rect(left,below+4,46,24),"Hue",Muted,"Small")
  sk.label(rect(left,below+30,50,25),"Opacity",Muted,"Small")
  p.visualControls(sk,w,shade,hue,alpha,active)
  p.field(sk,w,3,alphaInput,active)
  sk.label(rect(right-10,alphaInput.y,13,25),"%",Muted,"Small")
  sk.label(rect(left,below+59,65,18),"Format",Muted,"Small")
  let select = sk.button(selector,"",active=active)
  sk.label(rect(left+7,selector.y,42,selector.h),$p.format)
  sk.drawImage("artty.chevron",vec2(left+45,selector.y+6),Muted)
  for i in 0..<count:
    let r = rect(fieldX+i.float32*(channelW+4),selector.y,channelW,selector.h)
    sk.label(rect(r.x,below+59,r.w,18),p.format.channelLabel(i),Muted,"Small")
    p.field(sk,w,i,r,active)
  sk.drawRect(vec2(panel.x,footer),vec2(width,1),Edge)
  let
    dropper = rect(left,footer+6,30,28)
    cancel = rect(right-143,footer+6,68,28)
    apply = rect(right-69,footer+6,69,28)
  let sample = sk.button(dropper,"",active=active)
  sk.drawImage("artty." & $Eyedropper,dropper.xy+vec2(6,5),Ink)
  let cancelClick = sk.button(cancel,"Cancel",active=active)
  let applyClick = sk.button(apply,"Apply",Primary,enabled=p.invalid=={},active=active)
  if p.invalid != {}:
    sk.label(rect(dropper.x+35,dropper.y,cancel.x-dropper.x-38,28),"Invalid value",Orange,"Small")
  if not active:
    p.formatMenu(sk,w,selector)
    return Picking
  if sk.buttonPressed[MouseLeft]: p.formatFocus = select
  if w.buttonPressed[KeyTab]:
    let sequence = if count == 1: @[-1,0,3] else: @[-1,0,1,2,3]
    var at = if p.formatFocus: 0 else: -1
    for j,i in sequence:
      if i >= 0 and FieldIds[i] in textBoxStates and textBoxStates[FieldIds[i]].focused: at = j
    let backward = w.buttonDown[KeyLeftShift] or w.buttonDown[KeyRightShift]
    let next = sequence[floorMod(at+(if backward: -1 else: 1),sequence.len)]
    p.formatFocus = next < 0
    if next >= 0:
      let id = FieldIds[next]
      textBoxStates[id].focus(sk,w,id)
      textBoxStates[id].selectAll()
    else: clearPickerFields()
  if p.formatFocus: sk.outline(selector,Forest)
  if select or (p.formatFocus and (w.buttonPressed[KeyEnter] or w.buttonPressed[KeyDown] or w.buttonPressed[KeySpace])):
    p.menuOpen = true
    p.menuIndex = p.format.ord
    clearPickerFields()
    sk.requestFrame()
    return Picking
  if sample: return SampleColor
  if cancelClick or w.buttonPressed[KeyEscape]: return CancelColor
  if applyClick or (p.invalid == {} and w.buttonPressed[KeyEnter]): return ApplyColor
  Picking
