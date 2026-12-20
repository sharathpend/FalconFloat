# FalconFloat IEEE: the units with IEEE-754 special values

`rtl_ieee/` holds versions of the FalconFloat units that also handle the IEEE-754 special values: NaN, ±Inf,
overflow and underflow. They have the same ports, parameters, latency and throughput as the units in `rtl/`, and
the same datapath; the special cases are added around it. Each file is named after its original with `_ieee`
added (`fpr_add.sv` → `fpr_add_ieee.sv`), so both sets can be used in one design. They reuse `rtl/defines.vh`, the
multipliers (`uint_mul_core`, `karatsuba_mul`, `comba_mul`, `dsp_tiled_mul`) and `leading_one_calc` from `rtl/`; the
int-only floor, ceil, trunc and round units instantiate their `rtl/` originals behind `fpr_mul_pow2_ieee`.

For inputs and results that stay in FALCON's domain (zero or normal), every IEEE unit gives exactly the bits of its
original: the testbenches replay every original vector file through the IEEE units, and the vector generators check
the IEEE reference against every original expected value.

## Disclaimer: what is not supported

> **No subnormal numbers.** These units are *not* fully IEEE-754 compliant. A subnormal input (exponent field 0,
> nonzero fraction) is read as a zero of the same sign ("denormals are zero"), and a result whose magnitude, after
> rounding, is below the smallest normal number 2^-1022 is returned as a zero of the result's sign ("flush to
> zero"). Code that relies on gradual underflow gets different results.
>
> Also not supported:
> - **Rounding modes other than round to nearest, ties to even.**
> - **Exception flags.** Invalid operation, division by zero, overflow, underflow and inexact are not reported;
>   only the special results below are produced.
> - **NaN payloads and signaling NaNs.** Every NaN result is the single canonical quiet NaN
>   `0x7FF8_0000_0000_0000`. An input NaN's payload and sign are not propagated, and a signaling NaN is treated like
>   a quiet one.
>
> This project is provided "AS IS" without warranty (see the LICENSE file).

## Behavior

| Case | Result |
|---|---|
| any NaN input | `0x7FF8_0000_0000_0000` |
| invalid: Inf − Inf, 0 × Inf, 0 / 0, Inf / Inf, √(x < 0) (also √−Inf), FMA with 0 × Inf or Inf − Inf | `0x7FF8_0000_0000_0000` |
| x / 0 (x ≠ 0, not NaN), Inf op finite | ±Inf |
| overflow: rounded result ≥ 2^1024 | ±Inf |
| underflow: rounded result < 2^-1022 | ±0, sign of the exact result |
| subnormal input | ±0 (same sign) |
| exact zero result of nonzero operands (x + (−x)) | +0 |
| √(−0) | −0 |
| int64 conversions (floor, ceil, trunc, round, `to_int`): NaN, +Inf | `0x7FFF_FFFF_FFFF_FFFF` |
| int64 conversions: −Inf | `0x8000_0000_0000_0000` |
| double outputs of the conversions (`*_int_fpr_*`, `to_int`): NaN, ±Inf | NaN, ±Inf |
| residue outputs of the conversions: NaN or ±Inf input | NaN |

"Rounded result" means rounded to 53 bits with an unbounded exponent: underflow is decided after rounding, so a
value just below 2^-1022 that rounds up to 2^-1022 is kept.

Scaled inputs (`*_in_scale_en`, `*_in_scale_n` of the conversions): `fpr_mul_pow2_ieee` computes x × 2^n with the
same rules (overflow to ±Inf, underflow to ±0, NaN canonical, subnormal input read as zero), and the conversion
then works on that value. This differs from `rtl/fpr_mul_pow2.sv`, which clamps the exponent so that the int64
result stays that of the exact x × 2^n: with the IEEE units, floor(−tiny × 2^-1000) is floor(−0) = 0, not −1.

FMA with `FUSED = 0` (and the butterfly, MAC built on it) rounds the product first, like `fpr_mul_ieee`, so the
product itself can overflow to ±Inf or flush to ±0 before the addition; the result is bit-exact with
`fpr_add_ieee(fpr_mul_ieee(a, b), c)`. With `FUSED = 1` only the final result is rounded and checked.

`int2fpr` needs no IEEE version: every int64 converts to a normal double or zero.

## Units

