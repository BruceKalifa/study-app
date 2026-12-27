#!/usr/bin/env python3
"""학교 구호·교훈 TSV 를 lib/app/school_words.dart 로 바꾼다.

    python tools/make_school_words.py A_한양_서울.tsv B_다른대학.tsv
    python tools/make_school_words.py --check *.tsv      (쓰지 않고 살펴보기만)

열: 학교, 구분(학교|단과대|학과), 이름, 문구, 종류(구호|교훈|표어), 확인(공식|글|Une), 출처주소, 메모  (첫 줄은 열 이름)
- 학교 이름은 lib/core/problem.dart 의 kUniversities 와 같아야 한다. 다른 학교는 빠지고, 이름을 알려 준 뒤 실패(1)로 끝난다.
- 확인 칸이 공식·글·Une 이 아니거나, (Une 이 아닌데) 출처가 없거나, 문구가 빈 줄은 넣지 않고 알려 준다.
- 메모에 "복사본" 이 있는 줄, TSV 와 같은 폴더의 제외.txt 에 적힌 문구(한 줄에 하나, # 은 설명)도 넣지 않는다.
- 이름의 괄호는 뗀다: 신소재공학과(공학1반) → 신소재공학과
- 문구는 고치지 않고 그대로 옮긴다. 같은 학교에서 같은 문구를 여러 학과가 쓰면 한 줄로 모으고 이름을 이어 적는다.
"""
import csv
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / 'lib' / 'app' / 'school_words.dart'
COLS = ['학교', '구분', '이름', '문구', '종류', '확인', '출처주소', '메모']


def schools():
    src = (ROOT / 'lib' / 'core' / 'problem.dart').read_text(encoding='utf-8')
    return re.findall(r"'([^']+)'", re.search(r'kUniversities = \[(.*?)\];', src, re.S)[1])


def q(s):
    return "'" + s.replace('\\', '\\\\').replace("'", "\\'").replace('$', '\\$') + "'"


def excluded(tsv):
    f = Path(tsv).with_name('제외.txt')
    lines = f.read_text(encoding='utf-8-sig').splitlines() if f.exists() else []
    return {' '.join(s.split()) for s in lines if s.strip() and not s.lstrip().startswith('#')}


def read(paths, known):
    out, skipped, unknown = {}, [], {}
    for p in paths:
        drop = excluded(p)
        with open(p, encoding='utf-8-sig', newline='') as f:
            rows = csv.DictReader(f, delimiter='\t', quoting=csv.QUOTE_NONE)
            missing = [c for c in COLS[:7] if c not in (rows.fieldnames or [])]
            if missing:
                sys.exit(f'{p}: 열이 없습니다: {", ".join(missing)}')
            for n, raw in enumerate(rows, 2):
                r = {c: ' '.join((raw.get(c) or '').split()) for c in COLS}
                if not any(r.values()):
                    continue
                where = f'{Path(p).name}:{n} {r["학교"]} {r["이름"]} "{r["문구"]}"'
                if r['학교'] not in known:
                    unknown[r['학교']] = unknown.get(r['학교'], 0) + 1
                    continue
                why = ('문구가 비었습니다' if not r['문구']
                       else '구분을 모르겠습니다' if r['구분'] not in ('학교', '단과대', '학과')
                       else '종류를 모르겠습니다' if r['종류'] not in ('구호', '교훈', '표어')
                       else '확인되지 않았습니다' if r['확인'] not in ('공식', '글', 'Une')
                       else '출처가 없습니다' if r['확인'] != 'Une' and not r['출처주소']
                       else '제외.txt 에 있습니다' if r['문구'] in drop
                       else '복사본에서만 확인했습니다' if '복사본' in r['메모']
                       else '')
                if why:
                    skipped.append(f'{where}: {why}')
                    continue
                r['이름'] = re.sub(r'\s*\(.*?\)', '', r['이름'])
                r['이름들'] = [] if r['구분'] == '학교' else [r['이름']]
                rows_of = out.setdefault(r['학교'], [])
                same = next((x for x in rows_of if x['문구'] == r['문구']), None)
                if same is None:
                    rows_of.append(r)
                elif same['이름들'] and r['이름'] not in same['이름들']:
                    same['이름들'] += r['이름들']
    return out, skipped, unknown


def dart(data, known):
    lines = [
        '// 만들어진 파일입니다. 고치지 말고 TSV 를 고쳐 tools/make_school_words.py 를 다시 돌리세요.',
        "import 'home_line.dart' show SchoolWord;",
        '',
        '/// 학교 → 홈에 돌아가며 보일 구호·교훈. 확인된 것만, 원문 그대로. 순서와 규칙은 lib/app/home_line.dart.',
        'const kSchoolWords = <String, List<SchoolWord>>{',
    ]
    for s in known:
        if s not in data:
            continue
        lines.append(f'  {q(s)}: [')
        for r in data[s]:
            extra = f', from: {q("·".join(r["이름들"]))}' if r['이름들'] else ''
            lines.append(f'    // {r["확인"]}. {r["출처주소"] or "Une 이 알려 줌"}')
            lines.append(f'    SchoolWord({q(r["문구"])}{extra}),')
        lines.append('  ],')
    return '\n'.join(lines + ['};', ''])


def main():
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8')
    args = sys.argv[1:]
    check = '--check' in args
    paths = [a for a in args if a != '--check']
    if not paths:
        sys.exit(__doc__)
    known = schools()
    data, skipped, unknown = read(paths, known)
    for s in known:
        if s in data:
            print(f'{s}: 학과·단과대 {sum(r["구분"] != "학교" for r in data[s])}, 학교 {sum(r["구분"] == "학교" for r in data[s])}')
    print('없는 학교: ' + (', '.join(s for s in known if s not in data) or '없음'))
    for s in skipped:
        print('뺌  ' + s)
    if not check:
        OUT.write_text(dart(data, known), encoding='utf-8', newline='\n')
        print(f'{OUT} 를 썼습니다')
    if unknown:
        sys.exit('실패: 앱의 학교 목록에 없어 빠진 학교: ' + ', '.join(f'{k} {n}줄' for k, n in unknown.items()))


if __name__ == '__main__':
    main()
