// ood16 M0 backend: emit Deep16 assembly under the ISA's three hard contracts.
//
// This is the host-side half of the Oberon-2 backend (OOD16PLAN.md M0). It is
// deliberately not a parser: a frontend (the voc port, or a test) produces the
// three-address code below, and this file turns it into `.asm` that
// js/deep16_assembler.js accepts and js/deep16_simulator.js runs.
//
// The contracts it exists to make unforgettable:
//
//  1. LDI writes R0 and nothing else (doc/Deep16-Arch.md Table 2). There is no
//     "load immediate into Rd". Every constant load therefore clobbers R0
//     unless the destination is R0, and the allocator must treat R0 as
//     reserved across it. `lwi()` is the only sanctioned way to load a
//     constant; it documents the clobber and does the MOV for you.
//
//  2. A single LDI cannot reach 0x4000-0xBFFF. sign_extend(imm15) forces bits
//     14 and 15 equal, so only 0x0000-0x3FFF and 0xC000-0xFFFF load in one
//     instruction. `lwi()` composes the rest from the low 14 bits plus OR on
//     bit 14/15 - the recipe in the ISA document, not a silent truncation.
//
//  3. Every relative branch and every register jump is delayed: the next word
//     executes before control transfers, taken or not (doc/Deep16-Arch.md
//     Table 11, §6.2.1). `branch()` and `jmpReg()` therefore take the delay
//     slot as a required argument, defaulting to NOP. A slot is never
//     implicit, so it cannot be forgotten.
//
// Calling convention used here (the MILESTONE 0 subset; R12-R15 are the
// architectural FP/SP/LR/PC):
//
//   argument    R0-R3     caller-set, and note that loading any address
//                         clobbers R0 - pass the first argument in R2/R3 if
//                         the call has to load its own target
//   result      R0
//   call        LINK; JMP R4; <slot>        (LR = instruction after the slot)
//   return      JMP LR; NOP
//   frame       FP=R12, SP=R13              prologue()/epilogue() below
//
// js/deep16_assembler.js resolves labels and reports an out-of-range 9-bit
// branch itself, so `branch()` emits a symbolic target and lets it speak.

class Ood16Emitter {
  constructor(options = {}) {
    this.org = options.org ?? 0;
    this.lines = [];
  }

  // ---- raw assembly ------------------------------------------------------

  comment(text) {
    for (const line of String(text).split('\n')) this.lines.push(`; ${line}`);
    return this;
  }

  label(name) {
    if (!/^[A-Za-z_.$][\w.$]*$/.test(name)) throw new Error(`bad label: ${name}`);
    this.lines.push(`${name}:`);
    return this;
  }

  // One instruction, verbatim. Kept for the cases the helpers do not cover;
  // prefer the named methods, which carry the contracts.
  ins(mnemonic, ...operands) {
    const text = [mnemonic, ...operands].join(' ');
    this.lines.push(text);
    return this;
  }

  // ---- constant materialisation (contracts 1 and 2) -----------------------

  // R15 is the PC and lives in the pipeline's state bundle, not in the register
  // file (rtl/deep16_regfile.sv header). The cores redirect only two writes to
  // it: a *load* into R15 and the SWI vector (rtl/deep16_core.sv:1201-1203).
  // An ALU result aimed at R15 is therefore discarded by the hardware - while
  // the JS core's executeALUOp writes it through writeGPR and turns it into a
  // jump. Code that "works" in the simulator that way does nothing on the
  // board, so no emitter helper may produce it.
  //
  // PENDING: an RTL fix for ADD R15 is expected (announced 2026-12-13). If
  // ALU writes to R15 become a supported jump, add a deliberate jmpRel() and
  // keep this refusal for every other op - and settle delayed-vs-not first.
  // See OOD16PLAN.md 2.8.1 before changing this.
  requireGpr(reg, what = 'instruction') {
    if ((reg & 0xF) === 15) {
      throw new Error(`${what} cannot write R15: an ALU write to PC is not `
        + 'implemented (only a load into R15 and the SWI vector patch it); '
        + 'use branch(), jmpReg() or callReg()');
    }
    return this;
  }

