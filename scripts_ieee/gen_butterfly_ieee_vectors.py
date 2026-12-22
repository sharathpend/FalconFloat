# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

"""Vectors for fpr_butterfly_ieee.

Usage:
  python3 scripts_ieee/gen_butterfly_ieee_vectors.py          # writes sim_ieee/work/fpr_butterfly_ieee_vectors.hex
  python3 scripts_ieee/gen_butterfly_ieee_vectors.py --seed 2 --random 40000

Each line (the format of sim/fpr_butterfly_vectors.hex): <mode 1 hex><conj_s 1 hex><x_re><x_im><y_re><y_im><s_re>
<s_im>, then <x'_re><x'_im><y'_re><y'_im> for FUSED = 0 and the same 4 for FUSED = 1.
  mode 0 (FFT):  t = y * s;  x' = x + t;  y' = x - t
  mode 1 (iFFT): x' = x + y;  y' = (x - y) * s
  (p * s).re = fma(p_re, s_re, -(p_im * s_im)),  .im = fma(p_im, s_re, p_re * s_im)
  with the IEEE add, mul and fma of scripts_ieee/ieee_ref.py (FUSED = 0: the fma is add(mul(), c)).
Inputs: every line of sim/fpr_butterfly_vectors.hex, then lines whose inputs include NaN, Inf, zeros, subnormals and
numbers large or small enough to overflow or underflow in the multiplies and adds. Lines come in runs of one mode.
Cross-check: every checked expected value of the original file (not all ones) must equal the IEEE value; the script
stops on any difference.
Standard library only, python3 >= 3.9.
"""

import argparse
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ieee_ref as R  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NEG = 1 << 63
INVALID = 0xFFFF_FFFF_FFFF_FFFF


def cmul(p_re, p_im, s_re, s_im, fused):
    m1, m2 = R.mul(p_im, s_im), R.mul(p_re, s_im)
    return R.fma(p_re, s_re, m1 ^ NEG, fused), R.fma(p_im, s_re, m2, fused)


def ref(mode, conj, x_re, x_im, y_re, y_im, s_re, s_im, fused):
    if conj:
        s_im ^= NEG
    if mode == 0:
        t_re, t_im = cmul(y_re, y_im, s_re, s_im, fused)
        return [R.add(x_re, t_re), R.add(x_im, t_im), R.sub(x_re, t_re), R.sub(x_im, t_im)]
    u_re, u_im = R.sub(x_re, y_re), R.sub(x_im, y_im)
    return [R.add(x_re, y_re), R.add(x_im, y_im)] + list(cmul(u_re, u_im, s_re, s_im, fused))


def value():
    r = random.random()
    if r < 0.04:
        return R.mkd(random.getrandbits(1), 0x7FF, random.getrandbits(52) or 1)
    if r < 0.09:
        return R.mkd(random.getrandbits(1), 0x7FF, 0)
    if r < 0.14:
        return R.mkd(random.getrandbits(1), 0, random.getrandbits(52))
    if r < 0.40:
        return R.mkd(random.getrandbits(1), random.choice([random.randint(1, 40), random.randint(2007, 2046)]),
                     random.getrandbits(52))
    return R.mkd(random.getrandbits(1), random.randint(1003, 1043), random.getrandbits(52))


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--seed", type=int, default=19, help="random seed (default 19)")
    ap.add_argument("--random", type=int, default=40000, help="extra lines with special values (default 40000)")
    ap.add_argument("--out", default=os.path.join(ROOT, "sim_ieee", "work", "fpr_butterfly_ieee_vectors.hex"))
    args = ap.parse_args()
    random.seed(args.seed)
    os.makedirs(os.path.dirname(args.out), exist_ok=True)

    lines, checked = [], 0
    with open(os.path.join(ROOT, "sim", "fpr_butterfly_vectors.hex")) as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            mode, conj = int(line[0], 16), int(line[1], 16)
            w = [int(line[2 + 16 * k : 18 + 16 * k], 16) for k in range(14)]
            ins, orig = w[:6], w[6:]
            got = ref(mode, conj, *ins, False) + ref(mode, conj, *ins, True)
            for o, g in zip(orig, got):
                if o != INVALID:
                    if o != g:
                        sys.exit(f"cross-check FAIL butterfly {line}")
                    checked += 1
            lines.append((mode, conj, ins, got))

    left = args.random
    while left > 0:
        mode, run = random.getrandbits(1), random.randint(1, 50)
        for _ in range(min(run, left)):
            conj = random.getrandbits(1)
            ins = [value() for _ in range(6)]
            lines.append((mode, conj, ins, ref(mode, conj, *ins, False) + ref(mode, conj, *ins, True)))
            left -= 1

    with open(args.out, "w") as f:
        for mode, conj, ins, exp in lines:
            f.write(f"{mode:x}{conj:x}" + "".join(f"{v:016x}" for v in ins + exp) + "\n")
    print(f"butterfly: wrote {len(lines)} lines to {args.out} ({checked} values cross-checked) -> PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
