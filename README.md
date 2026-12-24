# OmaMotion

Hover over a preset to preview it. Click to apply it to Hyprland.
Right-click the bar icon to fine-tune individual animations in the studio.

Requires Omarchy 4.5 or 4.6 with the Omarchy shell and Lua configuration.

![OmaMotion studio](preview-overlay.png)
![OmaMotion bar picker](preview.png)

## Install

```bash
omarchy plugin add https://github.com/cgaray/omarchy-omamotion.git --enable --yes
```

Open OmaMotion from the application menu or bind it directly:

```lua
o.bind("SUPER + SHIFT + M", "OmaMotion", "omarchy-shell shell toggle io.github.cgaray.omamotion")
```

Remove it with:

```bash
omarchy plugin remove io.github.cgaray.omamotion --yes
```

The plugin does not change Hyprland configuration during removal. Use **Reset
all** first to remove OmaMotion's managed animation block.

## Bar picker

The bar widget provides the Instant, Snappy, Balanced, Smooth, and Playful
presets. Click a preset to apply it. Right-click the widget to open the studio.
Saved custom presets are also available in this menu. With the picker open, the
arrow keys preview presets, Enter applies one and Escape closes the picker.

Balanced restores the defaults of the installed Omarchy version. The other
presets are based on them.

For a manual installation, enable the widget with:

```bash
omarchy plugin enable io.github.cgaray.omamotion right
```

## Editors

Select a setting to see it acted out on a miniature desktop. **Slow motion**
plays it at a fifth of its speed. Each preset card draws its motion as a curve:
the wider the curve, the longer the motion. Hover over a card to play that preset.

Simple mode uses labels such as Window opens, Panel fades out, Fast, and Slide.
Advanced mode exposes every animation leaf, durations in milliseconds, raw style
tokens, and a curve editor beside the preview.

Settings the editor does not offer itself, such as `popin 78%`, `slidefadevert
20%` or the `specialWorkspace` leaf, are kept if the managed block or a preset
contains them. Additional leaves are listed in Advanced mode. Applying a built-in
preset removes them. Styles that Hyprland rejects, which earlier versions of
OmaMotion offered, are replaced with the closest accepted one. Curve control points accept `y` from -1 to 2, as Hyprland does.

If animations are turned off in Hyprland, the studio and picker say so and offer
**Enable animations**. This runs `omarchy toggle animations on`, which also lifts
the toggle's hold on blur and shadows.

The preview follows Hyprland's rules for each style, so an opening window uses
its size, opacity and neighbour animations together. It is still an
approximation of the compositor. While animations are turned off, the preview
stays still until you press **Replay**.

## Custom Presets

Use **Save preset** in the studio. A preset contains the current
animation state and curve library. The bar picker previews and applies saved
presets. Applying one keeps your other curves; where both have a curve of the
same name, the preset's is used. Saving under a name that is already in use asks you to save again
before replacing that preset. If the preset file has changed since the studio
read it, nothing is saved and the list is reloaded.

Saved presets appear beside the built-in ones in the studio. Hover over one to
rename or delete it.

Presets are stored as validated JSON in:

```text
~/.config/omarchy/omamotion-presets.json
```

The studio and bar read earlier preset locations until your first save copies
the library outside the plugin directory. This keeps the studio open while saving.

The file is limited to 32 presets and 64 KiB. Presets contain data only; they
cannot contain commands or executable hooks.

## Configuration

OmaMotion owns one fenced block at the end of:

```text
~/.config/hypr/looknfeel.lua
```

Only the content between these markers is rewritten:

```lua
-- >>> omamotion managed block >>>
-- <<< omamotion managed block <<<
```

Content outside the block is preserved. Reset removes the block. State reading
uses a literal parser and does not evaluate the user's Lua configuration.

The studio and picker read the file when opened. If the file has changed
when OmaMotion stages a save, use **Reload** or reopen the editor to load the
newer version. The edit that could not be saved is discarded.
OmaMotion refuses broken markers, unsupported managed settings, symlinks,
non-regular files, files that are not plain UTF-8 and configurations over 1 MiB.

**Reset all** removes the managed block. **Restore backup** replaces the
**entire file**, including unrelated edits, with the snapshot from the
previous save at `~/.config/hypr/looknfeel.lua.omamotion.bak`. It lists the
lines that will change before you confirm, and stops if the file changes or appears
in the meantime. The replaced file becomes the new
backup, so restoring again undoes it.

The launcher entry is `~/.local/share/applications/omamotion.desktop`.
The plugin marks its entry with `X-OmaMotion-Managed=true`.

## Development

Run from this checkout on Omarchy. The last command requires a running shell
and discovers the checkout only if installed in the plugins directory.

```bash
node tests/preset-store.test.js
node tests/config-writer.test.js
omarchy plugin validate "$PWD"
qmllint -I "$OMARCHY_PATH/shell" "$PWD"/*.qml
omarchy-shell shell rescanPlugins && omarchy plugin list --json
```

## License

MIT. See [LICENSE](LICENSE).
