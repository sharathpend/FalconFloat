## FalconFloat

**Paper**: FalconFloat: An Open-Source, Specialized Floating-Point Unit for FALCON Signature Generation on FPGA

**Conference**: Proceedings of the 2026 International Conference on Field Programmable Technology (ICFPT), December 7-10, 2026, Honolulu, Hawaii, USA.

**Read the paper**: https://sharathpend.github.io/papers/FalconFloat_FPT2026.pdf

## Clone Repo
```bash
git clone --recurse-submodules git@github.com:sharathpend/FalconFloat.git
```

## What is included

FP64 (IEEE-754 double) units for FALCON in `rtl/`, bit-exact with FALCON's reference floating-point code in their default settings. The IEEE
column says whether `rtl_ieee/` has a version with NaN, +/-Inf, overflow and underflow (same ports and timing).

| Module<br>(FP64 for FALCON) | What it does | Optional&nbsp;IEEE&nbsp;support<br>(separate&nbsp;module) |
|---|---|---|
| `fpr_add` | addition and subtraction | yes |
| `fpr_mul` | multiplication | yes |
| `fpr_mul_top` | multiplication with a choice of 64x64 multiplier (default, Karatsuba, Comba, DSP-tiled) | yes |
| `fpr_fma`, `fpr_fma_top` | multiply-add a x b + c, rounded as in FALCON's code or fused (one rounding) | yes |
| `fpr_mac` | multiply-accumulate | yes |
| `fpr_butterfly` | FFT butterfly on complex values, forward and inverse | yes |
| `fpr_fft`, `fpr_fft_top` | FFT unit: FALCON's forward and inverse FFT, split and merge, up to 1024 points, with its memory and twiddle ROM | yes |
| `fpr_div`, `fpr_inv`, `fpr_sqrt`, `fpr_div_sqrt` | division, inverse, square root (iterative or pipelined, bits per cycle selectable) | yes |
| `fpr_floor`, `fpr_ceil`, `fpr_round`, `fpr_trunc` | rounding to an integer value, with an optional x * 2^n scale | yes |
| `fpr_floor_and_residue`, `fpr_ceil_and_residue` | the same, plus the remainder x - floor(x) or x - ceil(x) | yes |
| `fpr_floor_int_fpr_and_residue`, `fpr_ceil_int_fpr_and_residue` | the integer, its double and the remainder | yes |
| `fpr_to_int` | conversion to a 64-bit integer | yes |
| `int2fpr` | conversion of a 64-bit integer to a double | no |
| `int64_mul`, `uint64_mul` | signed and unsigned 64x64 integer multiplication | no |
| `fpr_top` | all units behind one interface, for testing<br>(ideally, you won't use this) | no |
| `uint_mul_core`, `karatsuba_mul`, `comba_mul`, `dsp_tiled_mul`, `leading_one_calc`, `fpr_mul_pow2`, `fpr_add_norm`, `fpr_mcp_ctrl` | building blocks used inside the units | some |

Also included: optional multicycle-path constraints for most units and built-in multicycle options for the FMA, MAC and butterfly
(`constraints/`), testbenches for every unit (`sim/`, `sim_ieee/`), and Vivado scripts and results (`impl/`, `results/`).

## Using the units

Each unit in `rtl/` is a standalone module with its own testbench, and they are meant to be picked individually and connected for your own FALCON schedule. `fpr_top` wraps them together for convenience and testing, but it is not tuned for any particular FALCON implementation. See [HOW_TO_USE_README.md](HOW_TO_USE_README.md) for the tools, the testbenches and the module parameters.

For designs that need IEEE-754 special values, `rtl_ieee/` has a version of each unit with NaN, +/-Inf, overflow and underflow, but **no subnormals** (they are read as zero, and tiny results flush to zero). See [rtl_ieee/README.md](rtl_ieee/README.md) for what is and is not supported. The IEEE units are also checked against Berkeley TestFloat and SoftFloat (git submodules in `third_party/`; clone with `--recursive`).

## Module interfaces

[MODULE_INTERFACES.md](MODULE_INTERFACES.md) describes every module's inputs and outputs, latency and handshake, and how long the inputs must be held: one cycle normally, N cycles if you enable the optional N-cycle multicycle path constraints (N = 2 in the provided file). Note that the patterns in the constraint file match every copy of a unit, including those inside the wrappers: restrict them to your instance (see the warning in the multicycle section). It covers `rtl/` and `rtl_ieee/`, and the multicycle options of the FMA, MAC and butterfly, which give each stage several clock cycles instead of a register (with a Tcl helper, `constraints/falconfloat_mcp.tcl`, that writes the matching constraints). Worked examples with testbenches and Vivado scripts, for the basic units and for the FMA, MAC and butterfly, are in [examples/multicycle/](examples/multicycle/README.md).

## Vivado results

Area and clock rates of the units, built out of context with Vivado 2026.1 on an xczu7ev-ffvc1156-2-e (Zynq
UltraScale+, -2), in each unit's own register wrapper (the area is the unit's alone):

- [results/impl/SUMMARY.md](results/impl/SUMMARY.md): every unit, each multiplier choice, the original and the IEEE versions.
- [results/impl_mcp/SUMMARY.md](results/impl_mcp/SUMMARY.md) and [COMPARISON.md](results/impl_mcp/COMPARISON.md): the multicycle options of the FMA, MAC and butterfly, and how they compare with register stages.
- [results/impl_fft/SUMMARY.md](results/impl_fft/SUMMARY.md): the FFT unit with 1 and 2 butterflies.
- [examples/multicycle/README.md](examples/multicycle/README.md#rough-clock-rates): a short table of rough clock rates to expect for common settings.

`impl/run_impl.py` rebuilds them (see its header for the sets and options).

## Citation

_The DOI is from the proceedings, but it is not yet showing up on doi.org_

**DOI**: ```10.1109/ICFPT69543.2026.00040```

**BibTeX**:

```bibtex
To be added soon.
```

## License

The FalconFloat RTL, testbenches, scripts and documentation are under the non-commercial license in [LICENSE](LICENSE). The license grants no rights to AI companies (Anthropic, OpenAI, Google, Meta, Microsoft and others, their affiliates, crawlers and models) and no rights to anyone for AI use: training, fine-tuning, distilling, evaluating or benchmarking AI models on FalconFloat, or collecting it into datasets for them. It reserves all rights against text and data mining for those purposes. Hosting on GitHub and ordinary search-engine indexing are not affected, and you may use your own tools, AI coding assistants included, to work with FalconFloat. See section 2 of [LICENSE](LICENSE). Third-party software used for testing, such as Berkeley SoftFloat and Berkeley TestFloat (by John R. Hauser, The Regents of the University of California), is not part of FalconFloat and is not under that license: it keeps its own BSD-style license from its authors (the COPYING.txt file in each). See section 8 of [LICENSE](LICENSE).

## Contact

Sharath Pendyala

spendya@ncsu.edu

sharathpawan@gmail.com

## Acknowledgement

This paper is supported in part by the National Science Foundation (NSF) Award No. 2350142 and Deutsche Forschungsgemeinschaft (DFG) Award No. 543352068.

## Planned updates

We plan to add a few exponential IP configurations targeting FALCON. Expected: February 2027.
