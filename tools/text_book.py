#!/usr/bin/env python3
"""
평문 교재 → 앱 문항 묶음 (.pulinote)  — PDF·TeX 원본 없이 글로만 된 자료용 (대학 교재·인적성·NCS 등).

  python3 tools/text_book.py <교재 폴더> <출력 폴더>
  python3 tools/text_book.py check <교재 폴더>          (변환하지 않고 흠만 본다)

교재 폴더:
  정보.txt            머리말 (- 키: 값)
  문항.txt            문항·지문 본문  (여러 개로 나눠도 됨: 문항*.txt)
  그림/*.svg          선택 — 문항에서 [그림: 이름.svg] 로 부른다

문항.txt 짜임새 — `#문항 <번호>` / `#지문 <번호>` 로 토막을 나눈다.

    #문항 1-01
    영역: 1계 미분방정식
    유형: 변수분리형
    형식: 객관식
    정답: 3
    난이도: 3
    [문제]
    미분방정식 $y' = 2xy$ 의 일반해는?
    [선택지]
    1. …
    [해설]
    …

    #지문 P1                 (여러 문항이 함께 보는 글이 있을 때 — 문항에 '지문: P1')
    제목: 데이터 압축
    [본문]
    첫 문단…

정보.txt 의 '- 시험 시간: 언어이해 15, 자료해석 15' 는 목차마다의 제한시간(분), '- 과목 책: 이름' 은 회차·해설이 차례로
나오는 책 한 권으로 묶는다. 선택지는 원본에 있는 수만큼 적는다 (4개든 5개든).

정보.txt 예: '- 과목: 공업수학1'. 목록에 없는 과목은 이름으로 교과군을 짐작하고,
과목을 전혀 알 수 없으면 '대학 과목'(대상: 대학생)으로 만든다.

본문 표기법은 docs/problem-schema.md 와 같다 ($수식$, **굵게**, __밑줄__, | 표 |, • 목록).
교재 내용은 저작물이므로 출력은 저장소에 넣지 않는다.
"""

import gzip
import hashlib
import json
import os
import re
import sys

# 과목·영역 이름 → 앱 과목(course): (id, 이름, 색, 교과군)
# assets/problems/*.json 의 subjectId·색과 같아야 한다 (같으면 한 과목으로 합쳐진다).
APT = ('apt', '인적성', '#0E7C86', 'apt')
APT_WORDS = ('인적성', 'NCS', '언어', '수리', '추리', '추론', '자료해석', '도식', '지각', '상식', '문제해결', '의사소통')
COURSES = {
    # 인적성·NCS
    '인적성': APT, '언어': APT, '수리': APT, '자료해석': APT, '추리': APT,
    '도식': APT, '공간': APT, '지각': APT, '상식': APT,
    'NCS': ('ncs', 'NCS', '#0E7C86', 'apt'),
    # 교과 (앱에 이미 있는 과목과 같은 id)
    '지구과학Ⅰ': ('earth1', '지구과학Ⅰ', '#169C6B', 'sci'),
    '지구과학1': ('earth1', '지구과학Ⅰ', '#169C6B', 'sci'),
    '지구과학': ('earth1', '지구과학Ⅰ', '#169C6B', 'sci'),
    '물리학Ⅰ': ('phy1', '물리학Ⅰ', '#2F6BFF', 'sci'),
    '물리학1': ('phy1', '물리학Ⅰ', '#2F6BFF', 'sci'),
    '물리학Ⅱ': ('phy2', '물리학Ⅱ', '#1D4ED8', 'sci'),
    '물리학2': ('phy2', '물리학Ⅱ', '#1D4ED8', 'sci'),
    '통합과학': ('integ', '통합과학', '#0EA5E9', 'sci'),
    '수학': ('math', '고등수학', '#E0703B', 'math'),
    '수학Ⅰ': ('math', '고등수학', '#E0703B', 'math'),
    '수학Ⅱ': ('math', '고등수학', '#E0703B', 'math'),
    '확률과 통계': ('math', '고등수학', '#E0703B', 'math'),
    '미적분': ('math', '고등수학', '#E0703B', 'math'),
    '기하': ('math', '고등수학', '#E0703B', 'math'),
    # 기하의 중단원 이름이 인적성 '공간'(공간지각) 으로 잘못 가지 않게 — 긴 이름이 먼저 맞는다
    '공간도형': ('math', '고등수학', '#E0703B', 'math'), '공간좌표': ('math', '고등수학', '#E0703B', 'math'),
    '공간벡터': ('math', '고등수학', '#E0703B', 'math'), '평면벡터': ('math', '고등수학', '#E0703B', 'math'),
    '이차곡선': ('math', '고등수학', '#E0703B', 'math'), '평면곡선': ('math', '고등수학', '#E0703B', 'math'),
    '벡터': ('math', '고등수학', '#E0703B', 'math'),
}
EMATH1 = ('emath1', '공업수학1', '#6D4AFF', 'univ')
EMATH2 = ('emath2', '공업수학2', '#5B3FD6', 'univ')
CALC1 = ('calc1', '미분적분학1', '#C2410C', 'univ')
CALC2 = ('calc2', '미분적분학2', '#9A3412', 'univ')
COURSES.update({
    '공업수학1': EMATH1, '공업수학Ⅰ': EMATH1, '공업수학 1': EMATH1,
    '공업수학2': EMATH2, '공업수학Ⅱ': EMATH2, '공업수학 2': EMATH2,
    '미분적분학1': CALC1, '미분적분학Ⅰ': CALC1, '미분적분학 1': CALC1,
    '미분적분학2': CALC2, '미분적분학Ⅱ': CALC2, '미분적분학 2': CALC2,
    # 예전 이름도 같은 과목으로 받는다
    '미적분학1': CALC1, '미적분학Ⅰ': CALC1, '미적분학 1': CALC1,
    '미적분학2': CALC2, '미적분학Ⅱ': CALC2, '미적분학 2': CALC2,
})
# 과목을 전혀 알 수 없을 때 (정보.txt 에 과목이 없고, 영역 이름으로도 짐작할 수 없음)
DEFAULT_COURSE = ('univ', '대학 과목', '#6D4AFF', 'univ')

