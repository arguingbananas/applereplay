#!/usr/bin/env python3
"""Draw applereplay's boot logo: logo/make-logo.py [scale] > logo/BootLogo.png
   or the 64-bit PC's moving one: logo/make-logo.py --pc DIR

Pixel art on a 160x90 grid in the Apple II's hi-res colours, written as a
plain 8-bit RGB PNG (no alpha, not interlaced) for Apple's boot.efi, which
shows it centred on the black boot screen. Needs only Python 3.

--pc writes the PC version's picture (pc/) into DIR in pieces: BootLogo.png
without what moves, and the moving parts one image each, which
pc/splash-animation.script puts at the places named here.

All of it is drawn here from scratch: no Apple logo, nothing from Total
Replay or any game.
"""
import os
import struct
import sys
import zlib

if sys.version_info < (3, 11):
    sys.exit("make-logo.py: needs Python 3.11 or newer (this is %d.%d)" % sys.version_info[:2])

W, H = 160, 90
BLACK = (0, 0, 0)
WHITE = (255, 255, 255)
GREEN = (20, 245, 60)
VIOLET = (255, 68, 253)
ORANGE = (255, 106, 60)
BLUE = (20, 207, 253)
SILVER = (196, 198, 204)
STEEL = (120, 122, 130)
PEARL = (244, 244, 238)
BEIGE = (222, 206, 170)
TAN = (160, 146, 116)
SCREEN = (14, 30, 20)

FONT5 = {  # 5x7, the shapes of the Apple II's own uppercase-only text
    "A": "01110 10001 10001 11111 10001 10001 10001",
    "E": "11111 10000 10000 11110 10000 10000 11111",
    "L": "10000 10000 10000 10000 10000 10000 11111",
    "N": "10001 11001 10101 10011 10001 10001 10001",
    "P": "11110 10001 10001 11110 10000 10000 10000",
    "R": "11110 10001 10001 11110 10100 10010 10001",
    "U": "10001 10001 10001 10001 10001 10001 01110",
    "Y": "10001 10001 01010 00100 00100 00100 00100",
    "]": "01110 00010 00010 00010 00010 00010 01110",
    "#": "10101 01010 10101 01010 10101 01010 10101",  # the flashing cursor
    " ": "00000 00000 00000 00000 00000 00000 00000",
}
FONT3 = {  # 3x5, for the small print
    "0": "111 101 101 101 111", "1": "010 110 010 010 111",
    "2": "111 001 111 100 111", "4": "101 101 111 001 001", "6": "111 100 111 101 111", "7": "111 001 001 010 010",
    "8": "111 101 111 101 111", "9": "111 101 111 001 111",
    "A": "010 101 111 101 101", "B": "110 101 110 101 110", "C": "111 100 100 100 111",
    "D": "110 101 101 101 110", "E": "111 100 110 100 111",
    "G": "011 100 101 101 011", "H": "101 101 111 101 101",
    "I": "111 010 010 010 111",
    "M": "101 111 111 101 101", "P": "110 101 110 100 100", "R": "110 101 110 101 101",
    "S": "011 100 010 001 110", "T": "111 010 010 010 010", "-": "000 000 111 000 000",
    "W": "101 101 101 111 101", ".": "000 000 010 000 000",
    " ": "000 000 000 000 000",
}
CRITTER = [  # a friendly blob with feet; two frames of walking
    ["0011100", "0111110", "1101011", "1111111", "0111110", "0100010", "1100011"],
    ["0011100", "0111110", "1101011", "1111111", "0111110", "0010100", "0110110"],
]

canvas = [[BLACK] * W for _ in range(H)]


def dot(x, y, colour):
    if 0 <= x < W and 0 <= y < H:
        canvas[y][x] = colour


def box(x, y, w, h, colour):
    for yy in range(y, y + h):
        for xx in range(x, x + w):
            dot(xx, yy, colour)


def bitmap(x, y, rows, colour, scale=1):
    for r, row in enumerate(rows):
        for c, bit in enumerate(row):
            if bit == "1":
                box(x + c * scale, y + r * scale, scale, scale, colour)


