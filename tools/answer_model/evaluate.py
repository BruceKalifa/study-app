"""기호 하나씩의 정확도.  python evaluate.py work/model.pt work/test0   (gen.py 가 만든 묶음)"""
import collections, sys
import torch
from synth import LABELS
from train import Net, evaluate, load

sys.stdout.reconfigure(encoding='utf8')
net = Net()
net.load_state_dict(torch.load(sys.argv[1], map_location='cpu', weights_only=True))
data = load(sys.argv[2], 'cpu')
m, p = evaluate(net, data)
print({k: round(v, 4) for k, v in m.items()}, '묶음', len(p))
for k, l in enumerate(LABELS):
    t = data[2] == k
    n = int(t.sum())
    if n:
        c = collections.Counter(LABELS[i] for i in p[t].tolist())
        print(l, n, f'{c[l] / n * 100:.1f}%', ' '.join(f'{a}:{b}' for a, b in c.most_common(4) if a != l))
