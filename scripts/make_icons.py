#!/usr/bin/env python3
"""Regenerate the Android TV launcher icons + banner from assets/icon.jpg.

Usage:  python3 scripts/make_icons.py        (requires Pillow: pip install pillow)

Outputs into tv/res/ (full-bleed style, matching the previous icons):
- mipmap-*/ic_launcher_foreground.png  adaptive-icon foreground (108dp)
- mipmap-*/ic_launcher_round.png       round launcher icon (48dp)
- mipmap-*/ic_launcher.png             legacy square icon (48dp) — REQUIRED for
                                       Android 7 / API 24-25 launchers, which
                                       cannot use mipmap-anydpi-v26 adaptive icons
- drawable/tv_banner.png               320x180 leanback banner (center crop)
"""
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets" / "icon.jpg"
RES = ROOT / "tv" / "res"

# 108dp adaptive foreground canvas per density.
FG = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}
# 48dp launcher icon per density (legacy square + round).
LEGACY = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}

def main() -> None:
    if not SRC.exists():
        raise SystemExit(f"missing {SRC}")
    src = Image.open(SRC).convert("RGB")
    rs = Image.Resampling.LANCZOS

    for dpi, d in FG.items():
        out = RES / f"mipmap-{dpi}"
        out.mkdir(parents=True, exist_ok=True)
        src.resize((d, d), rs).save(out / "ic_launcher_foreground.png")

    for dpi, d in LEGACY.items():
        out = RES / f"mipmap-{dpi}"
        out.mkdir(parents=True, exist_ok=True)
        # Legacy launchers (Android 7) mask round icons to a circle themselves.
        square = src.resize((d, d), rs)
        square.save(out / "ic_launcher.png")
        square.save(out / "ic_launcher_round.png")

    # Leanback banner: 320x180 center band of the square artwork.
    w, h = src.size
    band_h = round(w * 180 / 320)
    top = (h - band_h) // 2
    band = src.crop((0, top, w, top + band_h))
    (RES / "drawable").mkdir(parents=True, exist_ok=True)
    band.resize((320, 180), rs).save(RES / "drawable" / "tv_banner.png")
    (RES / "drawable-xhdpi").mkdir(parents=True, exist_ok=True)
    band.resize((640, 360), rs).save(RES / "drawable-xhdpi" / "tv_banner.png")
    print(f"icons regenerated from {SRC} -> {RES}")

if __name__ == "__main__":
    main()
