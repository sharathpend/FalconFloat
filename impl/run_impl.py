# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

"""Vivado builds of the FalconFloat units, original (rtl/) and IEEE (rtl_ieee/), for an area and Fmax comparison.

Usage (on a machine with Vivado; source setup.sh first):
  python3 impl/run_impl.py --list                     # the configurations, nothing built
  python3 impl/run_impl.py -k add                     # build the configurations whose name contains "add"
  python3 impl/run_impl.py --jobs 2 --threads 2 -y    # build everything, 2 Vivado jobs at a time, no question
  python3 impl/run_impl.py --collect                  # only collect finished builds into results/impl/

Every configuration is built twice, once with the original module and once with its *_ieee version, inside the same
generated wrapper (build/<config>_<orig|ieee>/impl_top.sv): two register stages on every input and every output,
and the unit under test (instance u_mut) with KEEP_HIERARCHY, so the reported area is the unit's alone
(report_utilization -cells u_mut) and every path through it is register to register. Ports that a configuration
does not use (the shared-multiplier ports of INTERNAL_MULT = 1 units) are tied off or left open, not wrapped.
Part xczu7ev-ffvc1156-2-e, Vivado 2026.1 (setup.sh), out of context, default directives; the implementation clock is
the post-synthesis estimate of the critical path, then 8% below what that reached; the better of the two passes is
kept (impl/build.tcl). Fmax = 1 / (clock period - WNS) after routing.
No multicycle constraints: the Fmax is that of the single-cycle path through the unit.

Writes build/<config>_<variant>/ (Vivado's files, ignored by git) and, with the results, results/impl/summary.csv,
results/impl/SUMMARY.md and results/impl/<config>_<variant>/ (result.txt, mut_util.rpt, timing_paths.rpt).
Asks before starting (Continue? [y/N]) unless -y, FALCON_YES=1 or no terminal. Prints "run_impl: N built, F failed".
Standard library only, python3 >= 3.9.
"""

import argparse
import concurrent.futures
import csv
import os
import re
import shutil
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PART = "xczu7ev-ffvc1156-2-e"
VIVADO_VERSION = "2026.1"

MULTS = {
    "default": [],  # a * b, left to Vivado
    "karatsuba": ["KARATSUBA_MUL"],
    "comba": ["COMBA_MUL"],
    "dsptiled": ["DSP_TILED_MUL"],  # 26 x 17 tiles, leftovers <= 4 bits in LUTs
    "dspall": ["DSP_TILED_MUL", "DSP_TILED_ALL_DSP"],  # every tile on DSPs
}
SHARED_TIES = {"uint64_mult_result": "128'd0"}  # INTERNAL_MULT = 1
SHARED_OPEN = {"uint64_mult_in1", "uint64_mult_in2"}
FMA_TIES = {**SHARED_TIES, "fpr_fma_ext_ld_b": "1'b0"}  # fpr_fma: the butterfly-only load input


