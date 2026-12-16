# Bar contrast

![The bar over a test wallpaper, stock above and with Bar contrast below](preview.png)

Keeps the bar's text and icons readable over any wallpaper. Each pixel a widget draws is compared with the wallpaper behind it. Where the contrast is under a threshold (3:1 unless you set another) and the other theme text color would do clearly better, the pixel is drawn in that color. Colored icons keep their hue and get darker or lighter until they reach 3:1, or the threshold if it is higher.

It is a bar widget whose only visible part is an icon that shows on hover. It puts a shader on the layer of its bar surface that holds the widgets, so it covers every widget on the bar, built in or added. The wallpaper behind the bar is cut from the current background with ImageMagick into `$XDG_RUNTIME_DIR/omarchy-bar-contrast/` whenever the background, the screen or the bar's position changes. When the bar has its mist up, the shader accounts for it.

## Installing

```bash
omarchy plugin add https://github.com/scrambletoolsdev/omarchy-bar-contrast.git --enable
omarchy bar move io.github.scrambletoolsdev.bar-contrast --section centerBegin --index 0
```

The second command puts the widget just before the indicators in the middle of the bar, where its icon joins their hover reveal.

It needs ImageMagick, which Omarchy installs by default. It makes no network requests. Apart from the wallpaper strips, the only thing it writes is its threshold, through `omarchy bar set`, when you let go of its slider.

## Settings

Two settings go in the widget's entry in `~/.config/omarchy/shell.json`. `threshold` is the contrast ratio below which a pixel is recolored (default 3). Lower it if icons are recolored over parts of the wallpaper you can read them on, and raise it to correct more. `blur` is how far in device pixels the wallpaper is averaged around each pixel (default 2). The bar picks up a change as soon as it is saved.

```bash
omarchy bar set io.github.scrambletoolsdev.bar-contrast threshold 2 --json
```

## Setting the threshold from the bar

When the widget sits just before the indicators, hovering there shows the screen recording icon and the other inactive indicators, with a contrast icon at their left. Click it for a slider from off (1) to 7:1. The bar follows the slider as you drag, and the value is saved to `shell.json` when you let go. Right-click the slider to go back to 3:1. Click anywhere else to close it.

In a section without an indicators widget, the icon shows when you hover its own spot.

## Updating

```bash
omarchy plugin update io.github.scrambletoolsdev.bar-contrast
omarchy restart shell
```

The shell keeps running the plugin code it loaded at startup, so the new version only runs after the restart.

## Editing the shader

The shader is compiled from `contrast.frag` with `qsb` 6.12.1, from the `qt6-shadertools` package. After editing `contrast.frag`, rebuild it with:

```bash
tools/shader.sh build
```

`tools/shader.sh check` rebuilds the shader into `build/` and fails unless the result matches the committed `contrast.frag.qsb` byte for byte. Both commands refuse any other version of `qsb`.

On every push, the Shader workflow runs that check in an Arch Linux container pinned by digest, with `qsb` installed from the Arch Linux Archive snapshot of 2026-12-01. On `main` it then attests the rebuilt file, so you can confirm that your copy of `contrast.frag.qsb` was built from this repository:

```bash
gh attestation verify contrast.frag.qsb --repo scrambletoolsdev/omarchy-bar-contrast
```

## Limits

The shader sees the wallpaper file, not the screen. A window, notification or other layer under the bar is not taken into account, and neither is Hyprland's blur behind a glassy bar.

Video backgrounds are skipped, and the bar keeps its stock colors.

Where the wallpaper gives the text a contrast close to the threshold, part of a glyph can be recolored and the rest left alone. Setting the threshold clearly above or below that contrast stops it.

It finds the widget layer by the shape of the stock bar's surface, and the indicators widget by the hooks the stock indicators use to stay revealed while hovered. If an Omarchy update changes the surface, the bar stays stock. If it changes the indicators, the icon shows on hover over its own spot.

A widget that draws text on a filled shape of its own would have that text compared with the wallpaper instead of the shape. The stock widgets draw no such shapes.

## Turning it off or removing it

```bash
omarchy plugin disable io.github.scrambletoolsdev.bar-contrast
omarchy plugin remove io.github.scrambletoolsdev.bar-contrast
```

Removing it deletes the plugin folder. The wallpaper strips in `$XDG_RUNTIME_DIR/omarchy-bar-contrast/` go away when you log out.

## License

MIT, see [LICENSE](LICENSE).
