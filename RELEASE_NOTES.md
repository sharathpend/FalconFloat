# FalconFloat v1.2.0

## License (changed)

- **No AI use, no rights for AI companies.** `LICENSE` has a new section 2. No one may use FalconFloat to train, fine-tune, distill, evaluate or benchmark machine-learning or AI models, to build datasets for them, or to crawl it for those purposes. AI companies (Anthropic, OpenAI, Google, Meta, Microsoft and the others named there, with their affiliates, staff acting for them, crawlers and models) get no rights at all. It is also an opt-out from text and data mining (EU Directive 2019/790, Article 4(3)). Hosting on GitHub and ordinary search-engine indexing are not affected, and you may still work with FalconFloat using your own tools, AI coding assistants included. The rest of the license is unchanged; its later sections are renumbered (3 to 8).
- Every source file's header now carries the copyright and a two-line license note.
- Releases up to v1.1.0 keep the license they were published under.

## New

- **Multicycle path examples (`examples/multicycle/`):** four small designs with self-checking testbenches (`run_sims.sh`) and Vivado scripts for the non-project and project flows. The basic units (`fpr_mul`, `fpr_add`, `fpr_floor`) use hand-written, instance-scoped `set_multicycle_path` lines; the FMA, MAC and butterfly use their multicycle options and `ff_apply_mcp`. The README explains both ways with cycle-by-cycle traces, why the constraints are applied after synthesis, and the flow step by step.
- **Rough clock rates:** `examples/multicycle/README.md` has a table of rough clock rates on the xczu7ev -2 for common settings, and the top-level README has a Vivado results section linking every results table.
- **Paper link** in the README.

## Fixes

- `impl/run_impl.py` now also reads ports declared `output reg` or `output logic` (they were skipped, so the wrapper left them unconnected) and stops if any port is missed. No unit in `rtl/` or `rtl_ieee/` is affected: all their ports are `wire`, and every wrapper is unchanged.

## Compatibility

- No RTL or port changes: designs built on v1.1.0 work unchanged.

# FalconFloat v1.1.0

## New