# 대학생이 고르는 학교 (lib/core/problem.dart kUniversities · server/http-util.js UNIVERSITIES 와 같아야 한다)
UNIVERSITIES = (
    '한양대', '서울대', '연세대', '고려대', '서강대', '성균관대', '중앙대', '경희대', '한국외대', '서울시립대',
    '건국대', '동국대', '홍익대', '국민대', '숭실대', '세종대', '단국대', '광운대', '명지대', '상명대',
    '가톨릭대', '이화여대', '숙명여대', '서울과기대', '한국항공대', '인하대', '인천대', '아주대', '가천대', '한국공학대',
    '한국기술교육대', 'KAIST', 'POSTECH', 'UNIST', 'GIST', 'DGIST', '부산대', '경북대', '전남대', '충남대',
    '충북대', '전북대', '강원대', '경상국립대', '부경대', '울산대', '가야대', '가톨릭관동대', '가톨릭꽃동네대', '가톨릭상지대',
    '감리교신학대', '강남대', '강동대', '강릉영동대', '강릉원주대', '강서대', '강원도립대', '거제대', '건양대', '건양사이버대',
    '경국대', '경기과기대', '경기대', '경남대', '경남도립거창대', '경남도립남해대', '경남정보대', '경동대', '경민대', '경복대',
    '경북과학대', '경북보건대', '경북전문대', '경성대', '경운대', '경인교대', '경인여대', '경일대', '경찰대', '경희사이버대',
    '계명대', '계명문화대', '계원예대', '고려사이버대', '고신대', '공군사관학교', '공주교대', '공주대', '광신대', '광양보건대',
    '광주가톨릭대', '광주교대', '광주대', '광주보건대', '광주여대', '구미대', '구세군사관학교', '국군간호사관학교', '국제대', '국제사이버대',
    '군산간호대', '군산대', '군장대', '극동대', '글로벌사이버대', '금강대', '금오공대', '기독간호대', '김천대', '김포대',
    '김해대', '나사렛대', '나주대', '남부대', '남서울대', '농협대', '대경대', '대구가톨릭대', '대구공업대', '대구과학대',
    '대구교대', '대구대', '대구보건대', '대구사이버대', '대구예대', '대구한의대', '대덕대', '대동대', '대림대', '대신대',
    '대원대', '대전가톨릭대', '대전과기대', '대전대', '대전보건대', '대전신학대', '대진대', '덕성여대', '동강대', '동남보건대',
    '동덕여대', '동명대', '동서대', '동서울대', '동신대', '동아대', '동아방송예대', '동아보건대', '동양대', '동양미래대',
    '동원과기대', '동원대', '동의과학대', '동의대', '두원공대', '디지털서울문화예대', '루터대', '마산대', '명지전문대', '목원대',
    '목포가톨릭대', '목포과학대', '목포대', '목포해양대', '문경대', '배재대', '배화여대', '백석대', '백석문화대', '백제예대',
    '부산가톨릭대', '부산경상대', '부산과기대', '부산교대', '부산디지털대', '부산보건대', '부산여대', '부산예대', '부산외대', '부산장신대',
    '부천대', '사이버한국외대', '삼육대', '삼육보건대', '상지대', '서경대', '서영대', '서울교대', '서울기독대', '서울디지털대',
    '서울사이버대', '서울신학대', '서울여대', '서울여자간호대', '서울예대', '서울장신대', '서울한영대', '서원대', '서일대', '서정대',
    '선린대', '선문대', '성결대', '성공회대', '성신여대', '성운대', '세경대', '세명대', '세종사이버대', '세한대',
    '송곡대', '송원대', '송호대', '수성대', '수원가톨릭대', '수원과학대', '수원대', '수원여대', '순복음총회신학교', '순천대',
    '순천제일대', '순천향대', '숭실사이버대', '숭의여대', '신경주대', '신구대', '신라대', '신성대', '신안산대', '신한대',
    '아신대', '아주자동차대', '안동과학대', '안산대', '안양대', '여주대', '연성대', '연암공대', '연암대', '영남대',
    '영남신학대', '영남외대', '영남이공대', '영산대', '영산선학대', '영진사이버대', '영진전문대', '예수대', '예원예대', '오산대',
    '용인대', '용인예술과학대', '우석대', '우송대', '우송정보대', '울산과학대', '웅지세무대', '원광대', '원광디지털대', '원광보건대',
    '위덕대', '유원대', '유한대', '육군사관학교', '을지대', '인덕대', '인제대', '인천가톨릭대', '인하공전', '장로회신학대',
    '장안대', '재능대', '전남과학대', '전남도립대', '전북과학대', '전주교대', '전주기전대', '전주대', '전주비전대', '정석대',
    '제주관광대', '제주국제대', '제주대', '제주한라대', '조선간호대', '조선대', '조선이공대', '중부대', '중앙승가대', '중원대',
    '진주교대', '진주보건대', '차의과학대', '창신대', '창원대', '창원문성대', '청강문화산업대', '청암대', '청운대', '청주교대',
    '청주대', '초당대', '총신대', '추계예대', '춘천교대', '춘해보건대', '충남도립대', '충북도립대', '충북보건과학대', '충청대',
    '칼빈대', '태재대', '평택대', '포항대', '한경국립대', '한국골프과기대', '한국관광대', '한국교원대', '한국교통대', '한국농수산대',
    '한국방송통신대', '한국복지사이버대', '한국성서대', '한국승강기대', '한국에너지공대', '한국열린사이버대', '한국영상대', '한국예술종합학교', '한국전통문화대', '한국체대',
    '한국침례신학대', '한국폴리텍대', '한국해양대', '한남대', '한동대', '한라대', '한림대', '한림성심대', '한밭대', '한서대',
    '한성대', '한세대', '한신대', '한양사이버대', '한양여대', '한영대', '한일장신대', '해군사관학교', '협성대', '혜전대',
    '호남대', '호남신학대', '호산대', '호서대', '호원대', '화성의과학대', '화신사이버대',
)

# 교과군별 기본 대상 학년 (정보.txt 에 '대상 학년' 이 없을 때) — 대학 과목은 모든 대학생('대학생'), 학교별로 나누려면 정보.txt 에 '학교: 인하대'
DEFAULT_GRADES = {'apt': ['취준'], 'univ': ['대학생'], 'sci': ['고2', '고3', 'N수'], 'math': ['고1', '고2', '고3', 'N수'],
                  'kor': ['고1', '고2', '고3', 'N수'], 'eng': ['고1', '고2', '고3', 'N수'], 'soc': ['고1', '고2', '고3', 'N수']}

# 목록에 없는 과목 이름(일반물리학·선형대수 / 국어·화학Ⅰ·한국사 …)은 이름으로 교과군을 짐작해 새 과목으로 만든다.
# 대학에서만 쓰는 이름을 먼저 본다 ('선형대수' 가 고등 수학으로, '일반물리학' 이 고등 과학으로 가지 않게).
UNIV_NAME = re.compile(
    r'^일반\s*(물리|화학|생물|수학)|대학\s*((경제\s*)?수학(?!능력)|물리|화학|영어)|(공업|공학|이산|금융|경영)\s*수학|미분적분학|미적분학|선형\s*대수|현대\s*대수|추상\s*대수'
    r'|미분\s*방정식|복소\s*(해석|함수)|해석학|위상수학|정수론|수치\s*해석|수리\s*통계|확률론|확률\s*통계론|통계학|통계\s*역학|통계\s*열역학'
    r'|(현대|고전|양자|전산|수리)\s*물리|양자\s*역학|(유기|무기|물리|분석|생|고분자)\s*화학|분자\s*생물|세포\s*생물|미생물학|공학|경제학|경영학|사회학|정치학|법학|개론$|원론$')
GROUP_HINTS = (
    ('kor', ('국어', '문학', '독서', '화법', '작문', '언어와 매체', '비문학')),
    ('eng', ('영어', '영문', 'English', 'TOEIC', '토익')),
    ('math', ('수학', '대수', '기하', '미적', '확률', '통계')),
    ('sci', ('물리', '화학', '생명', '지구', '과학', '생물')),
    ('soc', ('사회', '역사', '한국사', '세계사', '지리', '윤리', '경제', '정치', '법')),
)
GENERIC_COLORS = ('#C2410C', '#7C3AED', '#0F766E', '#BE185D', '#4D7C0F', '#B45309', '#1D4ED8', '#9D174D')


def generic_course(name):
    group = 'univ' if UNIV_NAME.search(name) else next((g for g, keys in GROUP_HINTS if any(k in name for k in keys)), 'univ')
    color = GENERIC_COLORS[int(hashlib.md5(name.encode()).hexdigest(), 16) % len(GENERIC_COLORS)]
    return (stable_slug(name), name, color, group)


# 대학 과목인지 고등 과목인지 이름만으로는 알 수 없는 것 — 추측해서 바꾸지 않고 경고만 낸다.
# ('미적분학1' 처럼 번호가 있으면 대학 과목. '미적분학의 기본정리' 는 고등 단원 이름)
UNSURE_NAME = re.compile(r'^(미적분학(?!\s*(?:[12ⅠⅡ](?!\d)|의))|경제\s*수학)')


def subject_names(text):
    """과목 칸을 과목 이름들로 나눈다 ('공업수학1·2', '공업수학1, 미분적분학2 (중간)')."""
    text = re.sub(r'[(（\[][^)）\]]*[)）\]]', ' ', text or '')
    return [x.strip() for x in re.split(r'[,，、/·&+]', text) if re.search(r'[^\s0-9ⅠⅡⅢ]', x)]


def listed_course(name):
    """COURSES 에서 앞머리가 맞는 과목 (없으면 None). 긴 이름을 먼저 본다 ('미분적분학1' 이 고등 '미적분' 으로 가지 않게)."""
    return next((COURSES[k] for k in sorted(COURSES, key=lambda k: -len(k)) if name.startswith(k)), None)


def is_univ_subject(text):
    """과목 칸에 대학 과목만 분명히 적혀 있는지. 고등·인적성 이름이 섞였거나 애매하면 False."""
    def univ(name):
        c = listed_course(name)
        if c:  # 고등·인적성 이름으로 시작해도 이름 앞부터 대학 과목이면 대학 ('수리통계학' 은 인적성 '수리' 가 아니다)
            return c[3] == 'univ' or bool(UNIV_NAME.match(name) and not UNSURE_NAME.match(name))
        return bool(UNIV_NAME.search(name))
    names = subject_names(text)
    return bool(names) and all(univ(n) for n in names)