def configs():
    """(name, module, params, defines, ties, open outputs)."""
    out = []
    for m in ("floor", "ceil", "trunc", "round", "floor_and_residue", "ceil_and_residue", "floor_int_fpr_and_residue",
              "ceil_int_fpr_and_residue", "to_int"):
        out.append((m, f"fpr_{m}", {}, [], {}, set()))
    out.append(("add", "fpr_add", {}, [], {}, set()))
    for mk, md in MULTS.items():
        out.append((f"mul_{mk}", "fpr_mul", {"INTERNAL_MULT": 1}, md, SHARED_TIES, SHARED_OPEN))
        out.append((f"mul_top_{mk}", "fpr_mul_top", {}, md, {}, set()))
        out.append((f"fma_f1_r1_{mk}", "fpr_fma", {"FUSED": 1, "REG_STAGES": 1, "INTERNAL_MULT": 1}, md, FMA_TIES,
                    SHARED_OPEN))
    out.append(("fma_f0_r1_default", "fpr_fma", {"FUSED": 0, "REG_STAGES": 1, "INTERNAL_MULT": 1}, [], FMA_TIES,
                SHARED_OPEN))
    out.append(("fma_f1_r2_default", "fpr_fma", {"FUSED": 1, "REG_STAGES": 2, "INTERNAL_MULT": 1}, [], FMA_TIES,
                SHARED_OPEN))
    for f in (0, 1):
        out.append((f"mac_f{f}_r1_default", "fpr_mac", {"FUSED": f, "REG_STAGES": 1, "INTERNAL_MULT": 1}, [],
                    SHARED_TIES, SHARED_OPEN))
        out.append((f"butterfly_f{f}_r1_default", "fpr_butterfly", {"FUSED": f, "REG_STAGES": 1}, [], {}, set()))
    out.append(("butterfly_f0_r1_dsptiled", "fpr_butterfly", {"FUSED": 0, "REG_STAGES": 1}, MULTS["dsptiled"], {},
                set()))
    for k, p in ((2, 0), (8, 0), (4, 1)):
        for u in ("div", "sqrt"):
            out.append((f"{u}_k{k}_p{p}", f"fpr_{u}", {"BITS_PER_CYCLE": k, "PIPELINED": p}, [], {}, set()))
    out.append(("inv_k2_p0", "fpr_inv", {"BITS_PER_CYCLE": 2, "PIPELINED": 0}, [], {}, set()))
    for k in (2, 8):
        out.append((f"div_sqrt_k{k}_p0", "fpr_div_sqrt", {"BITS_PER_CYCLE": k, "PIPELINED": 0}, [], {}, set()))
    return out


def mcp_configs():
    """Multicycle-option builds (--set mcp): FMA, MAC and butterfly with multicycle stages, plus the register-only
    configurations they are compared with that configs() does not build. Default multiplier first, then DSP-tiled."""
    out = []
    for mk in ("default", "dsptiled"):
        md = MULTS[mk]
        fma = {"FUSED": 1, "INTERNAL_MULT": 1}
        for f in (2, 3):
            out.append((f"mcp_fma_f1_r1_F{f}_{mk}", "fpr_fma", {**fma, "REG_STAGES": 1, "FMA_CYCLES": f}, md,
                        FMA_TIES, SHARED_OPEN))
        for d, e in ((2, 1), (1, 2), (2, 2)):
            out.append((f"mcp_fma_f1_r2_D{d}E{e}_{mk}", "fpr_fma",
                        {**fma, "REG_STAGES": 2, "MUL_CYCLES": d, "ADD_CYCLES": e}, md, FMA_TIES, SHARED_OPEN))
        out.append((f"mcp_mac_f1_r1_F2_{mk}", "fpr_mac", {**fma, "REG_STAGES": 1, "FMA_CYCLES": 2}, md,
                    SHARED_TIES, SHARED_OPEN))
        out.append((f"mcp_mac_f1_r2_D2E2_{mk}", "fpr_mac", {**fma, "REG_STAGES": 2, "MUL_CYCLES": 2, "ADD_CYCLES": 2},
                    md, SHARED_TIES, SHARED_OPEN))
        for c in (2, 3):
            out.append((f"mcp_butterfly_f0_r1_C{c}{c}{c}_{mk}", "fpr_butterfly",
                        {"FUSED": 0, "REG_STAGES": 1, "STAGE1_CYCLES": c, "STAGE2_CYCLES": c, "STAGE3_CYCLES": c}, md,
                        {}, set()))
        # register-only baselines missing from configs()
        if mk == "dsptiled":
            out.append(("base_fma_f1_r2_dsptiled", "fpr_fma", {**fma, "REG_STAGES": 2}, md, FMA_TIES, SHARED_OPEN))
            out.append(("base_mac_f1_r1_dsptiled", "fpr_mac", {**fma, "REG_STAGES": 1}, md, SHARED_TIES, SHARED_OPEN))
        out.append((f"base_mac_f1_r2_{mk}", "fpr_mac", {**fma, "REG_STAGES": 2}, md, SHARED_TIES, SHARED_OPEN))
    return out