- **Scale inputs:** the floor, ceil, round and trunc modules and `fpr_to_int` can multiply their input by 2^n before rounding (`*_in_scale_en`, `*_in_scale_n`), e.g. `floor(x * 2^63)` for FALCON's ApproxExp. Only the exponent changes, so the scaled value is exact, and the latency stays 1 cycle. The logic is in the new `fpr_mul_pow2`.
- **IEEE units (`rtl_ieee/`):** a `*_ieee` version of every unit except `fpr_top` and `int2fpr`, with NaN, +/-Inf, overflow and underflow (flush to zero). Same ports, parameters, latency and datapath as the originals, and the same results for inputs and results in FALCON's domain. Subnormals are not supported: subnormal inputs are read as zero and results below 2^-1022 flush to zero. Round to nearest even only, no exception flags, one canonical NaN. See `rtl_ieee/README.md`.
- **IEEE tests (`sim_ieee/`, `scripts_ieee/`):** an exact reference model (`ieee_ref.py`), vector generators that replay every original vector file plus special values, and `sim_ieee/run_sims.sh` for the whole regression.
- **Berkeley TestFloat / SoftFloat checks:** both are git submodules in `third_party/` (under their own BSD-style licenses, not FalconFloat's). `sim_ieee/run_sims.sh --tf` builds them, checks the reference model against SoftFloat, and runs every IEEE testbench on TestFloat operands with SoftFloat expected values (`scripts_ieee/build_testfloat.sh`, `sf_ref.c`, `testfloat_vectors.py`).
- **Multicycle options (`fpr_fma`, `fpr_fma_top`, `fpr_mac`, `fpr_butterfly`, and the `_ieee` versions):** each register stage can get N clock cycles (multicycle path) instead of one: `FMA_CYCLES` (`REG_STAGES = 1`), `MUL_CYCLES` / `ADD_CYCLES` (`REG_STAGES = 2`), `STAGE1..4_CYCLES` (butterfly). A small schedule (`fpr_mcp_ctrl`) holds each input with `in_tready` and loads each stage at the right edge; the multicycle registers carry an `ff_mcp` attribute, and `constraints/falconfloat_mcp.tcl` (`ff_apply_mcp`) turns it into `set_multicycle_path` on their D pins, after checking in the netlist that each register's load is on its clock enable (any that is not keeps 1-cycle timing). Multicycle data registers are not reset (the valid bits are). Tests: `sim/run_mcp_sims.sh`, `sim_ieee/run_sims.sh -k mcp_`, with window checks at every multicycle register load. Vivado results: `impl/run_impl.py --set mcp`. Post-route timing simulation: `impl/timing_sim.sh`, which works around an xsim fault with delayed `CARRY8` outputs (see `MODULE_INTERFACES.md`).
- **FFT unit (`fpr_fft`, `fpr_fft_top`, and the `_ieee` versions):** FALCON's FFT, iFFT, split and merge for any size up to N = 1024, chosen per command, on 1 or 2 butterflies, with an external banked memory or a built-in one. Bit-exact with FALCON's FP64 code (`FUSED = 0`), except for the sign of a zero in split. Vivado results for 1 and 2 butterflies are in `results/impl_fft/`. See [FFT unit](MODULE_INTERFACES.md#fft-unit).
- **`dsp_tiled_mul`:** a multiplier tiled for the DSP48E2 (26 x 17 tiles, narrow leftovers in LUTs), selected with `DSP_TILED_MUL` in `defines.vh` (`DSP_TILED_ALL_DSP` for a full DSP tiling).
- **Vivado comparison (`impl/`):** `impl/run_impl.py` builds each original unit and its IEEE version in the same register wrapper and reports the unit's own area and its Fmax (`results/impl/`).
- **Tests:** `fpr_scale_gen_vectors.py` generates 220,016 scaled vectors (`fpr_scale_vectors.hex`). Each affected testbench runs its original vectors with scaling off, then a second pass with scaling on.

## Compatibility

- `fpr_fma` has two new ports, `fpr_fma_in_tready` (output, 1 unless a multicycle option is used) and `fpr_fma_ext_ld_b` (input, used only inside `fpr_butterfly`; tie to 0). `fpr_fma_top` has the new `fpr_fma_in_tready` output. Existing instantiations keep working (the new output can stay open); connect `fpr_fma_ext_ld_b` to 0 to avoid an unconnected-input warning. With every multicycle option at 1, every unit behaves exactly as before.

- Clone with `--recursive` (or run `git submodule update --init`) to get `third_party/`; it is needed only for the TestFloat checks.

- `fpr_floor`, `fpr_floor_and_residue`, `fpr_floor_int_fpr_and_residue`, `fpr_ceil`, `fpr_ceil_and_residue`, `fpr_ceil_int_fpr_and_residue`, `fpr_round`, `fpr_trunc` and `fpr_to_int` have two new input ports (`*_in_scale_en`, `*_in_scale_n`). Existing instantiations must connect them (tie `scale_en` to 0 for the old behavior), and compiles need `fpr_mul_pow2.sv`.
- `fpr_top` is unaffected: it ties the scale inputs to 0.

# FalconFloat v1.0.0

First tagged release of FalconFloat, the open-source floating-point units for FALCON (FN-DSA) signature generation on FPGA (ICFPT 2026).

The units target FALCON's needs: no NaN, infinity, overflow/underflow or subnormal support. Where FALCON has a reference operation, the unit is bit-exact with it. Every unit has a self-checking testbench and a Python vector generator.

## New units

- **Floor / ceil:** `fpr_ceil`, `fpr_ceil_and_residue`, `fpr_floor_int_fpr_and_residue`, `fpr_ceil_int_fpr_and_residue` (the floor or ceil as int64 and/or FP64, plus the residue).
- **`fpr_trunc`:** truncation to int64.
- **`fpr_to_int`:** floor, ceil, trunc and round in one shared unit, with int64, FP64 and residue outputs.
- **`fpr_fma`:** multiply-add, with fused or FALCON bit-exact unfused rounding, 1 or 2 register stages, and a 2-bit op for the four sign forms.
- **`fpr_mac`:** accumulating multiply-add built on `fpr_fma`.
- **`fpr_butterfly`:** FFT/iFFT butterfly, one per cycle, bit-exact with FALCON's FFT.
- **`fpr_div`, `fpr_inv`, `fpr_sqrt`:** correctly rounded divide, reciprocal and square root, iterative or pipelined, 1–27 bits per step.
- **`fpr_div_sqrt`:** a merged divide/square-root unit (smaller; one operation at a time).
- **`karatsuba_mul`, `comba_mul`:** 64x64 multipliers, selectable in `defines.vh` for every unit that multiplies.

## Changes

- **`fpr_top` replaces `fpr_top_full` and `fpr_top_partial`:** one configurable wrapper whose parameters choose the units.
  - Fixes output selection: before, issuing a different op on the next cycle could route a result to the wrong output.
  - Results from units with different latencies no longer collide; each result is tagged with its op and a user tag.
  - Unsupported ops return an error flag instead of hanging.
  - It is a convenience wrapper, not tuned for a particular FALCON implementation; pick the individual modules for a real design.
- **Standalone multiplier option:** `fpr_mul`, `fpr_fma` and `fpr_mac` take `INTERNAL_MULT = 1` to use their own multiplier instead of the shared one.
- **128-bit multiply:** `fpr_mul_top` returns the full unsigned 64x64 → 128-bit product (`fpr_mul_op = 2'b10`).
- **Docs:** new `HOW_TO_USE_README.md` (tool setup, generators, testbenches, module parameters); citation placeholder in `README.md`.

## Compatibility

- Existing `fpr_mul_top` users are unaffected: the 1-bit `fpr_mul_op` still works, and the default `INTERNAL_MULT = 0` keeps the shared-multiplier ports as before.
- Designs that used `fpr_top_full` or `fpr_top_partial` need to move to `fpr_top`.
