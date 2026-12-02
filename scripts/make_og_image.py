#!/usr/bin/env python3
"""Generate og-image.png (1200x600) — the custom social preview GitHub shows
when the repo link is shared (X, Slack, Discord, Reddit).

Composes the app icon, the pitch text and a scaled flyout screenshot on a
dark card matching the app's appearance. Run from the repo root or anywhere:

    python3 scripts/make_og_image.py
"""
import pathlib

from PIL import Image, ImageDraw, ImageFont

ROOT = pathlib.Path(__file__).resolve().parent.parent
ICON = ROOT / "Resources" / "AppIcon.png"
SHOT = ROOT / "screenshots" / "screenshot-flyout.png"
OUT = ROOT / "og-image.png"

W, H = 1200, 600

BG = (14, 14, 16, 255)
TITLE = (245, 245, 247, 255)
SUB = (199, 199, 204, 255)
MUTED = (142, 142, 147, 255)
FAINT = (110, 110, 115, 255)

FONT = "/System/Library/Fonts"


def font(name: str, size: int, index: int = 0) -> ImageFont.FreeTypeFont:
    path = pathlib.Path(FONT) / name
    if not path.exists():  # non-macOS dev machine: fall back to any TTF
        for candidate in ("Helvetica.ttc", "Arial.ttf"):
            alt = pathlib.Path(FONT) / candidate
            if alt.exists():
                path = alt
                break
    try:
        return ImageFont.truetype(str(path), size, index=index)
    except OSError:
        return ImageFont.truetype("Helvetica.ttc", size, index=0)


def main() -> None:
    canvas = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(canvas)

    # Flyout screenshot on the right, scaled to the card height.
    shot = Image.open(SHOT).convert("RGBA")
    scale = 520 / shot.height
    shot = shot.resize((round(shot.width * scale), 520), Image.LANCZOS)
    canvas.paste(shot, (W - 64 - shot.width, 40), shot)

    # App icon + title block.
    icon = Image.open(ICON).convert("RGBA").resize((104, 104), Image.LANCZOS)
    canvas.paste(icon, (64, 64), icon)

    title = font("HelveticaNeue.ttc", 46, index=1)
    body = font("SFNS.ttf", 25)
    small = font("SFNS.ttf", 20)
    mono = font("SFNSMono.ttf", 19)
    faint = font("SFNS.ttf", 16)

    draw.text((192, 78), "Splash Menu Bar", font=title, fill=TITLE)
    draw.text(
        (192, 146),
        "Live local LLM inference metrics in your menu bar",
        font=body,
        fill=SUB,
    )
    draw.text(
        (192, 186),
        "for splash — incoai's local inference engine on Apple silicon",
        font=small,
        fill=MUTED,
    )
    draw.text(
        (64, 300),
        "tok/s · prefill · cache hit · TTFT p50/p95 · decode gap · thermal · crash cards",
        font=small,
        fill=MUTED,
    )
    draw.text(
        (64, 340),
        "brew install danastott/tap/splashmenubar",
        font=mono,
        fill=MUTED,
    )
    draw.text(
        (64, 544),
        "Apple silicon · macOS 13+ · 15 languages · Apache-2.0",
        font=faint,
        fill=FAINT,
    )

    canvas.save(OUT, optimize=True)
    print(f"wrote {OUT} ({canvas.size[0]}x{canvas.size[1]})")


if __name__ == "__main__":
    main()