def unsure_subject(text):
    """과목 이름이 대학인지 고등인지 애매하면 경고 글, 아니면 ''."""
    name = next((n for n in subject_names(text) if UNSURE_NAME.match(n)), '')
    if not name:
        return ''
    hint = '대학 과목이면 미분적분학1 · 미분적분학2 처럼, 고등 과목이면 미적분 으로' if name.startswith('미적분학') \
        else '대학 과목이면 대학 경제수학 처럼'
    return f'과목 "{name}" 이 대학 과목인지 고등 과목인지 알 수 없어 고등 과목으로 두었어요 — {hint} 적어 주세요'


def level_of(group, grades):
    """학교급 — 대상 학년에 중·고등이 적혀 있으면 그대로, 아니면 대학 과목은 대학."""
    school = [g for g in grades if g not in UNIVERSITIES]  # '중앙대'·'고려대' 를 중·고등으로 보지 않게
    if school and len(school) == len(grades) and all(g.startswith('중') for g in school):
        return 'mid'
    if group == 'univ' and not any(g.startswith(('중', '고', 'N수')) for g in school):
        return 'univ'
    return 'high'


def track_of(group):
    """정보.txt 에 '시험' 이 없을 때의 시험 구분."""
    return '공통' if group == 'apt' else '대학' if group == 'univ' else '수능'

STAGES = ('개념', '유형', '기출', 'N제', '모의고사')
CONCEPT_KINDS = ('개념', '실전개념', '공식 정리')
SECTIONS = ('문제', '선택지', '해설', '본문', '보기', '채점기준')
CIRCLED = '①②③④⑤⑥⑦⑧⑨'
# <보기> 항목 머리 (ㄱ. ㄴ. ㄷ. / 가. 나. / (가) (나))
BOX_HEAD = re.compile(r'^\s*(?:\(?\s*([ㄱ-ㅎ가-힣])\s*[.)]|\(\s*([ㄱ-ㅎ가-힣])\s*\))\s*(.*)$')


def read_info(path):
    """정보.txt 머리말 (- 키: 값). 표가 있으면 무시한다 (문항.txt 가 참이다)."""
    meta = {}
    if not os.path.exists(path):
        return meta
    for raw in open(path, encoding='utf-8'):
        m = re.match(r'^-\s*([^:：]+)[:：]\s*(.*)$', raw.rstrip('\n'))
        if m:
            meta[m.group(1).strip()] = m.group(2).strip()
    return meta


def parse_blocks(text):
    """문항.txt → [{'kind': '문항'|'지문'|'개념', 'no': …, 'head': {…}, 'body': {구역: 글}}]"""
    out = []
    cur = None
    sec = None
    for raw in text.splitlines():
        line = raw.rstrip()
        m = re.match(r'^#\s*(문항|지문|개념)\s+(\S.*)$', line)
        if m:
            cur = {'kind': m.group(1), 'no': m.group(2).strip(), 'head': {}, 'body': {}}
            out.append(cur)
            sec = None
            continue
        if cur is None:
            continue
        m = re.match(r'^\[\s*([^\]]+?)\s*\]\s*$', line)
        if m and m.group(1) in SECTIONS:
            sec = m.group(1)
            cur['body'].setdefault(sec, [])
            continue
        if sec is None:
            m = re.match(r'^([^:：\[]{1,12})[:：]\s*(.*)$', line)
            if m:
                cur['head'][m.group(1).strip()] = m.group(2).strip()
            continue
        cur['body'][sec].append(line)
    for b in out:
        b['body'] = {k: '\n'.join(v).strip('\n') for k, v in b['body'].items()}
    return out


def clean(text, figs, problems, where):
    """빈 줄을 문단으로 남기고 [그림: …] 을 SVG 로 바꾼다."""
    def fig(m):
        name = m.group(1).strip()
        path = figs.get(name) or figs.get(name + '.svg')
        if not path:
            problems.append(f'{where}: 그림 "{name}" 을 찾지 못했어요')
            return '[그림 없음]'
        svg = open(path, encoding='utf-8').read().strip()
        svg = re.sub(r'<\?xml.*?\?>', '', svg, flags=re.S).strip()
        return '[[svg]]' + svg + '[[/svg]]'

    s = re.sub(r'\[\s*그림\s*[:：]\s*([^\]]+)\]', fig, text)
    s = re.sub(r'\n{3,}', '\n\n', s)
    return s.strip()


def read_minutes(text, sections, problems):
    """'시험 시간: 언어이해 15, 자료해석 15' → {목차: 분}. 이름은 목차 전체나 그 끝말 ('1회 언어이해'). 숫자만 적으면 모든 목차에."""
    out, names = {}, list(dict.fromkeys(sections))
    for part in [x.strip() for x in re.split(r'[,，/]', text) if x.strip()]:
        m = re.match(r'^(.*?)\s*(\d+)\s*분?$', part)
        hit = [s for s in names if m and (not m.group(1) or s == m.group(1) or s.endswith(' ' + m.group(1)))]
        if not hit:
            problems.append(f'정보.txt 시험 시간 "{part}" 에 맞는 목차가 없어요 (예: 언어이해 15)')
        for s in hit:
            out[s] = int(m.group(2))
    if text.strip():
        problems += [f'정보.txt 시험 시간에 "{s}" 가 빠졌어요' for s in names if s not in out]
    return out


def parse_rubric(text):
    """[채점기준] 줄들 → [{'text','points'}]. "치환을 바르게 세운다 (2점)" / "치환 | 2" / "- 최종 답 1점"."""
    out = []
    for line in (text or '').splitlines():
        t = line.strip().lstrip('-•·*').strip()
        if not t:
            continue
        m = re.match(r'^(.*?)[\s|:·\-]*\(?\s*(\d+)\s*점?\s*\)?\s*$', t)
        if m and m.group(1).strip():
            out.append({'text': m.group(1).strip(), 'points': int(m.group(2))})
        else:
            out.append({'text': t, 'points': 1})
    return out


def split_choices(text, problems, where):
    """선택지 글 → ['첫 선택지', …] (번호·동그라미 번호를 떼어 낸다)."""
    items, cur = [], None
    for line in text.splitlines():
        m = re.match(r'^\s*(?:\(?(\d)\)|(\d)\.|([' + CIRCLED + r']))\s*(.*)$', line)
        if m:
            if cur is not None:
                items.append('\n'.join(cur).strip())
            cur = [m.group(4)]
        elif cur is not None:
            cur.append(line)
        elif line.strip():
            problems.append(f'{where}: 선택지 번호가 없는 줄 — {line.strip()[:20]}')
    if cur is not None:
        items.append('\n'.join(cur).strip())
    return [c for c in items if c]


def split_box(text):
    """<보기> 글 → ['ㄱ. …', 'ㄴ. …'] (머리 글자는 그대로 남긴다 — 선택지가 그 글자를 가리킨다)."""
    items, cur = [], None
    for line in text.splitlines():
        if BOX_HEAD.match(line):
            if cur is not None:
                items.append('\n'.join(cur).strip())
            cur = [line.strip()]
        elif cur is not None:
            cur.append(line)
        elif line.strip():
            cur = [line.strip()]
    if cur is not None:
        items.append('\n'.join(cur).strip())
    return [c for c in items if c]


def course_of(*keys, generic=(), default=DEFAULT_COURSE, subject=()):
    """과목 → 영역 → 정보.txt 과목 순으로 먼저 맞는 과목을 쓴다.

    이름의 앞머리만 본다 ('해양 지각' 이 인적성 '지각' 으로 가지 않게).
    목록에 하나도 없으면 generic 이름(과목 칸) 중 첫 번째로 새 과목을 만들고, 그것도 없으면 default.
    subject: 과목 칸의 글 (문항의 과목, 교재의 과목 순). 처음 적힌 것이 분명한 대학 과목이면
    '공간벡터'·'수리모형' 같은 단원 이름이 고등·인적성 과목으로 끌고 가지 못한다.
    """
    univ_only = is_univ_subject(next((s for s in subject if (s or '').strip()), ''))
    for key in keys:
        key = (key or '').strip()
        if not key:
            continue
        c = listed_course(key)
        if c and not (univ_only and c[3] != 'univ'):
            return c
    for name in generic:
        name = (name or '').strip()
        if name:
            return generic_course(name)
    return default


def fallback_course(meta, names):
    """정보.txt 에 과목이 없을 때 쓸 과목 — 대학 과목. names 는 문항의 영역·단원 이름들.

    인적성 말이 보이거나, 아는 과목 이름이 섞여 있거나, 대상 학년이 대학생이 아닌 옛 교재는 예전처럼 인적성으로 둔다.
    """
    who = [g.strip() for g in re.split(r'[,，·/]', meta.get('대상 학년', '')) if g.strip()]
    if any(g != '대학생' and g not in UNIVERSITIES for g in who):
        return APT
    if any(course_of(n, default=None) or any(w in n for w in APT_WORDS) for n in [meta.get('교재명', ''), *names] if n):
        return APT
    return DEFAULT_COURSE