  static reachableByLdi(value) {
    const v = value & 0xFFFF;
    return (v & 0xC000) === 0x0000 || (v & 0xC000) === 0xC000;
  }

  // Load a 16-bit constant into `reg`. Always correct for every value; may use
  // more than one instruction. Clobbers R0 unless reg === 0.
  lwi(reg, value) {
    this.requireGpr(reg, 'lwi');
    const r = reg & 0xF;
    const v = value & 0xFFFF;
    if (Ood16Emitter.reachableByLdi(v)) {
      this.ins(`LWI 0x${hex4(v)}`);
    } else {
      // Bits 14 and 15 differ, so no imm15 field produces it. The low 14 bits
      // always do; OR sets the bits the sign extension cannot.
      this.ins(`LDI 0x${hex4(v & 0x3FFF)}`);
      if (v & 0x4000) this.ins('OR R0, 14');
      if (v & 0x8000) this.ins('OR R0, 15');
    }
    if (r !== 0) this.ins(`MOV R${r}, R0`);
    return this;
  }

  // Load the address of a local label. LDI takes the symbol; the assembler
  // refuses it if the label is not representable, which is the correct failure
  // for a program that has outgrown a single 16 K-word code window. The
  // constant-pool path (OOD16PLAN.md §2.2) replaces this when code passes
  // 0x4000 and is not available any earlier.
  loadAddress(reg, label) {
    this.requireGpr(reg, 'loadAddress');
    const r = reg & 0xF;
    this.ins(`LDI ${label}`);
    if (r !== 0) this.ins(`MOV R${r}, R0`);
    return this;
  }

  // ---- control transfer (contract 3) -------------------------------------

  // Conditional or unconditional relative branch. `slot` is the delay-slot
  // instruction and may be any single instruction text; it runs whether or
  // not the branch is taken.
  branch(condition, label, slot = 'NOP') {
    if (!BRANCHES.has(condition)) {
      throw new Error(`not a branch condition: ${condition}`);
    }
    assertSlot(slot);
    this.ins(condition, label);
    this.ins(slot);
    return this;
  }

  // Register jump, also delayed. JMP Rx is MOV PC, Rx.
  jmpReg(reg, slot = 'NOP') {
    assertSlot(slot);
    this.ins(`JMP R${reg & 0xF}`);
    this.ins(slot);
    return this;
  }

  // Call through a register. LINK is MOV LR, PC, 2 and yields LR = the word
  // after the delay slot, so the slot must be exactly one instruction.
  callReg(reg, slot = 'NOP') {
    assertSlot(slot);
    this.ins('LINK');
    this.ins(`JMP R${reg & 0xF}`);
    this.ins(slot);
    return this;
  }

  // Call a local label through `reg` (R4 by default). Clobbers R0 as well as
  // `reg`, because loading the address goes through LDI - see the header.
  callLabel(label, reg = 4, slot = 'NOP') {
    if ((reg & 0xF) === 0) throw new Error('callLabel needs a scratch register, not R0');
    this.loadAddress(reg, label);
    this.callReg(reg, slot);
    return this;
  }

  ret() {
    this.ins('JMP R14');
    this.ins('NOP');
    return this;
  }

  // ---- frames ------------------------------------------------------------

  // Full-descending frame: SP points at the last used word. Saves the caller's
  // FP, sets FP, then reserves `locals` words. imm4 caps the reservation at
  // 15; a larger frame needs an LSI/SUB sequence, which M1 adds with the real
  // activation-record layout.
  prologue({ locals = 0 } = {}) {
    if (locals < 0 || locals > 15) {
      throw new Error(`prologue locals out of imm4 range: ${locals}`);
    }
    this.ins('SUB R13, 1');
    this.ins('ST R12, R13, 0');   // [SP] = caller FP
    this.ins('MOV R12, R13');     // FP = SP
    if (locals > 0) this.ins(`SUB R13, ${locals}`);
    return this;
  }

  epilogue() {
    this.ins('MOV R13, R12');     // SP = FP
    this.ins('LD R12, R13, 0');   // restore caller FP
    this.ins('ADD R13, 1');       // drop the saved slot
    return this.ret();
  }

