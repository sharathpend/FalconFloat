# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

"""Vectors for fpr_mac_ieee: chains of accumulate steps.

Usage:
  python3 scripts_ieee/gen_mac_ieee_vectors.py                # writes sim_ieee/work/fpr_mac_ieee_vectors.hex
  python3 scripts_ieee/gen_mac_ieee_vectors.py --seed 3 --chains 4000

Each line (the format of sim/fpr_mac_vectors.hex): <a><b><op 1 hex><acc_clear 1 hex><expected acc FUSED=1>
<expected acc FUSED=0>. acc <= (+/-)(a * b) + (+/-)acc, op[1] negates a * b, op[0] negates acc; acc_clear = 1:
acc <= (+/-)(a * b) + (-0 after op[0]). Lines are applied in order.
Inputs: every line of sim/fpr_mac_vectors.hex, then chains that mix normal numbers with NaN, Inf, zeros, subnormals
and operands that overflow or underflow, so the accumulator itself goes to Inf, NaN or a flushed zero and back
after a clear. Expected values come from scripts_ieee/ieee_ref.py.
Cross-check: the original lines are recomputed in order; every original expected value that is checked (not all
ones) must equal the IEEE value; the script stops on any difference.
Standard library only, python3 >= 3.9.
"""

import argparse
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ieee_ref as R  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIGN = 1 << 63
INVALID = 0xFFFF_FFFF_FFFF_FFFF


def step(a, b, op, clear, acc, fused):
    c = ((~op & 1) << 63) if clear else acc  # cleared acc = -0 after op[0]
    a2 = a ^ SIGN if op & 2 else a
    c2 = c ^ SIGN if op & 1 else c
    return R.fma(a2, b, c2, fused)


def operand():
    r = random.random()
    if r < 0.03:
        return R.mkd(random.getrandbits(1), 0x7FF, random.getrandbits(52) or 1)  # NaN
    if r < 0.07:
        return R.mkd(random.getrandbits(1), 0x7FF, 0)  # Inf
    if r < 0.10:
        return R.mkd(random.getrandbits(1), 0, random.getrandbits(52))  # zero or subnormal
    if r < 0.30:
        return R.mkd(random.getrandbits(1), random.choice([random.randint(1, 30), random.randint(2017, 2046)]),
                     random.getrandbits(52))  # tiny or huge: products overflow or underflow
    return R.mkd(random.getrandbits(1), random.randint(1000, 1046), random.getrandbits(52))


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--seed", type=int, default=17, help="random seed (default 17)")
    ap.add_argument("--chains", type=int, default=3000, help="extra chains of 1..32 steps (default 3000)")
    ap.add_argument("--out", default=os.path.join(ROOT, "sim_ieee", "work", "fpr_mac_ieee_vectors.hex"))
    args = ap.parse_args()
    random.seed(args.seed)
    os.makedirs(os.path.dirname(args.out), exist_ok=True)

    lines, checked = [], 0
    acc_f = acc_u = 0
    with open(os.path.join(ROOT, "sim", "fpr_mac_vectors.hex")) as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            a, b = int(line[0:16], 16), int(line[16:32], 16)
            op, clear = int(line[32], 16), int(line[33], 16)
            of, ou = int(line[34:50], 16), int(line[50:66], 16)
            acc_f = step(a, b, op, clear, acc_f, True)
            acc_u = step(a, b, op, clear, acc_u, False)
            for o, g in ((of, acc_f), (ou, acc_u)):
                if o != INVALID:
                    if o != g:
                        sys.exit(f"cross-check FAIL mac {line} ieee={acc_f:016x},{acc_u:016x}")
                    checked += 1
            lines.append((a, b, op, clear, acc_f, acc_u))

    for _ in range(args.chains):
        for i in range(random.randint(1, 32)):
            a, b = operand(), operand()
            op = random.getrandbits(2)
            clear = 1 if i == 0 else int(random.random() < 0.05)
            acc_f = step(a, b, op, clear, acc_f, True)
            acc_u = step(a, b, op, clear, acc_u, False)
            lines.append((a, b, op, clear, acc_f, acc_u))

    with open(args.out, "w") as f:
        for a, b, op, clear, ef, eu in lines:
            f.write(f"{a:016x}{b:016x}{op:x}{clear:x}{ef:016x}{eu:016x}\n")
    print(f"mac: wrote {len(lines)} steps to {args.out} ({checked} cross-checked against the original vectors) -> PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