# 흔한 한글 낱말 → 영문 (id 를 사람이 읽을 수 있게). 긴 낱말을 먼저 둔다.
WORDS = (
    ('공업수학', 'emath'), ('미분적분학', 'calc'), ('미적분학', 'calc'),
    # 영역·과목
    ('자료해석', 'data'), ('언어이해', 'lang'), ('공간지각', 'sp'), ('창의수리', 'cre'),
    ('언어추리', 'lrea'), ('수리추론', 'nrea'), ('수열추리', 'srea'), ('디지털역량', 'digi'),
    ('지구과학', 'earth'), ('통합과학', 'integ'), ('물리학', 'phy'), ('확률과 통계', 'prob'),
    ('한국사', 'hist'), ('언어', 'lang'), ('수리', 'num'), ('수열', 'seq'), ('자료', 'data'),
    ('추리', 'rea'), ('추론', 'rea'), ('도식', 'dia'), ('도형', 'fig'), ('공간', 'sp'),
    ('지각', 'per'), ('상식', 'gen'), ('인적성', 'apt'), ('이해', 'comp'),
    ('고체 지구', 'solid'), ('고체', 'solid'), ('대기와 해양', 'air'), ('대기', 'air'),
    ('해양', 'sea'), ('우주', 'space'), ('지구', 'earth'), ('수학', 'math'), ('과학', 'sci'),
    # 교재 종류·목차
    ('모의고사', 'mock'), ('유형', 'type'), ('연습', 'prac'), ('실전', 'real'), ('훈련', 'drill'),
    ('수업', 'cls'), ('숙제', 'hw'), ('기출', 'gc'), ('변형', 'var'), ('심화', 'adv'),
    ('예제', 'ex'), ('오답', 'wrong'), ('보기', 'ex'),
)


def slug(s):
    for a, b in WORDS:
        s = s.replace(a, b)
    return re.sub(r'[^0-9A-Za-z]+', '-', s).strip('-').lower() or 'book'


def stable_slug(text):
    """이름 → id 토막. 한글이 영문으로 옮겨지지 못해 떨어져 나가면 (그래서 다른 이름과
    구별되지 않으면) 짧은 지문을 붙인다. 같은 이름은 늘 같은 토막이 된다."""
    mapped = text
    for a, b in WORDS:
        mapped = mapped.replace(a, b)
    base = slug(text)
    if base == 'book' or re.search(r'[가-힣]', mapped):
        base = f'{base}-{hashlib.md5(text.encode()).hexdigest()[:4]}'
    return base


def item_slug(no, used):
    """문항번호 → id 꼬리 (겹치면 지문을 붙여 가른다)."""
    base = stable_slug(no)
    if base in used:
        base = f'{base}-{hashlib.md5(no.encode()).hexdigest()[:4]}'
    used.add(base)
    return base


LESSON3D_MAX = 400 * 1024
LESSON3D_BAD = [
    (r'<\s*(iframe|object|embed|link|form)\b', '<{0}> 태그는 쓸 수 없어요'),
    (r'\b(fetch|XMLHttpRequest|WebSocket|EventSource|sendBeacon)\b', '{0} (인터넷 통신)은 쓸 수 없어요'),
    (r'\bimport\s*\(|^\s*import\s+.+\s+from\s', '모듈 불러오기(import)는 쓸 수 없어요'),
    (r'\b(localStorage|sessionStorage|indexedDB|document\.cookie)\b', '{0} (저장소)는 쓸 수 없어요'),
    (r'\bwindow\.(open|location)\b|\blocation\.(href|assign|replace)\b', '{0} (주소 이동)은 쓸 수 없어요'),
]


def load_lesson3d(folder, name, problems, where):
    """`3D수업: 파일.html` → 앱에 넣을 HTML 글. 교재 폴더(또는 그 안의 3D수업 폴더)에서 찾고, 안 맞는 곳은 problems 에 적는다."""
    name = name.strip().strip('"')
    path = None
    for d in (folder, os.path.join(folder, '3D수업'), os.path.join(folder, '3D')):
        for cand in (name, name + '.html'):
            q = os.path.join(d, cand)
            if os.path.isfile(q):
                path = q
                break
        if path:
            break
    if not path:
        problems.append(f'{where}: 3D수업 파일 "{name}" 을 찾지 못했어요 (교재 폴더나 3D수업 폴더에 넣어 주세요)')
        return ''
    raw = open(path, 'rb').read()
    try:
        html = raw.decode('utf-8-sig')
    except UnicodeDecodeError:
        problems.append(f'{where}: "{name}" 은 UTF-8 로 저장해 주세요')
        return ''
    # 미리보기용 런타임 불러오기는 앱이 자기 것을 끼우므로 뺀다
    html = re.sub(r'<script\b[^>]*\bsrc\s*=\s*["\'][^"\']*solvit3d[^"\']*["\'][^>]*>\s*</script>\s*', '', html, flags=re.I)
    html = html.replace('<!--SOLVIT3D-->', '')
    if 'Solvit3D.lesson(' not in html:
        problems.append(f'{where}: "{name}" 에 Solvit3D.lesson( … ) 이 없어요 — 양식 파일을 바탕으로 만들어 주세요')
    if len(html.encode('utf-8')) > LESSON3D_MAX:
        problems.append(f'{where}: "{name}" 이 너무 커요 ({len(html.encode("utf-8")) // 1024}KB > {LESSON3D_MAX // 1024}KB) — 그림은 코드로 그리고, 큰 데이터는 줄여 주세요')
    for u in re.findall(r'https?://[^\s"\'<>)]+', html):
        if u.startswith(('http://www.w3.org/', 'https://www.w3.org/')):
            continue
        problems.append(f'{where}: "{name}" 에 인터넷 주소가 있어요 ({u[:60]}) — 외부 파일·라이브러리는 못 써요')
        break
    for pat, msg in LESSON3D_BAD:
        m = re.search(pat, html, flags=re.M)
        if m:
            problems.append(f'{where}: "{name}" — ' + msg.format(m.group(1) if m.groups() else m.group(0)))
    return html