  // ---- output ------------------------------------------------------------

  toAsm() {
    return `.org 0x${hex4(this.org)}\n${this.lines.join('\n')}\n`;
  }
}

// Three-address code. Registers are physical (0-15) at M0: allocation arrives
// with M1, and pretending it is here would hide the R0 clobber. Operands are
// register numbers; `imm` fields are 5-bit offsets for load/store.
class Ood16Codegen {
  constructor(emitter) {
    if (!emitter) throw new Error('Ood16Codegen needs an emitter');
    this.e = emitter;
  }

  program(ops) {
    for (const op of ops) this.emit(op);
    return this.e;
  }

  emit(op) {
    const e = this.e;
    switch (op.op) {
      case 'const': e.lwi(op.d, op.v); break;
      case 'copy':
        e.requireGpr(op.d, 'copy');
        e.ins(`MOV R${op.d & 0xF}, R${op.a & 0xF}`);
        break;

      case 'add': case 'sub': case 'and': case 'or': case 'xor':
        e.requireGpr(op.d, op.op);
        this.threeAddress(op.op.toUpperCase(), op.d, op.a, op.b);
        break;

      case 'neg': case 'not':
        e.requireGpr(op.d, op.op);
        this.unary(op.op === 'neg' ? 'NEG' : 'INV', op.d, op.a);
        break;

      case 'cmp': e.ins(`CMP R${op.a & 0xF}, R${op.b & 0xF}`); break;

      case 'load':
        e.requireGpr(op.d, 'load');
        e.ins(`LD R${op.d & 0xF}, R${op.a & 0xF}, ${op.off ?? 0}`);
        break;
      case 'store': e.ins(`ST R${op.s & 0xF}, R${op.a & 0xF}, ${op.off ?? 0}`); break;

      case 'label': e.label(op.l); break;

      // There is no unconditional relative branch: all eight type3 codes are
      // conditional (doc/Deep16-Arch.md Table 10). CMP R0,R0 always sets Z,
      // so JZ is an unconditional jump that costs one extra instruction and
      // clobbers only the flags - no address load, no extra register.
      case 'jmp':
        e.ins('CMP R0, R0');
        e.branch('JZ', op.l, op.slot);
        break;

      case 'branch': e.branch(op.cond, op.l, op.slot); break;

      case 'call': e.callLabel(op.l); break;
      case 'ret': e.ret(); break;
      case 'halt': e.ins('HLT'); break;

      default:
        throw new Error(`unknown TAC op: ${op.op}`);
    }
  }

  // Rd = Ra op Rb, with the two-operand ALU forms the ISA actually has.
  threeAddress(mnemonic, d, a, b) {
    if ((d & 0xF) !== (a & 0xF)) {
      this.e.ins(`MOV R${d & 0xF}, R${a & 0xF}`);
    }
    this.e.ins(`${mnemonic} R${d & 0xF}, R${b & 0xF}`);
  }

  unary(mnemonic, d, a) {
    if ((d & 0xF) !== (a & 0xF)) {
      this.e.ins(`MOV R${d & 0xF}, R${a & 0xF}`);
    }
    this.e.ins(`${mnemonic} R${d & 0xF}`);
  }
}

const BRANCHES = new Set(['JZ', 'JNZ', 'JC', 'JNC', 'JN', 'JNN', 'JO', 'JNO']);

// A delayed transfer inside a delay slot is not something the ISA defines, and
// the failure is silent. Refuse it at emit time.
const TRANSFERS = new Set([...BRANCHES, 'JMP', 'JML', 'LINK']);

function assertSlot(slot) {
  if (typeof slot !== 'string' || slot.includes('\n')) {
    throw new Error(`a delay slot is exactly one instruction, got: ${JSON.stringify(slot)}`);
  }
  const mnemonic = slot.trim().split(/\s+/)[0].toUpperCase();
  if (TRANSFERS.has(mnemonic)) {
    throw new Error(`a delayed transfer cannot sit in a delay slot: ${slot}`);
  }
}

function hex4(value) {
  return (value & 0xFFFF).toString(16).toUpperCase().padStart(4, '0');
}
