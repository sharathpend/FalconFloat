# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

"""IEEE vectors from Berkeley TestFloat operands with Berkeley SoftFloat results, and a SoftFloat check of our model.

Usage (needs testfloat_gen and the sf_ref harness, see scripts_ieee/sf_ref.c):
  python3 scripts_ieee/testfloat_vectors.py gen   --tf TESTFLOAT_BUILD_DIR --sf-ref SF_REF [-n 300000] [--seed 1]
  python3 scripts_ieee/testfloat_vectors.py check --sf-ref SF_REF     # recheck sim_ieee/work/fpr_*_ieee_vectors.hex

gen: operands come from testfloat_gen (its "<type> <n>" mode: f64 operands from TestFloat's own case generator, the
     exponent, significand and carry patterns it uses to test IEEE implementations): level 1 (all its cases, sampled
     evenly down to -n) and the first -n cases of level 2, and expected values from sf_ref (SoftFloat 3, RISC-V specialization, with the
     subnormal rules of rtl_ieee/README.md applied around every operation). Writes, in the formats of the testbenches
     in sim_ieee/, into sim_ieee/work/tf/: fpr_add, fpr_mul, fpr_div, fpr_inv, fpr_sqrt, fpr_fma, fpr_mac,
     fpr_butterfly and fpr_to_int vector files (fpr_<op>_tf_vectors.hex). fma, mac and butterfly also get the four
     sign forms (op), the conversions all four modes, unscaled and scaled by 2^n (n from a fixed seed).
check: sends the inputs of every vector file written by scripts_ieee/gen_*_ieee_vectors.py (expected values from
     scripts_ieee/ieee_ref.py) to sf_ref and compares the expected values; prints the differences.
Prints one line per file and ends with "-> PASS" (check: no difference) or "-> FAIL".
Standard library only, python3 >= 3.9.
Berkeley TestFloat and SoftFloat are run, not included: they are not part of FalconFloat and keep their own BSD-style
licenses (COPYING.txt in each repository), not the FalconFloat LICENSE.
"""

import argparse
import os
import random
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.join(ROOT, "sim_ieee", "work")
SIGN = 1 << 63
ONE = 0x3FF0_0000_0000_0000
CAP = {"fma": 380000, "mac": 190000, "butterfly": 190000, "div": 580000, "inv": 580000, "sqrt": 580000}


def tf_operands(tf, k, level, n, seed):
    """Up to n lists of k f64 operands from testfloat_gen. testfloat_gen cannot make fewer cases than its level's full
    set (level 1: 768, 46,464 and 6,133,248 cases for 1, 2 and 3 operands; level 2: 40 million and more), so its
    output is streamed: a level-1 set larger than n is sampled evenly (every k-th case), level 2 is cut after n."""
    cmd = [os.path.join(tf, "testfloat_gen"), "-level", str(level), "-seed", str(seed), "f64", str(k)]
    full = {1: {1: 768, 2: 46464, 3: 6133248}}.get(level, {}).get(k)
    stride = max(1, full // n) if full else 1
    res = []
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, text=True) as p:
        for i, line in enumerate(p.stdout):
            if i % stride == 0:
                res.append([int(w, 16) for w in line.split()[:k]])
                if len(res) >= n:
                    break
        p.kill()
    return res


def sf(sf_ref, cmds):
    """Run the harness on a list of command lines; one list of ints per line."""
    out = subprocess.run([sf_ref], input="\n".join(cmds) + "\n", capture_output=True, text=True, check=True).stdout
    res = [[int(w, 16) for w in line.split()] for line in out.splitlines()]
    if len(res) != len(cmds):
        raise SystemExit(f"sf_ref returned {len(res)} lines for {len(cmds)} commands")
    return res


def h(v):
    return f"{v:016x}"


