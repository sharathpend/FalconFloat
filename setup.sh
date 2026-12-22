# Copyright (c) 2026 Sharath Pendyala. FalconFloat non-commercial license (LICENSE); no rights are granted to
# AI companies, their crawlers and models, or anyone for AI training or evaluation (LICENSE, section 2).

# setup.sh: set up the tools for FalconFloat in the current shell. Source it from the repository root, in bash or zsh:
#
#   source setup.sh                                          # Vivado 2026.1, python3 >= 3.9, Icarus Verilog 12
#   VIVADO_VERSION=2024.2 source setup.sh                    # another Vivado version (results not comparable)
#   VIVADO_SETTINGS=/path/to/settings64.sh source setup.sh   # a Vivado the script does not find on its own
#   PYTHON=/usr/bin/python3.12 source setup.sh               # a particular Python
#
# It exports FALCONFLOAT (this clone's path) and FALCONFLOAT_VIVADO_VERSION (the version wanted; impl/run_impl.py
# refuses to start a build with another Vivado on PATH).
#
# Vivado: kept if `vivado -version` already gives the wanted version. Otherwise, in order: $VIVADO_SETTINGS;
# `module load xilinx/<version>` (unloading the other xilinx modules first) when environment modules have it; the
# first settings64.sh found under the usual install folders. The version is then checked again. On a Mac without any
# Vivado (simulations only) a missing Vivado is reported, not an error.
#
# Python: the first of $PYTHON, python3.13 ... python3.9, python3 that is 3.9 or later is linked as .tools/bin/python3
# in the repository (git ignores .tools/) and that folder goes first on PATH. Only `python3` in this shell changes.
#
# Icarus Verilog: $HOME/opt/iverilog-12/bin goes first on PATH when it exists. The testbenches are checked with
# Icarus 12; Icarus 13 is reported, not refused.
#
# third_party/ (Berkeley SoftFloat and TestFloat, git submodules, needed only for sim_ieee/run_sims.sh --tf): reported
# as fetched or not; fetch with `git submodule update --init`.

if [ -n "${BASH_SOURCE:-}" ]; then
  _ff_src=${BASH_SOURCE[0]}
elif [ -n "${ZSH_VERSION:-}" ]; then
  _ff_src=${(%):-%x}
else
  _ff_src=$0
fi
if [ "$_ff_src" = "$0" ] && [ -z "${ZSH_VERSION:-}" ]; then
  echo "setup.sh must be sourced: source setup.sh"
  exit 1
fi
_ff_root=$(cd "$(dirname "$_ff_src")" && pwd)
_ff_ok=1
export FALCONFLOAT="$_ff_root"
echo "falconfloat: $FALCONFLOAT"

# ---------------- python3 >= 3.9 ----------------
_ff_py=""
for _ff_p in ${PYTHON:-} python3.13 python3.12 python3.11 python3.10 python3.9 python3; do
  _ff_path=$(command -v "$_ff_p" 2>/dev/null) || continue
  if "$_ff_path" -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
    _ff_py=$_ff_path
    break
  fi
done
if [ -z "$_ff_py" ]; then
  echo "python:   no python3 of 3.9 or later found (set PYTHON=/path/to/python3.x)"
  _ff_ok=0
else
  mkdir -p "$_ff_root/.tools/bin"
  # Link the interpreter itself, not a link that may later point elsewhere.
  _ff_real=$("$_ff_py" -c 'import os, sys; print(os.path.realpath(sys.executable))')
  ln -sf "$_ff_real" "$_ff_root/.tools/bin/python3"
  case ":$PATH:" in
    *":$_ff_root/.tools/bin:"*) ;;
    *) export PATH="$_ff_root/.tools/bin:$PATH" ;;
  esac
  hash -r 2>/dev/null
  echo "python:   $(python3 --version 2>&1) ($_ff_real)"
fi

