# ADDFIXRTL - ALU writes to R15 must work on D16nano

Status: open, fix specified and simulation-verified; Gowin P&R still to be run.

This supersedes `RTLERR.md`. The earlier note concluded that an ALU result
written to R15 is discarded by both RTL cores and that the JS core's behaviour
is a simulator artifact. That conclusion is wrong:

- `rtl/deep16_core.sv` (five-stage D16) already honours any write to R15. The
  EX write path at `rtl/deep16_core.sv:1159-1166` patches the PC for every
  class, not only for `LD R15` and SWI.
- `rtl/deep16_core3.sv` (D16nano, the core used by the tile/flash build) also
  has that EX write path (`:821-828`), but it **reads R15 as 0**: the operand
  read uses the raw register-file output (`:241-246`) and index 15 of the
  register file is unused/zero. `ADD R15, Rs` therefore computes `0 + Rs` and
  jumps to `Rs`, not to `PC + 1 + Rs`.

The ISA behaviour to preserve is the JS core's:

```
ADD R15, Rs:  PC <- PC + 1 + Rs      (non-delayed, 16-bit range)
```

This is the one non-delayed register-relative jump the ISA has. A compiler that
uses it for back edges must work on the board, not only in the simulator.

## 1. Reproduction

### 1.1 Five-stage core already works

Program (`cs = 0`):

```
.org 0
LDI 6
MOV R4, R0
ADD R15, R4
LDI 0xBAD
HLT
.org 9
LDI 0x123
HLT
```

The native RTL driver (`scripts/build_rtl_native.sh`) jumps from `0x0002` to
`0x0009` (`PC + 1 + R4 = 3 + 6`). This is correct and must not be changed.

### 1.2 D16nano core reads R15 as zero

A core3 bench with the same instruction at `0x0104` and `R4 = 6` commits:

```
COMMIT pc=0104 instr=c0f4 -> pc=0006 ...
```

`PC` becomes `R4`, not `0x010B`. With the fix it becomes `0x010B`:

```
COMMIT pc=0104 instr=c0f4 -> pc=010b ...
FETCH  cs=0000 pc=010b word=0123
```

R15 as the second operand is broken the same way. With the fix,
`ADD R3, R15` in normal mode stores `0x0103`, and inside an SWI handler
`ADD R5, R15` reads the normal-bank PC (`0x0103`), matching
`rtl/deep16_core.sv` and `js/deep16_simulator.js`.

## 2. Root cause

`rtl/deep16_core3.sv:241-246`:

```systemverilog
wire [15:0] r1 = (in_shadow && idx_banked(ex.ra1)) ? ex.op1_s : ex.op1_n;
wire [15:0] r2 = (in_shadow && idx_banked(ex.ra2)) ? ex.op2_s : ex.op2_n;
wire [15:0] r3 = (in_shadow && idx_banked(ex.ra3)) ? ex.op3_s : ex.op3_n;
wire [15:0] r_inact = ((~in_shadow) && idx_banked(ex.ra1)) ? ex.op1_s : ex.op1_n;
```

`idx_banked(15)` is false, so a read of R15 selects `ex.op1_n` / `ex.op2_n` /
`ex.op3_n`, which come from `deep16_regfile` index 15. The register file writes
index 15 only if a core forwards a write there; both cores intercept writes to
15 (`rtl/deep16_core.sv:1159`, `rtl/deep16_core3.sv:821`) and keep the PC in
the state bundle, so index 15 stays 0. The ALU therefore computes
`0 <op> operand` when R15 is the destination or a source.

The five-stage core does not have this bug because `fwd_ex()` maps a read of
index 15 to `pc_reg_val` (`rtl/deep16_core.sv:418-437`). core3 has no such
mapping.

## 3. Fix