def gen(args):
    rnd = random.Random(args.seed)
    od = os.path.join(WORK, "tf")
    os.makedirs(od, exist_ok=True)

    def ops(k):
        a = tf_operands(args.tf, k, 1, args.n, args.seed)
        b = tf_operands(args.tf, k, 2, args.n, args.seed + 1)
        return a + b

    def write(name, lines):
        with open(os.path.join(od, f"fpr_{name}_tf_vectors.hex"), "w") as f:
            f.write("".join(lines))
        print(f"{name}: {len(lines)} vectors")

    one, two, three = ops(1), ops(2), ops(3)

    for op in ("add", "mul", "div"):
        pairs = two[: CAP.get(op, len(two))]
        res = sf(args.sf_ref, [f"{op} {h(a)} {h(b)}" for a, b in pairs])
        write(op, [f"{h(a)}{h(b)}{h(r[0])}\n" for (a, b), r in zip(pairs, res)])
    xs = [x for (x,) in one] + [a for a, _ in two]  # one-operand ops: level 1 has only 768 cases
    xs = xs[: CAP["sqrt"]]
    res = sf(args.sf_ref, [f"div {h(ONE)} {h(x)}" for x in xs])
    write("inv", [f"{h(ONE)}{h(x)}{h(r[0])}\n" for x, r in zip(xs, res)])
    res = sf(args.sf_ref, [f"sqrt {h(x)}" for x in xs])
    write("sqrt", [f"{h(x)}{h(r[0])}\n" for x, r in zip(xs, res)])

    trip = three[: CAP["fma"]]
    opsel = [rnd.getrandbits(2) for _ in trip]
    cmds = [f"fma {h(a ^ SIGN if o & 2 else a)} {h(b)} {h(c ^ SIGN if o & 1 else c)}" for (a, b, c), o in zip(trip, opsel)]
    res = sf(args.sf_ref, cmds)
    write("fma", [f"{h(a)}{h(b)}{h(c)}{o:x}{h(r[0])}{h(r[1])}\n" for (a, b, c), o, r in zip(trip, opsel, res)])

    # MAC: chains of 1..32 steps over the operand pairs
    steps, i = [], 0
    while i < min(len(two), CAP["mac"]):
        for j in range(rnd.randint(1, 32)):
            if i >= min(len(two), CAP["mac"]):
                break
            a, b = two[i]
            steps.append((a, b, rnd.getrandbits(2), 1 if j == 0 else int(rnd.random() < 0.05)))
            i += 1
    res = sf(args.sf_ref, [f"mac {h(a)} {h(b)} {o} {c}" for a, b, o, c in steps])
    write("mac", [f"{h(a)}{h(b)}{o:x}{c:x}{h(r[0])}{h(r[1])}\n" for (a, b, o, c), r in zip(steps, res)])

    # Butterfly: two operand triples per line, runs of one mode
    bfl, k = [], 0
    while k + 1 < len(three) and len(bfl) < CAP["butterfly"]:
        mode = rnd.getrandbits(1)
        for _ in range(rnd.randint(1, 50)):
            if k + 1 >= len(three) or len(bfl) >= CAP["butterfly"]:
                break
            bfl.append((mode, rnd.getrandbits(1), three[k] + three[k + 1]))
            k += 2
    res = sf(args.sf_ref, [f"bfly {m} {c} " + " ".join(h(v) for v in vals) for m, c, vals in bfl])
    write("butterfly", [f"{m:x}{c:x}" + "".join(h(v) for v in vals) + "".join(h(v) for v in r) + "\n"
                        for (m, c, vals), r in zip(bfl, res)])

    # Conversions: every mode, unscaled, and scaled by 2^n with n spread over the whole range
    conv = []
    for x in xs[:150000]:
        for mode in range(4):
            conv.append((mode, 0, 0, x))
            conv.append((mode, 1, rnd.choice([rnd.randint(-2048, 2047), rnd.randint(-70, 70)]), x))
    res = sf(args.sf_ref, [f"toint {m} {e} {n} {h(x)}" for m, e, n, x in conv])
    write("to_int", [f"{m:x}{e:x}{n & 0xFFF:03x}{h(x)}{h(r[0])}{h(r[1])}{h(r[2])}\n"
                     for (m, e, n, x), r in zip(conv, res)])
    print("testfloat_vectors gen -> PASS")
    return 0


