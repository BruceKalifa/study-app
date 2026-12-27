#!/usr/bin/env python3
"""
로고 윤곽(assets/icon/solvit_logo.json) → 안드로이드·아이패드 아이콘, 앱에서 그리는 로고, 광고용 파일.

  python3 tools/make_icon.py [광고용 파일을 둘 폴더]

로고는 solvit 의 l 을 적분 기호로, i 를 허수 i 로 쓴 글자다. 앱 아이콘은 거기서 적분 기호만 떼어 쓴다.
아이콘의 적분 기호(mark)는 작은 크기에서 가늘어 보이지 않게 글자 로고의 것보다 살을 조금 붙였다.

- assets/icon/android/   적응형 아이콘 (배경 + 앞그림, Android 8 이상)과 한 장짜리 (Android 7)
- assets/icon/solvit_icon_512.png   꽉 찬 정사각형 (스토어 등록용)
- assets/icon/ios/   앱 아이콘 1024 (투명 없음, 모서리는 iOS 가 깎는다)와 시작 화면의 글자 로고
- lib/widgets/logo_paths.dart   앱 화면이 쓰는 윤곽
- 폴더를 주면 광고용 SVG 와 바탕이 투명한 PNG

결과는 저장소에 넣는다. tools/patch_android.sh 와 patch_ios.sh 는 아이콘을 복사만 한다 (CI 에는 그림 도구가 필요 없다).
윤곽이나 색을 바꿨을 때만 PC 에서 돌린다. 필요: Pillow.
"""
import json
import os
import re
import sys

from PIL import Image, ImageChops, ImageDraw

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
ICON = os.path.join(ROOT, 'assets', 'icon')
OUT = os.path.join(ICON, 'android')
DENSITY = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
NAVY, WHITE, INK, BLUE, SKY = '#0B1B4D', '#FFFFFF', '#1C2126', '#2B59C3', '#8FB2FF'
MARK = 0.64  # 기기가 보여 주는 72dp 에서 적분 기호가 차지하는 높이
ADAPTIVE_XML = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@mipmap/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
"""


def polygons(d, k=1.0, dx=0.0, dy=0.0):
    """SVG 경로(M, C, Z 만) → 다각형들."""
    out = []
    for sub in d.split('Z'):
        if not sub:
            continue
        n = [float(v) for v in re.findall(r'-?\d+(?:\.\d+)?', sub)]
        p = list(zip(n[::2], n[1::2]))
        pts, a = [p[0]], p[0]
        for i in range(1, len(p), 3):
            b, c, e = p[i:i + 3]
            for s in range(1, 25):
                t = s / 24
                u = 1 - t
                pts.append(tuple(u ** 3 * a[j] + 3 * u * u * t * b[j] + 3 * u * t * t * c[j] + t ** 3 * e[j] for j in (0, 1)))
            a = e
        out.append([(x * k + dx, y * k + dy) for x, y in pts])
    return out


def cover(size, d, k, dx, dy, ss=8):
    """경로가 덮는 자리 (0~255). 안쪽 구멍은 빈다."""
    w, h = size
    full = Image.new('1', (w * ss, h * ss))
    for poly in polygons(d, k * ss, dx * ss, dy * ss):
        m = Image.new('1', full.size)
        ImageDraw.Draw(m).polygon(poly, fill=1)
        full = ImageChops.logical_xor(full, m)
    return full.convert('L').resize(size, Image.BOX)


def tint(mask, color):
    im = Image.new('RGBA', mask.size, color)
    im.putalpha(mask)
    return im


def mark(logo, size, height, color=WHITE):
    """정사각형 가운데에 적분 기호."""
    m = logo['mark']
    k = height / m['height']
    return tint(cover((size, size), m['d'], k, (size - m['width'] * k) / 2, (size - height) / 2), color)


def tile(logo, size, shape, bg=NAVY, fg=WHITE):
    """기기가 보여 주는 모습. shape: circle, square 또는 모서리 비율."""
    ss, e = 4, size * 4 - 1
    m = Image.new('L', (size * ss, size * ss), 0)
    d = ImageDraw.Draw(m)
    if shape == 'circle':
        d.ellipse((0, 0, e, e), fill=255)
    elif shape == 'square':
        d.rectangle((0, 0, e, e), fill=255)
    else:
        d.rounded_rectangle((0, 0, e, e), radius=round(size * ss * shape), fill=255)
    out = Image.new('RGBA', (size, size), bg)
    out.alpha_composite(mark(logo, size, size * MARK, fg))
    out.putalpha(m.resize((size, size), Image.LANCZOS))
    return out


def word(logo, height, ink, accent, pad=0):
    w = logo['word']
    k = height / w['height']
    size = (round(w['width'] * k) + 2 * pad, height + 2 * pad)
    im = tint(cover(size, w['ink'], k, pad, pad, 4), ink)
    im.alpha_composite(tint(cover(size, w['accent'], k, pad, pad, 4), accent))
    return im


def svg(w, h, body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w:g} {h:g}">{body}</svg>\n'


def path(d, color):
    return f'<path fill="{color}" fill-rule="evenodd" d="{d}"/>'


def write(text, *parts):
    p = os.path.join(*parts)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, 'w', encoding='utf-8', newline='\n') as f:
        f.write(text)


def save(im, *parts):
    p = os.path.join(*parts)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    im.save(p, optimize=True)


def main():
    with open(os.path.join(ICON, 'solvit_logo.json'), encoding='utf-8') as f:
        logo = json.load(f)
    w, m = logo['word'], logo['mark']
    for name, k in DENSITY.items():
        d, n = os.path.join(OUT, f'mipmap-{name}'), round(108 * k)
        save(Image.new('RGB', (n, n), NAVY), d, 'ic_launcher_background.png')
        save(mark(logo, n, 72 * k * MARK), d, 'ic_launcher_foreground.png')
        save(tile(logo, round(48 * k), 0.2), d, 'ic_launcher.png')
    write(ADAPTIVE_XML, OUT, 'mipmap-anydpi-v26', 'ic_launcher.xml')
    save(tile(logo, 512, 'square').convert('RGB'), ICON, 'solvit_icon_512.png')
    save(tile(logo, 1024, 'square').convert('RGB'), ICON, 'ios', 'AppIcon.png')
    for k, suffix in ((1, ''), (2, '@2x'), (3, '@3x')):
        save(word(logo, 52 * k, INK, BLUE), ICON, 'ios', f'LaunchImage{suffix}.png')
    write(f"""// tools/make_icon.py 가 만든다. 직접 고치지 않는다 (윤곽: assets/icon/solvit_logo.json).
