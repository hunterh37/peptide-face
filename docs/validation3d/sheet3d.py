#!/usr/bin/env python3
"""Contact sheet: crop | front | 3/4 per subject. Usage: sheet3d.py out.jpg name..."""
import sys
from PIL import Image
out, names = sys.argv[1], sys.argv[2:]
S = 320
W = Image.new('RGB', (S * 3, S * len(names)))
for i, s in enumerate(names):
    ims = [Image.open(f'{s}_crop.jpg').convert('RGB').resize((S, S))] + \
          [Image.open(f'{s}_3d_{v}.png').convert('RGB').crop((170, 80, 854, 764)).resize((S, S)) for v in ['front', '34']]
    for j, im in enumerate(ims): W.paste(im, (j * S, i * S))
W.save(out, quality=88)
