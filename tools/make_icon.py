#!/usr/bin/env python3
"""
앱 아이콘 원본(assets/icon/solvit_icon_source.png) → 안드로이드 아이콘 파일.

  python3 tools/make_icon.py [견본 폴더]

원본은 둥근 모서리(흰 귀퉁이)까지 그려진 한 장짜리 그림이라 그대로 쓰면 기기가 한 번 더 깎아 어색하다.
그래서 두 겹으로 나눈다 (적응형 아이콘, Android 8 이상):
  - 배경: 글자를 뺀 남색 바탕을 네 귀퉁이까지 매끄럽게 이어 그린 꽉 찬 정사각형
  - 앞그림: 가운데 글자와 궤도 (바탕은 투명). 두 겹을 겹치면 원본과 같은 색이 된다
보이는 크기는 원본과 같다: 원본 한 변 = 기기가 보여 주는 72dp, 전체 그림판은 108dp.

결과는 assets/icon/android/ 에 두고 저장소에 넣는다. tools/patch_android.sh 는 그 파일을 복사만 한다
(CI 에는 그림 도구가 필요 없다). 이 스크립트는 원본 그림을 바꿨을 때만 PC 에서 돌린다. 필요: numpy, Pillow.
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
SRC = os.path.join(ROOT, 'assets', 'icon', 'solvit_icon_source.png')
OUT = os.path.join(ROOT, 'assets', 'icon', 'android')
DENSITY = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
ADAPTIVE_XML = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@mipmap/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
"""


def blur(a, r):
    im = Image.fromarray(np.clip(a * 255, 0, 255).astype(np.uint8))
    return np.asarray(im.filter(ImageFilter.GaussianBlur(r)), dtype=np.float64) / 255


def poly(x, y, deg=4):
    return np.stack([x ** i * y ** j for i in range(deg + 1) for j in range(deg + 1 - i)], -1)


def split(src):
    """원본 → (배경, 앞그림 RGBA). 둘 다 108dp 그림판 크기."""
    n = src.shape[0]
    yy, xx = np.mgrid[0:n, 0:n]
    c = (n - 1) / 2
    # 둥근 사각형 안쪽만 (흰 귀퉁이와 그 경계의 밝은 테두리는 쓰지 않는다)
    inside = (np.abs((xx - c) / c) ** 4.4 + np.abs((yy - c) / c) ** 4.4) < 0.90
    bright = src[..., :2].max(-1)  # 바탕은 남색이라 빨강·초록이 낮다
    art = blur((bright > 0.30).astype(float) * inside, 12) > 0.02
    halo = blur(art.astype(float), 22) > 0.02
    clean = inside & ~halo
    u, v = (xx - c) / c, (yy - c) / c
    pick = np.flatnonzero(clean)[::37]
    A = poly(u.ravel()[pick], v.ravel()[pick])
    coef = np.linalg.lstsq(A, src.reshape(-1, 3)[pick], rcond=None)[0]
    # 그림판은 원본의 1.5배 (108/72). 가장자리 바깥은 원본 끝 색을 이어 쓴다 (다항식이 튀지 않게)
    m = round(n * 1.5 / 2) * 2
    p = np.linspace(-1.5, 1.5, m)
    P, Q = np.meshgrid(p, p)
    k = np.maximum(1, (np.abs(P) ** 4 + np.abs(Q) ** 4) ** 0.25 / 0.94)
    bg = np.clip(poly(P / k, Q / k) @ coef, 0, 1)
    bg = blur(bg, 14)
    # 앞그림: 바탕보다 밝은 만큼을 불투명도로 바꾼다 → 같은 바탕에 겹치면 원본 색이 된다
    o = (m - n) // 2
    B = bg[o:o + n, o:o + n]
    a = np.max((src - B) / np.maximum(1 - B, 1e-3), -1)
    near = np.clip(blur(art.astype(float), 26) * 2.2, 0, 1) * blur(inside.astype(float), 4)
    a = np.clip((a - 0.012) / (1 - 0.012), 0, 1) * near
    F = np.where(a[..., None] > 1e-3, B + (src - B) / np.maximum(a, 1e-3)[..., None], B)
    fg = np.zeros((m, m, 4))
    ys, xs = np.nonzero(art)  # 그림을 가운데로
    dx, dy = round(c - (xs.min() + xs.max()) / 2), round(c - (ys.min() + ys.max()) / 2)
    fg[o + dy:o + dy + n, o + dx:o + dx + n] = np.dstack([np.clip(F, 0, 1), a])
    return bg, fg


