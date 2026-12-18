"""Trains BizAble's form model and writes it for the app.

    python tool/nlu/train.py <train.jsonl> <dev.jsonl> <out.bin>

The sentences come from `dart run tool/nlu/generate.dart`, with each word already turned
into feature numbers (by `lib/features/invoices/form_tagger.dart`, as on the phone). The
model: the features of a word summed into a vector, a bidirectional GRU over the
sentence, then a mark for each word and, from the whole sentence, what it is for. The
file it writes is read by `FormTagger.fromBytes`.

Needs PyTorch and NumPy (CPU is enough: a few minutes).
"""

import json
import random
import struct
import sys

import numpy as np
import torch
from torch import nn

TAGS = ['O', 'B-ITEM', 'I-ITEM', 'B-QTY', 'B-UNIT', 'B-RATE', 'B-TOTAL', 'B-MONEY', 'B-DPCT', 'B-DRS',
        'B-CASH', 'I-CASH', 'B-ESEWA', 'I-ESEWA', 'B-NAME', 'I-NAME', 'B-PHONE', 'I-PHONE', 'B-REMOVE', 'B-YES', 'B-NO']
INTENTS = ['sell', 'buy', 'expense', 'stock', 'question', 'other']
BUCKETS, DIM, HIDDEN = 1 << 15, 32, 64


class Tagger(nn.Module):
    def __init__(self):
        super().__init__()
        self.emb = nn.EmbeddingBag(BUCKETS, DIM, mode='sum')
        self.gru = nn.GRU(DIM, HIDDEN, batch_first=True, bidirectional=True)
        self.drop = nn.Dropout(0.2)
        self.tag = nn.Linear(2 * HIDDEN, len(TAGS))
        self.intent = nn.Linear(2 * HIDDEN, len(INTENTS))

    def forward(self, ids, offsets, lengths, mask):
        b, n = mask.shape
        x = self.emb(ids, offsets).view(b, n, DIM)
        packed = nn.utils.rnn.pack_padded_sequence(x, lengths, batch_first=True, enforce_sorted=False)
        h, _ = self.gru(packed)
        h, _ = nn.utils.rnn.pad_packed_sequence(h, batch_first=True, total_length=n)
        pooled = h.masked_fill(~mask.unsqueeze(-1), -1e9).max(dim=1).values
        h = self.drop(h)
        return self.tag(h), self.intent(self.drop(pooled))


def load(path):
    return [json.loads(line) for line in open(path, encoding='utf-8')]


def batch(rows, drop_words=0.0):
    n = max(len(r['f']) for r in rows)
    ids, offsets, tags, mask = [], [], [], []
    for r in rows:
        for j in range(n):
            offsets.append(len(ids))
            if j < len(r['f']):
                feats = r['f'][j]
                # Now and then a word is unknown: the model also learns from the letters.
                if drop_words and random.random() < drop_words:
                    feats = feats[1:] or feats
                ids.extend(feats)
            else:
                ids.append(0)
        tags.append(r['t'] + [-100] * (n - len(r['t'])))
        mask.append([True] * len(r['f']) + [False] * (n - len(r['f'])))
    return (torch.tensor(ids), torch.tensor(offsets), torch.tensor([len(r['f']) for r in rows]),
            torch.tensor(mask), torch.tensor(tags), torch.tensor([r['i'] for r in rows]))


def evaluate(model, rows):
    model.eval()
    words = right = sent = sent_right = intent_right = 0
    with torch.no_grad():
        for i in range(0, len(rows), 256):
            part = rows[i:i + 256]
            ids, off, lens, mask, tags, intents = batch(part)
            t, it = model(ids, off, lens, mask)
            pred = t.argmax(-1)
            for k, r in enumerate(part):
                n = len(r['t'])
                ok = (pred[k, :n] == tags[k, :n])
                words += n
                right += int(ok.sum())
                sent += 1
                sent_right += int(bool(ok.all()))
            intent_right += int((it.argmax(-1) == intents).sum())
    model.train()
    return right / words, sent_right / sent, intent_right / sent


def export(model, path):
    sd = {k: v.detach().cpu().numpy().astype(np.float32) for k, v in model.state_dict().items()}
    emb = sd['emb.weight']
    scale = np.abs(emb).max(axis=1) / 127.0
    scale[scale == 0] = 1e-8
    q = np.clip(np.round(emb / scale[:, None]), -127, 127).astype(np.int8)
    header = json.dumps({'buckets': BUCKETS, 'dim': DIM, 'hidden': HIDDEN, 'tags': TAGS, 'intents': INTENTS}).encode()
    with open(path, 'wb') as f:
        f.write(b'BZT1')
        f.write(struct.pack('<I', len(header)))
        f.write(header)
        f.write(b'\0' * ((4 - (8 + len(header)) % 4) % 4))

        def floats(a):
            f.write(np.ascontiguousarray(a, dtype='<f4').tobytes())

        floats(scale)
        for d in ['', '_reverse']:
            floats(sd[f'gru.weight_ih_l0{d}'])
            floats(sd[f'gru.weight_hh_l0{d}'])
            floats(sd[f'gru.bias_ih_l0{d}'])
            floats(sd[f'gru.bias_hh_l0{d}'])
        floats(sd['tag.weight'])
        floats(sd['tag.bias'])
        floats(sd['intent.weight'])
        floats(sd['intent.bias'])
        f.write(q.tobytes())


def main():
    train_path, dev_path, out = sys.argv[1:4]
    random.seed(1)
    torch.manual_seed(1)
    train, dev = load(train_path), load(dev_path)
    model = Tagger()
    opt = torch.optim.Adam(model.parameters(), lr=3e-3)
    loss_tags = nn.CrossEntropyLoss(ignore_index=-100)
    loss_intent = nn.CrossEntropyLoss()
    epochs = 6
    sched = torch.optim.lr_scheduler.OneCycleLR(opt, max_lr=3e-3, total_steps=epochs * ((len(train) + 63) // 64))
    for epoch in range(epochs):
        random.shuffle(train)
        total = 0.0
        for i in range(0, len(train), 64):
            ids, off, lens, mask, tags, intents = batch(train[i:i + 64], drop_words=0.05)
            t, it = model(ids, off, lens, mask)
            loss = loss_tags(t.reshape(-1, len(TAGS)), tags.reshape(-1)) + 0.5 * loss_intent(it, intents)
            opt.zero_grad()
            loss.backward()
            nn.utils.clip_grad_norm_(model.parameters(), 1.0)
            opt.step()
            sched.step()
            total += loss.item()
        words, sentences, intents = evaluate(model, dev)
        print(f'epoch {epoch + 1}: loss {total / (len(train) / 64):.4f}  words {words:.4f}  '
              f'whole sentences {sentences:.4f}  intent {intents:.4f}', flush=True)
    export(model, out)
    print('written', out)


if __name__ == '__main__':
    main()
