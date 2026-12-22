# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

"""Vectors for fpr_fft_ieee.

Usage:
  python3 scripts_ieee/gen_fft_ieee_vectors.py          # writes sim_ieee/work/fpr_fft_ieee_vectors.hex

Same format as sim/fpr_fft_vectors.hex (scripts/fpr_fft_gen_vectors.py): per case a line "<op> <logn> <src> <dst>", then
n/2 lines <input word><expected, FUSED = 0><expected, FUSED = 1>. The transforms are the same loops as in that script,
run here with the exact IEEE add, mul, fma and scaling of scripts_ieee/ieee_ref.py.
Inputs: the polynomials of the original generator, then polynomials with a few NaN, Inf and subnormal coefficients, and
polynomials of very large or very small numbers, which overflow or underflow inside the transform.
Cross-check: on the original polynomials every value must equal the original reference; the script stops on any
difference.
Standard library only, python3 >= 3.9.
"""

import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "scripts"))
import fpr_fft_gen_vectors as V  # noqa: E402
import ieee_ref as R  # noqa: E402
from gen_butterfly_ieee_vectors import cmul  # noqa: E402

ORIG = (V.cmul, V.add, V.sub, V.scale)
IEEE = (cmul, R.add, R.sub, lambda x, n: R.pack(*R.mul_pow2(x, 1, n)))


def run(arith, op, f, logn, fused):
    """V's transform with the given arithmetic. logn = 1 is a plain copy: the unit does not touch the word (a NaN keeps
    its payload, a subnormal stays), while V's iFFT would scale it by 2^0 and so bring it into canonical form."""
    if logn == 1:
        return list(f)
    V.cmul, V.add, V.sub, V.scale = arith
    return V.OPS[op](f, logn, fused)


def special_poly(n, kind):
    if kind == 0:  # ordinary values with a few NaN, Inf, subnormals
        f = V.gen_poly(n, 1)
        for _ in range(random.randint(1, 3)):
            f[random.randrange(n)] = random.choice((
                R.mkd(random.getrandbits(1), 0x7FF, random.getrandbits(52) or 1), R.PINF, R.NINF,
                R.mkd(random.getrandbits(1), 0, random.getrandbits(52))))
        return f
    lo, hi = ((2036, 2046), (1, 12))[kind - 1]  # near overflow, near underflow
    return [R.mkd(random.getrandbits(1), random.randint(lo, hi), random.getrandbits(52)) for _ in range(n)]


def main():
    random.seed(754)
    out, cases, checked = [], 0, 0
    for logn in range(1, 11):
        n, hw = 1 << logn, 1 << (logn - 1)
        blocks = (1 << V.AW) // hw
        for op in range(4):
            polys = [(V.gen_poly(n, 1 + (op & 1)), True)]
            kinds = range(3) if logn < 9 else (op % 3,)
            polys += [(special_poly(n, k), False) for k in kinds]
            for f, plain in polys:
                e = [run(IEEE, op, f, logn, fused) for fused in (False, True)]
                if plain:
                    if e != [run(ORIG, op, f, logn, fused) for fused in (False, True)]:
                        sys.exit(f"cross-check FAIL fft op {op} logn {logn}")
                    checked += 2 * n
                src = random.randrange(blocks)
                dst = src if op < 2 and plain else random.choice([b for b in range(blocks) if b != src])
                out.append(f"{op:x} {logn:x} {src * hw:x} {dst * hw:x}\n")
                for a, b, c in zip(V.words(f, op == 3), V.words(e[0], op == 2), V.words(e[1], op == 2)):
                    out.append(f"{a:032x}{b:032x}{c:032x}\n")
                cases += 1
    path = os.path.join(ROOT, "sim_ieee", "work", "fpr_fft_ieee_vectors.hex")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as fh:
        fh.writelines(out)
    print(f"fft: wrote {cases} transforms to {path} ({checked} values cross-checked) -> PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
