#!/usr/bin/env bash
# Build and run the core3 R15 operand/write regression test.
set -euo pipefail
cd "$(dirname "$0")/.."

verilator --cc --exe --build -O2 -Wall -Wno-fatal --top-module core3_r15_tb \
  -Mdir obj_core3_r15 \
  rtl/deep16_pkg.sv rtl/deep16_alu.sv rtl/deep16_regfile.sv \
  rtl/deep16_core3.sv rtl/sim/core3_r15_tb.sv rtl/sim/core3_r15_tb.cpp \
  -o core3_r15_tb

./obj_core3_r15/core3_r15_tb
