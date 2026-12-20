# Module interfaces

What goes in and comes out of every FalconFloat module, how long it takes, and how long the inputs must be held.
For what each unit computes and its parameters in more detail, see [HOW_TO_USE_README.md](HOW_TO_USE_README.md); for the
IEEE versions, [rtl_ieee/README.md](rtl_ieee/README.md).

- [Conventions shared by every unit](#conventions-shared-by-every-unit)
- [Input timing: when the inputs must be valid](#input-timing-when-the-inputs-must-be-valid)
- [Multicycle paths (optional)](#multicycle-paths-optional)
- [Multicycle options in FMA, MAC and butterfly](#multicycle-options-in-fma-mac-and-butterfly)
- [Summary table](#summary-table)
- Units: [add and multiply](#add-and-multiply), [multiply-add](#multiply-add), [FFT butterfly](#fft-butterfly), [FFT unit](#fft-unit),
  [divide and square root](#divide-and-square-root), [conversions](#conversions), [`fpr_top`](#fpr_top),
  [building blocks](#building-blocks), [IEEE versions](#ieee-versions-rtl_ieee)

## Conventions shared by every unit

- **Clock and reset.** One clock, `clk` (rising edge). `rst_n` is an active-low **synchronous** reset: while it is 0 at a
  clock edge, the valid bits and output registers clear to 0. With `FPGA_DESIGN` (defined in `rtl/defines.vh`) the
  registers also start at 0 without a reset.
- **Names.** Ports are named after the module: `<module>_in_tvalid`, `<module>_in1_tdata`, ..., `<module>_out_tvalid`,
  `<module>_out_tdata`. The tables below drop the `<module>_` prefix.
- **Valid and ready.** `in_tvalid = 1` in a cycle presents one input. Units with an `in_tready` output take the input
  only when `in_tvalid & in_tready` in the same cycle ("accept"); units without `in_tready` take every input whose
  `in_tvalid` is 1, one per cycle. `in_tready` never depends on `in_tvalid`, so it is safe to wait for `in_tready`
  before raising `in_tvalid`.
- **No output back-pressure.** There is no `out_tready`. A result is on the outputs for the cycle in which
  `out_tvalid = 1`; the next result may replace it in the next cycle. Capture it in that cycle.
- **Output data outside `out_tvalid`.** Read data outputs only when `out_tvalid = 1`. Some units (add, mul,
  conversions, butterfly) load their output register every cycle, so the data changes while `out_tvalid = 0`; others
  (FMA, MAC, divide, square root) keep the last result until the next one. Do not rely on either.
- **Latency L.** An input presented (and accepted) in cycle t gives its result, with `out_tvalid = 1`, in cycle t + L.
  The units have no input register: the first register is at the output (1-cycle units) or inside the pipeline.
- **Data formats.** "double" is an IEEE-754 binary64 bit pattern (`[63]` sign, `[62:52]` exponent, `[51:0]` fraction).
  "int64" is a two's complement signed 64-bit integer, except for `int64_mul`, which is sign-magnitude (see below).
  The units in `rtl/` handle zero and normal doubles only (FALCON's needs; an exponent field of 0 reads as zero);
  `rtl_ieee/` adds NaN, infinities, overflow and underflow.
- **`DEBUG` parameter.** Every unit has one; `DEBUG = 1` prints internal values in simulation. Leave it at 0.

## Input timing: when the inputs must be valid

Every input of a unit (data, `op`, `mode`, `scale_en`, `scale_n`, `acc_clear`, ...) belongs to the input it is presented
with and is sampled together with its `in_tvalid`. There are two cases.

1. **Normal (single-cycle) timing, the default.** All units: the inputs only need to be valid in the cycle in which
   they are presented (accepted). They can change in the next cycle, even while the unit is still working on them:
   - 1-cycle units compute straight from the input ports into the output register at the end of that cycle;
   - pipelined units (FMA with `REG_STAGES = 2`, MAC, butterfly, pipelined div/sqrt) register what they need at the
     end of the cycle and carry it down the pipeline;
   - iterative div/sqrt (`PIPELINED = 0`) copy the operands into their own registers when they accept them, and drop
     `in_tready` until they are done.

   Because there is no input register, the path from whatever drives the inputs, through the unit, to its first
   register must fit in one clock period. Drive the inputs from registers (the Vivado builds in `impl/` add two
   register stages in front of each unit for this reason).

2. **Multicycle timing, only if you enable the multicycle path constraints** (next section) with N cycles: the
   inputs, including `in_tvalid`, must be **held stable for N cycles**, and the result is taken in the N-th cycle
   after they were presented.

## Multicycle paths (optional)

`constraints/timing_constraints.xdc` has commented-out constraints that give the path into a unit's output register N
clock periods instead of 1:

```tcl
# <N> and <N-1> stand for numbers, e.g. 2 and 1 (as in the file), or 3 and 2
set_multicycle_path <N>   -setup -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} <unit>_out_tdata_reg_reg*]
set_multicycle_path <N-1> -hold  -to [get_cells -hierarchical -filter {IS_SEQUENTIAL} <unit>_out_tdata_reg_reg*]
```

and the same for `<unit>_out_tvalid_reg_reg*`. The `-hold` value N - 1 keeps the hold check at the launching edge.
`-filter {IS_SEQUENTIAL}` keeps only the registers: Vivado also names some carry and LUT cells after the register
they feed (e.g. `fpr_add_out_tdata_reg_reg[63]_i_12`), and without the filter it warns that those are not valid
endpoints.

The file uses **N = 2** (`2 -setup`, `1 -hold`); for another N, change both numbers on every line of that unit. The lines
are written for `fpr_mul`, `uint64_mul`, `int64_mul`, `fpr_add`, `fpr_floor` and `int2fpr`. The clock can then be up
to about N times as fast as these units would allow on their own, at 1/N of their throughput. If you enable them, the
logic around the unit must keep these rules, because the timing tools no longer check single-cycle behavior on those
paths:

> [!WARNING]
> **The patterns match every copy of a unit in your design.** `get_cells -hierarchical fpr_add_out_tdata_reg_reg*`
> finds every `fpr_add` output register, including the ones inside `fpr_top`, `fpr_butterfly`, `fpr_mac`,
> `fpr_mul_top` and `fpr_fma_top` (which contain `fpr_add`, `fpr_mul`, `fpr_fma`, `int64_mul`, ...), and every other
> instance you made yourself. Those wrappers, and most designs, feed their units every cycle, so relaxing them would
> hide real timing failures. Unless every copy of the unit follows the rules below, put the instance path in front
> of the pattern so that only the intended copy is relaxed, for example
> `get_cells -filter {IS_SEQUENTIAL} u_core/u_add0/fpr_add_out_tdata_reg_reg*` (no `-hierarchical`), and check with
> `report_exceptions` which cells each constraint reached.

1. **Hold every input for N cycles.** `in_tvalid` and all data and control inputs are presented in cycle t and stay
   unchanged through cycle t + N - 1. Drive them from registers that load at most once every N cycles.
2. **At most one new input every N cycles.**
3. **Take the result in cycle t + N**, not earlier. At the ends of cycles t .. t + N - 2 the output register may load
   values that had not settled yet; at the end of cycle t + N - 1 it loads the right one. Because `in_tvalid` is held
   for N cycles, `out_tvalid` is 1 in every cycle from t + 1 to t + N: use your own schedule (a cycle counter or phase
   bits) to pick cycle t + N, not the rising edge of `out_tvalid`.

For N = 2: hold the inputs for 2 cycles, one input every 2 cycles, result in cycle t + 2.

Only units with **no register between the input ports and the output register** can use this:
`fpr_add`, `fpr_mul`, `fpr_mul_top`, `int64_mul`, `uint64_mul`, `int2fpr`, the floor / ceil / round / trunc units and
their `*_and_residue` variants, `fpr_to_int`, and `fpr_fma` / `fpr_fma_top` with `REG_STAGES = 1`. Each unit can have
its own N. For the ones not in the file, copy the pattern with that unit's output register names (for example
`fpr_to_int_out_int_reg_reg*`, `fpr_to_int_out_fpr_reg_reg*`, `fpr_to_int_out_residue_reg_reg*` and
`fpr_to_int_out_tvalid_reg_reg*`, with the same `IS_SEQUENTIAL` filter; the registers are marked `dont_touch`, so they
keep these names in the netlist, which a Vivado 2026.1 build for the xczu7ev confirms, but check the names once in
your own netlist). Do **not** use these hand-written patterns for `fpr_fma` with `REG_STAGES = 2`, `fpr_mac` (its
accumulator feeds back every cycle) or `fpr_butterfly`: they have their own multicycle options instead (next
section), which handle the hold and the schedule inside the unit. Not at all for the divide and square-root units
(use a smaller `BITS_PER_CYCLE` to shorten their step) or `fpr_top` (it reserves output cycles one cycle at a time).
The same applies to the `_ieee` versions.

## Multicycle options in FMA, MAC and butterfly

Worked examples of both kinds (the basic units with hand-written constraints, and FMA, MAC and butterfly with
`ff_apply_mcp`), with testbenches and Vivado scripts: [examples/multicycle/](examples/multicycle/README.md).

`fpr_fma`, `fpr_fma_top`, `fpr_mac` and `fpr_butterfly` (and their `_ieee` versions) can give each register stage a
number of clock cycles instead of adding registers. Each count is the multicycle path length of one stage; 1 (the
default) is a normal 1-cycle stage, and with every count at 1 the units are exactly as before (same logic, same
latency, `in_tready` = 1 for `fpr_fma`).

| Unit | `REG_STAGES` | Parameters | Latency | One input every |
|---|---|---|---|---|
| `fpr_fma`, `fpr_fma_top` | 1 | `FMA_CYCLES` = F: multiply and add in one stage | F | F cycles |
| | 2 | `MUL_CYCLES` = D: multiply stage; `ADD_CYCLES` = E: add stage | D + E | max(D, E) cycles |
| `fpr_mac` | 1 | `FMA_CYCLES` = F | F | F cycles |
| | 2 | `MUL_CYCLES` = D, `ADD_CYCLES` = E | D + E | D + E cycles (the next step needs the new sum before its multiply stage) |
| `fpr_butterfly` | 1 or 2 | `STAGE1_CYCLES` .. `STAGE4_CYCLES` = C1 .. CN, N = `REG_STAGES` + 2 (`STAGE4` only with `REG_STAGES = 2`) | C1 + ... + CN | max(C1 .. CN) cycles |

So the register-based and the multicycle designs can be mixed: for example `REG_STAGES = 2` with `MUL_CYCLES = 2`
and `ADD_CYCLES = 1` gives the multiplier two clock periods and the adder one, and `REG_STAGES = 1` with
`FMA_CYCLES = 3` gives the whole multiply-add three periods with no register in between.

**How it works.** A count above 1 turns on a small fixed schedule (`rtl/fpr_mcp_ctrl.sv`):

- `in_tready` stays 0 until the input has been presented for C1 cycles (F, or D). The source must keep its data
  stable while `in_tvalid & ~in_tready`, as AXI-stream requires; this is what gives the paths from the source its C1
  cycles, without an input register. (`in_tvalid` must also stay 1 until accepted; if it drops, the count restarts.)
- Stage 1 loads when the input is accepted, stage k loads C2 + ... + Ck cycles later, and the next input is
  accepted no earlier than max(C2 .. CN) cycles after the previous one, so every stage register keeps its value
  until the next stage has taken it. `out_tvalid` is 1 for exactly one cycle per result.
- `fpr_mac` additionally waits until the new sum is in the accumulator before it counts the next input's cycles.
- A register with a count above 1 is not reset (the valid bits and the schedule are). So `out_tdata` keeps its old
  value after a reset, and `fpr_mac`'s accumulator is not cleared by reset: start each sum with `in_acc_clear = 1`
  (as you should anyway).
- `fpr_butterfly`: each count is per pipeline stage, the same in both modes. Stage 1 holds the multipliers (forward)
  or the adders (inverse), and the last stage the adders (forward) or the FMAs (inverse), so each count must cover the
  slowest unit that can sit in its stage. A mode change waits until the pipeline is empty, as before.

**Constraints.** Every register that ends a multicycle path carries the RTL attribute `ff_mcp` = its count (for the
butterfly, the smaller of the two stages a register can be in). `constraints/falconfloat_mcp.tcl` reads these from the
synthesized netlist, so the numbers in the constraints always match the parameters:

```tcl
# after synth_design (or open_checkpoint of a synthesized design), before opt_design
source <FalconFloat>/constraints/falconfloat_mcp.tcl
ff_apply_mcp                  ;# every FalconFloat multicycle register in the design
ff_apply_mcp u_core/u_fma0    ;# or only those under one instance
```

It sets `set_multicycle_path N -setup` and `N-1 -hold` on the **D pins** of those registers only, so the schedule
(clock enables, valid bits, counters) keeps its normal 1-cycle timing. That is only correct if each register's load
is on its clock enable and not folded into its D logic, so the RTL asks for that mapping (a multicycle register has
no reset, its load signal carries `direct_enable`, and `extract_reset = "no"` keeps data logic off the reset pin),
and `ff_apply_mcp` checks it in the netlist anyway: a register whose clock enable is tied off, or whose D logic
shares a start point with its clock-enable logic, is left at 1 cycle and reported (`::ff_mcp_skipped`). The result
is then still correct, only slower. Units with every count at 1 have no tagged registers, so it
is safe to call on a whole design, and the "every copy" problem of the hand-written patterns does not arise: the
tags follow each instance's own parameters.

**Fmax with multicycle paths.** An N-cycle path has N periods, so its slack shrinks N times as fast as the clock
period: the period the design needs is the largest of (period - slack / N) over all paths, not period - WNS.
`impl/build.tcl` (`t_needed`) computes it this way.

**Shared multiplier.** With `INTERNAL_MULT = 0`, the external multiplier is part of the multiply path: its inputs
must not change during the multiply window, so it cannot be shared with another unit in those cycles (`fpr_fma_top`
has its own).

**Checking.** Simulation cannot show a multicycle timing failure, because everything settles at once, so the
testbenches check the schedule instead: at every load of a multicycle register, its sources must have been stable
for its whole window (`mcp_stable_check` in `sim/fpr_fma_tb.sv` and the others). `sim/run_mcp_sims.sh` runs 33
configurations of the units in `rtl/`, `sim_ieee/run_sims.sh -k mcp_` the same for `rtl_ieee/`. Vivado results for
several configurations are in `results/impl_mcp/SUMMARY.md` (`impl/run_impl.py --set mcp`).

**Post-route timing simulation.** `impl/timing_sim.sh` simulates a finished build's routed netlist with its SDF delays
in Vivado's xsim, at the clock the build reached or a fraction of it. Static timing analysis remains the timing
proof; this is a cross-check on real data.

> [!WARNING]
> **xsim can report a wrong result that is not a timing failure.** With SDF delays, xsim (seen with Vivado 2026.1) can
> leave a stale glitch on the output of a `CARRY8` cell. A short input glitch schedules a wrong output value, a newer
> correct value is scheduled with a shorter delay, and the older one is applied last and never corrected. The output
> then stays wrong although all the cell's inputs have settled.
>
> How to recognize it: the same vector fails at any clock period (try 2x), no setup or hold violation is reported for
> it, and the same netlist without SDF delays gives the right result. A real timing failure goes away with a slower clock.
>
> We saw it on one vector of the butterfly (inverse mode, all-zero result, one output word `7ff4000000000000`). The cause is
> in the simulator, not in the RTL, the netlist or the multicycle constraints: the cell's internal logic had the
> right value, and only its delayed output was wrong.
>
> `impl/timing_sim.sh` works around it by simulating with a copy of Vivado's own `CARRY8` model, made at run time,
> whose outputs are assigned bit by bit (same logic, same delays). `TS_CARRY8=lib` switches back to the library
> model. If you simulate these units with SDF delays in your own flow, you can run into the same fault.

## Summary table

L = latency in cycles, as defined above. K = `BITS_PER_CYCLE`, ITER = ceil(54 / K). For FMA, MAC and butterfly with
multicycle options, see the table in [Multicycle options](#multicycle-options-in-fma-mac-and-butterfly).

| Module | L | New input every | `in_tready` | Output data between results | Multicycle OK |
|---|---|---|---|---|---|
| `fpr_add` | 1 | 1 cycle | no | changes | yes |
| `fpr_mul` | 1 | 1 cycle | no | changes | yes |
| `fpr_mul_top` | 1 | 1 cycle | no | changes | yes |
| `int64_mul`, `uint64_mul` | 1 | 1 cycle | no | changes | yes |
| `fpr_fma`, `fpr_fma_top` | `REG_STAGES` (1 or 2) | 1 cycle | yes (always 1 without multicycle options) | held | built-in options (any `REG_STAGES`) |
| `fpr_mac` | `REG_STAGES` | 1 cycle (`REG_STAGES = 1`), 2 cycles (`= 2`) | yes | held | built-in options |
| `fpr_butterfly` | `REG_STAGES + 2` | 1 cycle (mode change: pipeline drains first) | yes | changes (held with multicycle options) | built-in options |
| `fpr_fft`, `fpr_fft_top` | per op and size, see [FFT unit](#fft-unit) | one command at a time | yes | n/a (results go to memory) | no |
| `fpr_div`, `fpr_inv`, `fpr_sqrt`, `fpr_div_sqrt`, `PIPELINED = 0` | ITER + 2 | ITER + 1 cycles | yes | held | no |
| same, `PIPELINED = 1` | ITER + 1 | 1 cycle | yes (always 1) | held | no |
| `fpr_floor`, `fpr_ceil`, `fpr_round`, `fpr_trunc` | 1 | 1 cycle | no | changes | yes |
| `fpr_floor_and_residue`, `fpr_ceil_and_residue` | 1 | 1 cycle | no | changes | yes |
| `fpr_floor_int_fpr_and_residue`, `fpr_ceil_int_fpr_and_residue` | 1 | 1 cycle | no | changes | yes |
| `fpr_to_int` | 1 | 1 cycle | no | changes | yes |
| `int2fpr` | 1 | 1 cycle | no | changes | yes |
| `fpr_top` | per op, see [`fpr_top`](#fpr_top) | 1 op per cycle | yes | 0 when idle | no |
| `fpr_mul_pow2`, `fpr_add_norm`, `leading_one_calc`, `uint_mul_core`, `karatsuba_mul`, `comba_mul`, `dsp_tiled_mul` | 0 (combinational) | n/a | no | n/a | n/a |

Examples of ITER: K = 1: 54, K = 2: 27, K = 4: 14, K = 8: 7, K = 27: 2.

## Add and multiply

### `fpr_add`

`out = a + b`, rounded to nearest even. For a subtraction, flip bit 63 of b. Parameters `OUT_LOAD_EN` and `FF_MCP`
(default 0 and 1) are for `fpr_butterfly`'s multicycle options: the output data register then only loads when
`in_tvalid = 1`, and carries the `ff_mcp` tag. Leave them at their defaults.

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `in_tvalid` | in | 1 | input valid |
| `in1_tdata`, `in2_tdata` | in | 64 | a, b (double) |
| `out_tvalid` | out | 1 | result valid (1 cycle after the input) |
| `out_tdata` | out | 64 | a + b (double) |

### `fpr_mul`

`out = a * b`, rounded to nearest even. `OUT_LOAD_EN` and `FF_MCP`: as for `fpr_add`. Parameter `INTERNAL_MULT`:

- `1`: standalone; the 53 x 53 significand product is computed inside (`uint_mul_core`, N = 53). Tie
  `uint64_mult_result` to 0 and leave `uint64_mult_in1/2` open.
- `0` (default): the product comes from a multiplier outside the module, shared with other units (as in
  `fpr_mul_top`). `fpr_mul` drives `uint64_mult_in1/2` = the two significands with their hidden bit, zero-extended
  (`{11'b0, 1.fraction}`), and expects `uint64_mult_result` = their 128-bit product **combinationally, in the same
  cycle** (a 0-latency multiplier such as `uint_mul_core`; no register in between).

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `in_tvalid` | in | 1 | input valid |
| `in1_tdata`, `in2_tdata` | in | 64 | a, b (double) |
| `uint64_mult_in1`, `uint64_mult_in2` | out | 64 | to the shared multiplier (`INTERNAL_MULT = 0`) |
| `uint64_mult_result` | in | 128 | from the shared multiplier, same cycle |
| `out_tvalid` | out | 1 | result valid |
| `out_tdata` | out | 64 | a * b (double) |

### `fpr_mul_top`

`fpr_mul`, `int64_mul` and `uint64_mul` around one shared 64 x 64 `uint_mul_core`. `fpr_mul_op` picks the unit for
each input, and the result appears only on that unit's outputs (the other two `out_tvalid` stay 0).

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `fpr_mul_in_tvalid` | in | 1 | input valid |
| `fpr_mul_in1_tdata`, `fpr_mul_in2_tdata` | in | 64 | a, b |
| `fpr_mul_op` | in | 2 | `00` double multiply, `01` int64 multiply, `10` uint64 multiply |
| `fpr_mul_out_tvalid`, `fpr_mul_out_tdata` | out | 1, 64 | double product (`op = 00`) |
| `int64_mul_out_tvalid`, `int64_mul_out_tdata` | out | 1, 128 | `int64_mul` result (`op = 01`) |
| `uint64_mul_out_tvalid`, `uint64_mul_out_tdata` | out | 1, 128 | full unsigned product (`op = 10`) |

### `int64_mul` and `uint64_mul`

Integer multiplies that use a shared multiplier (`uint64_mult_*` ports, as for `fpr_mul` with `INTERNAL_MULT = 0`);
normally used through `fpr_mul_top` or `fpr_top`.

- `uint64_mul`: `out_tdata` = the full 128-bit unsigned product a * b.
- `int64_mul`: **sign-magnitude**, for FALCON's ApproxExp: bit 63 of each input is its sign, bits 62:0 its magnitude
  (not two's complement). `out_tdata = {sign_a ^ sign_b, 1'b0, |a| * |b|}` (126-bit magnitude). For ApproxExp take
  bits `[125:63]`.

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `in_tvalid` | in | 1 | input valid |
| `in1_tdata`, `in2_tdata` | in | 64 | a, b |
| `uint64_mult_in1`, `uint64_mult_in2`, `uint64_mult_result` | out, out, in | 64, 64, 128 | shared multiplier, same cycle |
| `out_tvalid`, `out_tdata` | out | 1, 128 | product |

## Multiply-add

### `fpr_fma`

`out = (+/-)(a * b) + (+/-)c`, rounded to nearest even.

| Parameter | Values | Meaning |
|---|---|---|
| `FUSED` | 1 (default) / 0 | 1: one rounding of the exact a * b + c. 0: a * b is rounded first, bit-exact with `fpr_add(fpr_mul(a, b), c)` |
| `REG_STAGES` | 1 (default) / 2 | latency; 2 adds a register after the multiplier (still one input per cycle) |
| `INTERNAL_MULT` | 0 (default) / 1 | as for `fpr_mul` |
| `FMA_CYCLES`, `MUL_CYCLES`, `ADD_CYCLES` | 1 (default) | [multicycle options](#multicycle-options-in-fma-mac-and-butterfly) |
| `EXT_LOAD` | 0 (default) | 1 only inside `fpr_butterfly`: its schedule drives the register loads |

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `in_tvalid` | in | 1 | input valid |
| `in_tready` | out | 1 | always 1, unless a multicycle option is used |
| `in1_tdata`, `in2_tdata`, `in3_tdata` | in | 64 | a, b, c (double) |
| `op` | in | 2 | `[1]` = 1 negates a * b, `[0]` = 1 negates c |
| `uint64_mult_in1`, `uint64_mult_in2`, `uint64_mult_result` | out, out, in | 64, 64, 128 | shared multiplier (`INTERNAL_MULT = 0`), same cycle |
| `ext_ld_b` | in | 1 | `EXT_LOAD = 1` only (butterfly); tie to 0 |
| `out_tvalid` | out | 1 | result valid, `REG_STAGES` cycles after the input |
| `out_tdata` | out | 64 | result (double); keeps its value until the next result |

### `fpr_fma_top`

`fpr_fma` with its own 64 x 64 `uint_mul_core` attached. Same ports as `fpr_fma` without the `uint64_mult_*` and
`ext_ld_b` ports; parameters `FUSED`, `REG_STAGES`, `FMA_CYCLES`, `MUL_CYCLES` and `ADD_CYCLES`.

### `fpr_mac`

Accumulating multiply-add on `fpr_fma`: `acc <= (+/-)(a * b) + (+/-)acc`. The accumulator is the `fpr_fma` output
register, so `out_tdata` is always the running sum. Parameters as `fpr_fma` (including the
[multicycle options](#multicycle-options-in-fma-mac-and-butterfly), without `EXT_LOAD`).

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `in_tvalid` | in | 1 | input valid |
| `in_tready` | out | 1 | `REG_STAGES = 1`: always 1. `REG_STAGES = 2`: 0 in the cycle after each accepted input (one input every 2 cycles), because the next step needs the new sum. With multicycle options: see their table |
| `in1_tdata`, `in2_tdata` | in | 64 | a, b (double) |
| `op` | in | 2 | `[1]` negates a * b, `[0]` negates acc |
| `in_acc_clear` | in | 1 | 1: start a new sum, `acc <= (+/-)(a * b)` (the old acc is ignored) |
| `uint64_mult_*` | | | shared multiplier, as for `fpr_fma` |
| `out_tvalid` | out | 1 | the accumulator was updated (`REG_STAGES` cycles after the input) |
| `out_tdata` | out | 64 | the accumulator (double); changes only when an input is accepted |

Start every sum with `in_acc_clear = 1` on its first input; after reset the accumulator is +0.

## FFT butterfly

### `fpr_butterfly`

One complex butterfly per cycle, as in FALCON's FFT / iFFT:

- `mode = 0` (FFT): `t = y * s; x' = x + t; y' = x - t`
- `mode = 1` (iFFT): `x' = x + y; y' = (x - y) * s`
- `conj_s = 1` uses `conj(s)`.

Parameters `FUSED` (default 0, bit-exact with FALCON) and `REG_STAGES` (1 or 2), passed to its `fpr_fma` units, and
`STAGE1_CYCLES` .. `STAGE4_CYCLES` ([multicycle options](#multicycle-options-in-fma-mac-and-butterfly), default 1).
Latency `REG_STAGES + 2` in both modes (without multicycle options). The mode can only change when the pipeline is empty: `in_tready` is 0 while
butterflies of the other mode are still in flight, so `in_tready` depends on the `in_mode` you present (it does not
depend on `in_tvalid`).

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `in_tvalid`, `in_tready` | in, out | 1 | handshake |
| `in_mode` | in | 1 | 0 forward, 1 inverse |
| `in_conj_s` | in | 1 | 1: use conj(s) |
| `in_x_re`, `in_x_im`, `in_y_re`, `in_y_im` | in | 64 | x and y (doubles) |
| `in_s_re`, `in_s_im` | in | 64 | twiddle factor s |
| `out_tvalid` | out | 1 | result valid |
| `out_x_re`, `out_x_im`, `out_y_re`, `out_y_im` | out | 64 | x' and y' |

## FFT unit

### `fpr_fft`

FALCON's `FFT`, `iFFT`, `poly_split_fft` and `poly_merge_fft` for n = 2^logn, with logn chosen per command, on 1 or 2
butterflies. The polynomials are in a memory outside the unit. `fpr_fft_top` is the same unit with its RAM inside.

**Data layout.** A polynomial of n coefficients is n/2 words of 128 bits. Word e, at address base + e, is
`{f[e + n/2], f[e]}`: the imaginary part in bits 127:64, the real part in bits 63:0. A real polynomial (before `FFT`,
after `iFFT`) uses the same layout, so nothing has to be reordered.

| `in_op` | Operation | Reads at `in_src` | Writes at `in_dst` |
|---|---|---|---|
| 0 | FFT | f, n/2 words | FFT(f), n/2 words |
| 1 | iFFT, with the factor 2/n | f, n/2 words | iFFT(f), n/2 words |
| 2 | split | f, n/2 words | f0, n/4 words, then f1, n/4 words |
| 3 | merge | f0, n/4 words, then f1, n/4 words | f, n/2 words |

Rules for the addresses:

- `in_src` and `in_dst` are multiples of n/2.
- FFT and iFFT may work in place (`in_dst = in_src`). Otherwise the source is kept, and the two blocks must not overlap.
- split and merge need two different blocks.
- logn = 1: every op copies its one word. For split and merge, f0 is the real half and f1 the imaginary half.

| Parameter | Values | Meaning |
|---|---|---|
| `LOGN_MAX` | 3..10, default 10 | largest logn; sets the size of the twiddle ROM (2^(`LOGN_MAX` - 1) words of 128 bits) |
| `NUM_BF` | 1 (default), 2 | butterflies; the memory has 2 x `NUM_BF` banks |
| `FUSED` | 0 (default), 1 | as in `fpr_butterfly`; 0 is bit-exact with FALCON |
| `REG_STAGES` | 1 (default), 2 | as in `fpr_butterfly` |
| `AW` | >= `LOGN_MAX`, default 11 | word address width |
| `MEM_RD_LAT` | >= 1, default 1 | cycles from a read request to its data |

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `in_tvalid`, `in_tready` | in, out | 1 | command handshake; `in_tready` is 0 from the accepted command until `done` |
| `in_op`, `in_logn` | in | 2, 4 | operation, and logn = 1..`LOGN_MAX` |
| `in_src`, `in_dst` | in | `AW` | word addresses; sampled with the handshake, like the two above |
| `done` | out | 1 | 1 for one cycle when every result is in the memory |
| `mem_rd_en`, `mem_rd_addr`, `mem_rd_data` | out, out, in | per bank 1, `AW - NUM_BF`, 128 | read port of every bank |
| `mem_wr_en`, `mem_wr_addr`, `mem_wr_data` | out | per bank 1, `AW - NUM_BF`, 128 | write port of every bank |

**Banks.** Each bank needs one read and one write port (a simple dual-port block RAM). Word address a is in:

| `NUM_BF` | Bank | Row |
|---|---|---|
| 1 | XOR of all bits of a | `a >> 1` |
| 2 | `{XOR of a[AW-1:1], a[0]}` | `a >> 2` |

With this mapping the 2 or 4 words read in a cycle, and those written, are always in different banks, for every
operation and size.

**Cycles** from the accepted command to `done`, with T = max(1, n / (4 x `NUM_BF`)) and
D = `REG_STAGES` + `MEM_RD_LAT` + 6:

| Operation | Cycles |
|---|---|
| FFT, iFFT, if T >= 2 (D - 1) | (logn - 1) T + D |
| FFT, iFFT, smaller T | (logn - 1)(T + D - 1) + 1 |
| split, merge, and every op with logn = 1 | T + D |

| | 1 butterfly | 2 butterflies |
|---|---|---|
| FFT or iFFT, n = 512 | 1,032 | 520 |
| FFT or iFFT, n = 1024 | 2,312 | 1,160 |
| split or merge, n = 512 | 136 | 72 |

(`REG_STAGES` = 1 and `MEM_RD_LAT` = 1.)

Post-route results of `fpr_fft_top` (Vivado 2026.1, xczu7ev-2, 2048 words of RAM, `FUSED = 0`, default multiplier):

| `NUM_BF` | `REG_STAGES` | Clock (MHz) | LUT | FF | DSP | BRAM | FFT, n = 512 (us) | FFT, n = 1024 (us) |
|---|---|---|---|---|---|---|---|---|
| 1 | 1 | 70.3 | 8,216 | 1,740 | 36 | 10 | 14.68 | 32.89 |
| 1 | 2 | 112.7 | 8,909 | 2,156 | 36 | 10 | 9.17 | 20.52 |
| 2 | 1 | 67.2 | 17,014 | 3,396 | 72 | 10 | 7.74 | 17.26 |
| 2 | 2 | 104.3 | 18,814 | 4,218 | 72 | 10 | 5.00 | 11.13 |

In all of them the slowest path is inside the butterfly. The IEEE versions are in `results/impl_fft/SUMMARY.md`
(`impl/run_impl.py --set fft`).

**Exactness.** With `FUSED = 0` the results are those of FALCON's FP64 reference code (the version whose complex
multiply uses four real multiplies), bit for bit. The one exception is the sign of a zero in split: the reference's
integer-only `fpr_half` turns -0 into +0, this unit keeps -0, as native doubles do.

### `fpr_fft_top`

`fpr_fft` with 2^`AW` words of block RAM (`fpr_fft_ram`) and a host port. Same parameters and command ports.

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `host_wr_en`, `host_wr_addr`, `host_wr_data` | in | 1, `AW`, 128 | write one word |
| `host_rd_en`, `host_rd_addr` | in | 1, `AW` | read one word |
| `host_rd_data` | out | 128 | its data, `MEM_RD_LAT` cycles later |

Use the host port only while `in_tready = 1` (it is ignored otherwise), and not in the cycle a command is accepted.

## Divide and square root

All four have the same parameters, latency and handshake:

| Parameter | Values | Meaning |
|---|---|---|
| `BITS_PER_CYCLE` (K) | 1..27, default 2 | result bits per step; ITER = ceil(54 / K) steps |
| `PIPELINED` | 0 (default) | iterative: one step unit. Latency ITER + 2; `in_tready` is 0 while busy, so one input every ITER + 1 cycles |
| | 1 | one register stage per step. Latency ITER + 1; `in_tready` always 1, one input per cycle |

The operands are copied into the unit when accepted, so they need to be valid only in the accept cycle. `out_tdata`
keeps the last result until the next one.

| Module | Inputs (64-bit doubles) | Result | Scope in `rtl/` |
|---|---|---|---|
| `fpr_div` | `in1_tdata` = a, `in2_tdata` = b | a / b | a zero or normal, b normal (no division by zero), result normal |
| `fpr_inv` | `in_tdata` = x | 1 / x | x normal, 1 / x normal |
| `fpr_sqrt` | `in_tdata` = x | sqrt(x) | x = +/-0 or positive normal; sqrt(-0) = -0 |
| `fpr_div_sqrt` | `op`, `in1_tdata` = a, `in2_tdata` = b | `op = 0`: a / b; `op = 1`: sqrt(a), b ignored | as `fpr_div` / `fpr_sqrt` |

Each has `in_tvalid`, `in_tready`, `out_tvalid` and `out_tdata` (64). With `fpr_div_sqrt` and `PIPELINED = 1`,
divides and square roots can be mixed in consecutive cycles (the op travels with each input); with `PIPELINED = 0`,
it does one operation at a time.

## Conversions

### `fpr_floor`, `fpr_ceil`, `fpr_round`, `fpr_trunc`

Double to int64: `floor(x)`, `ceil(x)`, nearest with ties to even (FALCON `fpr_rint`), toward zero (FALCON
`fpr_trunc`). |x| >= 2^63 saturates to `0x7FFF_FFFF_FFFF_FFFF` / `0x8000_0000_0000_0000` by sign (-2^63 is exact).

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `in_tvalid` | in | 1 | input valid |
| `in_tdata` | in | 64 | x (double) |
| `in_scale_en` | in | 1 | 1: convert x * 2^n instead of x (e.g. floor(x * 2^63) for ApproxExp); tie to 0 for the plain operation |
| `in_scale_n` | in | 12 | n, signed two's complement (-2048..2047); ignored when `in_scale_en = 0` |
| `out_tvalid` | out | 1 | result valid |
| `out_tdata` | out | 64 | int64 |

### `fpr_floor_and_residue`, `fpr_ceil_and_residue`

Same inputs as `fpr_floor` / `fpr_ceil`. Outputs, bit-exact with FALCON's `s = fpr_floor(x); r = fpr_sub(x, fpr_of(s))`:

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `out_tvalid` | out | 1 | result valid |
| `out_floor` / `out_ceil` | out | 64 | int64 |
| `out_residue` | out | 64 | double: x - floor(x), in [0, 1] (ceil: x - ceil(x), in [-1, 0]); +0 for \|x\| >= 2^63 |

Scope in `rtl/`: x = +/-0 or normal with |x| < 2^63 (larger values saturate as above).

### `fpr_floor_int_fpr_and_residue`, `fpr_ceil_int_fpr_and_residue`

As the `*_and_residue` units, plus the result as a double:

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `out_tvalid` | out | 1 | result valid |
| `out_floor_int` / `out_ceil_int` | out | 64 | int64 |
| `out_floor_fpr` / `out_ceil_fpr` | out | 64 | the same value as a double (x itself for \|x\| >= 2^63) |
| `out_residue` | out | 64 | double, x minus that value |

### `fpr_to_int`

One unit for all four roundings, with all three outputs. Parameters `FPR_OUT` and `RESIDUE_OUT` (default 1) remove the
logic of those outputs when 0 (the outputs are then 0).

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `in_tvalid`, `in_tdata`, `in_scale_en`, `in_scale_n` | in | 1, 64, 1, 12 | as `fpr_floor` |
| `mode` | in | 2 | `00` floor, `01` ceil, `10` trunc, `11` round (ties to even); per input, can change every cycle |
| `out_tvalid` | out | 1 | result valid |
| `out_int` | out | 64 | int64 (saturates by sign) |
| `out_fpr` | out | 64 | the same value as a double, `= fpr_of(out_int)` (x itself for \|x\| >= 2^63) |
| `out_residue` | out | 64 | double, `x - out_fpr` |

### `int2fpr`

int64 (two's complement) to double, rounded to nearest even. Ports `in_tvalid`, `in_tdata` (64, int64), `out_tvalid`,
`out_tdata` (64, double). Every int64 has a result (-2^63 is exact).

## `fpr_top`

A wrapper with every unit behind one port (not tuned for a particular FALCON design; see the note in
[HOW_TO_USE_README.md](HOW_TO_USE_README.md#fpr_top-general-purpose-wrapper), which also lists the op codes and
parameters).

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `in_tvalid`, `in_tready` | in, out | 1 | handshake, one op per cycle at most |
| `in_op` | in | 5 | op code (`rtl/fpr_top_ops.vh`) |
| `in_tuser` | in | `TUSER_W` | user tag, returned with the result |
| `in1_tdata`, `in2_tdata`, `in3_tdata` | in | 64 | a, b, c (c for the FMA ops only) |
| `out_tvalid` | out | 1 | a result is on the outputs |
| `out_op`, `out_tuser` | out | 5, `TUSER_W` | op and tag of that result |
| `out_error` | out | 1 | the op's unit is not built in this configuration |
| `out_tdata`, `out_tdata2`, `out_tdata3` | out | 64 | result; floor..round: int64, double, residue; integer multiplies: low and high 64 bits |

- Each op has a fixed latency: 1 cycle for most ops, `FMA_REG_STAGES` for the FMA ops (and add/sub/mul with
  `FMA_ONLY_CORE = 1`), the div/sqrt latency above for div / inv / sqrt. An op not built comes back after 1 cycle with
  `out_error = 1`.
- `in_tready` is 0 when the op's result cycle is already reserved by an earlier op, or its unit is busy (iterative
  div/sqrt). It depends on the `in_op` you present, not on `in_tvalid`.
- Results can come back out of order (different latencies): match them with `out_op` / `out_tuser`.
- The inputs need to be valid only in the accept cycle. The data outputs are 0 in cycles without a result.

## Building blocks

These are combinational (no clock, 0 latency) and are used inside the units above; they can also be used on their own.

| Module | Ports | What it does |
|---|---|---|
| `fpr_mul_pow2` | `in_tdata` (64), `scale_en`, `scale_n` (12, signed) -> `out_tdata` (64) | x * 2^n by changing the exponent only. Zero, subnormals, Inf and NaN pass through; out of the normal range the exponent is clamped to 1 or 2046 (so a following int64 conversion is still right, but the value itself is not x * 2^n). The `scale` inputs of the conversion units |
| `fpr_add_norm` | `sum` (57), `big_exp` (11), `result_sign`, `zero_sign` -> `result` (64) | normalize, round (nearest even) and pack the adder's sum (layout in the file header); part of `fpr_add` |
| `leading_one_calc` | `loc_din` (N) -> `loc_dout` (N_BITS) | index of the highest 1 bit; parameters `N` = 64, `N_BITS` = log2(N). The result for an input of 0 is undefined (check for 0 outside) |
| `uint_mul_core` | `a`, `b` (N) -> `p` (2N) | unsigned N x N multiplier; the implementation is chosen in `defines.vh` (`DEFAULT_MUL`, `KARATSUBA_MUL`, `COMBA_MUL`, `DSP_TILED_MUL`); parameters `N`, `KARATSUBA_BASE`, `COMBA_LIMB`, `DSP_LUT_REM` |
| `karatsuba_mul` | `a`, `b` (N) -> `p` (2N) | recursive Karatsuba, plain multiplies of at most `BASE` bits |
| `comba_mul` | `a`, `b` (N) -> `p` (2N) | column-wise (product scanning) multiply with `LIMB`-bit limbs |
| `dsp_tiled_mul` | `a`, `b` (N) -> `p` (2N) | DSP48E2 tiling: `TA` x `TB` (26 x 17) unsigned tiles, leftover chunks of at most `LUT_REM` bits in LUTs |
| `fpr_mcp_ctrl` | `in_tvalid`, `in_allow` -> `in_tready`, `accept`, `ld` (one per stage), `busy`; clocked | the fixed schedule of the [multicycle options](#multicycle-options-in-fma-mac-and-butterfly): parameters `N_STAGES` (1..4), `C1`..`C4` (cycles per stage). Not combinational: a few counters and a shift register |
| `fpr_fft_twiddle_rom` | `addr` -> `data` (128); clocked, 1 cycle | twiddle factors of `fpr_fft`, generated by `scripts/fpr_fft_gen_rom.py`: FALCON's `fpr_gm_tab`, real parts only, two per word |
| `fpr_fft_ram` | `wr_en`, `wr_addr`, `wr_data`, `rd_en`, `rd_addr` -> `rd_data`; clocked | simple dual-port block RAM, parameters `DW`, `AW`, `RD_LAT`; one bank of `fpr_fft_top` |
| `fpr_mantissa_truncate` | `mantissa_in` -> `mantissa_out` | right shift with guard/round/sticky rounding; kept from an earlier version, **not used** by any unit |

Because all of these are combinational, a design that uses them directly needs its own registers around them; the
multicycle constraints above cover them only as part of a 1-cycle unit.

## IEEE versions (`rtl_ieee/`)

`rtl_ieee/` has an `*_ieee` version of every unit above except `fpr_top`, `int2fpr`, `int64_mul`, `uint64_mul` and
the multipliers (plus `fpr_mul_pow2_ieee` and `fpr_add_norm_ieee`). Each has **exactly the same ports, parameters, latency, throughput and handshake** as the unit in
`rtl/` with the same name, and the same input-timing rules (including which ones can use multicycle paths). Only the
values differ: NaN, +/-Inf, overflow to Inf and underflow to zero are handled, and subnormals are read as zero. The
`_ieee` units use the `rtl/` building blocks (`leading_one_calc`, the multipliers, `int2fpr`), so compile both folders.
See [rtl_ieee/README.md](rtl_ieee/README.md) for the exact behavior.
