## Render a small coastal print with Artty and Pixie.
## Run with one argument, the destination PNG.
import std/[os, random]
import pixie
import ../src/artty

proc render(path: string) =
  var rng = initRand(2607)
  let
    sky = parseHtmlHex("#F3DAB2").rgbx
    paper = parseHtmlHex("#FFF3D9").rgbx
    sun = parseHtmlHex("#DA6944").rgbx
    sea = parseHtmlHex("#77A7A2").rgbx
    teal = parseHtmlHex("#466E6C").rgbx
    dark = parseHtmlHex("#284F4E").rgbx
    hill = parseHtmlHex("#617B68").rgbx
    gold = parseHtmlHex("#D3AD6B").rgbx
    shadow = parseHtmlHex("#C8BFA3").rgbx
    img = newCanvas(960,640,sky)
  proc shape(d: string, c: ColorRGBX) = img.fillPath(parsePath(d),c)
  proc line(x,y,u,v: float32, c: ColorRGBX, width: int) =
    img.paintLine(vec2(x,y),vec2(u,v),c,width)

  # Broad overlapping shapes establish the horizon before the smaller marks.
  img.paintLine(vec2(267,161),vec2(267,161),sun,150)
  shape("M0 258 Q60 253 95 265 T181 272 Q218 278 248 277 L325 288 H0Z",shadow)
  shape("M0 265 Q41 262 77 274 T164 281 L212 289 H0Z",hill)
  shape("M0 286 Q240 283 492 285 T960 283 V640 H0Z",sea)
  for i in 0..<950:
    let
      x = rng.rand(959).float32
      y = rng.rand(286..639).float32
      t = (y-285)/355
      length = 2 + rng.rand(7.0).float32 + t*17
      c = if i mod 4 == 0: teal else: parseHtmlHex("#ACCCC0").rgbx
    line(x,y,x+length,y-rng.rand(1.4).float32,c,1+int(t*2))
  for i in 0..<125:
    let
      y = rng.rand(288..511).float32
      spread = (y-280)*0.44
      x = 267'f + rng.rand(-spread..spread)
    line(x,y,x+rng.rand(4..26).float32,y,paper,1+rng.rand(1))
  # A single sail against the reflection.
  shape("M326 344 L326 293 Q317 317 297 341Z",paper)
  shape("M330 302 L346 340 L330 343Z",sun)
  line(327,292,327,347,dark,2)
  shape("M295 346 Q319 349 349 343 L342 351 L305 353Z",dark)
  # Back headland and the stratified cliff in the foreground.
  shape("M960 215 Q927 219 898 233L874 241 853 245 811 259 775 263 747 278 718 287 667 300 619 310 582 322 527 332 481 346 456 357 425 364 404 377 460 380 527 370 586 373 630 359 686 362 720 354 823 361 960 348Z",hill)
  shape("M398 381 L431 362 470 354 481 346 522 341 535 333 576 326 605 316 636 315 669 300 706 291 744 279 778 270 812 253 868 245 960 218 V278 L863 287 820 299 793 304 734 326 692 335 631 350 584 354 523 368 472 370 448 380Z",gold)
  shape("M960 281 L904 295 874 311 827 323 809 336 758 349 704 371 664 377 618 398 604 415 565 432 542 451 493 467 470 492 427 516 405 547 361 580 333 614 277 640 H960Z",dark)
  shape("M960 278 L891 290 852 304 802 319 776 331 744 337 705 355 682 358 655 374 618 383 603 394 576 401 552 420 529 429 509 447 472 456 456 474 423 489 392 522 346 544 330 567 296 584 268 609 218 639 H294 L341 610 370 581 411 558 434 530 480 504 500 481 543 472 578 449 602 442 627 419 667 412 699 394 741 384 776 365 837 354 867 337 918 325 960 319Z",teal)
  shape("M960 282 L872 303 825 324 790 329 752 350 713 358 695 370 654 381 622 397 606 411 567 425 544 445 521 451 503 468 469 477 444 499 417 511 397 533 351 565 382 531 412 505 433 482 468 465 482 449 512 438 537 419 568 407 593 390 622 379 659 359 707 341 751 322 803 310 851 291 909 273 960 259Z",paper)
  # The tapered tower, its shaded face, red band and lantern rail.
  shape("M668 280 L684 173 H709 L723 280 Q701 288 668 280Z",paper)
  shape("M700 174 H709 L723 280 708 283Z",shadow)
  shape("M677 219 L715 218 719 248 673 250Z",sun)
  shape("M704 219 L715 218 719 248 706 249Z",parseHtmlHex("#AC503B").rgbx)
  shape("M676 170 H716 L712 179 682 180Z",dark)
  shape("M684 166 V145 H707 V166Z",gold)
  for x in [684,692,701,708]: line(x.float32,145,x.float32,166,dark,2)
  shape("M679 145 L696 132 713 145Z",dark)
  line(696,130,696,136,dark,2)
  line(677,162,715,162,dark,2)
  for x in [678,686,706,714]: line(x.float32,162,x.float32,170,dark,2)
  shape("M689 203 L690 191 697 190 697 203Z",dark)
  shape("M690 281 L691 267Q695 260 700 267L701 282Z",dark)
  shape("M720 273 V257 L739 246 757 258 V269Z",paper)
  shape("M717 257 L738 241 762 254 757 259 738 250 722 261Z",sun)

  # Short engraved marks follow the slope of the foreground.
  for i in 0..<2300:
    let
      x = rng.rand(959)
      y = rng.rand(285..639)
      pixel = img[x,y]
    if pixel != dark and pixel != teal: continue
    let
      length = rng.rand(4..21).float32
      c = if pixel == dark: hill else: dark
    line(x.float32,y.float32,x.float32+length,y.float32-length*0.43,c,1+rng.rand(1))
  # Gulls and the few high clouds are sparse enough to keep the sky open.
  for (x,y,sz) in [(422,135,9),(451,124,6),(390,151,5),(548,179,5)]:
    let
      a = x.float32
      b = y.float32
      k = sz.float32
    let bird = newPath()
    bird.moveTo(a-k,b-2)
    bird.quadraticCurveTo(a-k/2,b-3,a,b+2)
    bird.quadraticCurveTo(a+k/2,b-4,a+k,b-4)
    img.strokePath(bird,dark,strokeWidth=1.8)
  for (x,y,n) in [(87,110,79),(133,115,50),(357,81,57),(740,107,68),(764,103,40)]:
    line(x.float32,y.float32,(x+n).float32,y.float32,paper,2)
  # Fine paper grain comes last, as it would in a print.
  for pixel in img.data.mitems:
    let shift = rng.rand(-5..5)
    pixel = rgbx(clamp(pixel.r.int+shift,0,255).uint8,
      clamp(pixel.g.int+shift,0,255).uint8,clamp(pixel.b.int+shift,0,255).uint8,255)
  img.reframe(area(-22,-22,1004,684),paper).savePng(path)

when isMainModule:
  if paramCount() != 1: quit("Usage: headland output.png",1)
  render(paramStr(1))
