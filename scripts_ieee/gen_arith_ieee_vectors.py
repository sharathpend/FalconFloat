# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

"""Vectors for the IEEE arithmetic units: add, mul, div, inv, sqrt, fma.

Usage:
  python3 scripts_ieee/gen_arith_ieee_vectors.py add          # writes sim_ieee/work/fpr_add_ieee_vectors.hex
  python3 scripts_ieee/gen_arith_ieee_vectors.py all          # every op
  python3 scripts_ieee/gen_arith_ieee_vectors.py mul --seed 7 --random 200000

Formats (the same as the original vector files in sim/, so the IEEE testbenches read both):
  add, mul, div:  <a><b><expected>
  inv:            <1.0><x><expected 1 / x>
  sqrt:           <x><expected>
  fma:            <a><b><c><op 1 hex><expected FUSED=1><expected FUSED=0>, op bit 1 negates a * b, bit 0 negates c
                  (the result is (-1)^op[1] * a * b + (-1)^op[0] * c)
Inputs: every line of the original vector file (sim/fpr_<op>_vectors.hex), then special values (NaN, Inf, zeros,
subnormals) against each other and against normal numbers, operands whose result lands near the overflow and
underflow limits, and random bit patterns. Expected values come from scripts_ieee/ieee_ref.py.
Cross-check: for every original line whose inputs are zero or normal, the IEEE result must equal the original
expected value (the original vectors avoid overflow and underflow; an all-ones expected value in sim/fpr_fma_vectors.hex
marks a result outside the original domain and is not compared); the script stops on any difference.
Standard library only, python3 >= 3.9.
"""

import argparse
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ieee_ref as R  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OPS = ("add", "mul", "div", "inv", "sqrt", "fma")
ONE = R.d2b(1.0)
SIGN = 1 << 63


def in_domain(x):
    e = (x >> 52) & 0x7FF
    return e not in (0, 0x7FF) or (x & (SIGN - 1)) == 0


def fma_ops(a, b, c, op):
    """Operands of the plain a * b + c for the 2-bit op."""
    return (a ^ SIGN if op & 2 else a), b, (c ^ SIGN if op & 1 else c)


def expected(op, ins):
    if op == "add":
        return [R.add(*ins)]
    if op == "mul":
        return [R.mul(*ins)]
    if op == "div":
        return [R.div(*ins)]
    if op == "inv":
        return [R.div(ONE, ins[1])]
    if op == "sqrt":
        return [R.sqrt(ins[0])]
    a, b, c, o = ins
    a, b, c = fma_ops(a, b, c, o)
    return [R.fma(a, b, c, True), R.fma(a, b, c, False)]