const double kLogoWordWidth = {w['width']:g}, kLogoMarkWidth = {m['width']:g}, kLogoHeight = 100;
const String kLogoWordInk =
    '{w['ink']}';
const String kLogoWordAccent =
    '{w['accent']}';
const String kLogoMark =
    '{m['d']}';
""", ROOT, 'lib', 'widgets', 'logo_paths.dart')

    if len(sys.argv) > 1:
        kit = sys.argv[1]
        for label, ink, accent in (('밝은바탕용', INK, BLUE), ('어두운바탕용', WHITE, SKY), ('검정한색', '#000000', '#000000'), ('흰색한색', WHITE, WHITE)):
            write(svg(w['width'], 100, path(w['ink'], ink) + path(w['accent'], accent)), kit, f'글자로고_{label}.svg')
            save(word(logo, 1000, ink, accent, 60), kit, f'글자로고_{label}.png')
        for label, bg in (('남색', NAVY), ('파랑', BLUE)):
            k = 1024 * MARK / 100
            x, y = (1024 - m['width'] * k) / 2, 1024 * (1 - MARK) / 2
            write(svg(1024, 1024, f'<rect width="1024" height="1024" fill="{bg}"/><g transform="translate({x:.2f} {y:.2f}) scale({k:.4f})">{path(m["d"], WHITE)}</g>'), kit, f'아이콘_{label}.svg')
            save(tile(logo, 1024, 'square', bg).convert('RGB'), kit, f'아이콘_{label}.png')
        write(svg(m['width'], 100, path(m['d'], BLUE)), kit, '적분기호.svg')
    print('로고 파일을 만들었어요')


if __name__ == '__main__':
    main()