Do **not** put a separate 16-bit mux on each of `r1`/`r2`/`r3`: measured at
about +70 LUT4-equivalents on core3 alone (roughly 35 CLS), which would eat the
entire FPGA margin. The fix below replaces one data input of the 16:1 register
read mux that already exists and removes the unused `regs[15]` flop, so it is
area-neutral to area-negative.

### 3.1 `rtl/deep16_regfile.sv`

Add a `pc_val` input and make a normal-bank read of index 15 return it. Keep the
shadow read path unchanged.

Before the read-port declarations:

```systemverilog
  // R15 value supplied by the core (its own address + 1, or the normal-bank
  // PC in handler context). Normal-bank index 15 is not storage.
  input  logic [15:0] pc_val,

  // read ports: raw normal and shadow values, selected by the core
  input  logic [3:0]  raddr1,
```

Replace the normal-bank reads:

```systemverilog
  // A read of index 15 selects the PC value, not a storage cell. Written as an
  // array so the synthesizer folds it into the read mux it already builds
  // instead of adding a second, outer mux on every read port.
  logic [15:0] nrm_rd [0:15];
  always_comb begin
    for (int i = 0; i < 15; i++) nrm_rd[i] = regs[i];
    nrm_rd[15] = pc_val;
    rdata1_n = nrm_rd[raddr1];
    rdata2_n = nrm_rd[raddr2];
    rdata3_n = nrm_rd[raddr3];
    rdata1_s = shad[shad_idx(raddr1)];
    rdata2_s = shad[shad_idx(raddr2)];
    rdata3_s = shad[shad_idx(raddr3)];
  end
```

`regs[15]` is now unused and is removed by synthesis. Do not remove the rest of
the write logic: writes to 15 are already blocked by both cores.

### 3.2 `rtl/deep16_core3.sv`

Pass the architectural R15 value into the register file. Put this next to the
regfile instance (the `pc_own1` wire already exists at `:388`):

```systemverilog
  // R15 reads the architectural value: the five-stage core and the JS core
  // return the normal-bank PC (the return address) in handler context, and
  // this instruction's address + 1 otherwise.
  wire [15:0] r15_val = ctx.psw[FLG_S] ? ctx.pc : pc_own1;

  deep16_regfile u_regfile (
    .pc_val    (r15_val),
    ...
```

The conditional matters. `pc_own1` alone would diverge from the five-stage core
and the JS core inside a handler; `ctx.pc` alone would be one short in normal
mode.

### 3.3 `rtl/deep16_core.sv`

The five-stage core already maps R15 in `fwd_ex()`; keep that path and only
satisfy the new port:

```systemverilog
  deep16_regfile u_regfile (
    .pc_val    (16'h0000),
    ...
```

Passing zero preserves the previous behaviour of index 15 for this core. Do not
replace `fwd_ex()` with the `pc_val` path: `fwd_ex` is on the timing-critical
EX path and works today.

## 4. Why this fits the FPGA

Latest tile/config-flash fit (`FLASHSTATUS.md`, 2026-12-02):

| Resource | Used / available |
|---|---|
| CLS | **4,290 / 4,320** (30 free) |
| Logic | 8,513 / 8,640 (6,611 LUT + 834 ALU + 178 SSRAM) |
| Registers | 2,888 / 6,771 |
| BSRAM | 26 / 26 |
| CPU clock in this build | 6.75 MHz (27 MHz / 4) |

The D16nano CPU runs at 6.75 MHz, so the added read-mux input has ample timing
margin; `pc_own1` is already an EX-path signal.