def parse(op, line):
    """(inputs, expected list) of an original vector line."""
    w = [int(line[16 * k : 16 * k + 16], 16) for k in range(len(line) // 16)]
    if op == "sqrt":
        return [w[0]], [w[1]]
    if op == "fma":
        o = int(line[48], 16)
        e1, e2 = int(line[49:65], 16), int(line[65:81], 16)
        return [w[0], w[1], w[2], o], [e1, e2]
    return [w[0], w[1]], [w[2]]


def fmt(op, ins, exp):
    if op == "fma":
        a, b, c, o = ins
        return f"{a:016x}{b:016x}{c:016x}{o:x}{exp[0]:016x}{exp[1]:016x}\n"
    return "".join(f"{v:016x}" for v in ins) + "".join(f"{v:016x}" for v in exp) + "\n"


# ---------------------------------------------------------------------------------------------------------------
# special and limit inputs
# ---------------------------------------------------------------------------------------------------------------


def rs():
    return random.getrandbits(1)


def nan():
    return R.mkd(rs(), 0x7FF, random.choice([1 << 51, 1, R.M52, (1 << 51) | 1, random.getrandbits(52) or 1]))


def sub():
    return R.mkd(rs(), 0, random.choice([1, R.M52, 1 << 51, random.getrandbits(52)]))


def normal(lo=1, hi=2046):
    return R.mkd(rs(), random.randint(lo, hi), random.choice([0, R.M52, 1, random.getrandbits(52)]))


def pool_value():
    r = random.random()
    if r < 0.12:
        return nan()
    if r < 0.24:
        return R.mkd(rs(), 0x7FF, 0)
    if r < 0.34:
        return R.mkd(rs(), 0, 0)
    if r < 0.46:
        return sub()
    if r < 0.58:
        return normal(1, 4)
    if r < 0.70:
        return normal(2043, 2046)
    if r < 0.85:
        return normal(1000, 1050)
    return random.getrandbits(64)


def limit_inputs(op):
    """Operands whose finite result lands near the overflow or underflow limit."""
    if op in ("mul", "div", "inv"):
        e1 = random.randint(1, 2046)
        t = random.choice([-60, -2, -1, 0, 1, 2, 3, 2044, 2045, 2046, 2047, 2048, 2049])  # result exponent target
        e2 = (t - e1 + 1023) if op == "mul" else (e1 - t + 1023)
        e2 = max(1, min(2046, e2))
        a = R.mkd(rs(), e1, random.choice([R.M52, 0, random.getrandbits(52)]))
        b = R.mkd(rs(), e2, random.choice([R.M52, 0, 1, random.getrandbits(52)]))
        if op == "inv":
            return [ONE, b]
        return [a, b]
    if op == "add":
        if rs():  # sum of two large numbers, may overflow (including by rounding)
            a = R.mkd(0, 2046, R.M52 ^ random.getrandbits(random.randint(0, 3)))
            b = R.mkd(0, 2046 - random.randint(0, 54), random.getrandbits(52))
            s = rs() * SIGN
            return [a ^ s, b ^ s]
        e = random.randint(1, 60)  # near cancellation of two tiny numbers
        a = R.mkd(rs(), e, random.getrandbits(52))
        b = R.mkd((a >> 63) ^ 1, e - random.choice([0, 0, 1]) if e > 1 else 1, random.getrandbits(52))
        return [a, b]
    if op == "sqrt":
        return [R.mkd(rs(), random.choice([1, 2, 3, 2045, 2046, 1023]), random.getrandbits(52))]
    # fma: product near the limits, c chosen to push it over or to cancel it
    e1 = random.randint(1, 2046)
    t = random.choice([-60, -2, 0, 1, 2, 1023, 2045, 2046, 2047])
    e2 = max(1, min(2046, t - e1 + 1023))
    a = R.mkd(rs(), e1, random.getrandbits(52))
    b = R.mkd(rs(), e2, random.getrandbits(52))
    p = R.mul(a, b)
    pe = (p >> 52) & 0x7FF
    c = random.choice([p ^ SIGN, p, normal(max(1, pe - 3), min(2046, pe + 3)) if 0 < pe < 2047 else normal(1, 3),
                       normal(1, 3), normal(2044, 2046)])
    return [a, b, c, random.getrandbits(2)]


def special_inputs(op):
    if op == "sqrt":
        return [pool_value()]
    if op == "inv":
        return [ONE, pool_value()]
    if op == "fma":
        return [pool_value(), pool_value(), pool_value(), random.getrandbits(2)]
    return [pool_value(), pool_value()]


def gen(op, seed, nrand, out):
    random.seed(seed)
    vecs = []
    checked = 0
    with open(os.path.join(ROOT, "sim", f"fpr_{op}_vectors.hex")) as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            ins, orig = parse(op, line)
            got = expected(op, ins)
            if all(in_domain(x) for x in (ins[:3] if op == "fma" else ins)):
                if any(o != 0xFFFF_FFFF_FFFF_FFFF and g != o for g, o in zip(got, orig)):  # all-ones: unchecked
                    sys.exit(f"cross-check FAIL {op} {line} ieee={[f'{g:016x}' for g in got]}")
                checked += 1
            vecs.append((ins, got))

    fixed = [0, SIGN, R.PINF, R.NINF, R.QNAN, R.QNAN | SIGN, 0x7FF0_0000_0000_0001, 1, SIGN | R.M52, ONE, ONE | SIGN,
             R.mkd(0, 2046, R.M52), R.mkd(1, 2046, R.M52), R.mkd(0, 1, 0), R.mkd(1, 1, R.M52)]
    if op == "sqrt":
        combos = [[x] for x in fixed]
    elif op == "inv":
        combos = [[ONE, x] for x in fixed]
    elif op == "fma":
        combos = [[a, b, c, o] for a in fixed for b in fixed for c in fixed[:9] for o in range(4)]
    else:
        combos = [[a, b] for a in fixed for b in fixed]
    for ins in combos:
        vecs.append((ins, expected(op, ins)))
    for _ in range(nrand):
        ins = special_inputs(op) if rs() else limit_inputs(op)
        vecs.append((ins, expected(op, ins)))

    with open(out, "w") as f:
        for ins, exp in vecs:
            f.write(fmt(op, ins, exp))
    print(f"{op}: wrote {len(vecs)} vectors to {out} ({checked} cross-checked against the original vectors) -> PASS")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("op", choices=OPS + ("all",), help="the unit")
    ap.add_argument("--seed", type=int, default=13, help="random seed (default 13)")
    ap.add_argument("--random", type=int, default=100000, help="special and limit inputs (default 100000)")
    args = ap.parse_args()
    os.makedirs(os.path.join(ROOT, "sim_ieee", "work"), exist_ok=True)
    for i, op in enumerate(OPS if args.op == "all" else (args.op,)):
        gen(op, args.seed + i, args.random, os.path.join(ROOT, "sim_ieee", "work", f"fpr_{op}_ieee_vectors.hex"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
