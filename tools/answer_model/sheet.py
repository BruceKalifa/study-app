"""합성한 답을 그림 한 장으로 본다 (눈으로 확인하는 용도)."""
import sys
from PIL import Image, ImageDraw
import numpy as np
import synth, features

bank = synth.Bank(sys.argv[1], sys.argv[3] if len(sys.argv) > 3 else 'val')
W, H, C, R = 330, 130, 5, 12
im = Image.new('RGB', (W * C, H * R), 'white')
d = ImageDraw.Draw(im)
for k in range(C * R):
    a = synth.answer(bank, 1000 + k)
    pg = features.Page(a['strokes'])
    ox, oy = k % C * W, k // C * H
    x0, y0 = pg.box[:, 0].min(), pg.box[:, 1].min()
    s = min(1.6, (W - 20) / (pg.box[:, 2].max() - x0 + 1), (H - 30) / (pg.box[:, 3].max() - y0 + 1))
    for st in a['strokes']:
        p = [((x - x0) * s + ox + 8, (y - y0) * s + oy + 20) for x, y in st]
        if len(p) == 1:
            d.ellipse([p[0][0] - 1.5, p[0][1] - 1.5, p[0][0] + 1.5, p[0][1] + 1.5], fill='black')
        else:
            d.line(p, fill='black', width=2)
    d.text((ox + 4, oy + 2), a['text'].replace('√', 'r').replace('π', 'pi').replace('±', '+-'), fill='red')
    d.rectangle([ox, oy, ox + W, oy + H], outline='#ccc')
im.save(sys.argv[2])
