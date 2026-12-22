# Disclaimer: This project is provided "AS IS" without warranty for personal,
# educational, and research use. See the LICENSE file for the full terms and
# restrictions, including non-commercial use conditions.
# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# Generates fpr_fft_vectors.hex for fpr_fft_tb.sv: FFT, iFFT, split and merge for every logn from 1 to 10.
# Each case: a line "<op> <logn> <src> <dst>" (hex word addresses), then n/2 lines, one per complex word:
#   <input word><expected, FUSED = 0><expected, FUSED = 1>     word = {im, re}, 32 hex digits
# The reference functions below follow FALCON's fft.c (FP64, 4-multiplication FPC_MUL) loop by loop. Doubles are
# Python floats (IEEE-754 binary64, round to nearest even).
import math
import random

from fpr_butterfly_gen_vectors import cmul, d2b, b2d, NEG
from fpr_fft_gen_rom import gm, bits

GM = [(0, 0), (0, 0)] + [tuple(bits(v) for v in gm(k)) for k in range(2, 1024)]
AW = 11

def add(a, b): return d2b(b2d(a) + b2d(b))
def sub(a, b): return d2b(b2d(a) - b2d(b))
def scale(a, k): return d2b(b2d(a) * 2.0 ** k)


def fft(f, logn, fused):
    f = list(f); n = 1 << logn; hn = t = n >> 1; m = 2
    for _ in range(1, logn):
        ht = t >> 1
        for i1 in range(m >> 1):
            s = GM[m + i1]
            for j in range(i1 * t, i1 * t + ht):
                y = cmul(f[j + ht], f[j + ht + hn], *s, fused)
                x = f[j], f[j + hn]
                f[j], f[j + hn] = add(x[0], y[0]), add(x[1], y[1])
                f[j + ht], f[j + ht + hn] = sub(x[0], y[0]), sub(x[1], y[1])
        t = ht; m <<= 1
    return f


def ifft(f, logn, fused):
    f = list(f); n = m = 1 << logn; hn = n >> 1; t = 1
    for _ in range(logn, 1, -1):
        hm, dt = m >> 1, t << 1
        for i1 in range(hn // dt):
            s = GM[hm + i1][0], GM[hm + i1][1] ^ NEG
            for j in range(i1 * dt, i1 * dt + t):
                x, y = (f[j], f[j + hn]), (f[j + t], f[j + t + hn])
                f[j], f[j + hn] = add(x[0], y[0]), add(x[1], y[1])
                f[j + t], f[j + t + hn] = cmul(sub(x[0], y[0]), sub(x[1], y[1]), *s, fused)
        t, m = dt, hm
    return [scale(v, 1 - logn) for v in f]


def split(f, logn, fused):
    """f0 then f1 (n/2 values each)"""
    n = 1 << logn; hn, qn = n >> 1, n >> 2
    f0, f1 = [0] * hn, [0] * hn
    f0[0], f1[0] = f[0], f[hn]
    for u in range(qn):
        a, b = (f[2 * u], f[2 * u + hn]), (f[2 * u + 1], f[2 * u + 1 + hn])
        f0[u], f0[u + qn] = scale(add(a[0], b[0]), -1), scale(add(a[1], b[1]), -1)
        t = cmul(sub(a[0], b[0]), sub(a[1], b[1]), GM[u + hn][0], GM[u + hn][1] ^ NEG, fused)
        f1[u], f1[u + qn] = scale(t[0], -1), scale(t[1], -1)
    return f0 + f1


def merge(f01, logn, fused):
    n = 1 << logn; hn, qn = n >> 1, n >> 2
    f0, f1 = f01[:hn], f01[hn:]
    f = [0] * n
    f[0], f[hn] = f0[0], f1[0]
    for u in range(qn):
        a, b = (f0[u], f0[u + qn]), cmul(f1[u], f1[u + qn], *GM[u + hn], fused)
        f[2 * u], f[2 * u + hn] = add(a[0], b[0]), add(a[1], b[1])
        f[2 * u + 1], f[2 * u + 1 + hn] = sub(a[0], b[0]), sub(a[1], b[1])
    return f


# C array <-> complex words {im, re}. "pair": the array is f0 then f1, each a polynomial of degree n/2 (split's output,
# merge's input); for logn = 1 they are two real numbers, kept as re and im of one word.
def words(v, pair):
    h = len(v) // 2
    if pair and h > 1:
        q = h // 2
        return [v[b + u + q] << 64 | v[b + u] for b in (0, h) for u in range(q)]
    return [v[u + h] << 64 | v[u] for u in range(h)]


OPS = (fft, ifft, split, merge)


def gen_poly(n, kind):
    if kind == 0: return [d2b(float(random.randint(-6144, 6144))) for _ in range(n)]          # integers (hash, f, g)
    if kind == 1: return [d2b(random.gauss(0, 1) * 2.0 ** random.randint(-40, 40)) for _ in range(n)]
    return [random.choice((0, NEG, d2b(1.0), d2b(-1.0), d2b(random.gauss(0, 100)))) for _ in range(n)]


def main():
    random.seed(512)
    out, cases = [], 0
    for logn in range(1, 11):
        n, hw = 1 << logn, 1 << (logn - 1)
        blocks = (1 << AW) // hw
        for op in range(4):
            for kind in range(3 if logn < 9 else 2):
                f = gen_poly(n, kind)
                e = [OPS[op](f, logn, fused) for fused in (False, True)]
                src = random.randrange(blocks)
                dst = src if op < 2 and kind == 0 else random.choice([b for b in (random.randrange(blocks) for _ in range(64)) if b != src])
                out.append(f"{op:x} {logn:x} {src * hw:x} {dst * hw:x}\n")
                for a, b, c in zip(words(f, op == 3), words(e[0], op == 2), words(e[1], op == 2)):
                    out.append(f"{a:032x}{b:032x}{c:032x}\n")
                cases += 1
    with open("fpr_fft_vectors.hex", "w") as fh:
        fh.writelines(out)
    print(f"Wrote {cases} transforms ({len(out) - cases} words) to fpr_fft_vectors.hex")


if __name__ == "__main__":
    main()