Measured with Yosys `synth_gowin` on the isolated core3 (not the full board,
whose Yosys mapping is not representative of Gowin's CLS packing):

| | base | with fix |
|---|---:|---:|
| cells | 6,870 | 6,352 |
| LUT1+LUT2+LUT3+LUT4 | 4,298 | 4,061 |
| DFFR (register file) | 341 | 325 (-16) |

The register file alone measures 4,936 -> 4,230 cells. In the one place the
delta is meaningful the change is smaller, because the read of index 15 reuses
the existing 16:1 mux and the unused `regs[15]` flop disappears.

The authoritative check is still Gowin P&R. After applying the patch run
`npm run synth:tile` and confirm:

- `CLS <= 4,320`, ideally no growth over 4,290;
- zero setup/hold violations;
- `clk_cpu` still closes comfortably at 6.75 MHz.

If the fitter does not fold the array read as expected, the fallback is the
operand-mux variant, but expect roughly +35 CLS and do not flash it without a
successful P&R run.

## 5. Validation already performed

- Core3 `ADD R15, R4` forwards to the correct target (`0x010B`).
- Core3 `ADD R3, R15` produces `0x0103` (R15 as Rs).
- Core3 SWI handler `ADD R5, R15` produces the normal-bank return address
  (`0x0103`), matching the five-stage core and JS.
- Existing `core3_ill_tb` and `core3_irq_tb` still PASS with the patched
  regfile/core3.
- Five-stage native run still jumps correctly with `pc_val = 0`.

## 6. Tests to add or change

Add a core3 regression bench, following the pattern of
`rtl/sim/core3_ill_tb.sv` / `scripts/build_core3_ill_sim.sh`:

- `rtl/sim/core3_r15_tb.sv` and `.cpp`
- `scripts/build_core3_r15_sim.sh`
- an `npm` script (`sim:r15:core3`)

Cover at least:

1. `ADD R15, R4` with `R4` chosen so the target is a marker instruction; assert
   the marker ran.
2. `ADD R3, R15` stores `pc + 1`.
3. The handler-mode read: enter SWI, execute `ADD R5, R15`, store it, and assert
   the normal-bank PC.

Existing tests that must be corrected:

- `tests/forth.test.js:2029` ("MOV PC, Rx is the jump form, and ADD PC, Rx is
  not one"). The test only runs the JS core and its comment is wrong: an ALU
  write to R15 does move the PC; the difference is `PC + 1 + Rs` versus `Rs`,
  and ADD has no delay slot. Rewrite it to pin the real contract and run it on
  the RTL core too.
- `tests/ood16-emit.test.js:139` and the comment in
  `js/ood16_emitter.js:69` cite `rtl/deep16_core.sv:1201-1203` and claim the
  result is discarded. Correct the citation and the claim. The refusal in
  `requireGpr()` may stay as a temporary guard or be lifted once the RTL fix is
  on the board; lifting it is a separate decision.
- `OOD16PLAN.md` section 2.8 must be rewritten: the write path exists, the bug
  was core3's R15 source read, and `ADD R15, Rs` is a non-delayed relative jump
  (it does clobber NZVC).
- `doc/Deep16-Prog-Man.md` says R15 is "read-only"; that is not true. Document
  the three write mechanisms:
  - `MOV PC, Rx` / `JMP Rx`: delayed, absolute target;
  - `LD R15, Rb, off`: non-delayed, target from memory through the data port;
  - ALU/SOP/LSI writing R15: non-delayed, target is the result.
  Also state that a source read of R15 yields `PC + 1` in normal context and
  the normal-bank PC in handler context.
- `doc/Deep16-RTL.md`: update the R15/redirect description and the register-file
  note ("index 15 of this array is unused ...") to mention `pc_val`.

## 7. Checklist

1. Apply the three RTL edits in section 3.
2. `npm run lint:mini` and `npm run lint:board` (Verilator).
3. Build and run the new core3 bench plus `sim:ill:core3`, `sim:irq`, and the
   existing tile/core3 tests.
4. Run the relevant `npm test` suites (at minimum `rtl.test.js`,
   `forth.test.js`, `ood16-emit.test.js`).
5. `npm run synth:tile`; record CLS, logic, registers and timing in
   `FLASHSTATUS.md`.
6. Flash with `npm run flash:tile`, power-cycle, and verify an `ADD R15, Rs`
   loop on hardware.
7. Update the emitter/docs only after the bitstream passes.