def fft_configs():
    """FFT builds (--set fft): fpr_fft_top, the FFT unit with its coefficient RAM, for 1 and 2 butterflies."""
    return [(f"fft_b{b}_r{rs}_default", "fpr_fft_top",
             {"LOGN_MAX": 10, "NUM_BF": b, "FUSED": 0, "REG_STAGES": rs, "AW": 11, "MEM_RD_LAT": 1}, [], {}, set())
            for b in (1, 2) for rs in (1, 2)]


def mcp_shape(module, params):
    """(cycles between inputs, latency in cycles) of a configuration, from its parameters."""
    rs = params.get("REG_STAGES", 1)
    if "butterfly" in module:
        cs = [params.get(f"STAGE{k}_CYCLES", 1) for k in range(1, rs + 3)]
        return max(cs), sum(cs)
    if rs == 1:
        f = params.get("FMA_CYCLES", 1)
        return f, f
    d, e = params.get("MUL_CYCLES", 1), params.get("ADD_CYCLES", 1)
    if "mac" in module:
        return d + e if (d > 1 or e > 1) else 2, d + e
    return max(d, e), d + e


# ---------------------------------------------------------------------------------------------------------------
# wrapper
# ---------------------------------------------------------------------------------------------------------------


def ports(module):
    """[(direction, width string, name)] of a module, read from rtl/ or rtl_ieee/."""
    folder = "rtl_ieee" if module.endswith("_ieee") else "rtl"
    text = open(os.path.join(ROOT, folder, f"{module}.sv")).read()
    m = re.search(rf"\bmodule\s+{module}\s*(?:#\s*\(.*?\)\s*)?\(\s*\n(.*?)\);", text, flags=re.S)
    if not m:
        raise SystemExit(f"cannot find the port list of {module}")
    body = re.sub(r"//[^\n]*", "", m.group(1))
    # ports declared wire, reg or logic (or with no type); every port must be found, or the wrapper would leave it
    # unconnected and synthesis could remove the logic behind it
    found = re.findall(r"\b(input|output)\s+(?:wire\s+|reg\s+|logic\s+)?(?:signed\s*)?(\[[^\]]+\])?\s*(\w+)", body)
    declared = len(re.findall(r"\b(?:input|output)\b", body))
    if len(found) != declared:
        raise SystemExit(f"{module}: found {len(found)} ports, but the port list declares {declared}")
    return found


