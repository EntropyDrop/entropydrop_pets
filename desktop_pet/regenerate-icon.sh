#!/usr/bin/env bash
# Optional. Rebuild the bundled paw icon after editing its pixel pattern.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ICONSET_DIR="$STAGE/AppIcon.iconset"
mkdir "$ICONSET_DIR"
python3 - "$ICONSET_DIR" <<'PY'
import sys, os
from PIL import Image, ImageDraw

out_dir = sys.argv[1]
size = 512
img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
draw = ImageDraw.Draw(img)

# Rounded studio teal squircle background matching the EntropyDrop Pets theme
pad = 24
radius = 112
draw.rounded_rectangle([pad, pad, size - pad, size - pad], radius=radius, fill=(10, 108, 110, 255))
draw.rounded_rectangle([pad + 8, pad + 8, size - pad - 8, size - pad - 8], radius=radius - 8, fill=(22, 152, 150, 255))

# Diagonal accent band
band = Image.new("RGBA", (size, size), (0, 0, 0, 0))
bd = ImageDraw.Draw(band)
bd.polygon([(0, 290), (size, 225), (size, size), (0, size)], fill=(6, 126, 128, 255))
mask = Image.new("L", (size, size), 0)
ImageDraw.Draw(mask).rounded_rectangle([pad + 8, pad + 8, size - pad - 8, size - pad - 8], radius=radius - 8, fill=255)
img.paste(band, (0, 0), mask)

# Crisp pixel-art paw icon centered in soft aqua-cream
paw_grid = [
    "....PP....PP....",
    "...PPPP..PPPP...",
    "...PPPP..PPPP...",
    ".PP.PP....PP.PP.",
    "PPPP........PPPP",
    "PPPP..PPPP..PPPP",
    ".PP.PPPPPPPP.PP.",
    "....PPPPPPPP....",
    "...PPPPPPPPPP...",
    "...PPPPPPPPPP...",
    "...PPPPPPPPPP...",
    "....PPP..PPP....",
]
cell = 20
ox = (size - len(paw_grid[0]) * cell) // 2
oy = (size - len(paw_grid) * cell) // 2 + 12
for r, row in enumerate(paw_grid):
    for c, ch in enumerate(row):
        if ch == "P":
            x0, y0 = ox + c * cell, oy + r * cell
            draw.rectangle([x0, y0 + 6, x0 + cell - 1, y0 + cell + 5], fill=(4, 52, 54, 110))
            draw.rectangle([x0, y0, x0 + cell - 1, y0 + cell - 1], fill=(235, 252, 248, 255))

for s in [16, 32, 128, 256, 512]:
    img.resize((s, s), Image.Resampling.LANCZOS).save(os.path.join(out_dir, f"icon_{s}x{s}.png"))
    if s <= 256:
        img.resize((s * 2, s * 2), Image.Resampling.LANCZOS).save(os.path.join(out_dir, f"icon_{s}x{s}@2x.png"))
PY

iconutil -c icns "$ICONSET_DIR" -o "$STAGE/AppIcon.icns"

cp "$STAGE/AppIcon.icns" "$SCRIPT_DIR/macos/AppIcon.icns"