def dim(colour):
    return tuple(v * 2 // 5 for v in colour)


def text(x, y, s, font, colours, scale=1, shadow=False):
    """Draw s; colours is one colour or one per character. Returns the end x."""
    width = len(next(iter(font.values())).split()[0])
    for i, ch in enumerate(s):
        colour = colours[i % len(colours)] if isinstance(colours, list) else colours
        rows = font[ch].split()
        if shadow:
            bitmap(x + 1, y + 1, rows, dim(colour), scale)
        bitmap(x, y, rows, colour, scale)
        x += (width + 1) * scale
    return x


def cursor(x, y):
    text(x, y, "#", FONT5, GREEN)


def critter(x, y, colour, frame):
    bitmap(x, y, CRITTER[frame], colour, scale=2)


def stick(x, y, lean=0):
    """The joystick's stick, 14x13, its foot in the middle: lean -1, 0 or 1."""
    for i in range(10):
        box(x + 6 + (lean * (9 - i) + (lean < 0)) // 3, y + 3 + i, 2, 1, STEEL)
    ball = x + 4 + 3 * lean
    box(ball, y, 6, 5, ORANGE)
    dot(ball, y, BLACK), dot(ball + 5, y, BLACK), dot(ball, y + 4, BLACK), dot(ball + 5, y + 4, BLACK)
    dot(ball + 2, y + 1, WHITE)


def apple_tv(x, y):
    """2007 hardware, seen from above: a rounded square with a silver edge and
    a whitish top, and our initials where the maker's mark would be."""
    for inset, colour in enumerate([STEEL, SILVER, SILVER, PEARL]):
        box(x + inset + 2, y + inset, 21 - 2 * inset - 4, 21 - 2 * inset, colour)
        box(x + inset, y + inset + 2, 21 - 2 * inset, 21 - 2 * inset - 4, colour)
        box(x + inset + 1, y + inset + 1, 21 - 2 * inset - 2, 21 - 2 * inset - 2, colour)
    text(x + 7, y + 8, "AR", FONT3, STEEL)


def pc(x, y):
    """Any PC: a screen on its stand, with our initials on it."""
    box(x + 1, y, 23, 16, STEEL)
    box(x, y + 1, 25, 14, STEEL)
    box(x + 2, y + 2, 21, 12, SCREEN)
    text(x + 9, y + 5, "AR", FONT3, GREEN)
    box(x + 10, y + 16, 5, 3, SILVER)
    box(x + 6, y + 19, 13, 2, SILVER)


def small_print(x, parts):
    for part, colour in parts:
        x = text(x, 78, part, FONT3, colour) + 2


CURSOR = (111, 6)
CRITTERS = [(52, 51, VIOLET), (74, 53, GREEN), (96, 51, BLUE)]
STICK = (128, 47)


def picture(for_pc=False):
    """The whole picture, or for the PC the part of it that stays still."""
    # What you typed to start a program, with the cursor waiting.
    text(15, 6, "]RUN APPLEREPLAY", FONT5, GREEN)
    # The name, one hi-res colour per letter.
    text(15, 21, "APPLEREPLAY", FONT5, [GREEN, VIOLET, ORANGE, BLUE], scale=2, shadow=True)
    # A strip of colour blocks, like a hi-res colour test.
    for i, x in enumerate(range(15, 145, 6)):
        box(x, 41, 5, 3, [VIOLET, GREEN, WHITE, ORANGE, BLUE][i % 5])
    # The machine on the left; 1980s on the right: a joystick, two buttons and
    # all; between them, the ground the games walk on.
    if for_pc:
        pc(18, 47)
    else:
        apple_tv(20, 47)
        cursor(*CURSOR)
        for i, (x, y, colour) in enumerate(CRITTERS):
            critter(x, y, colour, i % 2)
        stick(*STICK)
    box(116, 60, 28, 7, BEIGE)
    box(116, 66, 28, 1, TAN)
    box(119, 58, 4, 2, ORANGE)
    box(125, 58, 4, 2, ORANGE)
    for x in range(48, 114, 3):
        dot(x, 68, WHITE if x % 2 else STEEL)
    if for_pc:
        small_print(10, [("64-BIT PC", BLUE), (".", ORANGE), ("8-BIT HEART", WHITE),
                        (".", ORANGE), ("1980S GAMES", GREEN)])
    else:
        small_print(6, [("2026 TECH", BLUE), (".", ORANGE), ("2007 HARDWARE", WHITE),
                        (".", ORANGE), ("1980S GAMES", GREEN)])


def pc_parts():
    """The PC's moving parts: name, size and what draws it at 0, 0."""
    yield "cursor", 5, 7, lambda: cursor(0, 0)
    for name, (_, _, colour) in zip(("violet", "green", "blue"), CRITTERS):
        for frame in (0, 1):
            yield "critter-%s-%d" % (name, frame), 14, 14, lambda c=colour, f=frame: critter(0, 0, c, f)
    for name, lean in (("left", -1), ("middle", 0), ("right", 1)):
        yield "stick-" + name, 14, 13, lambda n=lean: stick(0, 0, n)
    # A button held down: half as high, and lit.
    yield "pressed", 4, 2, lambda: box(0, 1, 4, 1, WHITE)


def png(scale, width=W, height=H):
    raw = bytearray()
    for row in canvas[:height]:
        line = b"\0" + b"".join(bytes(p) * scale for p in row[:width])
        raw += line * scale

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    header = struct.pack(">IIBBBBB", width * scale, height * scale, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) +
            chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


def write_pc(folder):
    def write(name, data):
        with open(os.path.join(folder, name + ".png"), "wb") as f:
            f.write(data)

    picture(for_pc=True)
    write("BootLogo", png(4))
    for name, width, height, draw in pc_parts():
        box(0, 0, W, H, BLACK)
        draw()
        write(name, png(4, width, height))


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--pc" and os.path.isdir(sys.argv[2]):
        write_pc(sys.argv[2])
    elif len(sys.argv) > 1 and not sys.argv[1].isdigit():
        sys.exit("usage: logo/make-logo.py [scale] > FILE, or logo/make-logo.py --pc DIR")
    else:
        picture()
        sys.stdout.buffer.write(png(int(sys.argv[1]) if len(sys.argv) > 1 else 4))
