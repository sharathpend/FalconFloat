# Multicycle path examples

Four small designs that use FalconFloat units with multicycle paths. Each one has a self-checking testbench and
builds in Vivado in the non-project and the project flow with its multicycle constraints. The full rules are in
[MODULE_INTERFACES.md](../../MODULE_INTERFACES.md#multicycle-paths-optional); this folder shows them in working code.

| Example | Units | Multicycle setting | How it is constrained |
|---|---|---|---|
| [`basic_units/`](basic_units/) | `fpr_mul`, `fpr_add`, `fpr_floor` | 3, 2 and 2 cycles, run one after the other by a small state machine | hand-written `set_multicycle_path` ([`basic_mcp_example.xdc`](basic_units/basic_mcp_example.xdc)) |
| [`fma/`](fma/) | `fpr_fma` | `REG_STAGES = 1`, `FMA_CYCLES = 2` | `ff_apply_mcp u_fma` |
| [`mac/`](mac/) | `fpr_mac` (dot products) | `REG_STAGES = 2`, `MUL_CYCLES = 2`, `ADD_CYCLES = 2` | `ff_apply_mcp u_mac` |
| [`butterfly/`](butterfly/) | `fpr_butterfly` (forward and inverse) | `REG_STAGES = 1`, `STAGE1..3_CYCLES = 2` | `ff_apply_mcp u_bfly` |

- [Two kinds of units, two ways to constrain them](#two-kinds-of-units-two-ways-to-constrain-them)
- [Running the simulations](#running-the-simulations)
- [Example 1: basic units (add, mul, floor)](#example-1-basic-units-add-mul-floor)
- [Example 2: FMA](#example-2-fma)
- [Example 3: MAC](#example-3-mac)
- [Example 4: butterfly](#example-4-butterfly)
- [Building in Vivado](#building-in-vivado)
- [Rough clock rates](#rough-clock-rates)
- [Checklist for your own design](#checklist-for-your-own-design)

## Two kinds of units, two ways to constrain them

A multicycle path gives the logic between two registers N clock periods instead of one. The timing tools are told
with `set_multicycle_path N -setup` and `N-1 -hold` on the receiving registers. The design must then make sure that
the sending registers really stay unchanged for those N cycles and that nobody uses the receiving register before
cycle N. FalconFloat has two kinds of units for this.

**The basic 1-cycle units** (`fpr_add`, `fpr_mul`, `fpr_mul_top`, `int64_mul`, `uint64_mul`, `int2fpr`, floor / ceil /
round / trunc and their `*_and_residue` variants, `fpr_to_int`, and `fpr_fma` / `fpr_fma_top` with `REG_STAGES = 1`)
have no register between their input ports and their output register and no handshake. The whole unit can get N
cycles, but **your design does the scheduling**:

1. hold every input of the unit, `in_tvalid` included, for N cycles;
2. present at most one new input every N cycles;
3. take the result in cycle t + N (t = the first cycle the input is presented), using your own counter, not the
   rising edge of `out_tvalid` (which is 1 from t + 1 on, because `in_tvalid` is held).

You write the constraints yourself, on the unit's output registers, **with the instance path** so that only this copy
is relaxed. [Example 1](#example-1-basic-units-add-mul-floor).

**FMA, MAC and butterfly** have multicycle **options**: parameters that give each register stage a number of cycles.
The unit then runs its own schedule (`rtl/fpr_mcp_ctrl.sv`). Your design only follows the AXI-stream rule on the
input: **keep the input stable while `in_tvalid & ~in_tready`**. The unit holds `in_tready` at 0 until the input
has been presented for the first stage's count. The registers that end a multicycle path carry the RTL attribute
`ff_mcp = N`, and [`constraints/falconfloat_mcp.tcl`](../../constraints/falconfloat_mcp.tcl) turns these into
constraints after synthesis:

```tcl
source <FalconFloat>/constraints/falconfloat_mcp.tcl
ff_apply_mcp u_fma        ;# the multicycle registers under u_fma (no argument: the whole design)
```

The numbers come from the parameters, so they cannot get out of step with the RTL. The script also checks each
register in the netlist and leaves at 1 cycle any whose load is not on its clock enable (`::ff_mcp_skipped`).
[Examples 2 to 4](#example-2-fma).

Do not write hand-made patterns for `fpr_fma` with `REG_STAGES = 2`, `fpr_mac` or `fpr_butterfly`, and use neither
way for the divide / square-root units or `fpr_top` (see MODULE_INTERFACES.md).

## Running the simulations

Icarus Verilog 11 or newer:

```bash
examples/multicycle/run_sims.sh                              # all four
examples/multicycle/run_sims.sh fma mac                      # some of them
DEFINES="-DDSP_TILED_MUL" examples/multicycle/run_sims.sh    # with another multiplier (rtl/defines.vh)
```

Each testbench drives random operands with random gaps and compares every result with the simulator's own double
arithmetic (`FUSED = 0`, so every operation is rounded as in FALCON's reference code). Each one also prints a
cycle-by-cycle trace of the first results; the tables below come from these traces.

A simulation cannot show a multicycle timing failure, because every value settles at once. So the testbenches also
check the schedule the constraints rely on: the basic-units testbench checks that each unit's inputs were unchanged
for N cycles whenever a result is taken, and the other three check that the unit's inputs never change while
`in_tvalid & ~in_tready`. (The units' own testbenches, `sim/run_mcp_sims.sh`, check every multicycle register's load
window too.)

## Example 1: basic units (add, mul, floor)

[`basic_units/basic_mcp_example.sv`](basic_units/basic_mcp_example.sv) computes `out_y = floor(in_a * in_b + in_c)`
(int64) with one `fpr_mul`, one `fpr_add` and one `fpr_floor`, each given its own number of cycles: `MUL_N = 3`,
`ADD_N = 2`, `FLOOR_N = 2`.

A state machine runs the units one after the other. Each unit's inputs come from registers that only load outside
that unit's state (`a_r`, `b_r`, `c_r` in IDLE, `p_r` at the end of MUL, `s_r` at the end of ADD), and its
`in_tvalid` is 1 for its whole state, so rules 1 and 2 hold. The counter `cnt` picks cycle t + N for rule 3:

| cycle | in_valid | in_ready | state | cnt | mul in_tvalid | add in_tvalid | floor in_tvalid | out_valid | what happens |
|---:|:---:|:---:|---|---:|:---:|:---:|:---:|:---:|---|
| 2 | 1 | 1 | IDLE | | 0 | 0 | 0 | 0 | (a, b, c) taken into a_r, b_r, c_r |
| 3 | 1 | 0 | MUL | 0 | 1 | 0 | 0 | 0 | t: a_r, b_r presented to fpr_mul |
| 4 | | 0 | MUL | 1 | 1 | 0 | 0 | 0 | |
| 5 | | 0 | MUL | 2 | 1 | 0 | 0 | 0 | end of t + 2: the product is in fpr_mul's output register |
| 6 | | 0 | MUL | 3 | 1 | 0 | 0 | 0 | t + 3: the product is taken into p_r |
| 7 | | 0 | ADD | 0 | 0 | 1 | 0 | 0 | t: p_r, c_r presented to fpr_add |
| 8 | | 0 | ADD | 1 | 0 | 1 | 0 | 0 | |
| 9 | | 0 | ADD | 2 | 0 | 1 | 0 | 0 | t + 2: the sum is taken into s_r |
| 10 | | 0 | FLR | 0 | 0 | 0 | 1 | 0 | t: s_r presented to fpr_floor |
| 11 | | 0 | FLR | 1 | 0 | 0 | 1 | 0 | |
| 12 | | 0 | FLR | 2 | 0 | 0 | 1 | 0 | t + 2: the result is taken into out_y |
| 13 | | 1 | IDLE | | 0 | 0 | 0 | 1 | out_y valid; the next input can be taken |

One result every `MUL_N + ADD_N + FLOOR_N + 4` = 11 cycles. Outside its own state, a unit's output register keeps
loading whatever its logic gives, possibly values that have not settled; that is fine, because nobody takes them.

**Constraints** ([`basic_mcp_example.xdc`](basic_units/basic_mcp_example.xdc)): two lines per unit, on its output
data and valid registers, with the instance path in front and no `-hierarchical`:

```tcl
set_multicycle_path 3 -setup -to [get_cells -filter {IS_SEQUENTIAL} {u_mul/fpr_mul_out_tdata_reg_reg* u_mul/fpr_mul_out_tvalid_reg_reg*}]
set_multicycle_path 2 -hold  -to [get_cells -filter {IS_SEQUENTIAL} {u_mul/fpr_mul_out_tdata_reg_reg* u_mul/fpr_mul_out_tvalid_reg_reg*}]
# the same for u_add (2 / 1) and u_floor (2 / 1)
```

- The numbers must match `MUL_N`, `ADD_N` and `FLOOR_N`. The RTL only sets the schedule; the XDC tells the tools.
  If you change a parameter, change its two lines.
- The registers keep these names because they are `dont_touch` in the RTL (`<name>_reg` becomes `<name>_reg_reg[i]`
  in Vivado's netlist). `-filter {IS_SEQUENTIAL}` drops LUT and carry cells that Vivado names after the register
  they feed.
- If this module is instantiated inside your design, add its path: `u_core/u_mul/fpr_mul_out_tdata_reg_reg*`.
- Apply the file **after synthesis** (the names only exist in the synthesized netlist). See
  [Building in Vivado](#building-in-vivado).

`fpr_floor`'s scale inputs are tied to 0 here; with `fpr_floor_in_scale_en = 1` the same unit gives
`floor(x * 2^n)` in the same cycles.

## Example 2: FMA

[`fma/fma_mcp_example.sv`](fma/fma_mcp_example.sv): `fpr_fma` with `REG_STAGES = 1`, `FMA_CYCLES = 2`, so the whole
multiply-add gets 2 periods. In front of it is a one-entry **source register** (`src_*`). It loads from the `s_*`
ports only when it is empty or its entry is being accepted, so it never changes while it waits for `in_tready`.
That is all the unit needs; nothing on the output side.

```verilog
assign s_ready = ~src_valid | fma_tready;          // empty, or the entry leaves at this edge
always @(posedge clk)
  if (~rst_n)       src_valid <= 1'b0;
  else if (s_ready) src_valid <= s_valid;
always @(posedge clk)
  if (s_ready & s_valid) {src_a, src_b, src_c, src_op} <= {s_a, s_b, s_c, s_op};
```

| cycle | in_tvalid | in_tready | out_tvalid | |
|---:|:---:|:---:|:---:|---|
| 2 | 1 | 0 | 0 | input 0 presented (first cycle of its 2-cycle window) |
| 3 | 1 | 1 | 0 | input 0 accepted at the end of this cycle; its result is in the output register |
| 4 | 1 | 0 | 1 | result 0 on `out_tdata`; input 1 presented |
| 5 | 1 | 1 | 0 | input 1 accepted |
| 6 | 1 | 0 | 1 | result 1 |

One input every 2 cycles, latency 2. `out_tvalid` is 1 for exactly one cycle per result, and `out_tdata` holds the
result until the next one.

**Constraints:** after synthesis, `source constraints/falconfloat_mcp.tcl` and `ff_apply_mcp u_fma`. This
constrains the 64 output data registers (`ff_mcp = 2`) with `set_multicycle_path 2 -setup` / `1 -hold` on their D
pins. The schedule (`in_tready`, the valid bits, the window counter) keeps normal 1-cycle timing.

`INTERNAL_MULT = 1`: the unit has its own multiplier. With a shared multiplier (`INTERNAL_MULT = 0`), the shared
multiplier is part of the multicycle path, so its inputs must not change during those cycles either: it cannot
serve another unit then.

## Example 3: MAC

[`mac/mac_mcp_example.sv`](mac/mac_mcp_example.sv): `fpr_mac` as a dot-product engine, with `REG_STAGES = 2`,
`MUL_CYCLES = 2`, `ADD_CYCLES = 2`: the multiplier stage and the adder stage get 2 periods each. The accumulator
feeds back into the adder, so a term can only start once the previous sum is in the accumulator. That makes one
term every `MUL_CYCLES + ADD_CYCLES` = 4 cycles. The unit handles this with `in_tready`, and the source register is
the same as in the FMA example. `s_clear` marks the first term of a sum (`acc <= a * b`), and `s_last` the last; a
small FIFO of `s_last` flags turns the matching accumulator update into `m_valid`.

| cycle | in_tvalid | acc_clear | last | in_tready | out_tvalid | m_valid | |
|---:|:---:|:---:|:---:|:---:|:---:|:---:|---|
| 1 | 1 | 1 | 0 | 0 | 0 | 0 | term 0 presented |
| 2 | 1 | 1 | 0 | 1 | 0 | 0 | term 0 accepted; the product is loaded at the end of this cycle |
| 3–4 | 1 | 0 | 0 | 0 | 0 | 0 | term 1 waits: the add stage has 2 cycles |
| 5 | 1 | 0 | 0 | 0 | 1 | 0 | acc = a0·b0 |
| 6 | 1 | 0 | 0 | 1 | 0 | 0 | term 1 accepted (4 cycles after term 0) |
| 9 | 1 | 0 | 0 | 0 | 1 | 0 | acc = a0·b0 + a1·b1 |
| 10 | 1 | 0 | 0 | 1 | 0 | 0 | term 2 accepted |
| 13 | | | | | 1 | 0 | acc after term 2 |
| 14 | | 0 | 1 | 1 | 0 | 0 | term 3 (the last) accepted |
| 17 | | | | | 1 | 0 | acc = the full sum |
| 18 | | | | | 0 | 1 | `m_valid`, `m_data` = the sum |

**Always start a sum with `in_acc_clear = 1`.** The accumulator is a multicycle register, and those have no reset,
so after a reset it still holds its old value.

**Constraints:** `ff_apply_mcp u_mac`. This constrains the multiply-stage registers and the accumulator with 2
cycles each.

## Example 4: butterfly

[`butterfly/butterfly_mcp_example.sv`](butterfly/butterfly_mcp_example.sv): `fpr_butterfly` with `REG_STAGES = 1`
(3 pipeline stages) and `STAGE1_CYCLES = STAGE2_CYCLES = STAGE3_CYCLES = 2`. The testbench sends runs of forward
(FFT) and inverse (iFFT) butterflies with random `conj_s`.

The stages hold different units in the two modes (forward: multipliers, then FMAs, then adders; inverse: adders,
then multipliers, then FMAs), so each count must cover the slowest unit that can sit in its stage. With equal counts,
as here, that question does not arise. Latency 2 + 2 + 2 = 6 cycles, one butterfly every 2 cycles.

The butterfly has one extra rule: the **mode can only change when the pipeline is empty**. A butterfly of the other
mode waits with `in_tready = 0` until those in flight have left; the source register simply waits.

| cycle | in_tvalid | in_mode | in_tready | out_tvalid | |
|---:|:---:|:---:|:---:|:---:|---|
| 2–3 | 1 | 0 | 0, 1 | 0 | forward butterfly 0: presented, accepted |
| 4–5 | 1 | 0 | 0, 1 | 0 | forward 1 |
| 6–7 | 1 | 0 | 0, 1 | 0 | forward 2 |
| 8 | 1 | 1 | 0 | 1 | result of forward 0 (6 cycles after cycle 2); the first inverse butterfly waits |
| 10 | 1 | 1 | 0 | 1 | result of forward 1 |
| 12 | 1 | 1 | 0 | 1 | result of forward 2: the pipeline is empty |
| 14–15 | 1 | 1 | 0, 1 | 0 | inverse 0: its 2-cycle window, accepted |
| 20 | | | | 1 | result of inverse 0 |

**Constraints:** `ff_apply_mcp u_bfly`. Each register gets the smaller of the counts of the two stages it can sit
in (one per mode), here 2 everywhere.

## Building in Vivado

[`vivado/build_nonproject.tcl`](vivado/build_nonproject.tcl) and [`vivado/build_project.tcl`](vivado/build_project.tcl)
build one example (out of context, default part xczu7ev-ffvc1156-2-e, default clock from
[`vivado/examples.tcl`](vivado/examples.tcl)):

```bash
vivado -mode batch -source examples/multicycle/vivado/build_nonproject.tcl -tclargs fma
vivado -mode batch -source examples/multicycle/vivado/build_project.tcl -tclargs basic xczu7ev-ffvc1156-2-e 5.0
```

The arguments are `<example> [part] [period_ns] [out_dir]`, and the output goes to `./nonproject_<example>` or
`./project_<example>` (the project can be opened in the GUI). Both write `exceptions.rpt`, `timing_summary.rpt`,
`utilization.rpt` and `summary.txt`.

**Non-project flow.** Apply the constraints between `synth_design` and `opt_design`:

```tcl
synth_design -top fma_mcp_example ...
source $repo/constraints/falconfloat_mcp.tcl
ff_apply_mcp u_fma                       ;# FMA, MAC, butterfly
# or, for the basic units:
read_xdc basic_units/basic_mcp_example.xdc
report_exceptions                        ;# check what each constraint reached
opt_design; place_design; ...
```

**Project flow.** Constraints in `constrs_1` are read twice: for synthesis, on the RTL, where the netlist's register
names do not exist yet, and for implementation, on the synthesized netlist. So the multicycle constraints are added
with `USED_IN_SYNTHESIS false`:

- the basic units: the `.xdc` file itself;
- FMA, MAC, butterfly: a two-line Tcl file (`source .../falconfloat_mcp.tcl` and `ff_apply_mcp u_fma`). A `.tcl` file
  in a constraint set is an unmanaged constraint file: Vivado runs it as it is and never rewrites it.

Another way is to call `ff_apply_mcp` from a `tcl.pre` script of `opt_design`
(`STEPS.OPT_DESIGN.TCL.PRE` of `impl_1`).

**What to check after a build:**

- `exceptions.rpt`: every multicycle constraint lists the registers it reached. An empty or missing line means a
  pattern matched nothing, for example after a name or instance-path change.
- The `ff_apply_mcp` line in the log: how many registers were constrained and how many were left at 1 cycle
  (`::ff_mcp_skipped`, with the reason). Skipped registers are safe (normal timing) but slower.
- **Fmax:** with multicycle paths, `period - WNS` is not the period the design needs. An N-cycle path has N periods,
  so its slack shrinks N times as fast as the period. The design needs the largest `period - slack / N` over all
  paths; `summary.txt` gives it as `period_needed` (MODULE_INTERFACES.md, "Fmax with multicycle paths").

### Why the constraints come after synthesis

Constraints are often thought of as something that must be in place before synthesis starts. For these, it is the
other way round, and nothing is rerun.

**How Vivado applies constraints.** Vivado keeps one design in memory and runs each step on it: `synth_design`, then
`opt_design`, `place_design`, `route_design`. A constraint is a Tcl command that attaches to the cells or pins of
that design, and every step after it obeys it. When the multicycle constraints are applied right after
`synth_design`:

- **Synthesis is not rerun.** It ran with the clock only, so it treated these paths as 1-cycle and may have
  optimized them harder than needed. The logic is correct either way.
- **Implementation sees the multicycle paths from the start.** `opt_design`, placement, routing, `phys_opt_design`
  and the timing reports all use them. That is where they matter: it is where the tools decide whether a path meets
  timing.

**Most constraints already work this way.** In a project, Vivado reads `constrs_1` again at the start of
implementation and applies it to the synthesized netlist, not to the RTL. What really needs to be there before
synthesis is the clock, so that synthesis knows its target. That is why the scripts read `clock.xdc` first and the
multicycle constraints after `synth_design`.

**Why these cannot go in earlier:**

- **Register names:** the netlist names (`u_mul/fpr_mul_out_tdata_reg_reg[5]`) only exist once synthesis has
  created them.
- **The safety check:** `ff_apply_mcp` checks each register's clock-enable pin, which only exists once synthesis has
  mapped the logic to flip-flops.

**What is saved for later builds:**

- **Non-project flow:** the constraints live only in memory, so every build applies them again after `synth_design`,
  as `build_nonproject.tcl` does. They are part of the build script, like the clock. A checkpoint
  (`write_checkpoint`, e.g. `post_route.dcp`) stores them, so opening it later keeps them.
- **Project flow:** the `.xdc` or Tcl file is stored in the project's constraint set, marked for implementation
  only, and every implementation run applies it again. Editing it makes only implementation out of date, not
  synthesis.
- **A fixed constraint file:** after `ff_apply_mcp`, `write_xdc -exceptions_only mcp.xdc` writes what it set. That
  file names netlist registers, so it is only valid while the design, its parameters and the synthesis settings stay
  the same. Running `ff_apply_mcp` again is safer: it reads the counts from the RTL every time.
- **Another design:** keep the same lines in its flow. `ff_apply_mcp` finds the tagged registers in whatever design it
  is given, so nothing is carried over by hand.

### The non-project flow, step by step

One Vivado batch script does everything:

1. Read the sources and the clock constraint, then run `synth_design`. Synthesis has finished when the command
   returns.
2. `source constraints/falconfloat_mcp.tcl` (defines `ff_apply_mcp`).
3. Apply the multicycle constraints, by instance:
   - **FMA, MAC, butterfly:** `ff_apply_mcp <instance path>` for each unit, e.g. `ff_apply_mcp u_core/u_fma0`. The
     instance path is the one you gave the unit in your RTL, but it only limits the search. Inside it, the helper
     finds the registers by their `ff_mcp` tag and takes the cycle counts from the unit's parameters, so you do not
     name paths or give numbers. With no argument it covers the whole design.
   - **Basic units:** `read_xdc` of your hand-written lines. There you give both the instance path and the register
     names, and the numbers must match your schedule.
4. `report_exceptions` to check what each constraint reached.
5. Implementation: `opt_design`, `place_design`, `phys_opt_design`, `route_design`.

Instance paths survive synthesis even when the hierarchy is flattened: Vivado keeps them as the prefix of each
cell's name, so `u_core/u_fma0` still finds the unit's registers.

## Rough clock rates

What to expect on an xczu7ev-ffvc1156-2-e (Zynq UltraScale+, -2) with Vivado 2026.1, out of context, default
multiplier, default directives. These are not tuned best results, only rough values: expect a few percent either way
with another seed, strategy, Vivado version or surrounding design, and less on a slower part. "Clock" is the clock
every path meets, with N-cycle paths counted as N periods; "one result every" is in clock cycles.

| Unit and setting | Multicycle | Clock | One result every | Note |
|---|---|---:|---:|---|
| `fpr_add` | none | ~160 MHz | 1 | |
| `fpr_mul` | none | ~170 MHz | 1 | |
| `fpr_floor` | none | ~260 MHz | 1 | |
| `fpr_mul`, `fpr_add`, `fpr_floor` (Example 1) | 3, 2, 2 cycles | ~250 MHz | 11 | the state machine runs them one after the other |
| `fpr_fma`, `FUSED = 0`, `REG_STAGES = 1` | none | ~70 MHz | 1 | |
| `fpr_fma`, `FUSED = 0`, `REG_STAGES = 1` (Example 2) | `FMA_CYCLES = 2` | ~140 MHz | 2 | about 2x the 1-cycle clock, so about the same throughput |
| `fpr_fma`, `FUSED = 1`, `REG_STAGES = 1` | `FMA_CYCLES = 2` | ~155 MHz | 2 | |
| `fpr_fma`, `FUSED = 1`, `REG_STAGES = 1` | `FMA_CYCLES = 3` | ~225 MHz | 3 | |
| `fpr_fma`, `FUSED = 1`, `REG_STAGES = 2` | none | ~120 MHz | 1 | |
| `fpr_fma`, `FUSED = 1`, `REG_STAGES = 2` | `MUL_CYCLES = 2`, `ADD_CYCLES = 2` | ~230 MHz | 2 | the most results per microsecond of these |
| `fpr_mac`, `FUSED = 1`, `REG_STAGES = 1` | none | ~80 MHz | 1 | |
| `fpr_mac`, `FUSED = 1`, `REG_STAGES = 2` | none | ~110 MHz | 2 | the next term needs the new sum |
| `fpr_mac`, `REG_STAGES = 2` (Example 3, `FUSED = 0`) | `MUL_CYCLES = 2`, `ADD_CYCLES = 2` | ~225 MHz | 4 | |
| `fpr_butterfly`, `FUSED = 0`, `REG_STAGES = 1` | none | ~70 MHz | 1 | |
| `fpr_butterfly`, `FUSED = 0`, `REG_STAGES = 1` (Example 4) | `STAGE1..3_CYCLES = 2` | ~135 MHz | 2 | |
| `fpr_butterfly`, `FUSED = 0`, `REG_STAGES = 1` | `STAGE1..3_CYCLES = 3` | ~200 MHz | 3 | |

A multicycle setting raises the clock, not the throughput of that unit: N cycles per result at about N times the
clock. It pays off when the rest of the design needs the faster clock, or when it is combined with a register stage
(`REG_STAGES = 2` with 2 cycles per stage gives both).

The full tables, with area, latency, the IEEE versions and the other multipliers:
[results/impl/SUMMARY.md](../../results/impl/SUMMARY.md) (every unit, no multicycle),
[results/impl_mcp/SUMMARY.md](../../results/impl_mcp/SUMMARY.md) (multicycle options),
[results/impl_mcp/COMPARISON.md](../../results/impl_mcp/COMPARISON.md) (multicycle options next to register stages)
and [results/impl_fft/SUMMARY.md](../../results/impl_fft/SUMMARY.md) (FFT unit). The defaults in
[`vivado/examples.tcl`](vivado/examples.tcl) are at or a little below the example rows above.

## Checklist for your own design

1. **Pick the kind.** Basic 1-cycle unit: hand-written constraints and your own schedule. FMA, MAC, butterfly: set
   the cycle parameters and use `ff_apply_mcp`.
2. **Basic units:** hold every input (with `in_tvalid`) for N cycles, at most one input every N cycles, and take the
   result in cycle t + N by your own counter. Constrain the output data and valid registers of **that instance**
   (instance path in front, no `-hierarchical`) with N / N-1.
3. **FMA, MAC, butterfly:** drive the inputs from something that holds them while `in_tvalid & ~in_tready`, such as the
   source register above, a FIFO output register or an AXI-stream register slice. Keep `in_tvalid` at 1 until the
   input is accepted; if it drops, the window starts again.
4. **Shared multiplier** (`INTERNAL_MULT = 0`): it must not change during the multiply window, so do not share it with
   another unit in those cycles.
5. **MAC:** start every sum with `in_acc_clear = 1` (the accumulator has no reset with the multicycle options).
6. **Butterfly:** a mode change waits for the pipeline to drain; choose each stage's count for the slowest unit it
   can hold in either mode.
7. **After synthesis:** apply the constraints, then check `report_exceptions` and `::ff_mcp_skipped`.
8. **Fmax:** use `period - slack / N` over all paths, not `period - WNS`.
9. **Simulation:** functional simulation cannot find a multicycle timing error. Check the schedule as these
   testbenches do, and rely on static timing analysis for the timing itself.
