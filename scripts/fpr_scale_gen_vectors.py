
# Disclaimer: This project is provided "AS IS" without warranty for personal,
# educational, and research use. See the LICENSE file for the full terms and
# restrictions, including non-commercial use conditions.
# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# Generates fpr_scale_vectors.hex: the scaled-input (scale_en / scale_n) pass of
# fpr_floor_tb, fpr_floor_and_residue_tb, fpr_floor_int_fpr_and_residue_tb, fpr_round_tb,
# fpr_trunc_tb and fpr_to_int_tb. Each testbench checks the outputs its module has.
# Each line: <scale_en 1 hex><n 3 hex (12-bit two's complement)><check mask 1 hex><x hex>
#            then <int64><double><residue> for mode 0 (floor), 1 (ceil), 2 (trunc), 3 (round)
# Reference: y = x * 2^n exactly (Fraction), q = floor / ceil / trunc / round_half_even(y),
#   int64 = q (saturated by sign for |y| >= 2^63), double = float(q) (y for |y| >= 2^63),
#   residue = y - q rounded to nearest even (+0 for |y| >= 2^63, y itself for y = +/-0).
# Check mask: bit 0 int64 (always), bits 1-2 double and residue (only when y is zero or normal).
import math, random
from fractions import Fraction
from fpr_fma_gen_vectors import d2b, b2d, mkd, rnd

M64 = (1 << 64) - 1
ROUNDERS = [math.floor, math.ceil, math.trunc, round]   # round() on a Fraction is ties-to-even

def ref(x, en, n):
    X = b2d(x)
    if X == 0:                                           # +/-0: q = 0, residue keeps the sign
        return 7, [(0, 0, x)] * 4
    y = Fraction(X) * (Fraction(2) ** n if en else 1)
    normal = Fraction(2) ** -1022 <= abs(y) < Fraction(2) ** 1024
    out = []
    for f in ROUNDERS:
        q = f(y)
        if y >= 2**63 or y < -2**63:
            i = 0x7FFFFFFFFFFFFFFF if y > 0 else 0x8000000000000000
            d = d2b(float(y)) if normal else 0
            r = 0
        else:
            i = q & M64
            d = d2b(float(q))
            r = d2b(float(y - q)) if y != q else 0
        out.append((i, d, r))
    return (7 if normal else 1), out

def main():
    random.seed(90)
    v = []
    def add(x, en, n): v.append((x, en, n))
    ln2 = math.log(2)
    for _ in range(30000):                               # FALCON ApproxExp: floor(r * 2^63), floor(ccs * 2^63)
        add(d2b(random.uniform(0, ln2)), 1, 63)
        add(d2b(random.uniform(0, 1)), 1, 63)
    add(d2b(1.0), 1, 63); add(d2b(1.0), 1, 62); add(d2b(0.5), 1, 63); add(0, 1, 63)
    for _ in range(60000):                               # any normal x, any n
        add(rnd(1, 2046), 1, random.randint(-2048, 2047))
    for _ in range(60000):                               # results around the int64 range and the binary point
        x = rnd(900, 1150)
        e = (x >> 52) & 0x7FF
        add(x, 1, random.randint(1022 - e - 60, 1086 - e + 4))
    for _ in range(20000):                               # halves and integers after scaling
        k = random.randint(1, 60)
        add(d2b((random.getrandbits(random.randint(1, 50)) + random.choice([0, 0.5, 0.25])) * random.choice([-1, 1]) * 2.0 ** -k), 1, k - random.randint(0, 1))
    for _ in range(20000):                               # scale_en = 0: plain rounding, n ignored
        add(rnd(990, 1090), 0, random.randint(-2048, 2047))
    for s in (0, 1):
        for n in (0, 1, -1, 63, 2047, -2048):
            add(s << 63, 1, n)
    with open('fpr_scale_vectors.hex', 'w') as f:
        for x, en, n in v:
            chk, out = ref(x, en, n)
            f.write(f"{en:01x}{n & 0xFFF:03x}{chk:01x}{x:016x}" + "".join(f"{i:016x}{d:016x}{r:016x}" for i, d, r in out) + "\n")
    print(f"Wrote {len(v)} vectors to fpr_scale_vectors.hex")

if __name__ == '__main__':
    main()
