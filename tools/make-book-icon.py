# Zeichnet gui/akBookIcon.dds (Menuesymbol "Auftragsbuch": aufgeschlagenes Buch): duenne helle Linien auf
# durchsichtigem Grund, 512 x 512, DXT5 mit Verkleinerungsstufen.
# Aufruf im Ordner der Mod: python -I tools/make-book-icon.py
import math, os, struct

W = H = 512
HALF = 6.0
COLOR = (235, 239, 227)

# Buchruecken, linke Seite, rechte Seite
SEGMENTS = [((256, 120), (256, 440)),
            ((256, 120), (200, 88)), ((200, 88), (24, 88)), ((24, 88), (24, 408)), ((24, 408), (200, 408)), ((200, 408), (256, 440)),
            ((256, 120), (312, 88)), ((312, 88), (488, 88)), ((488, 88), (488, 408)), ((488, 408), (312, 408)), ((312, 408), (256, 440))]
for y in (168, 238, 308):      # Zeilen
    SEGMENTS += [((78, y), (202, y)), ((310, y), (434, y))]

def d_seg(px, py, a, b):
    ax, ay = a; bx, by = b
    dx, dy = bx - ax, by - ay
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - ax - t * dx, py - ay - t * dy)

alpha = [[int(round(255 * max(0.0, min(1.0, HALF + 0.5 - min(d_seg(x + 0.5, y + 0.5, a, b) for a, b in SEGMENTS)))))
          for x in range(W)] for y in range(H)]

def half(src):
    n = len(src) // 2
    return [[(src[2*y][2*x] + src[2*y][2*x+1] + src[2*y+1][2*x] + src[2*y+1][2*x+1] + 2) // 4 for x in range(n)] for y in range(n)]

F565 = ((COLOR[0]*31+127)//255) << 11 | ((COLOR[1]*63+127)//255) << 5 | ((COLOR[2]*31+127)//255)

def block(img, bx, by):
    a = [img[by+j][bx+i] for j in range(4) for i in range(4)]
    levels = [255, 0] + [((7-k)*255) // 7 for k in range(1, 7)]
    bits = 0
    for i, v in enumerate(a):
        bits |= min(range(8), key=lambda k: abs(levels[k]-v)) << (3*i)
    return bytes([255, 0]) + bits.to_bytes(6, "little") + struct.pack("<HHI", F565, F565, 0)

levels = [alpha]
while len(levels[-1]) > 4:
    levels.append(half(levels[-1]))
data = b"".join(block(img, bx, by) for img in levels for by in range(0, len(img), 4) for bx in range(0, len(img), 4))
header = b"DDS " + struct.pack("<I", 124) + struct.pack("<I", 0x1 | 0x2 | 0x4 | 0x1000 | 0x20000 | 0x80000)
header += struct.pack("<II", H, W) + struct.pack("<I", (W//4)*(H//4)*16) + struct.pack("<II", 0, len(levels)) + b"\0"*44
header += struct.pack("<II", 32, 0x4) + b"DXT5" + struct.pack("<5I", 0, 0, 0, 0, 0)
header += struct.pack("<I", 0x1000 | 0x8 | 0x400000) + struct.pack("<4I", 0, 0, 0, 0)
out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "gui", "akBookIcon.dds")
open(out, "wb").write(header + data)
print("geschrieben", out, len(header) + len(data))