def wrapper(name, module, params, defines, ties, opens):
    plist = ports(module)
    # port widths that use the unit's parameters (AW of fpr_fft_top): make those parameters of impl_top
    used = [k for k in params if any(re.search(rf"\b{k}\b", w or "") for _, w, _ in plist)]
    head = f"module impl_top #(parameter {', '.join(f'{k} = {params[k]}' for k in used)}) (" if used else "module impl_top ("
    lines = [
        f"// Generated by impl/run_impl.py: configuration {name}, unit {module}, parameters {params or 'default'},",
        f"// defines {','.join(defines) or 'none'}. Two register stages on every input and output; u_mut keeps its",
        "// hierarchy so its area can be reported on its own. Do not edit.",
        head,
    ]
    top_ports = ["  input  wire clk", "  input  wire rst_n"]
    decls, seq, conns, outs = [], [], [], []
    decls.append('  (* dont_touch = "true" *) reg rst_n_r1 = 1\'b0;')
    decls.append('  (* dont_touch = "true" *) reg rst_n_r2 = 1\'b0;')
    seq += ["    rst_n_r1 <= rst_n;", "    rst_n_r2 <= rst_n_r1;"]
    for d, w, p in plist:
        w = w or ""
        if p == "clk":
            conns.append((p, "clk"))
        elif p == "rst_n":
            conns.append((p, "rst_n_r2"))
        elif d == "input" and p in ties:
            conns.append((p, ties[p]))
        elif d == "input":
            top_ports.append(f"  input  wire {w} i_{p}".replace("  ", " ").replace("wire  ", "wire "))
            decls.append(f'  (* dont_touch = "true" *) reg {w} {p}_r1 = 0;')
            decls.append(f'  (* dont_touch = "true" *) reg {w} {p}_r2 = 0;')
            seq += [f"    {p}_r1 <= i_{p};", f"    {p}_r2 <= {p}_r1;"]
            conns.append((p, f"{p}_r2"))
        elif p in opens:
            conns.append((p, ""))
        else:
            top_ports.append(f"  output wire {w} o_{p}")
            decls.append(f"  wire {w} {p}_w;")
            decls.append(f'  (* dont_touch = "true" *) reg {w} {p}_q1 = 0;')
            decls.append(f'  (* dont_touch = "true" *) reg {w} {p}_q2 = 0;')
            seq += [f"    {p}_q1 <= {p}_w;", f"    {p}_q2 <= {p}_q1;"]
            conns.append((p, f"{p}_w"))
            outs.append(f"  assign o_{p} = {p}_q2;")
    lines.append(",\n".join(re.sub(r" +", " ", t).replace("input wire", "input  wire") for t in top_ports))
    lines.append(");")
    lines.append("")
    lines += decls
    lines.append("")
    lines.append("  always @(posedge clk) begin")
    lines += seq
    lines.append("  end")
    lines.append("")
    pw = max(len(k) for k in params) if params else 0
    lines.append('  (* keep_hierarchy = "yes" *)')
    if params:
        lines.append(f"  {module} #(")
        lines.append(",\n".join(f"    .{k.ljust(pw)} ({v})" for k, v in params.items()))
        lines.append("  ) u_mut (")
    else:
        lines.append(f"  {module} u_mut (")
    cw = max(len(p) for p, _ in conns)
    lines.append(",\n".join(f"    .{p.ljust(cw)} ({c})" for p, c in conns))
    lines.append("  );")
    lines.append("")
    lines += outs
    lines.append("")
    lines.append("endmodule")
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------------------------------------------------------
# build and collect
# ---------------------------------------------------------------------------------------------------------------


def build(job, threads, t_syn):
    name, module, params, defines, ties, opens = job
    bdir = os.path.join(ROOT, "build", name)
    if os.path.isdir(bdir):
        for f in ("result.txt", "mut_util.rpt"):  # a rebuild starts from a clean result
            if os.path.exists(os.path.join(bdir, f)):
                os.remove(os.path.join(bdir, f))
    os.makedirs(bdir, exist_ok=True)
    with open(os.path.join(bdir, "impl_top.sv"), "w") as f:
        f.write(wrapper(name, module, params, defines, ties, opens))
    with open(os.path.join(bdir, "impl_top.xdc"), "w") as f:
        f.write(f"create_clock -period {t_syn} -name clk [get_ports clk]\n")
    part = PART
    cmd = ["vivado", "-mode", "batch", "-nojournal", "-log", "vivado.log", "-source",
           os.path.join(ROOT, "impl", "build.tcl"), "-tclargs", ROOT, part, ",".join(defines) or "-", str(t_syn),
           str(threads)]
    t0 = time.time()
    with open(os.path.join(bdir, "console.out"), "w") as out:
        rc = subprocess.call(cmd, cwd=bdir, stdout=out, stderr=subprocess.STDOUT)
    ok = rc == 0 and os.path.exists(os.path.join(bdir, "result.txt"))
    return name, ok, time.time() - t0


UTIL_ROWS = {"CLB LUTs": "lut", "CLB Registers": "ff", "CARRY8": "carry8", "F7 Muxes": "f7", "F8 Muxes": "f8",
             "DSPs": "dsp", "Block RAM Tile": "bram"}