# ---------------- Icarus Verilog 12 ----------------
if [ -x "$HOME/opt/iverilog-12/bin/iverilog" ]; then
  case ":$PATH:" in
    *":$HOME/opt/iverilog-12/bin:"*) ;;
    *) export PATH="$HOME/opt/iverilog-12/bin:$PATH" ;;
  esac
  hash -r 2>/dev/null
fi
_ff_iv=$(iverilog -V 2>/dev/null | head -1)
case "$_ff_iv" in
  *"version 12."*) echo "iverilog: $_ff_iv ($(command -v iverilog))" ;;
  "")
    echo "iverilog: none (the testbenches need Icarus Verilog 12)"
    _ff_ok=0
    ;;
  *) echo "iverilog: $_ff_iv ($(command -v iverilog)); the testbenches were checked with 12 (\$HOME/opt/iverilog-12)" ;;
esac

# ---------------- Vivado ----------------
_ff_want=${VIVADO_VERSION:-2026.1}
export FALCONFLOAT_VIVADO_VERSION="$_ff_want"
_ff_vivado_version() {
  # "v2026.1" from the first line of vivado -version, or empty.
  command -v vivado >/dev/null 2>&1 || return 0
  vivado -version 2>/dev/null | head -1 | sed -n 's/.*\(v[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p'
}
if [ "$(_ff_vivado_version)" != "v$_ff_want" ]; then
  if [ -n "${VIVADO_SETTINGS:-}" ]; then
    . "$VIVADO_SETTINGS"
  elif command -v module >/dev/null 2>&1 && module avail "xilinx/$_ff_want" 2>&1 | grep -q "xilinx/$_ff_want"; then
    for _ff_m in $(module list -t 2>&1 | grep '^xilinx/'); do
      module unload "$_ff_m"
    done
    module load "xilinx/$_ff_want"
  else
    for _ff_s in \
      "/mnt/apps/public/COE/xilinx$_ff_want/Vivado/$_ff_want/settings64.sh" \
      "/mnt/apps/public/COE/xilinx$_ff_want/$_ff_want/Vivado/settings64.sh" \
      "/mnt/apps/public/COE/xilinx$_ff_want/Vivado/settings64.sh" \
      "/tools/Xilinx/$_ff_want/Vivado/settings64.sh" \
      "/tools/Xilinx/Vivado/$_ff_want/settings64.sh" \
      "/opt/Xilinx/$_ff_want/Vivado/settings64.sh" \
      "/opt/Xilinx/Vivado/$_ff_want/settings64.sh"; do
      if [ -f "$_ff_s" ]; then
        . "$_ff_s"
        break
      fi
    done
  fi
  hash -r 2>/dev/null
fi
_ff_got=$(_ff_vivado_version)
if [ "$_ff_got" = "v$_ff_want" ]; then
  echo "vivado:   $_ff_got ($(command -v vivado))"
elif [ -z "$_ff_got" ] && [ "$(uname -s)" = Darwin ]; then
  echo "vivado:   none (a Mac: simulations only; the Vivado builds need Linux)"
else
  echo "vivado:   wanted v$_ff_want, have ${_ff_got:-none}; set VIVADO_SETTINGS=/path/to/settings64.sh and source again"
  _ff_ok=0
fi

if [ -f "$_ff_root/third_party/berkeley-softfloat-3/COPYING.txt" ] && [ -f "$_ff_root/third_party/berkeley-testfloat-3/COPYING.txt" ]; then
  echo "testfloat: third_party/ submodules fetched (for sim_ieee/run_sims.sh --tf)"
else
  echo "testfloat: third_party/ not fetched; only needed for sim_ieee/run_sims.sh --tf: git submodule update --init"
fi

unset -f _ff_vivado_version
unset _ff_src _ff_root _ff_py _ff_p _ff_path _ff_real _ff_want _ff_got _ff_m _ff_s _ff_iv
if [ "$_ff_ok" = 1 ]; then
  unset _ff_ok
  echo "setup:    ok"
  return 0 2>/dev/null || true
else
  unset _ff_ok
  echo "setup:    NOT ok"
  return 1 2>/dev/null || true
fi