| IEEE unit | Original | Notes |
|---|---|---|
| `fpr_mul_pow2_ieee` | `fpr_mul_pow2` | x × 2^n and the input rules above; used inside the conversions |
| `fpr_floor_ieee`, `fpr_ceil_ieee`, `fpr_trunc_ieee`, `fpr_round_ieee` | same names | `fpr_mul_pow2_ieee` + the original |
| `fpr_floor_and_residue_ieee`, `fpr_ceil_and_residue_ieee` | same names | NaN residue for NaN and Inf |
| `fpr_floor_int_fpr_and_residue_ieee`, `fpr_ceil_int_fpr_and_residue_ieee` | same names | |
| `fpr_to_int_ieee` | `fpr_to_int` | |
| `fpr_add_ieee` (+ `fpr_add_norm_ieee`) | `fpr_add` | |
| `fpr_mul_ieee`, `fpr_mul_top_ieee` | `fpr_mul`, `fpr_mul_top` | int64 and uint64 multiplies of `fpr_mul_top` unchanged |
| `fpr_fma_ieee`, `fpr_fma_top_ieee`, `fpr_mac_ieee` | same names | |
| `fpr_butterfly_ieee` | `fpr_butterfly` | |
| `fpr_fft_ieee`, `fpr_fft_top_ieee` | `fpr_fft`, `fpr_fft_top` | size 2 (logn = 1) copies its word unchanged, NaN included; the ROM and RAM are the ones in `rtl/` |
| `fpr_div_ieee`, `fpr_inv_ieee`, `fpr_sqrt_ieee`, `fpr_div_sqrt_ieee` | same names | |

There is no IEEE `fpr_top`.

## Tests

`sim_ieee/run_sims.sh` generates the vectors (`scripts_ieee/`, reference model `scripts_ieee/ieee_ref.py`, exact
rational arithmetic) and runs every testbench in `sim_ieee/` with Icarus Verilog 12. Each vector file holds every
input of the original vector file in `sim/` plus special values, operands that overflow and underflow, subnormals
and random bit patterns; see the docstring of each generator. The vectors are generated into `sim_ieee/work/`
(ignored by git) from fixed seeds.

### Testing against Berkeley TestFloat and SoftFloat

As a second, independent reference, the same testbenches also run on vectors from John Hauser's Berkeley TestFloat
(operands) and Berkeley SoftFloat (expected values). Both are git submodules in `third_party/`; they are not part of
FalconFloat and keep their own BSD-style licenses (see the License section of the top-level README).

```bash
git submodule update --init       # once: fetch third_party/berkeley-softfloat-3 and berkeley-testfloat-3
source setup.sh
sim_ieee/run_sims.sh --tf -y      # build them, check our model against SoftFloat, run all testbenches
```

`run_sims.sh --tf` does three things:

1. Builds SoftFloat, TestFloat's `testfloat_gen` and the harness `scripts_ieee/sf_ref.c` with
   `scripts_ieee/build_testfloat.sh`, into `sim_ieee/work/testfloat/` (the submodules are not changed). It needs make
   and gcc (or Apple's clang), on Linux or macOS.
2. Recomputes every expected value of the regular vectors (from `ieee_ref.py`) with SoftFloat and reports any
   difference (`scripts_ieee/testfloat_vectors.py check`).
3. Writes vectors with TestFloat operands (all of its level-1 cases and the first 300,000 of level 2, for one, two
   and three operands) and SoftFloat expected values into `sim_ieee/work/tf/`, and runs every testbench on them
   (`scripts_ieee/testfloat_vectors.py gen`). Logs go to `sim_ieee/work/tf_<test>.log`.

How SoftFloat is made to follow the rules of this folder:

- It is built with `SPECIALIZE_TYPE=RISCV`, whose NaN results are the canonical `0x7FF8_0000_0000_0000` and whose
  conversions give `INT64_MAX` for NaN, the same choices as here.
- `sf_ref` reads a subnormal input as a zero of the same sign before every SoftFloat call, and turns a subnormal
  result, or one that raised the underflow flag, into a zero of the result's sign. SoftFloat detects tininess after
  rounding, which is the underflow rule here. Exception flags are not compared.
- TestFloat only tests single operations, so for the unfused FMA, the MAC, the butterfly, the residues, the scaled
  inputs and `fpr_inv`, `sf_ref` chains SoftFloat operations in the order the RTL performs them, applying the rules
  above after each one. The flush is exact there: the next operation reads a tiny input as zero anyway.

## Implementation results

`impl/run_impl.py` builds each original unit and its IEEE version in Vivado inside the same register wrapper and
reports the area of the unit alone and its Fmax; the results are in `results/impl/SUMMARY.md`.
