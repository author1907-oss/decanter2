"""Writes the three test icons: 32-bit bitmap, PNG, and 8-bit palette with a mask."""
import struct
from PIL import Image, ImageDraw


def art(n, color):
    image = Image.new('RGBA', (n, n), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.ellipse([n * 0.06, n * 0.06, n * 0.94, n * 0.94], fill=color)
    draw.rectangle([n * 0.35, n * 0.35, n * 0.65, n * 0.65], fill=(255, 255, 255, 255))
    return image


art(48, (220, 40, 40, 255)).save('bmp32.ico', sizes=[(16, 16), (32, 32), (48, 48)], bitmap_format='bmp')
art(256, (30, 120, 220, 255)).save('png256.ico', sizes=[(32, 32), (256, 256)])

n = 32
palette = [(0, 0, 0), (0, 160, 0), (255, 255, 0)] + [(0, 0, 0)] * 253
xor, mask = bytearray(), bytearray()
for y in range(n - 1, -1, -1):
    row = bytes(0 if (x - 16) ** 2 + (y - 16) ** 2 > 225 else (2 if y < 16 else 1) for x in range(n))
    xor += row
    bits = bytearray(4)
    for x in range(n):
        if row[x] == 0:
            bits[x // 8] |= 0x80 >> (x % 8)
    mask += bits
dib = (struct.pack('<IiiHHIIiiII', 40, n, n * 2, 1, 8, 0, 0, 0, 0, 256, 0)
       + b''.join(bytes((b, g, r, 0)) for r, g, b in palette) + xor + mask)
with open('pal8.ico', 'wb') as f:
    f.write(struct.pack('<HHH', 0, 1, 1) + struct.pack('<BBBBHHII', n, n, 0, 0, 1, 8, len(dib), 22) + dib)
