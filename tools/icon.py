import sys
from PIL import Image, ImageDraw
S = 2048
BG, INK, HOT = "#6a2be0", "#0b0613", "#c9a8ff"
im = Image.new("RGB", (S, S), BG)
d = ImageDraw.Draw(im)
cx, rim = 1024, 960
R = 470
for k in range(R, 0, -6):  # the record rising out of the cup
    d.ellipse((cx-k, rim-k, cx+k, rim+k), fill=INK if k // 6 % 5 else "#35214f")
d.ellipse((cx-170, rim-170, cx+170, rim+170), fill=HOT)
d.ellipse((cx-28, rim-28, cx+28, rim+28), fill=BG)
d.rectangle((400, rim, 1648, 1660), fill=BG)
d.pieslice((cx-540, rim-440, cx+540, rim+500), 0, 180, fill=INK)  # bowl
d.rectangle((cx-540, rim+20, cx+540, rim+62), fill=INK)
d.rectangle((cx-62, 1400, cx+62, 1620), fill=INK)
d.ellipse((cx-112, 1470, cx+112, 1560), fill=HOT)
d.pieslice((cx-330, 1560, cx+330, 1800), 180, 360, fill=INK)
im.resize((1024, 1024), Image.LANCZOS).save(sys.argv[1])
