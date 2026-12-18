// The Forth surface for the soft-float library. A float is two cells, high
// half on top; the arithmetic words go through the ILL trap, while s>f/f>s
// call i2f/f2i directly. This boots the D16SEG nano kernel with the FPU words
// and types real Forth lines, so it covers the dictionary chain, the stack
// marshalling and the REPL, not just the raw routines.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { ROOT, assemble } from './helpers.js';
import { bootConsole, shipped, forth } from './dict-harness.js';

const kernel = fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8');
const softfloat = fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8');
const image = forth;
const sym = image.symbols;
assert.ok(sym.word_fdot, 'the FPU library is included');
assert.equal(sym.h_fdot, 0x417D, 'the Forth headers start at 0x417D');
assert.equal(sym.h_fexp, 0x42ED, 'the transcendental headers end the 0x417D block');

// `.org` rewinds silently, so prove the 0x417D block really was a free gap in
// the kernel+library image before the words were appended.
const plain = assemble(`${kernel}\n${softfloat}`, {
  defines: { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, FPU_KERNEL: 1 },
});
assert.equal(plain.success, true, plain.errors.join('; '));
const occupied = new Set(plain.memoryChanges.map((c) => c.address));
for (let a = sym.fpu_words_base; a < sym.fpu_words_end; a++) {
  assert.ok(!occupied.has(a), `the float block overwrites 0x${a.toString(16)}`);
}
for (let a = sym.fpu_dot_base; a < sym.fpu_dot_cells_end; a++) {
  assert.ok(!occupied.has(a), `the f. scratch cells overwrite 0x${a.toString(16)}`);
}
for (const [lo, hi, what] of [
  ['lit_save_r10', 'lit_save_r10', 'the R10 save cell'],
  ['scan_float_probe', 'fpu_lit_probe_end', 'the literal probe'],
  ['scan_float', 'fpu_lit_end', 'the literal scanner'],
  ['sf_parse', 'fpu_lit_parse_end', 'the literal parser'],
  ['sf_build', 'fpu_lit_build_end', 'the literal build'],
  ['sf_parse_tramp', 'fpu_lit_tramp_end', 'the literal trampolines'],
  ['sf_reject', 'sf_reject', 'the literal reject path'],
  ['fpu_trans_base', 'fpu_trans_end', 'fexp/flog'],
]) {
  for (let a = sym[lo]; a <= sym[hi]; a++) {
    assert.ok(!occupied.has(a), `${what} overwrites 0x${a.toString(16)}`);
  }
}
assert.ok(sym.word_fdot > sym.fpu_lib_end,
          'f. follows the library and its helpers');
assert.ok(sym.fpu_dot_end <= 0x7000, 'f. fits the image window');

function boot() {
  const h = bootConsole(shipped);
  return {
    sim: h.sim,
    out: h.out,
    text: h.out,
    line: (source, cap = 10_000_000) => h.type(source, cap),
  };
}

function line(ctx, source, cap = 10_000_000) {
  return ctx.line(source, cap);
}

test('Forth arithmetic words use the trap and the two-cell float layout', () => {
  const ctx = boot();
  // 1.5 = 0x3FC0, 2.25 = 0x4010. The high cell is on top.
  assert.match(line(ctx, '0 16320 0 16400 f+ . .'), /f\+ \. \. 16496 0  ok/);
  assert.match(line(ctx, '0 16320 0 16400 f- . .'), /f- \. \. -16576 0  ok/);
  assert.match(line(ctx, '0 16320 0 16400 f* . .'), /f\* \. \. 16472 0  ok/);
  assert.match(line(ctx, '0 16448 0 16384 f/ . .'), /f\/ \. \. 16320 0  ok/);
  assert.match(line(ctx, '0 16512 fsqrt . .'), /fsqrt \. \. 16384 0  ok/);
  assert.match(line(ctx, '0 16320 fnegate u. space u.'), /fnegate u\. space u\. 49088 0 ok/);
  assert.match(line(ctx, '0 49088 fabs u. space u.'), /fabs u\. space u\. 16320 0 ok/);
});

