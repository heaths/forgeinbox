# AGENTS.md

Design assets and their exports. Inherits the root [AGENTS.md](../AGENTS.md).

## App icon renders

- Render `ForgeInbox/AppIcon.icon` with Icon Composer's `ictool` (sandbox off; it crashes inside):
  `"$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" X.icon --export-image --output-file X.png --platform macOS --rendition Default --width 1024 --height 1024 --scale 1`
- For variants, edit `icon.json` in a scratch copy only: `"hidden": true` on a layer, `"fill": {"solid": "srgb:r,g,b,a"}`.
- `Design/icon.png` (README, shown at native size): default render, `magick X.png -filter Lanczos -resize 128x128 -depth 8 -strip PNG32:Design/icon.png`.

## GitHub OAuth app logo

Never commit it. Transparent anvil and sparks, 512×512, full canvas (untrimmed).

1. Hide `1-background`; render with fill `srgb:0,0,0,1` (`black.png`) and `srgb:1,1,1,1` (`white.png`).
2. Mask out the squircle's glass rim (pad so the canvas edge erodes):
   `magick black.png -alpha extract -bordercolor black -border 100 -morphology Erode Disk:60 -blur 0x10 -shave 100 inner.png`
3. Difference matte, un-premultiply, combine:

   ```bash
   magick white.png black.png inner.png -alpha off -fx '(1-((u[0].r-u[1].r)+(u[0].g-u[1].g)+(u[0].b-u[1].b))/3)*u[2].r' -alpha off -colorspace gray a.png
   magick black.png a.png -alpha off -fx 'u[1].r>0.004 ? u[0]/u[1].r : 0' -alpha off rgb.png
   magick rgb.png a.png -compose CopyOpacity -composite -resize 512x512 -depth 8 -strip PNG32:logo.png
   ```

4. Badge background color: the default render's mid background, `magick X.png -format '%[hex:p{100,512}]' info:` (currently `#2D56AE`). The anvil is ~86% opaque, so it depends on this color.

In `-fx`, index images as `u[n]`; avoid `minus`/`divide` compose operators (operand order is easy to invert).
