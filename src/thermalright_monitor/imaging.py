"""Turn images and captured frames into JPEGs the panel accepts."""
from __future__ import annotations

import io
from functools import lru_cache

from PIL import Image, ImageDraw, ImageFont

from .protocol import MAX_JPEG, PanelInfo


def prepare(img: Image.Image, panel: PanelInfo) -> Image.Image:
    img = img.convert("RGB")
    if img.size != panel.size:
        img = img.resize(panel.size)
    if panel.rotate_180:
        img = img.transpose(Image.Transpose.ROTATE_180)
    return img


def to_jpeg(img: Image.Image, quality: int = 85) -> bytes:
    """Encode as JPEG, lowering quality until it fits the panel's size limit."""
    while True:
        buf = io.BytesIO()
        img.save(buf, "JPEG", quality=quality)
        if buf.tell() <= MAX_JPEG or quality <= 10:
            return buf.getvalue()
        quality -= 10


@lru_cache(maxsize=4)
def test_card(width: int, height: int) -> Image.Image:
    """Colour bars with labelled corners, to check orientation and visible area."""
    img = Image.new("RGB", (width, height))
    draw = ImageDraw.Draw(img)
    bars = [(255, 255, 255), (255, 255, 0), (0, 255, 255), (0, 255, 0),
            (255, 0, 255), (255, 0, 0), (0, 0, 255), (0, 0, 0)]
    bar_w = width // len(bars)
    for i, colour in enumerate(bars):
        draw.rectangle([i * bar_w, 0, (i + 1) * bar_w - 1, height - 1], fill=colour)
    draw.rectangle([0, 0, width - 1, height - 1], outline=(255, 128, 0), width=6)
    try:
        font = ImageFont.truetype("arialbd.ttf", max(16, height // 8))
    except OSError:
        font = ImageFont.load_default()
    draw.text((20, 20), "TOP LEFT", font=font, fill=(255, 128, 0), stroke_width=3, stroke_fill=(0, 0, 0))
    box = draw.textbbox((0, 0), "BOTTOM RIGHT", font=font, stroke_width=3)
    draw.text((width - box[2] - 20, height - box[3] - 20), "BOTTOM RIGHT", font=font,
              fill=(255, 128, 0), stroke_width=3, stroke_fill=(0, 0, 0))
    centre = f"{width} x {height}"
    box = draw.textbbox((0, 0), centre, font=font, stroke_width=3)
    draw.text(((width - box[2]) // 2, (height - box[3]) // 2), centre, font=font,
              fill=(255, 255, 255), stroke_width=3, stroke_fill=(0, 0, 0))
    return img