test('Forth comparisons read FCMP flags before they are clobbered', () => {
  const ctx = boot();
  assert.match(line(ctx, '0 16320 0 16400 f< .'), /f< \. 1  ok/);
  assert.match(line(ctx, '0 16400 0 16320 f< .'), /f< \. 0  ok/);
  assert.match(line(ctx, '0 16320 0 16320 f= .'), /f= \. 1  ok/);
  assert.match(line(ctx, '0 16320 0 16400 f= .'), /f= \. 0  ok/);
  assert.match(line(ctx, '0 49088 f0< .'), /f0< \. 1  ok/);
  assert.match(line(ctx, '0 16320 f0< .'), /f0< \. 0  ok/);
  // The canonical NaN is unordered, so both comparisons are false.
  assert.match(line(ctx, '0 32704 0 16320 f< .'), /f< \. 0  ok/);
  assert.match(line(ctx, '0 32704 0 16320 f= .'), /f= \. 0  ok/);
});

test('s>f, f>s and f@/f! move whole floats', () => {
  const ctx = boot();
  assert.match(line(ctx, '3 s>f u. space u.'), /s>f u\. space u\. 16448 0 ok/);
  assert.match(line(ctx, '3 s>f f>s .'), /f>s \. 3  ok/);
  assert.match(line(ctx, '0 16320 f>s .'), /f>s \. 1  ok/, '1.5 truncates to 1');
  assert.match(line(ctx, '0 49088 f>s .'), /f>s \. -1  ok/, '-1.5 truncates to -1');

  assert.match(line(ctx, 'variable fx'), /variable fx ok/);
  assert.match(line(ctx, '0 16320 fx f!'), /fx f! ok/);
  assert.match(line(ctx, 'fx f@ u. space u.'), /fx f@ u\. space u\. 16320 0 ok/);
});

test('f. prints fixed-point decimals, scientific notation and the special values', () => {
  const ctx = boot();
  assert.match(line(ctx, '0 16320 f.'), /f\. 1\.5000  ok/);
  assert.match(line(ctx, '0 16400 f.'), /f\. 2\.2500  ok/);
  assert.match(line(ctx, '0 16128 f.'), /f\. 0\.5000  ok/);
  assert.match(line(ctx, '0 16000 f.'), /f\. 0\.2500  ok/);
  assert.match(line(ctx, '0 49088 f.'), /f\. -1\.5000  ok/);
  assert.match(line(ctx, '0 0 f.'), /f\. 0\.0000  ok/);
  assert.match(line(ctx, '0 32768 f.'), /f\. -0\.0000  ok/);
  assert.match(line(ctx, '0 18176 f.'), /f\. 3\.2768e4  ok/);
  assert.match(line(ctx, '1e10 f.'), /f\. 1\.0000e10  ok/);
  assert.match(line(ctx, '1e5 f.'), /f\. 1\.0000e5  ok/);
  assert.match(line(ctx, '-1e10 f.'), /f\. -1\.0000e10  ok/);
  assert.match(line(ctx, '65535.0 f.'), /f\. 6\.5535e4  ok/);
  assert.match(line(ctx, '9e-5 f.'), /f\. 9\.0000e-5  ok/);
  assert.match(line(ctx, '2e-38 f.'), /f\. 2\.0000e-38  ok/);
  assert.match(line(ctx, '1e-38 f.'), /f\. 0\.0000  ok/);
  // Four-digit rounding and its carry into the integer part.
  assert.match(line(ctx, '0.0002 f.'), /f\. 0\.0002  ok/);
  assert.match(line(ctx, '65368 16255 f.'), /f\. 1\.0000  ok/);
  assert.match(line(ctx, '20429 18371 f.'), /f\. 1\.0000e5  ok/);
  assert.match(line(ctx, '0 32704 f.'), /f\. nan  ok/);
  assert.match(line(ctx, '0 32640 f.'), /f\. inf  ok/);
  // Two floats on one line prove f. leaves >IN and TIB intact.
  assert.match(line(ctx, '0 16320 f. 0 16400 f.'), /1\.5000 2\.2500  ok/);
});

