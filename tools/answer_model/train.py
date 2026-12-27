"""작은 그림 분류기 학습.  python train.py --data work --out work/model.pt --epochs 14"""
import argparse, glob, time
import numpy as np
import torch, torch.nn as nn, torch.nn.functional as F
from synth import LABELS


class Net(nn.Module):
    def __init__(self, c=(16, 40, 64), h=96, n=len(LABELS)):
        super().__init__()
        self.c1, self.b1 = nn.Conv2d(8, c[0], 3, 2, 1, bias=False), nn.BatchNorm2d(c[0])
        self.c2, self.b2 = nn.Conv2d(c[0], c[1], 3, 1, 1, bias=False), nn.BatchNorm2d(c[1])
        self.c3, self.b3 = nn.Conv2d(c[1], c[2], 3, 1, 1, bias=False), nn.BatchNorm2d(c[2])
        self.f1, self.f2 = nn.Linear(c[2] * 9 + 4, h), nn.Linear(h, n)
        self.drop = nn.Dropout(.3)

    def forward(self, x, s):
        x = F.relu(self.b1(self.c1(x)))              # 24 → 12
        x = F.max_pool2d(F.relu(self.b2(self.c2(x))), 2)  # 6
        x = F.max_pool2d(F.relu(self.b3(self.c3(x))), 2)  # 3
        x = torch.cat([x.flatten(1), s], 1)
        return self.f2(self.drop(F.relu(self.f1(self.drop(x)))))


def load(p, dev):
    return (torch.from_numpy(np.load(p + '_x.npy')).to(dev), torch.from_numpy(np.load(p + '_s.npy')).to(dev),
            torch.from_numpy(np.load(p + '_y.npy')).to(dev))


def evaluate(net, data, bs=4096):
    net.eval()
    x, s, y = data
    with torch.no_grad():
        o = torch.cat([net(x[i:i + bs].float() / 255, s[i:i + bs]) for i in range(0, len(y), bs)])
    p, sym = o.argmax(1), y > 0
    return {'nll': F.cross_entropy(o, y).item(), 'all': (p == y).float().mean().item(), 'symbol': (p == y)[sym].float().mean().item(),
            'junk': (p == y)[~sym].float().mean().item()}, p


if __name__ == '__main__':
    a = argparse.ArgumentParser()
    a.add_argument('--data', default='work'), a.add_argument('--out', default='work/model.pt')
    a.add_argument('--epochs', type=int, default=14), a.add_argument('--lr', type=float, default=2e-3)
    a = a.parse_args()
    torch.manual_seed(0)
    dev = 'cuda' if torch.cuda.is_available() else 'cpu'
    shards = sorted(p[:-6] for p in glob.glob(a.data + '/train*_x.npy'))
    val = load(a.data + '/val0', dev)
    net = Net().to(dev)
    print('params', sum(p.numel() for p in net.parameters()), 'shards', len(shards), dev, flush=True)
    opt = torch.optim.AdamW(net.parameters(), a.lr, weight_decay=.02)
    BS = 512
    total = a.epochs * sum(len(np.load(p + '_y.npy', mmap_mode='r')) // BS for p in shards)
    sch = torch.optim.lr_scheduler.OneCycleLR(opt, a.lr, total_steps=total + 1, pct_start=.1)
    best, rng = 9, np.random.default_rng(0)
    for ep in range(a.epochs):
        t = time.time()
        for sh in rng.permutation(shards):
            x, s, y = load(sh, dev)
            net.train()
            perm = torch.randperm(len(y), device=dev)
            for i in range(0, len(y) // BS * BS, BS):
                j = perm[i:i + BS]
                xb, sb = x[j].float() / 255, s[j]
                # 주변 그림을 가끔 지운다 (배치가 합성과 달라도 견디게), 숫자는 조금 흔든다
                drop = torch.rand(len(j), 1, 1, 1, device=dev) < .12
                keep = torch.ones(8, device=dev)
                keep[[5, 7]] = 0
                xb = torch.where(drop & (y[j] > 0).view(-1, 1, 1, 1), xb * keep.view(1, 8, 1, 1), xb)
                sb = sb + torch.randn_like(sb) * .12 * torch.tensor([1, 1, 1, 0.], device=dev)
                loss = F.cross_entropy(net(xb, sb), y[j], label_smoothing=.02)
                opt.zero_grad(), loss.backward(), opt.step(), sch.step()
            del x, s, y
        m, _ = evaluate(net, val)
        print(ep, f'{time.time() - t:.0f}s', {k: round(v, 4) for k, v in m.items()}, flush=True)
        if m['nll'] < best:
            best = m['nll']
            torch.save(net.state_dict(), a.out)
    print('best', best)
