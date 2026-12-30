#!/usr/bin/env python3
"""Create the synthetic dark-pages regression document used in the example.

Requires PyMuPDF and Pillow. Run from any directory.
"""
from io import BytesIO
from pathlib import Path

import fitz
from PIL import Image, ImageDraw

ASSET = Path(__file__).resolve().parent.parent / 'example' / 'assets' / 'dark-pages.pdf'


def main():
    doc = fitz.open()
    page = doc.new_page(width=600, height=840)
    page.draw_rect(fitz.Rect(80, 80, 180, 180), color=None, fill=(0, 0, 0))
    ink = page.add_ink_annot([[(260, 120), (340, 120)]])
    ink.set_colors(stroke=(0, 0, 0))
    ink.set_border(width=14)
    ink.update()

    page = doc.new_page(width=800, height=1000)
    page.draw_rect(fitz.Rect(180, 180, 330, 330), color=None, fill=(0, 0, 0))
    page.set_cropbox(fitz.Rect(100, 80, 700, 920))
    page.set_rotation(90)

    page = doc.new_page(width=600, height=840)
    image = Image.new('RGB', (600, 840), 'white')
    ImageDraw.Draw(image).rectangle((80, 80, 180, 180), fill='black')
    data = BytesIO()
    image.save(data, format='PNG')
    page.insert_image(page.rect, stream=data.getvalue())
    doc.save(ASSET, garbage=4, deflate=True, no_new_id=True)
    doc.close()


if __name__ == '__main__':
    main()