test('float literal tokens push two cells or compile two LIT cells', () => {
  const ctx = boot();
  assert.match(line(ctx, '1.5 u. space u.'), /1\.5 u\. space u\. 16320 0 ok/);
  assert.match(line(ctx, '2.25 u. space u.'), /2\.25 u\. space u\. 16400 0 ok/);
  assert.match(line(ctx, '1e3 u. space u.'), /1e3 u\. space u\. 17530 0 ok/);
  assert.match(line(ctx, '1.5e2 f.'), /f\. 150\.0000  ok/);
  assert.match(line(ctx, '1.5e-2 f.'), /f\. 0\.0150  ok/);
  assert.match(line(ctx, '1.23456 f.'), /f\. 1\.2346  ok/);
  assert.match(line(ctx, '12345.6789 f.'), /f\. 12345\.6787  ok/);
  assert.match(line(ctx, '0.00009 f.'), /f\. 9\.0000e-5  ok/);
  assert.match(line(ctx, '0.00009999 f.'), /f\. 9\.9990e-5  ok/);
  assert.match(line(ctx, '1.999999 f.'), /f\. 2\.0000  ok/);
  assert.match(line(ctx, '0.999999999 f.'), /f\. 1\.0000  ok/);
  assert.match(line(ctx, '0.123456789 f.'), /f\. 0\.1235  ok/);
  assert.match(line(ctx, '65536.0 u. space u.'), /65536\.0 u\. space u\. 18304 0 ok/);
  assert.match(line(ctx, '65536.0 f.'), /f\. 6\.5536e4  ok/);
  assert.match(line(ctx, '123456.0 f.'), /f\. 1\.2346e5  ok/);
  assert.match(line(ctx, '999999999.0 f.'), /f\. 1\.0000e9  ok/);
  assert.match(line(ctx, ': t1 1.5 ; t1 f.'), /t1 f\. 1\.5000  ok/);
  assert.match(line(ctx, ': t2 2.25 ; t2 f.'), /t2 f\. 2\.2500  ok/);
  // Invalid forms fall back to the ordinary word scanner.
  assert.match(line(ctx, '1.5x .'), /undefined word: 1\.5x/);
  assert.match(line(ctx, '1..5 .'), /undefined word: 1\.\.5/);
  assert.match(line(ctx, '1e .'), /undefined word: 1e/);
  assert.match(line(ctx, '1. .'), /undefined word: 1\./);
  assert.match(line(ctx, '1234567890.0 .'), /undefined word: 1234567890\.0/);
});

test('fexp and flog compute and print', () => {
  const ctx = boot();
  assert.match(line(ctx, '1.0 fexp f.'), /f\. 2\.7183  ok/);
  assert.match(line(ctx, '2.0 flog f.'), /f\. 0\.6931  ok/);
  assert.match(line(ctx, '0.0 fexp f.'), /f\. 1\.0000  ok/);
  assert.match(line(ctx, '1.0 flog f.'), /f\. 0\.0000  ok/);
  assert.match(line(ctx, '-1.0 flog f.'), /f\. nan  ok/);
  assert.match(line(ctx, '100.0 fexp f.'), /f\. inf  ok/);
});

test('fdup, fdrop, fswap and fover shuffle whole floats', () => {
  const ctx = boot();
  assert.match(line(ctx, '0 16320 fdup f+ f.'), /fdup f\+ f\. 3\.0000  ok/);
  assert.match(line(ctx, '0 16320 0 16400 fdrop f.'), /fdrop f\. 1\.5000  ok/);
  assert.match(line(ctx, '0 16320 0 16400 fswap f.'), /fswap f\. 1\.5000  ok/);
  assert.match(line(ctx, '0 16320 0 16400 fover f. f. f.'),
               /fover f\. f\. f\. 1\.5000 2\.2500 1\.5000  ok/);
});