def read_result(bdir):
    res = {}
    with open(os.path.join(bdir, "result.txt")) as f:
        for line in f:
            if " = " in line:
                k, v = line.rstrip("\n").split(" = ", 1)
                res[k] = v
    with open(os.path.join(bdir, "mut_util.rpt")) as f:
        for line in f:
            m = re.match(r"^\|\s*([A-Za-z0-9 ]+?)\*?\s*\|\s*([\d.]+)\s*\|", line)
            if m and m.group(1) in UTIL_ROWS and UTIL_ROWS[m.group(1)] not in res:
                res[UTIL_ROWS[m.group(1)]] = m.group(2)
    return res


SET_DIRS = {"main": "impl", "mcp": "impl_mcp", "fft": "impl_fft"}
SET_CONFIGS = {"main": configs, "mcp": mcp_configs, "fft": fft_configs}


def collect(jobs, set_name="main"):
    rdir = os.path.join(ROOT, "results", SET_DIRS[set_name])
    os.makedirs(rdir, exist_ok=True)
    rows = []
    for name, module, params, defines, _, _ in jobs:
        bdir = os.path.join(ROOT, "build", name)
        if not os.path.exists(os.path.join(bdir, "result.txt")):
            continue
        r = read_result(bdir)
        keep = os.path.join(rdir, name)
        os.makedirs(keep, exist_ok=True)
        for f in ("result.txt", "mut_util.rpt", "timing_paths.rpt", "impl_top.sv"):
            shutil.copy(os.path.join(bdir, f), keep)
        rows.append({"config": name, "module": module, "params": ";".join(f"{k}={v}" for k, v in params.items()),
                     "defines": ";".join(defines), **{k: r.get(k, "") for k in
                     ("lut", "ff", "carry8", "f7", "f8", "dsp", "bram", "t_impl", "wns", "t_needed", "fmax_mhz", "crit_levels",
                      "crit_start", "crit_end", "t_pass1", "fmax_pass1_mhz", "t_pass2", "fmax_pass2_mhz", "best_pass",
                      "runtime_s", "vivado", "mcp_regs", "mcp_skipped")}})
    if not rows:
        print("collect: no finished builds")
        return
    with open(os.path.join(rdir, "summary.csv"), "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    by = {r["config"]: r for r in rows}
    if set_name == "mcp":
        write_mcp_summary(rdir, jobs, by, rows)
        return
    if set_name == "fft":
        write_fft_summary(rdir, jobs, by, rows)
        return
    md = ["# Original vs IEEE FalconFloat units: area of the unit alone and Fmax",
          "",
          f"Vivado {rows[0]['vivado']}, {PART}, out of context, default directives, clock at the post-synthesis "
          "estimate, then a second pass 8% tighter (the better pass is kept). Area: report_utilization of the unit's own hierarchy (the wrapper's registers are not counted). "
          "Fmax: 1 / (period - WNS) after routing, single-cycle paths (no multicycle constraints). "
          "Generated by impl/run_impl.py from results/impl/summary.csv.",
          "",
          "| Configuration | LUT orig | LUT IEEE | dLUT | FF orig | FF IEEE | dFF | DSP orig | DSP IEEE | "
          "Fmax orig (MHz) | Fmax IEEE (MHz) | dFmax |",
          "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]

    def pct(a, b):
        try:
            a, b = float(a), float(b)
            return f"{100.0 * (b - a) / a:+.1f}%" if a else "n/a"
        except ValueError:
            return ""

    for name, *_ in jobs:
        if not name.endswith("_orig"):
            continue
        base = name[: -len("_orig")]
        o, i = by.get(name), by.get(base + "_ieee")
        if not o or not i:
            continue
        md.append(f"| {base} | {o['lut']} | {i['lut']} | {pct(o['lut'], i['lut'])} | {o['ff']} | {i['ff']} | "
                  f"{pct(o['ff'], i['ff'])} | {o['dsp']} | {i['dsp']} | {o['fmax_mhz']} | {i['fmax_mhz']} | "
                  f"{pct(o['fmax_mhz'], i['fmax_mhz'])} |")
    with open(os.path.join(rdir, "SUMMARY.md"), "w") as f:
        f.write("\n".join(md) + "\n")
    print(f"collect: {len(rows)} builds in results/impl/summary.csv and results/impl/SUMMARY.md")


def write_mcp_summary(rdir, jobs, by, rows):
    md = ["# Multicycle options: FMA, MAC and butterfly",
          "",
          f"Vivado {rows[0]['vivado']}, {PART}, out of context, same flow as results/impl/SUMMARY.md, with "
          "set_multicycle_path on every register the RTL tags ff_mcp (constraints/falconfloat_mcp.tcl). Clock = "
          "1 / (the period every path needs after routing: period - slack / N for an N-cycle path, period - slack "
          "for the others; impl/build.tcl t_needed). Every N "
          "cycles = cycles between inputs; latency = cycles from input to result. Generated by impl/run_impl.py "
          "--set mcp --collect.",
          "",
          "| Configuration | Unit | Clock (MHz) | Every N cycles | Results/us | Latency (cycles) | Latency (ns) | "
          "LUT | FF | DSP | MCP regs |",
          "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for name, module, params, *_ in jobs:
        r = by.get(name)
        if not r:
            continue
        every, lat = mcp_shape(module, params)
        try:
            f = float(r["fmax_mhz"])
            rate, lat_ns = f"{f / every:.1f}", f"{1000.0 * lat / f:.1f}"
        except ValueError:
            rate = lat_ns = ""
        skip = r.get("mcp_skipped", "")
        md.append(f"| {name} | {module} | {r['fmax_mhz']} | {every} | {rate} | {lat} | {lat_ns} | {r['lut']} | "
                  f"{r['ff']} | {r['dsp']} | {r.get('mcp_regs', '')}{' (' + skip + ' skipped)' if skip not in ('', '0') else ''} |")
    with open(os.path.join(rdir, "SUMMARY.md"), "w") as f:
        f.write("\n".join(md) + "\n")
    print(f"collect: {len(rows)} builds in {os.path.relpath(rdir, ROOT)}/summary.csv and SUMMARY.md")


def fft_cycles(logn, num_bf, reg_stages, mem_rd_lat, transform=True):
    """Cycles of an FFT / iFFT (transform) or a split / merge; the formula in rtl/fpr_fft.sv, checked by its testbench."""
    t, d = max(1, (1 << logn) // (4 * num_bf)), reg_stages + mem_rd_lat + 6
    layers = logn - 1 if transform and logn > 1 else 1
    return layers * t + d if layers == 1 or t >= 2 * (d - 1) else layers * (t + d - 1) + 1


def write_fft_summary(rdir, jobs, by, rows):
    md = ["# FFT unit: area, clock and transform time",
          "",
          f"Vivado {rows[0]['vivado']}, {PART}, out of context, same flow as results/impl/SUMMARY.md. The unit is "
          "fpr_fft_top: the butterflies, the controller, the twiddle ROM (N up to 1024) and a RAM of 2048 complex words "
          "(four polynomials of 1024 coefficients). Times = cycles / clock; the cycle counts are "
          "those checked by sim/fpr_fft_tb.sv. Generated by impl/run_impl.py --set fft --collect.",
          "",
          "| Configuration | Butterflies | REG_STAGES | Clock (MHz) | LUT | FF | DSP | BRAM | FFT-512 (cycles) | "
          "FFT-512 (us) | FFT-1024 (cycles) | FFT-1024 (us) | split / merge 512 (cycles) |",
          "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for name, _, p, *_ in jobs:
        r = by.get(name)
        if not r:
            continue
        a = (p["NUM_BF"], p["REG_STAGES"], p["MEM_RD_LAT"])
        c9, c10, cs = fft_cycles(9, *a), fft_cycles(10, *a), fft_cycles(9, *a, transform=False)
        f = float(r["fmax_mhz"])
        md.append(f"| {name} | {a[0]} | {a[1]} | {r['fmax_mhz']} | {r['lut']} | {r['ff']} | {r['dsp']} | {r['bram']} | "
                  f"{c9} | {c9 / f:.2f} | {c10} | {c10 / f:.2f} | {cs} |")
    with open(os.path.join(rdir, "SUMMARY.md"), "w") as f:
        f.write("\n".join(md) + "\n")
    print(f"collect: {len(rows)} builds in {os.path.relpath(rdir, ROOT)}/summary.csv and SUMMARY.md")


def all_jobs(set_name="main"):
    jobs = []
    for name, module, params, defines, ties, opens in SET_CONFIGS[set_name]():
        jobs.append((f"{name}_orig", module, params, defines, ties, opens))
        jobs.append((f"{name}_ieee", f"{module}_ieee", params, defines, ties, opens))
    return jobs


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("-k", default="", help="only configurations whose name contains this text")
    ap.add_argument("--set", choices=tuple(SET_DIRS), default="main",
                    help="main: original vs IEEE units (default); mcp: the multicycle-option builds; fft: fpr_fft_top")
    ap.add_argument("--jobs", type=int, default=2, help="Vivado jobs at a time (default 2)")
    ap.add_argument("--threads", type=int, default=2, help="general.maxThreads per job (default 2)")
    ap.add_argument("--t-syn", type=float, default=3.0, help="synthesis clock period in ns (default 3.0)")
    ap.add_argument("--list", action="store_true", help="list the configurations and stop")
    ap.add_argument("--collect", action="store_true", help="only collect finished builds")
    ap.add_argument("--skip-done", action="store_true", help="skip builds that already have a result.txt")
    ap.add_argument("--wrapper-only", action="store_true", help="write the wrappers into build/ and stop")
    ap.add_argument("-y", "--yes", action="store_true", help="do not ask before starting")
    args = ap.parse_args()

    jobs = [j for j in all_jobs(args.set) if args.k in j[0]]
    if args.list:
        for j in jobs:
            print(f"{j[0]:40s} {j[1]:34s} {j[2] or ''} {','.join(j[3])}")
        print(f"{len(jobs)} builds")
        return 0
    if args.collect:
        collect(all_jobs(args.set), args.set)
        return 0
    if args.wrapper_only:
        for j in jobs:
            bdir = os.path.join(ROOT, "build", j[0])
            os.makedirs(bdir, exist_ok=True)
            with open(os.path.join(bdir, "impl_top.sv"), "w") as f:
                f.write(wrapper(*j))
        print(f"run_impl: {len(jobs)} wrappers written")
        return 0
    if args.skip_done:
        jobs = [j for j in jobs if not os.path.exists(os.path.join(ROOT, "build", j[0], "result.txt"))]

    ver = subprocess.run(["vivado", "-version"], capture_output=True, text=True).stdout.split("\n")[0]
    want = os.environ.get("FALCONFLOAT_VIVADO_VERSION", VIVADO_VERSION)
    print(f"run_impl: {len(jobs)} builds, {args.jobs} at a time, {args.threads} threads each, {PART}, {ver}")
    if f"v{want}" not in ver:
        print(f"run_impl: wanted Vivado {want} (source setup.sh)")
        return 1
    if not (args.yes or os.environ.get("FALCON_YES") == "1" or not sys.stdin.isatty()):
        if input("Continue? [y/N] ").strip().lower() != "y":
            print("run_impl: cancelled")
            return 1
    os.environ["FALCON_YES"] = "1"

    failed = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as ex:
        futs = [ex.submit(build, j, args.threads, args.t_syn) for j in jobs]
        for fut in concurrent.futures.as_completed(futs):
            name, ok, dt = fut.result()
            print(f"{time.strftime('%H:%M:%S')} {name}: {'ok' if ok else 'FAILED'} ({dt / 60:.1f} min)", flush=True)
            if not ok:
                failed.append(name)
    collect(all_jobs(args.set), args.set)
    print(f"run_impl: {len(jobs)} built, {len(failed)} failed {' '.join(failed)}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
