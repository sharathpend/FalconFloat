/*
Disclaimer: This project is provided "AS IS" without warranty for personal,
educational, and research use. See the LICENSE file for the full terms and
restrictions, including non-commercial use conditions.
Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).
*/

/*
License note: this file is FalconFloat code under the FalconFloat LICENSE. It is linked with Berkeley SoftFloat,
which is not part of FalconFloat and keeps its own BSD-style license (COPYING.txt in the SoftFloat repository, Copyright
The Regents of the University of California); a built sf_ref binary contains SoftFloat code under that license.
*/

/*
sf_ref.c: the expected results of the IEEE FalconFloat units (rtl_ieee/), computed with Berkeley SoftFloat 3 instead
of scripts_ieee/ieee_ref.py, as a second, independent reference. Used by scripts_ieee/testfloat_vectors.py.

Build (SoftFloat built with SPECIALIZE_TYPE=RISCV, whose NaN results are the canonical 0x7FF8_0000_0000_0000 and whose
conversions of NaN give INT64_MAX, the same choices as rtl_ieee/):
  gcc -O2 -I $SOFTFLOAT/source/include -o sf_ref scripts_ieee/sf_ref.c \
      $SOFTFLOAT/build/Linux-x86_64-GCC/softfloat.a

Reads commands on stdin, one per line, and writes one line of results per command (hex, 16 digits each):
  add A B | sub A B | mul A B | div A B           -> R
  sqrt A                                          -> R
  fma A B C                                       -> R_fused R_unfused    (a * b + c; unfused = add(mul(a, b), c))
  toint MODE EN N X                               -> INT64 DOUBLE RESIDUE (MODE 0 floor, 1 ceil, 2 trunc, 3 round;
                                                     x * 2^N first when EN = 1; N decimal)
  mac A B OP CLR                                  -> ACC_fused ACC_unfused (keeps both accumulators between lines)
  bfly MODE CONJ XR XI YR YI SR SI                -> 4 outputs for FUSED = 0, then 4 for FUSED = 1
The rules of rtl_ieee/README.md are applied around every SoftFloat operation: an input with exponent field 0 is a zero
of the same sign; a result that is subnormal, or that raised the underflow flag (tininess after rounding, i.e. below
2^-1022 when rounded with an unbounded exponent), becomes a zero with the result's sign. Round to nearest even.
*/

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "softfloat.h"

#define SIGN UINT64_C(0x8000000000000000)
#define M52  UINT64_C(0x000FFFFFFFFFFFFF)

static float64_t F(uint64_t v) {
  float64_t f;
  f.v = v;
  return f;
}

static uint64_t exp_of(uint64_t v) { return (v >> 52) & 0x7FF; }

// Subnormal input -> zero of the same sign
static uint64_t daz(uint64_t v) { return exp_of(v) == 0 ? (v & SIGN) : v; }

// Result of the last operation (flags cleared before it) -> flush to zero
static uint64_t ftz(float64_t r) {
  uint64_t v = r.v;
  if ((exp_of(v) == 0 && (v & M52)) || (softfloat_exceptionFlags & softfloat_flag_underflow)) return v & SIGN;
  return v;
}

static uint64_t add(uint64_t a, uint64_t b) {
  softfloat_exceptionFlags = 0;
  return ftz(f64_add(F(daz(a)), F(daz(b))));
}
static uint64_t sub(uint64_t a, uint64_t b) {
  softfloat_exceptionFlags = 0;
  return ftz(f64_sub(F(daz(a)), F(daz(b))));
}
static uint64_t mul(uint64_t a, uint64_t b) {
  softfloat_exceptionFlags = 0;
  return ftz(f64_mul(F(daz(a)), F(daz(b))));
}
static uint64_t dvd(uint64_t a, uint64_t b) {
  softfloat_exceptionFlags = 0;
  return ftz(f64_div(F(daz(a)), F(daz(b))));
}
static uint64_t sqr(uint64_t a) {
  softfloat_exceptionFlags = 0;
  return ftz(f64_sqrt(F(daz(a))));
}
static uint64_t fma_f(uint64_t a, uint64_t b, uint64_t c) {
  softfloat_exceptionFlags = 0;
  return ftz(f64_mulAdd(F(daz(a)), F(daz(b)), F(daz(c))));
}
static uint64_t fma_u(uint64_t a, uint64_t b, uint64_t c) { return add(mul(a, b), c); }

static uint64_t pow2(int k) { return (uint64_t)(k + 1023) << 52; }  // 2^k, -1022 <= k <= 1023

// fpr_mul_pow2_ieee: x * 2^n with the same overflow and flush rules. Multiplies in steps of at most 2^1023 or 2^-1022:
// every step moves the value the same way, so an intermediate overflow or flush is also one of the exact result.
static uint64_t scale(uint64_t x, int en, int n) {
  x = daz(x);
  if (!en || exp_of(x) == 0 || exp_of(x) == 0x7FF) return x;
  while (n > 1023) {
    x = mul(x, pow2(1023));
    n -= 1023;
  }
  while (n < -1022) {
    x = mul(x, pow2(-1022));
    n += 1022;
  }
  return mul(x, pow2(n));
}