def check(args):
    """Expected values of our generators (ieee_ref.py) against sf_ref."""
    bad_total = 0
    specs = {
        "add": (lambda w: [f"add {w[:16]} {w[16:32]}"], lambda w: [int(w[32:48], 16)]),
        "mul": (lambda w: [f"mul {w[:16]} {w[16:32]}"], lambda w: [int(w[32:48], 16)]),
        "div": (lambda w: [f"div {w[:16]} {w[16:32]}"], lambda w: [int(w[32:48], 16)]),
        "inv": (lambda w: [f"div {w[:16]} {w[16:32]}"], lambda w: [int(w[32:48], 16)]),
        "sqrt": (lambda w: [f"sqrt {w[:16]}"], lambda w: [int(w[16:32], 16)]),
    }
    for op, (mk, exp) in specs.items():
        lines = [l.strip() for l in open(os.path.join(WORK, f"fpr_{op}_ieee_vectors.hex")) if l.strip()]
        res = sf(args.sf_ref, [mk(l)[0] for l in lines])
        bad = [(l, r) for l, r in zip(lines, res) if r != exp(l)]
        bad_total += len(bad)
        print(f"{op}: {len(lines)} vectors, {len(bad)} differences" + (f", first {bad[0]}" if bad else ""))
    # fma
    lines = [l.strip() for l in open(os.path.join(WORK, "fpr_fma_ieee_vectors.hex")) if l.strip()]
    cmds = []
    for l in lines:
        a, b, c, o = int(l[:16], 16), int(l[16:32], 16), int(l[32:48], 16), int(l[48], 16)
        cmds.append(f"fma {h(a ^ SIGN if o & 2 else a)} {h(b)} {h(c ^ SIGN if o & 1 else c)}")
    res = sf(args.sf_ref, cmds)
    bad = [l for l, r in zip(lines, res) if r != [int(l[49:65], 16), int(l[65:81], 16)]]
    bad_total += len(bad)
    print(f"fma: {len(lines)} vectors, {len(bad)} differences" + (f", first {bad[0]}" if bad else ""))
    # mac (in order)
    lines = [l.strip() for l in open(os.path.join(WORK, "fpr_mac_ieee_vectors.hex")) if l.strip()]
    res = sf(args.sf_ref, [f"mac {l[:16]} {l[16:32]} {int(l[32], 16)} {int(l[33], 16)}" for l in lines])
    bad = [l for l, r in zip(lines, res) if r != [int(l[34:50], 16), int(l[50:66], 16)]]
    bad_total += len(bad)
    print(f"mac: {len(lines)} steps, {len(bad)} differences" + (f", first {bad[0]}" if bad else ""))
    # butterfly
    lines = [l.strip() for l in open(os.path.join(WORK, "fpr_butterfly_ieee_vectors.hex")) if l.strip()]
    cmds = [f"bfly {int(l[0], 16)} {int(l[1], 16)} " + " ".join(l[2 + 16 * k: 18 + 16 * k] for k in range(6))
            for l in lines]
    res = sf(args.sf_ref, cmds)
    bad = [l for l, r in zip(lines, res) if r != [int(l[98 + 16 * k: 114 + 16 * k], 16) for k in range(8)]]
    bad_total += len(bad)
    print(f"butterfly: {len(lines)} lines, {len(bad)} differences" + (f", first {bad[0]}" if bad else ""))
    # conversions
    lines = [l.strip() for l in open(os.path.join(WORK, "fpr_to_int_ieee_vectors.hex")) if l.strip()]
    cmds = []
    for l in lines:
        n12 = int(l[2:5], 16)
        cmds.append(f"toint {int(l[0], 16)} {int(l[1], 16)} {n12 - 4096 if n12 & 0x800 else n12} {l[5:21]}")
    res = sf(args.sf_ref, cmds)
    bad = [l for l, r in zip(lines, res) if r != [int(l[21 + 16 * k: 37 + 16 * k], 16) for k in range(3)]]
    bad_total += len(bad)
    print(f"to_int: {len(lines)} vectors, {len(bad)} differences" + (f", first {bad[0]}" if bad else ""))
    print(f"testfloat_vectors check: {bad_total} differences -> {'PASS' if bad_total == 0 else 'FAIL'}")
    return 0 if bad_total == 0 else 1


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("mode", choices=("gen", "check"))
    ap.add_argument("--tf", help="TestFloat build folder (holds testfloat_gen)")
    ap.add_argument("--sf-ref", required=True, help="the compiled scripts_ieee/sf_ref.c")
    ap.add_argument("-n", type=int, default=300000, help="cases per testfloat_gen run (default 300000)")
    ap.add_argument("--seed", type=int, default=1, help="testfloat_gen seed and our own seed (default 1)")
    args = ap.parse_args()
    if args.mode == "gen":
        if not args.tf:
            ap.error("gen needs --tf")
        return gen(args)
    return check(args)


if __name__ == "__main__":
    sys.exit(main())
