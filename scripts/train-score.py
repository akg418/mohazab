"""Fit data/score.bin, the model behind score(). Method, data and results: spec/SCORE.md.

usage: python3 scripts/train-score.py examples.jsonl [output]
Each line: {"text": "...", "label": 0 or 1, "weight": 1}. Needs numpy, scipy and scikit-learn.
Then run scripts/build.py and scripts/conformance.mjs.
"""
import json
import math
import pathlib
import struct
import sys
from multiprocessing import Pool

import numpy as np
from scipy.sparse import csr_matrix
from sklearn.linear_model import LogisticRegression

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "packages/python"))
from mohazab.score import _buckets, _words  # noqa: E402


def buckets(text):
    return np.fromiter(_buckets(_words(text)), dtype=np.int32)


if __name__ == "__main__":
    rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8")]
    with Pool() as pool: found = pool.map(buckets, [r["text"] for r in rows], 500)
    ends = np.concatenate([[0], np.cumsum([len(b) for b in found])])
    values = np.concatenate([np.full(len(b), 1 / math.sqrt(len(b) or 1)) for b in found])
    x = csr_matrix((values, np.concatenate(found), ends), shape=(len(rows), 1 << 16))
    model = LogisticRegression(C=4, max_iter=250).fit(
        x, [r["label"] for r in rows], sample_weight=[r.get("weight", 1) for r in rows])
    weights = model.coef_[0]
    scale = np.percentile(np.abs(weights), 99.98) / 127
    small = np.clip(np.round(weights / scale), -127, 127).astype(np.int8)
    out = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else ROOT / "data/score.bin"
    out.write_bytes(struct.pack("<dd", scale, model.intercept_[0]) + small.tobytes())
    print(f"{len(rows)} examples, {np.mean(small != 0):.0%} of weights in use")