static const uint_fast8_t RM[4] = {softfloat_round_min, softfloat_round_max, softfloat_round_minMag,
                                   softfloat_round_near_even};

static void toint(int mode, int en, int n, uint64_t x, uint64_t *i, uint64_t *d, uint64_t *r) {
  uint64_t y = scale(x, en, n);
  softfloat_exceptionFlags = 0;
  *i = (uint64_t)f64_to_i64(F(y), RM[mode], false);
  uint64_t q = f64_roundToInt(F(y), RM[mode], false).v;
  if ((q & ~SIGN) == 0) q = 0;  // the double output is fpr_of(int64): a zero is +0
  *d = q;
  *r = sub(y, q);
}

int main(void) {
  char line[1024], cmd[16];
  unsigned long long a, b, c, xr, xi, yr, yi, sr, si;
  uint64_t acc_f = 0, acc_u = 0;
  softfloat_roundingMode = softfloat_round_near_even;
  softfloat_detectTininess = softfloat_tininess_afterRounding;
  while (fgets(line, sizeof line, stdin)) {
    if (sscanf(line, "%15s", cmd) != 1) continue;
    if (!strcmp(cmd, "add") || !strcmp(cmd, "sub") || !strcmp(cmd, "mul") || !strcmp(cmd, "div")) {
      sscanf(line, "%*s %llx %llx", &a, &b);
      uint64_t r = !strcmp(cmd, "add") ? add(a, b) : !strcmp(cmd, "sub") ? sub(a, b) : !strcmp(cmd, "mul") ? mul(a, b)
                                                                                                         : dvd(a, b);
      printf("%016llx\n", (unsigned long long)r);
    } else if (!strcmp(cmd, "sqrt")) {
      sscanf(line, "%*s %llx", &a);
      printf("%016llx\n", (unsigned long long)sqr(a));
    } else if (!strcmp(cmd, "fma")) {
      sscanf(line, "%*s %llx %llx %llx", &a, &b, &c);
      printf("%016llx %016llx\n", (unsigned long long)fma_f(a, b, c), (unsigned long long)fma_u(a, b, c));
    } else if (!strcmp(cmd, "toint")) {
      int mode, en, n;
      uint64_t i, d, r;
      sscanf(line, "%*s %d %d %d %llx", &mode, &en, &n, &a);
      toint(mode, en, n, a, &i, &d, &r);
      printf("%016llx %016llx %016llx\n", (unsigned long long)i, (unsigned long long)d, (unsigned long long)r);
    } else if (!strcmp(cmd, "mac")) {
      int op, clr;
      sscanf(line, "%*s %llx %llx %d %d", &a, &b, &op, &clr);
      uint64_t a2 = (op & 2) ? (a ^ SIGN) : a;
      uint64_t cf = clr ? ((uint64_t)(~op & 1) << 63) : acc_f;  // cleared accumulator = -0 after op[0]
      uint64_t cu = clr ? ((uint64_t)(~op & 1) << 63) : acc_u;
      if (op & 1) {
        cf ^= SIGN;
        cu ^= SIGN;
      }
      acc_f = fma_f(a2, b, cf);
      acc_u = fma_u(a2, b, cu);
      printf("%016llx %016llx\n", (unsigned long long)acc_f, (unsigned long long)acc_u);
    } else if (!strcmp(cmd, "bfly")) {
      int mode, conj;
      sscanf(line, "%*s %d %d %llx %llx %llx %llx %llx %llx", &mode, &conj, &xr, &xi, &yr, &yi, &sr, &si);
      if (conj) si ^= SIGN;
      for (int fused = 0; fused <= 1; fused++) {
        uint64_t (*fm)(uint64_t, uint64_t, uint64_t) = fused ? fma_f : fma_u;
        uint64_t o[4];
        if (mode == 0) {  // t = y * s; x' = x + t; y' = x - t
          uint64_t tr = fm(yr, sr, mul(yi, si) ^ SIGN), ti = fm(yi, sr, mul(yr, si));
          o[0] = add(xr, tr);
          o[1] = add(xi, ti);
          o[2] = sub(xr, tr);
          o[3] = sub(xi, ti);
        } else {  // x' = x + y; y' = (x - y) * s
          uint64_t ur = sub(xr, yr), ui = sub(xi, yi);
          o[0] = add(xr, yr);
          o[1] = add(xi, yi);
          o[2] = fm(ur, sr, mul(ui, si) ^ SIGN);
          o[3] = fm(ui, sr, mul(ur, si));
        }
        printf("%016llx %016llx %016llx %016llx%s", (unsigned long long)o[0], (unsigned long long)o[1],
               (unsigned long long)o[2], (unsigned long long)o[3], fused ? "\n" : " ");
      }
    } else {
      fprintf(stderr, "sf_ref: unknown command %s\n", cmd);
      return 1;
    }
  }
  return 0;
}
