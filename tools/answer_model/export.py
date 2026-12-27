"""학습한 모델 → 앱이 읽는 model.bin (float32), 그리고 Python·Dart 가 같은지 보는 고정 자료.

  python export.py --model work/model.pt --out ../../assets/answer_model/model.bin --parity ../../test/fixtures/answer_model_parity.json
고정 자료의 획은 shapes.py 에서 손으로 정한 것이다 (받은 자료는 넣지 않는다).
"""
import argparse, json, struct
import numpy as np, torch
import features, shapes
from synth import LABELS
from train import Net

a = argparse.ArgumentParser()
a.add_argument('--model'), a.add_argument('--out'), a.add_argument('--parity')
a = a.parse_args()
net = Net()
net.load_state_dict(torch.load(a.model, map_location='cpu', weights_only=True))
net.eval()


def conv(c, b):
    g = b.weight / torch.sqrt(b.running_var + b.eps)
    w = c.weight * g.view(-1, 1, 1, 1)
    return w.permute(1, 2, 3, 0).detach().numpy(), (b.bias - b.running_mean * g).detach().numpy()


out = []
for c, b in ((net.c1, net.b1), (net.c2, net.b2), (net.c3, net.b3)):
    out += conv(c, b)
out += [net.f1.weight.T.detach().numpy(), net.f1.bias.detach().numpy()]
n = len(LABELS)
pad = (n + 3) // 4 * 4 - n
out += [np.pad(net.f2.weight.T.detach().numpy(), ((0, 0), (0, pad))), np.pad(net.f2.bias.detach().numpy(), (0, pad))]
head = json.dumps({'labels': LABELS, 'channels': [net.c1.out_channels, net.c2.out_channels, net.c3.out_channels],
                   'hidden': net.f1.out_features}, ensure_ascii=False).encode()
with open(a.out, 'wb') as f:
    f.write(b'SAM1' + struct.pack('<I', len(head)) + head)
    for w in out:
        f.write(np.ascontiguousarray(w, '<f4').tobytes())
    print('bytes', f.tell())

if a.parity:
    cases = []
    for text, strokes in shapes.ANSWERS[:6]:
        pg = features.Page(strokes)
        gs = pg.candidates()
        for g in gs[:: max(1, len(gs) // 4)]:
            im, sc = pg.features(g)
            with torch.no_grad():
                p = net(torch.tensor(im, dtype=torch.float32)[None], torch.tensor(sc, dtype=torch.float32)[None]).softmax(1)[0].numpy()
            cases.append({'answer': text, 'group': list(g), 'inkSum': [round(float(v), 4) for v in im.sum((1, 2))],
                          'numbers': [round(float(v), 5) for v in sc], 'top': LABELS[int(p.argmax())], 'probs': [round(float(v), 5) for v in p]})
    flat = lambda st: [[round(float(v), 1) for q in s for v in q] for s in st]
    json.dump({'about': 'tools/answer_model/export.py 가 만든다. 획은 손으로 정한 것.',
               'answers': [{'text': t, 'strokes': flat(st)} for t, st in shapes.ANSWERS],
               'more': [{'text': t, 'symbols': k, 'strokes': flat(st)} for t, k, st in shapes.MORE], 'groups': cases},
              open(a.parity, 'w', encoding='utf8', newline='\n'), ensure_ascii=False, separators=(',', ':'))
    print('parity groups', len(cases))
