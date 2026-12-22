# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

"""Exact reference model for the IEEE-754 FalconFloat units in rtl_ieee/.

Usage: imported by the vector generators in scripts_ieee/ (python3 >= 3.9, standard library only).

Every operation is computed exactly with fractions.Fraction and then rounded once, so the model does not depend on
the host's floating point. The rules are the ones rtl_ieee/README.md lists:
  - binary64, round to nearest, ties to even;
  - an input with exponent field 0 (zero or subnormal) is read as a zero with the same sign;
  - a NaN result is always the canonical quiet NaN 0x7FF8_0000_0000_0000;
  - a result is rounded with an unbounded exponent first; if its magnitude is then >= 2^1024 it becomes +/-Inf
    (overflow), and if it is < 2^-1022 it becomes +/-0 with the sign of the exact result (underflow, flush to zero).
Values are passed around as (kind, sign, value): kind is "nan", "inf", "zero" or "num"; value is the exact Fraction
(signed) for "num", 0 for "zero" and None otherwise.
"""

from fractions import Fraction
import math
import struct

M52 = (1 << 52) - 1
M64 = (1 << 64) - 1
QNAN = 0x7FF8_0000_0000_0000
PINF = 0x7FF0_0000_0000_0000
NINF = 0xFFF0_0000_0000_0000
INT64_MAX = 0x7FFF_FFFF_FFFF_FFFF
INT64_MIN = 0x8000_0000_0000_0000
TWO = Fraction(2)


def d2b(f):
    return struct.unpack(">Q", struct.pack(">d", f))[0]


def b2d(b):
    return struct.unpack(">d", struct.pack(">Q", b))[0]


def mkd(s, e, m):
    """Bits from sign, biased exponent and mantissa field."""
    return (s << 63) | (e << 52) | m


def unpack(b):
    """(kind, sign, value) of a binary64 bit pattern, with subnormals read as zero."""
    s = b >> 63
    e = (b >> 52) & 0x7FF
    m = b & M52
    if e == 0x7FF:
        return ("nan", 0, None) if m else ("inf", s, None)
    if e == 0:
        return ("zero", s, Fraction(0))
    v = Fraction((1 << 52) | m) * TWO ** (e - 1075)
    return ("num", s, -v if s else v)


def zero(s):
    return s << 63


def inf(s):
    return NINF if s else PINF


def floor_log2(a):
    """floor(log2(a)) for a Fraction a > 0."""
    n, d = a.numerator, a.denominator
    e = n.bit_length() - d.bit_length()
    if (n << -e if e < 0 else n) < (d << e if e > 0 else d):
        e -= 1
    return e


def round_ftz(q, zero_sign=0):
    """Round the exact value q to binary64 bits (RNE, unbounded exponent, then overflow to Inf, flush to zero).

    zero_sign is the sign of the result when q is exactly 0.
    """
    if q == 0:
        return zero(zero_sign)
    s = 1 if q < 0 else 0
    a = -q if s else q
    e = floor_log2(a)
    sh = 52 - e  # m = a * 2^sh lies in [2^52, 2^53)
    num = a.numerator << sh if sh >= 0 else a.numerator
    den = a.denominator if sh >= 0 else a.denominator << -sh
    m, rem = divmod(num, den)
    if 2 * rem > den or (2 * rem == den and (m & 1)):
        m += 1
    if m == 1 << 53:
        m >>= 1
        e += 1
    if e > 1023:
        return inf(s)
    if e < -1022:
        return zero(s)
    return mkd(s, e + 1023, m & M52)


def pack(kind, sign, value):
    """Bits of an exact (kind, sign, value) that is already representable, or rounded with round_ftz."""
    if kind == "nan":
        return QNAN
    if kind == "inf":
        return inf(sign)
    if kind == "zero":
        return zero(sign)
    return round_ftz(value)


# ---------------------------------------------------------------------------------------------------------------
# x * 2^n and the conversions to integer
# ---------------------------------------------------------------------------------------------------------------


def mul_pow2(x, en, n):
    """fpr_mul_pow2_ieee: (kind, sign, value) of x * 2^n (or x when en = 0) after overflow and flush to zero."""
    kind, s, v = unpack(x)
    if kind != "num" or not en:
        return kind, s, v
    y = v * TWO**n
    b = round_ftz(y)  # exact unless out of range
    return unpack(b)


ROUNDERS = (math.floor, math.ceil, math.trunc, round)  # round() on a Fraction is ties-to-even


