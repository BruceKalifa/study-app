"""합성한 답을 read_ink.dart 가 읽는 JSON 줄로 낸다.  python dump.py symbols.jsonl test 4000 out.jsonl [seed] [종류,종류,…]

종류를 주면 그 종류들을 같은 개수씩 돌아가며 낸다 (synth.KINDS)."""
import json, sys
import synth

bank = synth.Bank(sys.argv[1], sys.argv[2])
seed = int(sys.argv[5]) if len(sys.argv) > 5 else 5
kinds = sys.argv[6].split(',') if len(sys.argv) > 6 else [None]
with open(sys.argv[4], 'w', encoding='utf8') as f:
    for k in range(int(sys.argv[3])):
        a = synth.answer(bank, seed * 10000019 + k, kinds[k % len(kinds)])
        f.write(json.dumps({'answer': a['text'], 'shape': a['shape'], 'list': a['list'], 'kind': a['kind'],
                            'groups': [[l, list(g)] for l, g in a['groups']],
                            'strokes': [[float(v) for q in s for v in q] for s in a['strokes']]}, ensure_ascii=False) + '\n')