def build(folder, outdir=None):
    meta = read_info(os.path.join(folder, '정보.txt'))
    srcs = sorted(f for f in os.listdir(folder) if f.startswith('문항') and f.endswith('.txt'))
    if not srcs:
        raise SystemExit(f'{folder} 안에 문항.txt 가 없어요')
    blocks = []
    for f in srcs:
        blocks += parse_blocks(open(os.path.join(folder, f), encoding='utf-8').read())

    figdir = os.path.join(folder, '그림')
    figs = {}
    if os.path.isdir(figdir):
        for f in os.listdir(figdir):
            if f.lower().endswith('.svg'):
                figs[f] = figs[os.path.splitext(f)[0]] = os.path.join(figdir, f)

    title = re.sub(r'\s*문항.*$', '', meta.get('교재명', os.path.basename(folder))).strip()
    series = meta.get('시리즈', '').split('(')[0].strip() or title.split()[0]
    num = re.search(r'(\d+)\s*회(?:차)?', title)
    # id: 시리즈 + 꼬리 (회차 번호, 없으면 교재명에서 시리즈를 뺀 나머지).
    # 교재명이 시리즈로 시작하지 않으면 교재명만 쓴다 (이름이 겹쳐 쌓이지 않게).
    if title.startswith(series):
        rest = title[len(series):].strip()
        head = stable_slug(series)
    else:
        rest = ''
        head = stable_slug(title)
    if num:
        tail = f'-{int(num.group(1)):02d}'
    else:
        tail = f'-{stable_slug(rest)}' if rest else ''
    book_id = head + tail
    book_course = course_of(meta.get('과목', ''), generic=[meta.get('과목', '')], subject=[meta.get('과목', '')])
    fallback = book_course
    if not meta.get('과목', '').strip():
        fallback = book_course = fallback_course(
            meta, [b['head'].get(k, '') for b in blocks if b['kind'] != '지문' for k in ('과목', '영역')])
    grades = [g.strip() for g in re.split(r'[,，·/]', meta.get('대상 학년', '')) if g.strip()] \
        or DEFAULT_GRADES.get(book_course[3], ['대학생'])

    problems = [f'정보.txt: {x}' for x in [unsure_subject(meta.get('과목', ''))] if x]
    passages, items, concept_blocks = [], [], []
    seen = set()
    for b in blocks:
        if b['no'] in seen:
            problems.append(f'{b["kind"]} {b["no"]}: 번호가 겹쳐요')
        seen.add(b['no'])
        if b['kind'] == '개념':
            concept_blocks.append(b)
        else:
            (passages if b['kind'] == '지문' else items).append(b)

    used = set()
    pass_json = []
    for b in passages:
        body = clean(b['body'].get('본문', ''), figs, problems, f'지문 {b["no"]}')
        if not body:
            problems.append(f'지문 {b["no"]}: [본문] 이 비어 있어요')
        p = {'id': f'{book_id}-p-{item_slug(b["no"], used)}', 'title': b['head'].get('제목', ''), 'body': body}
        if b['head'].get('출처'):
            p['source'] = b['head']['출처']
        pass_json.append(p)
    pass_ids = {b['no']: p['id'] for b, p in zip(passages, pass_json)}

    courses, all_ids = {}, []
    for b in items:
        where = f'문항 {b["no"]}'
        head, body = b['head'], b['body']
        area = head.get('영역', '')
        stem = clean(body.get('문제', ''), figs, problems, where)
        if not stem:
            problems.append(f'{where}: [문제] 가 비어 있어요')
        answer = head.get('정답', '').strip()
        kind = head.get('형식', '').strip()
        is_essay = kind.startswith('서술')
        # 서술형은 스스로 채점 — 최종 답은 있으면 보여 주고, 없어도 된다
        if not answer and not is_essay:
            problems.append(f'{where}: 정답이 비어 있어요 (앱 채점에 꼭 필요해요)')
        choices = split_choices(body.get('선택지', ''), problems, where) if body.get('선택지') else []
        box = split_box(clean(body.get('보기', ''), figs, problems, where)) if body.get('보기') else []
        is_choice = kind.startswith('객관') or (not kind and len(choices) >= 2)
        if is_choice and len(choices) < 2:
            problems.append(f'{where}: 객관식인데 선택지가 {len(choices)}개예요')
        if is_choice and answer and not re.fullmatch(r'[1-9]', answer):
            problems.append(f'{where}: 객관식 정답은 번호(1~5)로 적어 주세요 — 지금 "{answer}"')
        if is_choice and answer.isdigit() and choices and int(answer) > len(choices):
            problems.append(f'{where}: 정답 {answer}번인데 선택지는 {len(choices)}개예요')
        try:
            diff = max(1, min(5, int(re.sub(r'[^0-9]', '', head.get('난이도', '3')) or 3)))
        except ValueError:
            diff = 3
        cid, cname, color, group = course_of(head.get('과목', ''), area, meta.get('과목', ''),
                                            generic=[head.get('과목', ''), meta.get('과목', '')], default=fallback,
                                            subject=[head.get('과목', ''), meta.get('과목', '')])
        if unsure_subject(head.get('과목', '')):
            problems.append(f'{where}: {unsure_subject(head["과목"])}')
        course = courses.setdefault(cid, {
            'subject': cname, 'subjectId': cid, 'color': color, 'group': group,
            'level': level_of(group, grades),
            'grades': grades, 'track': meta.get('시험', '').strip() or track_of(group),
            'passages': [], 'problems': []})
        p = {
            'id': f'{book_id}-{item_slug(b["no"], used)}',
            'unit': area or cname,
            'topic': head.get('유형', ''),
            'section': head.get('목차', '') or area or '',
            'difficulty': diff,
            'type': 'essay' if is_essay else 'choice' if is_choice else 'short',
            'stem': stem,
            'answer': answer,
            'solution': clean(body.get('해설', ''), figs, problems, where),
            'tags': [title],
        }
        if is_essay:
            rubric = parse_rubric(body.get('채점기준', ''))
            if rubric:
                p['rubric'] = rubric
            if not p['solution']:
                problems.append(f'{where}: 서술형은 스스로 채점할 때 볼 [해설] (모범 답안) 이 필요해요')
        if choices:
            p['choices'] = choices
        if box:
            p['boxItems'] = box
        if head.get('지문'):
            pid = pass_ids.get(head['지문'])
            if pid:
                p['passageId'] = pid
            else:
                problems.append(f'{where}: 지문 "{head["지문"]}" 을 찾지 못했어요')
        for key, field in (('머리표', 'label'), ('출처', 'source'), ('단위', 'answerUnit'), ('힌트', 'hint')):
            if head.get(key):
                p[field] = head[key]
        if head.get('배점'):
            try:
                p['points'] = int(re.sub(r'[^0-9]', '', head['배점']))
            except ValueError:
                pass
        course['problems'].append(p)
        all_ids.append(p['id'])

    # 개념 페이지 (#개념) — 과목은 문항과 같은 방식으로 고른다
    concept_ids = []
    for b in concept_blocks:
        where = f'개념 {b["no"]}'
        head = b['head']
        text = clean(b['body'].get('본문', ''), figs, problems, where)
        lesson = load_lesson3d(folder, head['3D수업'], problems, where) if head.get('3D수업') else ''
        if not text and not lesson:
            problems.append(f'{where}: [본문] 이 비어 있어요')
        kind = head.get('종류', '개념').strip() or '개념'
        if kind not in CONCEPT_KINDS:
            problems.append(f'{where}: 종류는 {" · ".join(CONCEPT_KINDS)} 중에서 골라 주세요 — 지금 "{kind}"')
            kind = '개념'
        area = head.get('영역', '')
        cid, cname, color, group = course_of(head.get('과목', ''), area, meta.get('과목', ''),
                                             generic=[head.get('과목', ''), meta.get('과목', '')], default=fallback,
                                             subject=[head.get('과목', ''), meta.get('과목', '')])
        if unsure_subject(head.get('과목', '')):
            problems.append(f'{where}: {unsure_subject(head["과목"])}')
        course = courses.setdefault(cid, {
            'subject': cname, 'subjectId': cid, 'color': color, 'group': group,
            'level': level_of(group, grades),
            'grades': grades, 'track': meta.get('시험', '').strip() or track_of(group),
            'passages': [], 'problems': []})
        c = {
            'id': f'{book_id}-c-{item_slug(b["no"], used)}',
            'title': head.get('제목', '').strip(),
            'kind': kind,
            'unit': area or cname,
            'topic': head.get('유형', ''),
            'section': head.get('목차', '') or '',
            'body': text,
        }
        if not c['title']:
            problems.append(f'{where}: 제목이 비어 있어요')
        links = [x.strip() for x in re.split(r'[,，/]', head.get('연결', '')) if x.strip()]
        if links:
            c['links'] = links
        if head.get('출처'):
            c['source'] = head['출처']
        if lesson:
            c['lesson3d'] = lesson
        course.setdefault('concepts', []).append(c)
        concept_ids.append(c['id'])

    for c in courses.values():
        c['units'] = list(dict.fromkeys(p['unit'] for p in c['problems']))
    if courses and pass_json:
        main_course = max(courses.values(), key=lambda c: len(c['problems']))
        main_course['passages'] = pass_json
    stage = meta.get('커리큘럼 단계', '모의고사').strip()
    main = max(courses.values(), key=lambda c: len(c['problems']))['subjectId'] if courses else fallback[0]
    schools = [x.strip() for x in re.split(r'[,，·/]', meta.get('학교', '')) if x.strip()]
    for x in schools:
        if x not in UNIVERSITIES:
            report_school = f'정보.txt 학교 "{x}" 는 학교 목록에 없어요 (예: 한양대, 인하대, KAIST)'
            problems.append(report_school)
    schools = [x for x in schools if x in UNIVERSITIES]
    wb = {
        'id': book_id, 'title': title, 'course': main,
        'stage': stage if stage in STAGES else '모의고사',
        'scope': '·'.join(x.strip() for x in re.split(r'[,，/]', meta.get('범위', '')) if x.strip()),
        'level': meta.get('수준', '기본').strip() or '기본',
        'publisher': meta.get('만든 곳', ''), 'series': series,
        'desc': ' — '.join(x for x in (meta.get('시리즈', ''), meta.get('범위', '').replace(' / ', ' · ')) if x),
        'problems': all_ids,
    }
    if concept_ids:
        wb['concepts'] = concept_ids
    if meta.get('과목 책', '').strip():  # 과목 책 한 권으로 보이기 (회차 · 해설이 차례로 나온다)
        wb['book'], wb['bookTitle'] = stable_slug(meta['과목 책'].strip()), meta['과목 책'].strip()
    minutes = read_minutes(meta.get('시험 시간', ''), [p['section'] for c in courses.values() for p in c['problems']], problems)
    if minutes:
        wb['minutes'] = minutes
    if schools:
        wb['schools'] = schools
    bundle = {'format': 'pulinote-bundle', 'version': 1, 'id': book_id, 'title': title,
              'courses': list(courses.values()), 'workbooks': [wb]}
    report = {'book': title, 'id': book_id, 'problems': len(all_ids), 'passages': len(pass_json),
              'concepts': len(concept_ids),
              'lessons3d': sum(1 for c in courses.values() for k in c.get('concepts', []) if k.get('lesson3d')),
              'choice': sum(1 for c in courses.values() for p in c['problems'] if p['type'] == 'choice'),
              'box': sum(1 for c in courses.values() for p in c['problems'] if p.get('boxItems')),
              'figures': len(set(figs.values())), 'issues': problems}
    want = meta.get('문항 수', '').strip()
    if want.isdigit() and int(want) != len(all_ids):
        report['issues'].append(f'정보.txt 는 {want}문항인데 문항.txt 에는 {len(all_ids)}개예요')
    if outdir:
        os.makedirs(outdir, exist_ok=True)
        raw = json.dumps(bundle, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
        path = os.path.join(outdir, f'{book_id}.pulinote')
        with open(path, 'wb') as f:
            f.write(gzip.compress(raw, 9))
        with open(os.path.join(outdir, f'{book_id}.json'), 'w', encoding='utf-8') as f:
            json.dump(bundle, f, ensure_ascii=False, indent=1)
        report['file'] = path
        report['bytes'] = os.path.getsize(path)
    return report


SELFTEST_INFO = """- 교재명: 보기 교재 01회차
- 시리즈: 보기 교재
- 과목: 인적성
- 커리큘럼 단계: 모의고사
- 범위: 언어이해 / 자료해석
- 대상 학년: 취준
- 과목 책: 보기 교재
- 시험 시간: 언어이해 15, 자료해석 15분, 추리 20
- 문항 수: 3
"""

SELFTEST_ITEMS = """#지문 P1
제목: 보기 지문

[본문]
첫 문단.

**굵은** 글이 있는 둘째 문단.

#문항 언어-01
영역: 언어이해
유형: 주제 찾기
형식: 객관식
정답: 2
난이도: 3
지문: P1
머리표: 유형 연습

[문제]
위 글의 주제로 알맞은 것은?

[선택지]
1. 첫째
2. 둘째
3. 셋째
4. 넷째
5. 다섯째

[해설]
둘째 문단에 있다.

#문항 자료-01
영역: 자료해석
형식: 객관식
정답: 1
배점: 2

[문제]
표에 대한 설명으로 옳은 것은?

| 구분 | 갑 | 을 |
|---|---|---|
| 값 | 30 | 45 |

[선택지]
1) 을이 크다
2) 갑이 크다

[해설]
$45 > 30$

#문항 추리-01
영역: 추리
형식: 단답형
정답: 7
단위: 개

[문제]
[그림: 보기.svg] 빈칸에 들어갈 수는?

[해설]
앞의 두 수를 더한다.
"""

SELFTEST_SVG = '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"></svg>'

SELFTEST_SCI_INFO = """- 교재명: 보기 과학 01회차
- 시리즈: 보기 과학
- 과목: 지구과학Ⅰ
- 커리큘럼 단계: 유형
- 범위: 고체 지구 / 대기와 해양
- 문항 수: 2
"""

SELFTEST_SCI_ITEMS = """#개념 C1
제목: 판 구조론 핵심
종류: 실전개념
영역: 고체 지구
유형: 판 구조론
목차: 수업문항
연결: 판 구조론, 맨틀 대류

[본문]
판의 경계는 세 가지이다.

$$v = f\\lambda$$

#문항 고체-01
영역: 고체 지구
유형: 판 구조론
형식: 객관식
정답: 3
난이도: 2
힌트: 순서대로 발전하였다.

[문제]
옳은 것만을 <보기>에서 있는 대로 고른 것은?

[보기]
ㄱ. 첫째 것은 옳다.
ㄴ. 둘째 것은 틀리다.
ㄷ. 셋째 것은 옳다.

[선택지]
1. ㄱ
2. ㄴ
3. ㄱ, ㄷ
4. ㄴ, ㄷ
5. ㄱ, ㄴ, ㄷ

[해설]
ㄴ 만 틀리다.

#문항 해양 지각-01
영역: 대기와 해양
형식: 단답형
정답: 35
단위: psu

[문제]
표층 염분을 구하시오.

[해설]
표에서 읽는다.
"""


def selftest():
    """스스로 만든 보기 교재로 변환기가 제대로 도는지 본다 (CI)."""
    import tempfile
    fails = []

    def eq(got, want, what):
        if got != want:
            fails.append(f'{what}: {got!r} ≠ {want!r}')

    # 기하 중단원(공간도형·공간좌표)이 인적성 '공간' 으로 가지 않는다
    eq(course_of('공간도형과 공간좌표')[0], 'math', '기하 중단원 과목')
    eq(course_of('공간지각')[0], 'apt', '인적성 공간지각 과목')

    with tempfile.TemporaryDirectory() as tmp:
        folder = os.path.join(tmp, '보기 교재 01회차')
        os.makedirs(os.path.join(folder, '그림'))
        for name, body in (('정보.txt', SELFTEST_INFO), ('문항.txt', SELFTEST_ITEMS),
                           (os.path.join('그림', '보기.svg'), SELFTEST_SVG)):
            with open(os.path.join(folder, name), 'w', encoding='utf-8') as f:
                f.write(body)
        out = os.path.join(tmp, 'out')
        rep = build(folder, out)
        eq(rep['issues'], [], '흠 없이 변환')
        eq(rep['problems'], 3, '문항 수')
        eq(rep['passages'], 1, '지문 수')
        eq(rep['choice'], 2, '객관식 수')
        with gzip.open(rep['file']) as f:
            bundle = json.loads(f.read().decode('utf-8'))
        eq(bundle['format'], 'pulinote-bundle', '묶음 형식')
        c = bundle['courses'][0]
        eq(c['group'], 'apt', '교과군')
        eq(c['grades'], ['취준'], '대상 학년')
        eq(c['units'], ['언어이해', '자료해석', '추리'], '영역 목록')
        eq([p['id'] for p in c['passages']], [rep['id'] + '-p-p1'], '지문 id')
        ps = {p['id'].rsplit('-', 2)[-2] + '-' + p['id'].rsplit('-', 1)[-1]: p for p in c['problems']}
        eq(sorted(ps), ['data-01', 'lang-01', 'rea-01'], '문항 id')
        lang = ps['lang-01']
        eq(lang['type'], 'choice', '객관식')
        eq(lang['answer'], '2', '정답')
        eq(len(lang['choices']), 5, '선택지 5개')
        eq(lang['choices'][1], '둘째', '선택지 글 (번호는 떼어 낸다)')
        eq(lang['passageId'], rep['id'] + '-p-p1', '지문 연결')
        eq(lang['label'], '유형 연습', '머리표')
        eq(lang['section'], '언어이해', '목차')
        data = ps['data-01']
        eq(data['points'], 2, '배점')
        assert '| 구분 | 갑 | 을 |' in data['stem'], '표가 그대로 남아야 한다'
        rea = ps['rea-01']
        eq(rea['type'], 'short', '단답형')
        eq(rea['answerUnit'], '개', '단위')
        assert rea['stem'].startswith('[[svg]]<svg'), '그림이 들어가야 한다'
        eq(bundle['workbooks'][0]['stage'], '모의고사', '커리큘럼 단계')
        eq(bundle['workbooks'][0]['scope'], '언어이해·자료해석', '범위 칩')
        eq(bundle['workbooks'][0]['minutes'], {'언어이해': 15, '자료해석': 15, '추리': 20}, '영역별 시험 시간')
        eq(bundle['workbooks'][0]['bookTitle'], '보기 교재', '과목 책 이름')
        eq(read_minutes('언어 9', ['1회 언어', '2회 언어'], []), {'1회 언어': 9, '2회 언어': 9}, '회차마다 같은 시간')
        why = []
        read_minutes('언어 9, 없는것 3', ['언어', '수리'], why)
        eq(len(why), 2, '맞는 목차가 없거나 빠진 시험 시간')

        # 흠을 일부러 넣어 보고 잡아내는지 본다
        with open(os.path.join(folder, '문항.txt'), 'w', encoding='utf-8') as f:
            f.write('#문항 A-01\n영역: 추리\n형식: 객관식\n정답: 9\n지문: 없음\n[문제]\n가\n[선택지]\n1. 가\n')
        bad = build(folder)
        want = ['객관식인데 선택지가 1개', '정답 9번인데 선택지는 1개', '지문 "없음" 을 찾지 못했',
                '3문항인데 문항.txt 에는 1개']
        for w in want:
            if not any(w in i for i in bad['issues']):
                fails.append(f'흠을 못 잡았어요: {w} — {bad["issues"]}')
    # 과학 교재 (보기 ㄱㄴㄷ 합답형 · 교과 과목 고르기)
    with tempfile.TemporaryDirectory() as tmp:
        folder = os.path.join(tmp, '보기 과학 01회차')
        os.makedirs(folder)
        for name, body in (('정보.txt', SELFTEST_SCI_INFO), ('문항.txt', SELFTEST_SCI_ITEMS)):
            with open(os.path.join(folder, name), 'w', encoding='utf-8') as f:
                f.write(body)
        rep = build(folder, os.path.join(tmp, 'out'))
        eq(rep['issues'], [], '과학 교재도 흠 없이 변환')
        eq(rep['box'], 1, '보기 합답형 수')
        eq(rep['concepts'], 1, '개념 수')
        with gzip.open(rep['file']) as f:
            sci_bundle = json.loads(f.read().decode('utf-8'))
        c = sci_bundle['courses'][0]
        wbs0 = sci_bundle['workbooks'][0]
        eq(c['subjectId'], 'earth1', '앱에 있는 지구과학Ⅰ 과목으로 들어간다')
        eq(c['group'], 'sci', '교과군')
        eq(c['grades'], ['고2', '고3', 'N수'], '대상 학년 (안 적으면 과학 기본값)')
        eq(c['track'], '수능', '시험')
        eq(c['units'], ['고체 지구', '대기와 해양'], '단원 순서')
        ps = {p['id']: p for p in c['problems']}
        solid = ps[rep['id'] + '-solid-01']
        eq(len(solid['boxItems']), 3, '보기 세 줄')
        eq(solid['boxItems'][1], 'ㄴ. 둘째 것은 틀리다.', '보기 머리 글자는 남긴다')
        eq(len(solid['choices']), 5, '선택지 5개')
        eq(solid['choices'][2], 'ㄱ, ㄷ', '합답형 선택지')
        eq(solid['answer'], '3', '정답은 번호')
        eq(solid['hint'], '순서대로 발전하였다.', '힌트')
        cn = c['concepts'][0]
        eq((cn['kind'], cn['title'], cn['section'], cn['links']), ('실전개념', '판 구조론 핵심', '수업문항', ['판 구조론', '맨틀 대류']), '개념 페이지')
        assert '$$v = f' in cn['body'], '개념 본문 수식 줄'
        eq(wbs0['concepts'], [cn['id']], '교재에 개념 id 목록')
        assert '<보기>' in solid['stem'], '문제 글은 그대로'
        # 한글이 떨어져 나가는 번호도 서로 갈린다 ('해양 지각-01' → sea-per-01 은 안 된다)
        sea = [i for i in ps if i.endswith('-01') and 'solid' not in i]
        eq(len(sea), 1, '둘째 문항 id')

    # 3D 수업 개념 (#개념 + 3D수업: 파일.html)
    with tempfile.TemporaryDirectory() as tmp:
        folder = os.path.join(tmp, '보기 3D 01회차')
        os.makedirs(os.path.join(folder, '3D수업'))
        with open(os.path.join(folder, '정보.txt'), 'w', encoding='utf-8') as f:
            f.write('- 교재명: 보기 3D 01회차\n- 과목: 수학Ⅱ\n- 대상 학년: 고3\n')
        with open(os.path.join(folder, '3D수업', '이중적분.html'), 'w', encoding='utf-8') as f:
            f.write('<html><head><script src="solvit3d-runtime.js"></script></head><body><script>Solvit3D.lesson({title:"x",steps:[{title:"a"}]})</script></body></html>')
        with open(os.path.join(folder, '문항.txt'), 'w', encoding='utf-8') as f:
            f.write('#개념 L1\n제목: 이중적분\n종류: 개념\n3D수업: 이중적분.html\n\n#문항 1\n형식: 단답형\n정답: 3\n[문제]\n가\n[해설]\n나\n')
        rep = build(folder, os.path.join(tmp, 'out'))
        eq(rep['issues'], [], '3D 수업 개념은 본문 없이도 흠 없다')
        eq(rep['lessons3d'], 1, '3D 수업 수')
        with gzip.open(rep['file']) as f:
            b3 = json.loads(f.read().decode('utf-8'))
        l3 = b3['courses'][0]['concepts'][0]
        assert 'Solvit3D.lesson(' in l3['lesson3d'], '3D 수업 글이 들어간다'
        assert 'solvit3d-runtime.js' not in l3['lesson3d'], '미리보기용 런타임 줄은 뺀다'
        # 흠: 파일 없음 · 인터넷 주소 · 통신
        with open(os.path.join(folder, '3D수업', '나쁨.html'), 'w', encoding='utf-8') as f:
            f.write('<script src="https://cdn.example.com/three.js"></script><script>fetch("x");Solvit3D.lesson({})</script>')
        with open(os.path.join(folder, '문항.txt'), 'a', encoding='utf-8') as f:
            f.write('\n#개념 L2\n제목: 나쁨\n3D수업: 나쁨.html\n\n#개념 L3\n제목: 없음\n3D수업: 없는파일.html\n')
        rep = build(folder, None)
        txt = ' | '.join(rep['issues'])
        for w in ('인터넷 주소', 'fetch', '없는파일.html'):
            assert w in txt, f'3D 수업 흠을 못 잡았어요: {w} — {txt}'

    # 학교별 대학 교재: '학교: 인하대' → 교재의 schools, 과목 대상은 모든 대학생
    with tempfile.TemporaryDirectory() as tmp:
        folder = os.path.join(tmp, '인하대 공업수학1 중간')
        os.makedirs(folder)
        with open(os.path.join(folder, '정보.txt'), 'w', encoding='utf-8') as f:
            f.write('- 교재명: 인하대 공업수학1 중간\n- 과목: 공업수학1\n- 학교: 인하대\n- 커리큘럼 단계: 기출\n')
        with open(os.path.join(folder, '문항.txt'), 'w', encoding='utf-8') as f:
            f.write('#문항 1\n형식: 단답형\n정답: 3\n[문제]\n가\n[해설]\n나\n')
        rep = build(folder, os.path.join(tmp, 'out'))
        eq(rep['issues'], [], '학교별 교재 흠 없음')
        with gzip.open(rep['file']) as f:
            bu = json.loads(f.read().decode('utf-8'))
        eq(bu['workbooks'][0].get('schools'), ['인하대'], '교재의 학교')
        eq(bu['courses'][0]['grades'], ['대학생'], '대학 과목 기본 대상은 모든 대학생')
        eq(bu['courses'][0]['track'], '대학', '대학 과목의 시험 구분')
        with open(os.path.join(folder, '정보.txt'), 'a', encoding='utf-8') as f:
            f.write('- 학교: 없는대학교\n')
        rep = build(folder, None)
        assert any('없는대학교' in x for x in rep['issues']), rep['issues']

    # 서술형: 정답 없어도 되고, [채점기준] → rubric, 모범 답안([해설]) 은 꼭
    with tempfile.TemporaryDirectory() as tmp:
        folder = os.path.join(tmp, '공업수학1 서술')
        os.makedirs(folder)
        with open(os.path.join(folder, '정보.txt'), 'w', encoding='utf-8') as f:
            f.write('- 교재명: 공업수학1 서술\n- 과목: 공업수학1\n- 학교: 인하대\n')
        with open(os.path.join(folder, '문항.txt'), 'w', encoding='utf-8') as f:
            f.write('#문항 1\n형식: 서술형\n[문제]\n$y\'+y=0$ 을 푸시오.\n[해설]\n$y=Ce^{-x}$\n'
                    '[채점기준]\n- 변수분리 (2점)\n- 적분 | 2\n- 일반해 1점\n'
                    '\n#문항 2\n형식: 서술형\n[문제]\n증명하시오.\n')
        rep = build(folder, os.path.join(tmp, 'out'))
        eq([x for x in rep['issues'] if '정답이 비어' in x], [], '서술형은 정답 없어도 됨')
        assert any('모범 답안' in x for x in rep['issues']), rep['issues']
        with gzip.open(rep['file']) as f:
            ps = json.loads(f.read().decode('utf-8'))['courses'][0]['problems']
        eq(ps[0]['type'], 'essay', '서술형')
        eq([r['points'] for r in ps[0]['rubric']], [2, 2, 1], '채점 기준 점수')

    # 목록에 없는 과목 (국어·중등 수학 …) → 이름으로 새 과목을 만든다
    with tempfile.TemporaryDirectory() as tmp:
        folder = os.path.join(tmp, '보기 국어 01회차')
        os.makedirs(folder)
        with open(os.path.join(folder, '정보.txt'), 'w', encoding='utf-8') as f:
            f.write('- 교재명: 보기 국어 01회차\n- 과목: 국어\n- 대상 학년: 중3\n')
        with open(os.path.join(folder, '문항.txt'), 'w', encoding='utf-8') as f:
            f.write('#문항 1\n영역: 문학\n형식: 단답형\n정답: 3\n[문제]\n가\n[해설]\n나\n')
        rep = build(folder, os.path.join(tmp, 'out'))
        eq(rep['issues'], [], '국어 교재도 흠 없이 변환')
        with gzip.open(rep['file']) as f:
            c = json.loads(f.read().decode('utf-8'))['courses'][0]
        eq((c['subject'], c['group'], c['level'], c['grades']), ('국어', 'kor', 'mid', ['중3']), '새 과목 (교과군·중등)')

    # 과목을 알 수 없거나 목록에 없는 이름 → 대학 기준. 고등·인적성으로 적힌 교재는 예전 그대로
    def courses_of(info, area, title='이름 없는 묶음'):
        with tempfile.TemporaryDirectory() as tmp:
            folder = os.path.join(tmp, title)
            os.makedirs(folder)
            with open(os.path.join(folder, '정보.txt'), 'w', encoding='utf-8') as f:
                f.write(info)
            with open(os.path.join(folder, '문항.txt'), 'w', encoding='utf-8') as f:
                f.write(f'#문항 1\n영역: {area}\n형식: 단답형\n정답: 3\n[문제]\n가\n[해설]\n나\n')
            with gzip.open(build(folder, os.path.join(tmp, 'out'))['file']) as f:
                c = json.loads(f.read().decode('utf-8'))['courses'][0]
            return (c['subject'], c['group'], c['level'], c['grades'], c['track'])

    high = ['고1', '고2', '고3', 'N수']
    for info, area, want in (
        ('', '1장', ('대학 과목', 'univ', 'univ', ['대학생'], '대학')),
        ('- 과목: 공업수학1\n', '1장', ('공업수학1', 'univ', 'univ', ['대학생'], '대학')),
        ('- 과목: 선형대수\n', '1장', ('선형대수', 'univ', 'univ', ['대학생'], '대학')),
        ('- 과목: 일반물리학1\n', '1장', ('일반물리학1', 'univ', 'univ', ['대학생'], '대학')),
        ('- 과목: 공업수학1\n- 대상 학년: 중앙대\n', '1장', ('공업수학1', 'univ', 'univ', ['중앙대'], '대학')),
        ('', '언어이해', ('인적성', 'apt', 'high', ['취준'], '공통')),
        ('', '창의수리', ('인적성', 'apt', 'high', ['취준'], '공통')),
        ('- 대상 학년: 취준\n', '1장', ('인적성', 'apt', 'high', ['취준'], '공통')),
        ('- 과목: 수학Ⅱ\n', '미분', ('고등수학', 'math', 'high', high, '수능')),
        ('- 과목: 화학Ⅰ\n', '1장', ('화학Ⅰ', 'sci', 'high', ['고2', '고3', 'N수'], '수능')),
        ('- 과목: 경제\n', '1장', ('경제', 'soc', 'high', high, '수능')),
    ):
        eq(courses_of(info, area), want, f'과목 고르기 ({info.strip() or "과목 없음"} / {area})')

    # 과목이 분명한 대학 과목이면 단원 이름이 고등수학·인적성으로 끌고 가지 못한다
    univ = ('univ', 'univ', ['대학생'], '대학')
    for subject in ('공업수학1', '공업수학2', '미분적분학1', '미분적분학2', '공업수학', '미분적분학', '선형대수', '수리통계학'):
        for area in ('벡터 미분', '공간벡터', '수리모형', '미적분학의 기본정리', '기하 급수', '확률과 통계', '이차곡선', '추리통계', '1장'):
            eq(courses_of(f'- 과목: {subject}\n', area), (subject, *univ), f'대학 과목 우선 ({subject} / {area})')
    eq(courses_of('- 과목: 공업수학1·2\n', '벡터 미분'), ('공업수학1', *univ), '대학 과목 묶음 표기')
    eq(courses_of('- 과목: 공업수학1\n', '공업수학2 벡터 미분'), ('공업수학2', *univ), '단원에 적은 다른 대학 과목은 따른다')
    # 고등·인적성 교재와, 문항마다 과목을 따로 적은 묶음은 예전 그대로
    for book, item, area, want in (
        ('수학Ⅱ', '', '공간벡터', 'math'), ('인적성', '', '수리모형', 'apt'), ('인적성', '', '공업수학1 문제', 'emath1'),
        ('물리학Ⅰ', '', '벡터', 'math'), ('공업수학1, 수학Ⅱ', '', '벡터', 'math'), ('', '', '벡터', 'math'),
        ('공업수학1', '물리학Ⅰ', '벡터', 'phy1'), ('공업수학1', '인적성', '벡터', 'apt'), ('공업수학1', '화학Ⅰ', '벡터', 'math'),
        ('인적성', '공업수학2', '수리모형', 'emath2'), ('수학Ⅱ', '선형대수', '공간벡터', generic_course('선형대수')[0]),
    ):
        eq(course_of(item, area, book, generic=[item, book], subject=[item, book])[0], want, f'과목 고르기 ({book} / {item} / {area})')
    # TeX 변환기(자기 과목표가 따로 있다)도 같다
    import tex_book as tx
    for subject, area, want in (('공업수학2', '기하 벡터', 'emath2'), ('미분적분학1', '미적분 기본정리', 'calc1'), ('수학Ⅰ, 미적분', '기하 벡터', 'math'),
                                ('물리학Ⅰ', '기하 벡터', 'math'), ('미적분학', '1장', 'math')):
        eq(tx.course_of(area, subject)[0], want, f'TeX 교재 과목 고르기 ({subject} / {area})')
    # 번호 없는 '미적분학' 은 추측하지 않는다: 예전처럼 고등수학으로 두고 경고
    with tempfile.TemporaryDirectory() as tmp:
        for info, item, warns in (('- 과목: 미적분학\n', '', 1), ('- 과목: 공업수학1\n', '과목: 미적분학\n', 1),
                                  ('- 과목: 미적분학1\n', '', 0), ('- 과목: 미적분\n', '', 0), ('- 과목: 경제수학\n', '', 1)):
            with open(os.path.join(tmp, '정보.txt'), 'w', encoding='utf-8') as f:
                f.write('- 교재명: 보기 묶음\n' + info)
            with open(os.path.join(tmp, '문항.txt'), 'w', encoding='utf-8') as f:
                f.write(f'#문항 1\n{item}형식: 단답형\n정답: 3\n[문제]\n가\n[해설]\n나\n')
            got = [x for x in build(tmp)['issues'] if '알 수 없어' in x]
            eq(len(got), warns, f'애매한 과목 경고 ({info.strip()} / {item.strip()})')
        eq(course_of('대학 경제수학', generic=['대학 경제수학'])[3], 'univ', '경고에 적은 대로 쓰면 대학 과목')
        eq(course_of('미적분학')[0], 'math', '번호 없는 미적분학은 예전 그대로')

    print('\n'.join(fails) if fails else 'text_book selftest ok (인적성 3문항 · 지문 1 / 과학 2문항 · 보기 1)')
    return 1 if fails else 0


if __name__ == '__main__':
    a = sys.argv[1:]
    if a and a[0] == 'selftest':
        sys.exit(selftest())
    if a and a[0] == 'check':
        print(json.dumps(build(a[1]), ensure_ascii=False, indent=1))
    elif len(a) >= 2:
        print(json.dumps(build(a[0], a[1]), ensure_ascii=False, indent=1))
    else:
        print(__doc__)
        sys.exit(2)