def to_int(x, en, n, mode):
    """(int64, double, residue) bits of fpr_to_int_ieee for mode 0 floor, 1 ceil, 2 trunc, 3 round."""
    kind, s, y = mul_pow2(x, en, n)
    if kind == "nan":
        return INT64_MAX, QNAN, QNAN
    if kind == "inf":
        return (INT64_MIN if s else INT64_MAX), inf(s), QNAN
    if kind == "zero":
        return 0, 0, zero(s)  # fpr_of(0) = +0, r = y - (+0) = y
    if y >= 2**63 or y <= -(2**63):
        return (INT64_MIN if y < 0 else INT64_MAX), round_ftz(y), 0
    q = ROUNDERS[mode](y)
    return q & M64, round_ftz(Fraction(q)), round_ftz(y - q, 0)


# ---------------------------------------------------------------------------------------------------------------
# Arithmetic
# ---------------------------------------------------------------------------------------------------------------


def add(a, b):
    """a + b."""
    ka, sa, va = unpack(a)
    kb, sb, vb = unpack(b)
    if ka == "nan" or kb == "nan":
        return QNAN
    if ka == "inf" and kb == "inf":
        return inf(sa) if sa == sb else QNAN
    if ka == "inf":
        return inf(sa)
    if kb == "inf":
        return inf(sb)
    if ka == "zero" and kb == "zero":
        return zero(sa & sb)
    return round_ftz(va + vb, 0)  # an exact zero sum of nonzero operands is +0


def sub(a, b):
    return add(a, b ^ (1 << 63))


def mul(a, b):
    """a * b."""
    ka, sa, va = unpack(a)
    kb, sb, vb = unpack(b)
    s = sa ^ sb
    if ka == "nan" or kb == "nan":
        return QNAN
    if (ka == "inf" and kb == "zero") or (ka == "zero" and kb == "inf"):
        return QNAN
    if ka == "inf" or kb == "inf":
        return inf(s)
    if ka == "zero" or kb == "zero":
        return zero(s)
    return round_ftz(va * vb)


def fma(a, b, c, fused=True):
    """a * b + c, rounded once (fused) or as round(round(a * b) + c) (unfused, FALCON's fpr_add(fpr_mul()))."""
    if not fused:
        return add(mul(a, b), c)
    ka, sa, va = unpack(a)
    kb, sb, vb = unpack(b)
    kc, sc, vc = unpack(c)
    sp = sa ^ sb
    if ka == "nan" or kb == "nan" or kc == "nan":
        return QNAN
    if (ka == "inf" and kb == "zero") or (ka == "zero" and kb == "inf"):
        return QNAN
    if ka == "inf" or kb == "inf":
        if kc == "inf" and sc != sp:
            return QNAN
        return inf(sp)
    if kc == "inf":
        return inf(sc)
    if ka == "zero" or kb == "zero":
        if kc == "zero":
            return zero(sp & sc)
        return round_ftz(vc)  # c is normal: exact
    if kc == "zero":
        return round_ftz(va * vb)  # the product's sign; an exact zero is impossible here
    return round_ftz(va * vb + vc, 0)


def div(a, b):
    """a / b."""
    ka, sa, va = unpack(a)
    kb, sb, vb = unpack(b)
    s = sa ^ sb
    if ka == "nan" or kb == "nan":
        return QNAN
    if ka == "inf" and kb == "inf":
        return QNAN
    if ka == "zero" and kb == "zero":
        return QNAN
    if ka == "inf":
        return inf(s)
    if kb == "inf":
        return zero(s)
    if kb == "zero":
        return inf(s)  # division by zero
    if ka == "zero":
        return zero(s)
    return round_ftz(va / vb)


def sqrt(a):
    """sqrt(a), correctly rounded."""
    ka, sa, va = unpack(a)
    if ka == "nan":
        return QNAN
    if ka == "zero":
        return zero(sa)  # sqrt(-0) = -0
    if sa:
        return QNAN  # negative number or -Inf
    if ka == "inf":
        return PINF
    # sqrt of a normal number is always normal. Exact rounding with integer square roots:
    # write va = M * 2^(2k) with M an integer of >= 2 * 55 bits, then sqrt = isqrt(M) * 2^k with a sticky bit.
    num, den = va.numerator, va.denominator  # den is a power of two
    e2 = -(den.bit_length() - 1)  # va = num * 2^e2
    shift = 120 + (e2 & 1)  # make the exponent even and give the root >= 60 bits
    m = num << shift
    k = (e2 - shift) // 2
    r = math.isqrt(m)
    exact = r * r == m
    # r has >= 60 bits: round r + (sticky) * 2^k with round_ftz, adding a half-ulp-of-r sticky if inexact
    q = Fraction(2 * r + (0 if exact else 1)) * TWO ** (k - 1)
    return round_ftz(q)


def inv(a):
    return div(d2b(1.0), a)
