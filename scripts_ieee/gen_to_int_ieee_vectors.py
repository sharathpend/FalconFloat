# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

"""Vectors for the IEEE double -> integer units: floor, ceil, trunc, round, the *_and_residue units and to_int.

Usage:
  python3 scripts_ieee/gen_to_int_ieee_vectors.py                 # writes sim_ieee/work/fpr_to_int_ieee_vectors.hex
  python3 scripts_ieee/gen_to_int_ieee_vectors.py --seed 5 --random 200000

Each line: <mode 1 hex><scale_en 1 hex><n 3 hex, 12-bit two's complement><x 16 hex><int64 16 hex><double 16 hex>
<residue 16 hex>, mode 0 floor, 1 ceil, 2 trunc, 3 round. One file serves every testbench of the family: a unit
checks the lines of its mode and the outputs it has.

Inputs: every line of sim/fpr_to_int_vectors.hex (unscaled) and of sim/fpr_scale_vectors.hex (scaled, all four
modes), then special values (NaN, Inf, zeros, subnormals, scaling across the overflow and underflow limits) and
random bit patterns. Expected values come from scripts_ieee/ieee_ref.py.
Cross-check: where an input is inside the original units' domain (zero or normal, and normal after scaling), the
IEEE result must equal the expected value in the original vector file; the script stops on any difference.
Standard library only, python3 >= 3.9.
"""

import argparse
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ieee_ref as R  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def in_domain(x):
    e = (x >> 52) & 0x7FF
    return e not in (0, 0x7FF) or (x & ((1 << 63) - 1)) == 0


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--seed", type=int, default=11, help="random seed (default 11)")
    ap.add_argument("--random", type=int, default=100000, help="random special-heavy inputs per mode (default 100000)")
    ap.add_argument("--out", default=os.path.join(ROOT, "sim_ieee", "work", "fpr_to_int_ieee_vectors.hex"))
    args = ap.parse_args()
    random.seed(args.seed)
    os.makedirs(os.path.dirname(args.out), exist_ok=True)

    vecs = []  # (mode, en, n, x)
    checked = 0

    # Original unscaled vectors, cross-checked where the input is in the original domain.
    with open(os.path.join(ROOT, "sim", "fpr_to_int_vectors.hex")) as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            mode, chk = int(line[0], 16), int(line[1], 16)
            x, ei, ed, er = (int(line[2 + 16 * k : 18 + 16 * k], 16) for k in range(4))
            vecs.append((mode, 0, 0, x))
            if in_domain(x):
                gi, gd, gr = R.to_int(x, 0, 0, mode)
                exp = [(1, gi, ei), (2, gd, ed), (4, gr, er)]
                if any((chk & bit) and g != e for bit, g, e in exp):
                    sys.exit(f"cross-check FAIL to_int mode={mode} x={x:016x} ieee={gi:x},{gd:x},{gr:x} orig={ei:x},{ed:x},{er:x}")
                checked += 1

    # Original scaled vectors (all four modes), cross-checked where x * 2^n is normal (mask 7).
    with open(os.path.join(ROOT, "sim", "fpr_scale_vectors.hex")) as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            en, n12, mask = int(line[0], 16), int(line[1:4], 16), int(line[4], 16)
            n = n12 - 4096 if n12 & 0x800 else n12
            fields = [int(line[5 + 16 * k : 21 + 16 * k], 16) for k in range(13)]
            x = fields[0]
            for mode in range(4):
                vecs.append((mode, en, n, x))
                if mask == 7 and in_domain(x):
                    got = R.to_int(x, en, n, mode)
                    if list(got) != fields[1 + 3 * mode : 4 + 3 * mode]:
                        sys.exit(f"cross-check FAIL scaled mode={mode} x={x:016x} en={en} n={n}")
                    checked += 1

    # Special values and limits.
    def nan():
        return R.mkd(random.getrandbits(1), 0x7FF, random.choice([1 << 51, 1, R.M52, random.getrandbits(52) or 1]))

    def sub():
        return R.mkd(random.getrandbits(1), 0, random.choice([1, R.M52, random.getrandbits(52)]))

    fixed = [0, 1 << 63, R.PINF, R.NINF, R.QNAN, R.QNAN | (1 << 63), 0x7FF0_0000_0000_0001, 1, (1 << 63) | 1]
    fixed += [R.mkd(s, e, m) for s in (0, 1) for e in (1, 2, 1021, 1022, 1023, 1074, 1075, 1085, 1086, 2045, 2046)
              for m in (0, 1, 1 << 51, R.M52)]
    for mode in range(4):
        for x in fixed:
            vecs.append((mode, 0, 0, x))
            for n in (-2048, -1100, -1023, -1, 1, 63, 1023, 1100, 2047):
                vecs.append((mode, 1, n, x))
        for _ in range(args.random):
            r = random.random()
            if r < 0.15:
                x, en, n = nan(), random.getrandbits(1), random.randint(-2048, 2047)
            elif r < 0.25:
                x, en, n = R.mkd(random.getrandbits(1), 0x7FF, 0), random.getrandbits(1), random.randint(-2048, 2047)
            elif r < 0.40:
                x, en, n = sub(), random.getrandbits(1), random.randint(-2048, 2047)
            elif r < 0.70:  # scaled across the overflow / underflow limits
                e = random.randint(1, 2046)
                x = R.mkd(random.getrandbits(1), e, random.getrandbits(52))
                target = random.choice([-2, -1, 0, 1, 2, 3, 2044, 2045, 2046, 2047, 2048, 2049, 1022, 1023, 1085, 1086])
                en, n = 1, max(-2048, min(2047, target - e))
            elif r < 0.85:  # scaled into the int64 range
                e = random.randint(1, 2046)
                x = R.mkd(random.getrandbits(1), e, random.getrandbits(52))
                en, n = 1, max(-2048, min(2047, random.randint(1000, 1090) - e))
            else:
                x, en, n = random.getrandbits(64), random.getrandbits(1), random.randint(-2048, 2047)
            vecs.append((mode, en, n if en else 0, x))

    with open(args.out, "w") as f:
        for mode, en, n, x in vecs:
            i, d, r = R.to_int(x, en, n, mode)
            f.write(f"{mode:x}{en:x}{n & 0xFFF:03x}{x:016x}{i:016x}{d:016x}{r:016x}\n")
    print(f"Wrote {len(vecs)} vectors to {args.out} ({checked} cross-checked against the original vectors) -> PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