def to_image(a):
    return Image.fromarray(np.round(np.clip(a, 0, 1) * 255).astype(np.uint8))


def shrink(im, size):
    return im.convert('RGBa').resize((size, size), Image.LANCZOS).convert('RGBA') if im.mode == 'RGBA' else im.resize((size, size), Image.LANCZOS)


def masked(full, size, shape):
    """기기가 보여 주는 모습: 108dp 그림판의 가운데 72dp 를 모양대로 자른다."""
    w = full.size[0]
    big = full.crop((w // 6, w // 6, w - w // 6, w - w // 6)).resize((size * 4, size * 4), Image.LANCZOS)
    mask = Image.new('L', big.size, 0)
    d = ImageDraw.Draw(mask)
    e = size * 4 - 1
    if shape == 'circle':
        d.ellipse((0, 0, e, e), fill=255)
    elif shape == 'square':
        d.rectangle((0, 0, e, e), fill=255)
    else:
        d.rounded_rectangle((0, 0, e, e), radius=round(size * 4 * shape), fill=255)
    out = big.convert('RGBA')
    out.putalpha(mask)
    return shrink(out, size)


def save(im, *parts):
    path = os.path.join(*parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    im.save(path, optimize=True)


def main():
    src = np.asarray(Image.open(SRC).convert('RGB'), dtype=np.float64) / 255
    bg, fg = split(src)
    bg, fg = to_image(bg), to_image(fg)
    full = Image.alpha_composite(bg.convert('RGBA'), fg).convert('RGB')
    for name, k in DENSITY.items():
        d = os.path.join(OUT, f'mipmap-{name}')
        save(shrink(bg, round(108 * k)), d, 'ic_launcher_background.png')
        save(shrink(fg, round(108 * k)), d, 'ic_launcher_foreground.png')
        save(masked(full, round(48 * k), 0.2), d, 'ic_launcher.png')  # Android 7 이하
    os.makedirs(os.path.join(OUT, 'mipmap-anydpi-v26'), exist_ok=True)
    with open(os.path.join(OUT, 'mipmap-anydpi-v26', 'ic_launcher.xml'), 'w', encoding='utf-8', newline='\n') as f:
        f.write(ADAPTIVE_XML)
    # 꽉 찬 정사각형 한 장 (스토어 등록·첫 화면 로고용)
    save(masked(full, 512, 'square').convert('RGB'), os.path.dirname(OUT), 'solvit_icon_512.png')

    if len(sys.argv) > 1:
        demo = sys.argv[1]
        # 실제로 기기에 들어가는 파일(xxxhdpi)을 겹쳐서 만든다
        d = os.path.join(OUT, 'mipmap-xxxhdpi')
        pair = Image.alpha_composite(Image.open(os.path.join(d, 'ic_launcher_background.png')).convert('RGBA'),
                                     Image.open(os.path.join(d, 'ic_launcher_foreground.png')))
        shapes = (('원형', 'circle'), ('둥근사각형', 0.22), ('많이둥근사각형', 0.38), ('정사각형', 'square'))
        sheet = Image.new('RGB', (40 + len(shapes) * 328, 2 * 420), '#F2F3F5')
        ImageDraw.Draw(sheet).rectangle((0, 420, sheet.size[0], 840), fill='#15181D')
        for i, (label, shape) in enumerate(shapes):
            im = masked(pair, 288, shape)
            save(im, demo, f'견본_{label}.png')
            for y in (0, 420):
                sheet.paste(im, (40 + i * 328, y + 24), im)
                small = masked(pair, 72, shape)
                sheet.paste(small, (40 + i * 328 + 108, y + 330), small)
        save(sheet, demo, '견본_모아보기.png')
        save(Image.open(os.path.join(d, 'ic_launcher_background.png')), demo, '겹_배경.png')
        chk = Image.new('RGBA', (432, 432), '#808080')
        chk.alpha_composite(Image.open(os.path.join(d, 'ic_launcher_foreground.png')))
        save(chk.convert('RGB'), demo, '겹_앞그림(회색 위).png')
    print('아이콘을 만들었어요:', os.path.relpath(OUT, ROOT))


if __name__ == '__main__':
    main()
