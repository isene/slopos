#!/usr/bin/env python3
"""Write font.inc: printable ASCII from the public-domain X11 misc-fixed 8x13 font."""
import gzip
import sys

from PIL import Image, PcfFontFile

PATH = "/usr/share/fonts/X11/misc/8x13-ISO8859-1.pcf.gz"
ASCENT = 11  # pixels above the baseline in an 8x13 cell


def rows(font: PcfFontFile.PcfFontFile, char: int) -> list[int]:
    """The 13 rows of one glyph, one byte each, leftmost pixel in bit 7."""
    _, dst, src, im = font.glyph[char]
    cell = Image.new("1", (8, 13), 0)
    cell.paste(im.crop(src), (dst[0], dst[1] + ASCENT))
    return [sum(0x80 >> x for x in range(8) if cell.getpixel((x, y))) for y in range(13)]


def main() -> None:
    font = PcfFontFile.PcfFontFile(gzip.open(sys.argv[1] if len(sys.argv) > 1 else PATH))
    print("; misc-fixed 8x13 (public domain), made by tools/font.py")
    print("; 13 bytes per character, from 32 (space) to 126 (~)")
    print("font:")
    for char in range(32, 127):
        print("        db " + ", ".join(f"0x{b:02x}" for b in rows(font, char)) + f"  ; {chr(char)!r}")


if __name__ == "__main__":
    main()
