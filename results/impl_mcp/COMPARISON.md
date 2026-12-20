# Multicycle options vs register stages

Vivado 2026.1, xczu7ev-ffvc1156-2-e, out of context, same flow for every row (impl/run_impl.py; registered rows from
results/impl, multicycle rows and `base_*` from results/impl_mcp). Clock = 1 / the period every path needs after
routing (an N-cycle path gets N periods). Results/us = clock / cycles between inputs. LUT/FF/DSP: the unit alone.
The register-only rows were built from the RTL before the multicycle options; with every option at 1 the new RTL
synthesizes to the same netlist (checked for FMA 1 and 2 stages, MAC 2 stages, butterfly).

## default `a * b` multiplier

| Configuration | Variant | Clock (MHz) | Every N cycles | Results/us | Latency (ns) | LUT | FF | DSP |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| FMA, 1 register stage | orig | 74.8 | 1 | 74.8 | 13.4 | 1977 | 65 | 9 |
| FMA, 1 register stage | ieee | 70.3 | 1 | 70.3 | 14.2 | 2077 | 65 | 9 |
| FMA, FMA_CYCLES = 2 | orig | 155.0 | 2 | 77.5 | 12.9 | 2007 | 82 | 9 |
| FMA, FMA_CYCLES = 2 | ieee | 146.0 | 2 | 73.0 | 13.7 | 2102 | 82 | 9 |
| FMA, FMA_CYCLES = 3 | orig | 224.7 | 3 | 74.9 | 13.4 | 2006 | 82 | 9 |
| FMA, FMA_CYCLES = 3 | ieee | 223.5 | 3 | 74.5 | 13.4 | 2114 | 82 | 9 |
| FMA, 2 register stages | orig | 121.4 | 1 | 121.4 | 16.5 | 1921 | 251 | 9 |
| FMA, 2 register stages | ieee | 104.2 | 1 | 104.2 | 19.2 | 2008 | 254 | 9 |
| FMA, 2 stages, MUL 2 / ADD 1 | orig | 114.8 | 2 | 57.4 | 26.1 | 1961 | 269 | 9 |
| FMA, 2 stages, MUL 2 / ADD 1 | ieee | 104.1 | 2 | 52.0 | 28.8 | 2032 | 272 | 9 |
| FMA, 2 stages, MUL 1 / ADD 2 | orig | 203.9 | 2 | 102.0 | 14.7 | 1888 | 270 | 9 |
| FMA, 2 stages, MUL 1 / ADD 2 | ieee | 195.0 | 2 | 97.5 | 15.4 | 2018 | 273 | 9 |
| FMA, 2 stages, MUL 2 / ADD 2 | orig | 229.2 | 2 | 114.6 | 17.5 | 1951 | 270 | 9 |
| FMA, 2 stages, MUL 2 / ADD 2 | ieee | 217.9 | 2 | 109.0 | 18.4 | 2020 | 273 | 9 |
| MAC, 1 register stage | orig | 78.3 | 1 | 78.3 | 12.8 | 2000 | 66 | 9 |
| MAC, 1 register stage | ieee | 71.6 | 1 | 71.6 | 14.0 | 2107 | 66 | 9 |
| MAC, FMA_CYCLES = 2 | orig | 151.4 | 2 | 75.7 | 13.2 | 2015 | 83 | 9 |
| MAC, FMA_CYCLES = 2 | ieee | 149.3 | 2 | 74.7 | 13.4 | 2125 | 83 | 9 |
| MAC, 2 register stages | orig | 110.8 | 2 | 55.4 | 18.1 | 2011 | 252 | 9 |
| MAC, 2 register stages | ieee | 100.8 | 2 | 50.4 | 19.8 | 2073 | 255 | 9 |
| MAC, 2 stages, MUL 2 / ADD 2 | orig | 227.1 | 4 | 56.8 | 17.6 | 2015 | 271 | 9 |
| MAC, 2 stages, MUL 2 / ADD 2 | ieee | 209.0 | 4 | 52.2 | 19.1 | 2085 | 274 | 9 |
| Butterfly (FUSED = 0), 1 register stage | orig | 69.4 | 1 | 69.4 | 43.2 | 7165 | 1100 | 36 |
| Butterfly (FUSED = 0), 1 register stage | ieee | 61.5 | 1 | 61.5 | 48.8 | 7819 | 1100 | 36 |
| Butterfly, all 3 stages 2 cycles | orig | 138.6 | 2 | 69.3 | 43.3 | 7349 | 1119 | 36 |
| Butterfly, all 3 stages 2 cycles | ieee | 125.2 | 2 | 62.6 | 47.9 | 7852 | 1119 | 36 |
| Butterfly, all 3 stages 3 cycles | orig | 201.9 | 3 | 67.3 | 44.6 | 7307 | 1121 | 36 |
| Butterfly, all 3 stages 3 cycles | ieee | 186.4 | 3 | 62.1 | 48.3 | 7859 | 1121 | 36 |

## `DSP_TILED_MUL`

