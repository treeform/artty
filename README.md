# Artty

Artty is a single-canvas raster paint editor and a Nim painting library. The desktop app uses Silky and Windy, like its siblings [Eddy](https://github.com/treeform/eddy) and [Witty](https://github.com/treeform/witty). The library uses Pixie and can run headless.

![Artty editing a coastal illustration](docs/artty.png)

## Open the studio

On Windows, download the executable from [Releases](https://github.com/treeform/artty/releases). Open it for a blank canvas, drop an image on the window, or pass an image path on the command line. Try the [Headland sample](examples/Headland.png).

**Save** writes a PNG. When you open another format, Save asks where to put the PNG. **Save as** always lets you choose a new path. Images may be up to 4096 × 4096 pixels. The app supports PNG, JPEG, BMP, GIF (first frame), QOI, PPM and WebP input through Pixie.

| Tool | How to use it |
| --- | --- |
| Brush · B | Drag to paint. Set the diameter with the slider or use the bracket keys for one-pixel adjustments. |
| Eraser · E | Drag to remove paint to transparency. It shares the brush diameter, opacity, and hardness. |
| Fill bucket · G | Click a connected region to fill it with the foreground color. |
| Magic wand · W | Click to select connected pixels at tolerance 1. Hold and drag away from the click to include more colors, or back toward it to narrow the match. Hold Shift when starting to add to the selection. |
| Line · L | Left-click to set the first point. Each following left-click draws a straight segment from the last point. Right-click to end the chain, then left-click to start another. |
| Eyedropper · I | Click a pixel to pick its color and return to the brush. |
| Clone · C | Right-click to sample a source. Left-click elsewhere to stamp it, or hold and drag to clone a stroke. Right-click again to sample a different source. Alt-click (Option-click on macOS) also samples. |
| Smudge · S | Drag across an edge to pull and blend its colors. |
| Box select · V | Drag a rectangle. Hold Shift when starting to add the rectangle to a box or wand selection. |
| Drag · M | Select pixels with Box select or Magic wand, then choose the four-arrow Drag tool. Drag inside the outline to move the selected pixels, pull the square corner to resize, or pull the round handle to rotate. |
| Hand · H | Choose the hand in the toolbar and drag to pan the canvas. The selection travels with the view. |

Click the brush size readout beside the slider to open **Brush settings**. Opacity sets stroke strength and hardness sets edge softness. Drag the sliders, or use Tab and the arrow keys for precise values. The bucket has its own **Tol** slider (0–255). The wand shows its live tolerance as you drag, up to 255. Both match four-connected pixels against the clicked color, including alpha. The bucket also respects the active selection.

Box and wand selections share a slowly moving dashed outline. It follows the selected pixels, including the edges of holes, and stays visible when you switch tools. Paint, draw lines, clone, smudge, or erase inside the selection. Press Esc to clear it.

The first move, resize, or rotation lifts the selected pixels off their original spot. They stay floating when you release the mouse or switch to Hand to pan. Moving them away reveals the background beneath each stop. All transforms sample the original selection, including transparent pixels and holes. Rotated edges may soften.

Press **Enter** to place the floating selection or **Esc** to return it to its original spot. During a drag, Esc cancels just that gesture. Undo and Redo step through floating adjustments. Once placed, the whole move is one canvas edit. Starting another selection or switching to a painting tool also places it. Saving writes the visible result and leaves the selection floating.

**Edit → Cut, Copy, Paste** uses the system image clipboard (Ctrl+X/C/V, or Command on macOS). Copy or cut uses the floating pixels, the selected area, or the whole image when there is no selection. A paste uses the same floating selection controls. Large pastes start scaled to fit the canvas.

Opening an image fills the bottom palette with up to 40 colors from its visible pixels. Artwork with 40 or fewer colors keeps every shade. For photos and textured images, Artty picks common colors and distinct accents. Neutrals come first, then hue families from red through pink, each ordered dark to light. The swatches stay in place as you paint.

Click a square in the single-row palette to paint with that color. A check marks the active color, and hovering shows its name or hue family and hex value. In a narrow window, use the arrows or scroll over the palette to reach more colors. **View → Use Standard Colors** brings back the 40 presets in the same hue and shade order. **View → Use Image Colors** restores the extracted swatches. New canvases and fully transparent images start with the standard palette.

Click the **foreground swatch** at the left of the palette to open the color picker. Drag the **Hue** slider, then move across the square for saturation and up for brightness. The **Opacity** slider and percentage field set the foreground color’s alpha. Open **Format** for Hex, RGB, CSS, HSL, or HSB (HSV). CSS accepts hex, named colors, and RGB or HSL functions with optional alpha. Switching formats keeps the same color.

The two swatches at the top show the current color on the left and your draft on the right. Use the eyedropper to sample a canvas pixel into the draft. **Apply** or Enter sets the foreground color. **Cancel** or Esc discards the draft.

[See the color picker](docs/color-picker.png)

The native window title shows Artty and the open image’s path, with the home folder shortened to `~`. A dot beside the canvas dimensions marks unsaved edits. The top strip holds the painting tools and brush settings. Hover over a tool icon to see its name and shortcut in the status bar. File, Edit, Image, and View open command menus. Use the arrow keys to navigate an open menu, Enter to choose, or Escape to dismiss.

Use **Crop Selection** to crop to the selection bounds. Enter also crops a rectangle with the Select tool active. **Canvas size** changes the canvas bounds from the upper left. Expansion and moving a selection expose transparent pixels, shown as a checkerboard. Start a new canvas for a white background.

With any tool, hold Space and drag or use the middle mouse button to pan temporarily.

Scroll over a detail to zoom around the pointer. The **−** and **+** buttons zoom around the center of the view, as do the minus and plus keys. Choose **View → Fit Canvas** or press **0** to recenter the whole image.

Escape cancels a gesture or clears a selection. Ctrl+Z undoes an edit and Ctrl+Shift+Z redoes it. Use Command on macOS.

## Build

Install Nim 2.2.4 or newer and [Nimby](https://github.com/treeform/nimby). In a fresh workspace, run

```sh
git clone https://github.com/treeform/artty.git
nimby create
nimby sync artty/nimby.lock
cd artty
nim c -d:release --outdir:bin src/artty.nim
bin/artty examples/Headland.png
```

The desktop app uses OpenGL. Linux file dialogs use Zenity. The executable embeds its font and icons.

## Embed the editor

Import `artty/[controls, editor, studio]` in a Silky app. Call `sources.addStudioAssets()` when building the host atlas, alongside fonts named `Default`, `Small` and `Heading`.

Create one `newStudio(image)` per document. During the host's UI frame call `studio.drawStudio(sk, window, bounds, interactive, keyboard)` with the panel's logical bounds. Give keyboard ownership to the focused pane. The host can read `studio.editor.composite()` to export all visible pixels, including a floating selection. Call `studio.close()` when the document closes.

## Paint from Nim

Add Artty to a Nimby workspace with `nimby install https://github.com/treeform/artty.git`. Importing the package exposes painting operations without creating a window.

```nim
import artty

let canvas = newCanvas(320, 200)
let coral = rgbx(217, 106, 70, 255)
canvas.paintLine(vec2(40, 145), vec2(262, 58), coral, 18)
let framed = canvas.reframe(area(-12, -12, 344, 224))
framed.savePng("stroke.png")
```

`loadCanvas` reads an image and `image[x, y]` samples a pixel. `paintLine` and `retouch` edit in place. For a clone stroke, pass a pre-stroke image copy and the offset from the destination to the source. `reframe` and `transformArea` return new images. An `Area` contains x, y, width and height in pixels. [Painting API](src/artty/painting.nim) · [Illustrated example](examples/headland.nim)

Use `image.dominantColors()` to get the same sorted swatches in a headless application. It returns an empty sequence for a fully transparent image.

For headless editing, use `connectedRegion` with `fillRegion` or `extractRegion`. Pass a `Region` to `brushSegment` or `retouch` to clip edits. `newBrushStroke` tracks coverage across drag segments, while `BrushTip` holds diameter in pixels and opacity and hardness from 0 to 1. Use `erase = true` with `brushSegment` to remove alpha.

Run the tests with `nim r tests/test_painting.nim`. To capture the studio window without showing it, run `bin/artty examples/Headland.png --screenshot=studio.png`.

Artty is MIT-licensed. Rubik is distributed under the [SIL Open Font License](data/OFL-Rubik.txt).