| Configuration | Variant | Clock (MHz) | Every N cycles | Results/us | Latency (ns) | LUT | FF | DSP |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| FMA, 1 register stage | orig | 79.0 | 1 | 79.0 | 12.7 | 2166 | 65 | 6 |
| FMA, 1 register stage | ieee | 72.7 | 1 | 72.7 | 13.8 | 2265 | 65 | 6 |
| FMA, FMA_CYCLES = 2 | orig | 155.3 | 2 | 77.7 | 12.9 | 2198 | 82 | 6 |
| FMA, FMA_CYCLES = 2 | ieee | 152.2 | 2 | 76.1 | 13.1 | 2290 | 82 | 6 |
| FMA, FMA_CYCLES = 3 | orig | 233.5 | 3 | 77.8 | 12.8 | 2182 | 82 | 6 |
| FMA, FMA_CYCLES = 3 | ieee | 219.8 | 3 | 73.3 | 13.6 | 2287 | 82 | 6 |
| FMA, 2 register stages | orig | 116.7 | 1 | 116.7 | 17.1 | 2065 | 251 | 6 |
| FMA, 2 register stages | ieee | 100.3 | 1 | 100.3 | 19.9 | 2153 | 254 | 6 |
| FMA, 2 stages, MUL 2 / ADD 1 | orig | 119.3 | 2 | 59.6 | 25.1 | 2097 | 269 | 6 |
| FMA, 2 stages, MUL 2 / ADD 1 | ieee | 104.2 | 2 | 52.1 | 28.8 | 2174 | 272 | 6 |
| FMA, 2 stages, MUL 1 / ADD 2 | orig | 207.8 | 2 | 103.9 | 14.4 | 2088 | 270 | 6 |
| FMA, 2 stages, MUL 1 / ADD 2 | ieee | 202.0 | 2 | 101.0 | 14.9 | 2179 | 273 | 6 |
| FMA, 2 stages, MUL 2 / ADD 2 | orig | 226.3 | 2 | 113.2 | 17.7 | 2094 | 270 | 6 |
| FMA, 2 stages, MUL 2 / ADD 2 | ieee | 222.4 | 2 | 111.2 | 18.0 | 2166 | 273 | 6 |
| MAC, 1 register stage | orig | 81.2 | 1 | 81.2 | 12.3 | 2199 | 66 | 6 |
| MAC, 1 register stage | ieee | 73.3 | 1 | 73.3 | 13.6 | 2307 | 66 | 6 |
| MAC, FMA_CYCLES = 2 | orig | 156.4 | 2 | 78.2 | 12.8 | 2220 | 83 | 6 |
| MAC, FMA_CYCLES = 2 | ieee | 149.5 | 2 | 74.8 | 13.4 | 2322 | 83 | 6 |
| MAC, 2 register stages | orig | 112.4 | 2 | 56.2 | 17.8 | 2121 | 252 | 6 |
| MAC, 2 register stages | ieee | 101.5 | 2 | 50.8 | 19.7 | 2205 | 255 | 6 |
| MAC, 2 stages, MUL 2 / ADD 2 | orig | 231.3 | 4 | 57.8 | 17.3 | 2153 | 271 | 6 |
| MAC, 2 stages, MUL 2 / ADD 2 | ieee | 208.1 | 4 | 52.0 | 19.2 | 2232 | 274 | 6 |
| Butterfly (FUSED = 0), 1 register stage | orig | 73.1 | 1 | 73.1 | 41.0 | 7905 | 1100 | 24 |
| Butterfly (FUSED = 0), 1 register stage | ieee | 61.7 | 1 | 61.7 | 48.6 | 8609 | 1100 | 24 |
| Butterfly, all 3 stages 2 cycles | orig | 141.5 | 2 | 70.8 | 42.4 | 8041 | 1119 | 24 |
| Butterfly, all 3 stages 2 cycles | ieee | 126.0 | 2 | 63.0 | 47.6 | 8526 | 1119 | 24 |
| Butterfly, all 3 stages 3 cycles | orig | 212.7 | 3 | 70.9 | 42.3 | 8038 | 1121 | 24 |
| Butterfly, all 3 stages 3 cycles | ieee | 191.4 | 3 | 63.8 | 47.0 | 8518 | 1121 | 24 |
## Post-route timing simulation (impl/timing_sim.sh)

xsim on the routed netlist with SDF delays (slow corner, max delays, xsim's default inertial delays), first 3000
vectors from `sim/`, one input every N cycles (the fastest the schedule allows), outputs checked against the
expected values. "x reached" is the clock period as a multiple of the period the build reached (lower is faster).

| Build | 1.0x (reached) | 0.6x (negative control) |
|---|---|---|
| mcp_fma_f1_r1_F2_default_orig (6.45 ns) | PASS, 0 / 3000 errors | FAIL, 59 errors |
| mcp_fma_f1_r2_D2E2_default_orig (4.36 ns) | PASS, 0 / 3000 | FAIL, 2952 errors |
| mcp_butterfly_f0_r1_C222_default_orig (7.22 ns) | PASS, 0 / 3000 | FAIL, 3 errors |

These runs use the script's CARRY8 workaround. With the library's CARRY8 model, xsim left a stale glitch on one
carry output and reported a wrong result for butterfly vector 1326 at every clock period (a simulator fault, not a
timing failure; see the warning in MODULE_INTERFACES.md). With transport delays, the FMA F2 build showed 6 such
period-independent errors with the library model and none with the workaround.

The butterfly vectors rarely exercise its slowest paths (only 3 errors at 0.6x), so for the butterfly static timing
analysis is the real evidence.
