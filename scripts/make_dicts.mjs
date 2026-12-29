#!/usr/bin/env node
// scripts/make_dicts.mjs - build the precompiled dictionary chains.
//
// Boots the real board image in the JS simulator with the source slices, reads
// the dictionary the compiler produced, and appends it to the slice image as
// DICT chains. It writes the post-start `boot-dict` baseline and the
// `asm-dict`/`lila-dict` module deltas; each delta starts at the same post-boot
// `here` and is captured from a fresh boot. It also captures the Lila library
// heap after a fresh `!lib`, as a HEAP chain; the runtime restores that fixed
// heap only as the first line of a fresh Lila session. The boot falls back to
// the source slices when a snapshot is missing, stale or corrupt (see
// screens/flash/dict.fth).
//
// The snapshot is fixed-address by design: compiled threads hold absolute
// addresses, so it only applies to the exact kernel image it was captured from.
// The image build id is stored in the metadata and checked at load time.
//
// The board image's console is the tile screen, so the capture boot uses the
// same kernel with CONSOLE_MIRROR: that only swaps a BIOS mirror block, it does
// not move a dictionary address (asserted below). The verification boot uses
// the shipping image with no console and stops when the kernel waits for a key.
//
// Usage:
//   node scripts/make_dicts.mjs                 # writes artifacts/image/slices.bin
//   node scripts/make_dicts.mjs --out=/tmp/x.bin
//   node scripts/make_dicts.mjs --check         # build and verify, write nothing
//
// The source slices stay canonical; run this after any change to the kernel or
// to start/essentials/utilities/dict.fth and ship the .bin beside the image.
process.env.D16NANO = '1';
process.env.D16D = '1';
process.env.D16SEG = '1';

import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import { makeIncludeResolver } from './asm_source.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const OUT = path.join(ROOT, 'artifacts', 'image', 'slices.bin');
const MANIFEST = path.join(ROOT, 'artifacts', 'image', 'slices.manifest.json');
const DS_SEG = 0x1000;
const FORTH_DS_SEG = 0x6000;

function loadScript(file) {
  vm.runInThisContext(fs.readFileSync(path.join(ROOT, file), 'utf8'), { filename: file });
}
globalThis.window = globalThis.window || {};
loadScript('js/deep16_assembler.js');
loadScript('js/deep16_linker.js');
loadScript('js/deep16_simulator.js');
loadScript('js/deep16_d16d_image.js');
const Deep16D16DImage = vm.runInThisContext('Deep16D16DImage');
globalThis.Deep16Simulator = vm.runInThisContext('Deep16Simulator');

const { buildImage } = await import('./make_image.mjs');
const { buildForthExe } = await import('./forth_exe.mjs');
const { buildSlices, SCREEN_BASE } = await import('./make_slices.mjs');
const { buildIfContentFiles, writeIfContent, IF_CONTENT_DIR, fileAttribute } = await import('./make_if_content.mjs');
const { buildIfImage } = await import('./make_if_image.mjs');

const MAGIC = 0xD1C7;
const VERSION = 1;
const FLAGS = 0b11;              // init_xt present, and adopt it into snapshot-init

// The two wrapping 16-bit sums the kernel's `dict-sum` computes.
function sums(words, from, to) {
  let s1 = 0;
  let s2 = 0;
  for (let i = from; i < to; i++) {
    s1 = (s1 + (words[i] & 0xffff)) & 0xffff;
    s2 = (s2 + s1) & 0xffff;
  }
  return [s1, s2];
}

function machine(boot, slices, ifImage = null) {
  const sim = new globalThis.Deep16Simulator();
  Deep16D16DImage.scatterD16SEG(boot.words, {
    bdos: boot.bdos, sys: boot.sys, bios: boot.bios, memory: sim.memory,
    headerRanges: boot.headerRanges, dictFree: boot.dictFree,
  });
  sim.spiFlash.mem.set(slices.bytes, SCREEN_BASE);
  if (ifImage) sim.spiFlash.mem.set(ifImage, 0x0E0000);
  sim.d16nano = true;
  sim.segmentRegisters.CS = 0xffff;
  sim.running = true;
  return sim;
}

function copyForthExe(sim, forth) {
  for (const chunk of forth.chunks) {
    const base = (chunk.segment << 4) + (chunk.offset ?? 0);
    for (let i = 0; i < chunk.words.length; i++) {
      sim.memory[base + i] = chunk.words[i] & 0xffff;
    }
  }
}

// Start FORTH.EXE the way shell sh_call_app does, without going through IF:
// used by capture boots that keep the full BF content slices in flash.
function enterForth(sim, forth) {
  copyForthExe(sim, forth);
  sim.segmentRegisters.CS = 0x5000;
  sim.segmentRegisters.DS = 0x1000;
  sim.segmentRegisters.SS = 0x2000;
  sim.segmentRegisters.ES = 0xf000;
  sim.registers[13] = 0xf000;
  sim.registers[10] = 0x9000;
  sim.registers[11] = 0x0000;
  sim.registers[15] = 0x0100;
  sim.psw = 0;
  sim.delaySlotActive = false;
  sim.branchTaken = false;
  sim.delayedToShadow = false;
  sim.running = true;
}

// Boot the mirrored board image, enter FORTH.EXE and drive the Forth console.
function bootConsole(boot, slices, forth, sym) {
  const sim = machine(boot, slices);
  let out = '';
  let steps = 0;
  const drain = () => {
    if (sim.uartTx.length) out += String.fromCharCode(...sim.uartTxTake());
  };
  const pump = (cap, done) => {
    for (let i = 0; i < cap && !done(); i++) {
      sim.step();
      steps++;
      drain();
    }
    return done();
  };
  if (!pump(80_000_000, () => out.endsWith('shell> '))) {
    throw new Error('the board image did not reach the shell prompt');
  }
  const from = out.length;
  enterForth(sim, forth);
  if (!pump(400_000_000, () => out.slice(from).endsWith('\n> '))) {
    throw new Error('the shell did not enter Forth');
  }
  const type = (text, cap = 60_000_000) => {
    const from = out.length;
    for (const ch of `${text}\n`) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    pump(cap, () => out.slice(from).includes('\r\n> '));
    return out.slice(from);
  };
  const send = (text, cap, until) => {
    const from = out.length;
    for (const ch of `${text}\n`) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    pump(cap, () => until(out.slice(from)));
    return out.slice(from);
  };
  const number = (text) => {
    const body = type(text);
    const m = body.match(/(-?\d+)\s+ok/);
    if (!m) throw new Error(`no number from ${JSON.stringify(text)}: ${JSON.stringify(body)}`);
    return Number(m[1]);
  };
  return {
    ds: (addr) => sim.memory[(FORTH_DS_SEG << 4) + addr],
    number,
    type,
    send,
    out: () => out,
    steps: () => steps,
    sim,
    sym,
  };
}

// Boot shell -> FORTH.EXE through the real IF volume and stop at the prompt.
function bootSilent(boot, slices, ifImage) {
  const sim = machine(boot, slices, ifImage);
  let out = '';
  let steps = 0;
  const drain = () => {
    if (sim.uartTx.length) out += String.fromCharCode(...sim.uartTxTake());
  };
  const pump = (cap, done) => {
    for (let i = 0; i < cap && !done(); i++) {
      sim.step();
      steps++;
      drain();
    }
    return done();
  };
  if (!pump(80_000_000, () => out.endsWith('shell> '))) {
    throw new Error('the image did not reach the shell prompt');
  }
  const from = out.length;
  for (const ch of 'forth\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  if (!pump(400_000_000, () => out.slice(from).endsWith('\n> '))) {
    throw new Error('the image did not settle at the Forth prompt');
  }
  return {
    ds: (addr) => sim.memory[(FORTH_DS_SEG << 4) + addr],
    steps: () => steps,
  };
}

async function main() {
  const check = process.argv.includes('--check');
  const outArg = process.argv.find((a) => a.startsWith('--out='));
  const outPath = outArg ? path.resolve(outArg.slice(6)) : OUT;
  const manifestPath = outArg ? outPath.replace(/\.bin$/, '.manifest.json') : MANIFEST;

  // The shipping boot image and FORTH.EXE. The capture boot uses the same
  // boot image with the BIOS UART mirror; FORTH.EXE is identical for both.
  const img = buildImage();
  const mirror = buildImage({ mirror: true });
  const forth = buildForthExe();
  const sym = forth.symbols;
  if ((mirror.bios?.symbols?.bios_text_attr ?? 0x30) !== 0x30 ||
      (mirror.bios?.words?.[0x30] ?? 0x8000) !== (img.bios?.words?.[0x30] ?? 0x8000)) {
    throw new Error('the mirror changed the BIOS text attribute cell');
  }

  const includePole = process.argv.includes('--with-pole');
  const contentSource = buildSlices({ includePole, startMode: 1, content: true });
  const ifImage = (heap) => {
    const files = buildIfContentFiles(contentSource.content, heap);
    return buildIfImage({
      files: Object.entries(files).map(([name, data]) => ({
        name, data, attr: fileAttribute(name),
      })),
    });
  };
  // The capture runs keep the BF content slices and start FORTH.EXE
  // directly, so the Lila prelude can still be found by slice name.
  const base = buildSlices({ includePole, startMode: 0 });
  const booted = bootConsole(mirror, base, forth, sym);
  // `dict-base` is the start.fth constant (after slice-buf), not the kernel's
  // dict_base_var; the loader compares the metadata with the Forth constant.
  const dictBase = booted.number('dict-base .');
  const limit = booted.ds(sym.dict_limit_var);
  const here = booted.ds(sym.dp_var);
  const start = booted.number('snapshot-base @ .');
  const initXt = booted.number('snapshot-init @ .');
  const headCell = booted.ds(sym.current);
  const headValue = booted.ds(headCell);
  const build = ((booted.ds(sym.image_build_id + 1) << 16) |
                 booted.ds(sym.image_build_id)) >>> 0;
  if (build !== parseInt(forth.build.slice(0, 8), 16)) {
    throw new Error(`simulated build 0x${build.toString(16)} does not match FORTH.EXE ${forth.build}`);
  }

  if (!(start < here && here <= limit)) {
    throw new Error(`bad snapshot range 0x${start.toString(16)}..0x${here.toString(16)}`);
  }
  if (!(headValue >= start && headValue < here)) {
    throw new Error(`wordlist head 0x${headValue.toString(16)} is outside the snapshot`);
  }
  if (initXt !== 0 && !(initXt >= dictBase && initXt < here)) {
    throw new Error(`init xt 0x${initXt.toString(16)} is outside the dictionary`);
  }

  // Capture one profile from a booted machine: the words [from, to), the
  // wordlist head before and after, and the two guards. The deltas start at
  // the same post-boot `here` as the baseline, but each is captured from a
  // fresh boot because an earlier module would move it.
  const capture = (run, name, from, to, flags, initXt = 0) => {
    if (!(from < to && to <= limit)) {
      throw new Error(`${name}: bad range 0x${from.toString(16)}..0x${to.toString(16)}`);
    }
    const words = new Uint16Array(to - from);
    for (let i = 0; i < words.length; i++) words[i] = run.ds(from + i);
    const runHeadCell = run.ds(sym.current);
    const runHeadValue = run.ds(runHeadCell);
    if (!(runHeadValue >= from && runHeadValue < to)) {
      throw new Error(`${name}: wordlist head 0x${runHeadValue.toString(16)} ` +
                      `is outside 0x${from.toString(16)}..0x${to.toString(16)}`);
    }
    let priorHead = run.ds(runHeadValue);
    for (let guard = 0; priorHead >= from && guard < 100000; guard++) {
      priorHead = run.ds(priorHead);
    }
    if (priorHead >= from) {
      throw new Error(`${name}: the wordlist chain does not leave the snapshot`);
    }
    if ((flags & 1) && (initXt === 0 || initXt < dictBase || initXt >= to)) {
      throw new Error(`${name}: init xt 0x${initXt.toString(16)} is outside the dictionary`);
    }
    const [s1, s2] = sums(words, 0, words.length);
    const meta = new Array(18).fill(0);
    meta[0] = MAGIC;
    meta[1] = VERSION;
    meta[2] = 0;                   // append
    meta[3] = flags;
    meta[4] = dictBase;
    meta[5] = from;
    meta[6] = to;
    meta[7] = words.length;
    meta[8] = priorHead;
    meta[9] = runHeadCell;
    meta[10] = runHeadValue;
    meta[11] = build & 0xffff;
    meta[12] = (build >>> 16) & 0xffff;
    meta[13] = limit;
    meta[14] = initXt;
    meta[15] = s1;
    meta[16] = s2;
    meta[17] = sums(meta, 0, 17)[1];   // metadata guard over cells 0..16
    return { name, meta, data: words, from, to, headValue: runHeadValue, priorHead };
  };

  const baseline = capture(booted, 'boot-dict', start, here, FLAGS, initXt);

  // start-mode 1 loads utilities + dev + sd-expansion (the util-dict source
  // fallback). The delta runs from the post-base here to the post-util here.
  const utilBooted = bootConsole(mirror,
    buildSlices({ includePole, startMode: 1 }), forth, sym);
  const utilHere = utilBooted.ds(sym.dp_var);
  if (!(here < utilHere)) {
    throw new Error(`bad util range 0x${here.toString(16)}..` +
                    `0x${utilHere.toString(16)}`);
  }
  const util = capture(utilBooted, 'util-dict', here, utilHere, 0, 0);

  // Asm is a small delta on top of util-dict, not on the bare base.
  const asmBooted = bootConsole(mirror,
    buildSlices({ includePole, startMode: 2 }), forth, sym);
  const asmEnd = asmBooted.ds(sym.dp_var);
  const asm = capture(asmBooted, 'asm-dict', utilHere, asmEnd, 0, 0);

  // Lila needs a fresh boot without utilities: its start must be the same
  // post-boot `here` as the base. The delta also runs h-init after the restore;
  // the heap itself lives in PSRAM and is not part of the dictionary snapshot.
  const lilaBooted = bootConsole(mirror, base, forth, sym);
  const lilaStart = lilaBooted.ds(sym.dp_var);
  if (lilaStart !== here) {
    throw new Error(`the Lila boot starts at 0x${lilaStart.toString(16)}, ` +
                    `not the baseline 0x${here.toString(16)}`);
  }
  lilaBooted.type('s" lila" need', 300_000_000);
  const lilaEnd = lilaBooted.ds(sym.dp_var);
  const lilaInit = lilaBooted.number("' h-init .");
  const lila = capture(lilaBooted, 'lila-dict', lilaStart, lilaEnd, 1, lilaInit);

  // The Lila library heap: start a fresh session, record its baseline, then
  // start another fresh session and run !lib.  The whole heap is captured so
  // the precompiled library is a fixed-address restore; the fresh-session
  // guard in l-cmd-lib decides whether it may be used.
  const varAddr = {};
  for (const w of ['l-hp', 'l-hused', 'l-hf', 'l-gcfloor', 'l-gc?', 'l-symblk',
                   'l-varsblk', 'l-src', 'l-code', 'l-nsym', 'l-sym-n', 'l-basehp']) {
    // u. so an address above 0x7FFF is not printed as a negative number.
    varAddr[w] = lilaBooted.number(`${w} u.`);
  }
  const heapVersion = lilaBooted.number('l-heap-version .');
  const lilaOut = lilaBooted.send('lila', 20_000_000, (s) => s.includes('Lila ready.'));
  if (process.env.DICT_DEBUG) console.error('lila start:', JSON.stringify(lilaOut.slice(-200)));
  lilaBooted.send('!quit', 20_000_000, (s) => s.includes('Lila ended.') && s.endsWith('\r\n> '));
  const baseHp = lilaBooted.ds(varAddr['l-hp']);
  const baseBase = lilaBooted.ds(varAddr['l-basehp']);
  if (baseHp !== baseBase) {
    throw new Error(`the fresh Lila session starts at 0x${baseHp.toString(16)}, ` +
                    `but l-basehp says 0x${baseBase.toString(16)}`);
  }
  const lilaStart2 = lilaBooted.send('lila', 20_000_000, (s) => s.includes('Lila ready.'));
  if (process.env.DICT_DEBUG) console.error('lila2:', JSON.stringify(lilaStart2.slice(-200)));
  const lilaLibOut = lilaBooted.send('!lib', 900_000_000, (s) => s.includes('library loaded'));
  if (process.env.DICT_DEBUG) console.error('lib:', JSON.stringify(lilaLibOut.slice(-300)));
  // Capture the heap while the session still owns its program buffer; the
  // fast path starts from a session that has that block allocated.
  const heapEnd = lilaBooted.ds(varAddr['l-hp']);
  const heapHused = lilaBooted.ds(varAddr['l-hused']);
  const heapHf = lilaBooted.ds(varAddr['l-hf']);
  const heapGcfloor = lilaBooted.ds(varAddr['l-gcfloor']);
  const heapGc = lilaBooted.ds(varAddr['l-gc?']);
  const heapSym = lilaBooted.ds(varAddr['l-symblk']);
  const heapVars = lilaBooted.ds(varAddr['l-varsblk']);
  const heapSrc = lilaBooted.ds(varAddr['l-src']);
  const heapCode = lilaBooted.ds(varAddr['l-code']);
  const heapNsym = lilaBooted.ds(varAddr['l-nsym']);
  const lensAddr = varAddr['l-sym-n'];
  const heapLens = new Uint16Array(128);
  for (let i = 0; i < heapLens.length; i++) heapLens[i] = lilaBooted.ds(lensAddr + i) & 0xffff;
  if (!(baseHp < heapEnd && heapEnd <= 0xFFF8)) {
    throw new Error(`bad Lila heap range 0x${baseHp.toString(16)}..0x${heapEnd.toString(16)}`);
  }
  const heapData = new Uint16Array(heapEnd);
  const heapBase = 0xB000 << 4;
  for (let i = 0; i < heapData.length; i++) heapData[i] = lilaBooted.sim.memory[heapBase + i] & 0xffff;
  lilaBooted.send('!quit', 30_000_000, (s) => s.includes('Lila ended.') && s.endsWith('\r\n> '));
  const heapMeta = new Array(18).fill(0);
  heapMeta[0] = 0xD1C8;
  heapMeta[1] = heapVersion;
  heapMeta[2] = 0;                 // flags
  heapMeta[3] = heapNsym;       // global name count
  heapMeta[4] = 0xB000;            // heap segment
  heapMeta[5] = baseHp;            // fresh-session baseline
  heapMeta[6] = heapEnd;
  heapMeta[7] = heapData.length;
  heapMeta[8] = heapHused;
  heapMeta[9] = heapHf;
  heapMeta[10] = heapGcfloor;
  heapMeta[11] = heapGc;
  heapMeta[12] = heapSym;
  heapMeta[13] = heapVars;
  heapMeta[14] = heapSrc;
  heapMeta[15] = heapCode;
  heapMeta[16] = build & 0xffff;
  heapMeta[17] = (build >>> 16) & 0xffff;
  const libheap = { meta: heapMeta, data: heapData, lens: heapLens };

  const profiles = [baseline, util, asm, lila];
  // The capture builds keep the content slices so the profiles can compile
  // utilities/lila from BF. The shipping image carries only the boot layer;
  // the content and the Lila heap snapshot (LILA.HEP) live on IF.
  const contentBuild = buildSlices({ includePole, dicts: profiles, libheap });
  // The shipping BF image leaves its free tail slots erased for user-created
  // BF files. The Lila heap fallback lives on IF as LILA.HEP, so the BF copy
  // is content-build-only and its 12 slots stay free in the 64-slot pool.
  const final = buildSlices({ includePole, dicts: profiles, content: false,
                              padSlices: true });
  const finalBase = buildSlices({ includePole, startMode: 0, dicts: profiles,
                                  content: false });

  // Self-check: the generated slice words must carry the metadata and data
  // verbatim, or the loader's guard would reject a snapshot we just made.
  {
    const { SLICE_WORDS } = await import('./make_slices.mjs');
    for (const p of profiles) {
      const pEntry = final.manifest.dicts.find((d) => d.name === p.name);
      if (!pEntry) throw new Error(`the manifest has no ${p.name} chain`);
      const base = pEntry.first * SLICE_WORDS;
      const got = [];
      for (let i = 0; i < 18; i++) got.push(final.words[base + 8 + i]);
      let at = 0;
      let n = Math.min(2040 - 18, p.data.length);
      for (let j = 0; j < n; j++) got.push(final.words[base + 8 + 18 + j]);
      at = n;
      for (let s = 1; at < p.data.length; s++) {
        const b = (pEntry.first + s) * SLICE_WORDS;
        const k = Math.min(2040, p.data.length - at);
        for (let j = 0; j < k; j++) got.push(final.words[b + 8 + j]);
        at += k;
      }
      for (let i = 0; i < 18; i++) {
        if (got[i] !== p.meta[i]) throw new Error(`${p.name}: slice meta ${i} differs`);
      }
      for (let i = 0; i < p.data.length; i++) {
        if (got[18 + i] !== p.data[i]) throw new Error(`${p.name}: slice data ${i} differs`);
      }
      const [q1, q2] = sums(got, 18, 18 + p.data.length);
      if (q1 !== p.meta[15] || q2 !== p.meta[16]) {
        throw new Error(`${p.name}: slice data checksum differs`);
      }
    }
  }

  // Verification: both boots reach the Forth prompt through the shell; the
  // snapshot one must be much faster and end with the same dictionary state.
  // Build the final IF image first so both runs see the same sources/apps.
  const finalIfFiles = buildIfContentFiles(contentBuild.content, libheap);
  const finalIf = buildIfImage({
    files: Object.entries(finalIfFiles).map(([name, data]) => ({
      name, data, attr: fileAttribute(name),
    })),
  });
  const sourceBase = buildSlices({ includePole, startMode: 0, content: false });
  const sourceRun = bootSilent(mirror, sourceBase, finalIf.image);
  const snapRun = bootSilent(mirror, finalBase, finalIf.image);
  for (const [what, run] of [['source', sourceRun], ['snapshot', snapRun]]) {
    if (run.ds(sym.dp_var) !== here) {
      throw new Error(`the ${what} boot ended at 0x${run.ds(sym.dp_var).toString(16)}`);
    }
    if (run.ds(headCell) !== headValue) {
      throw new Error(`the ${what} boot published the wrong wordlist head`);
    }
    const bad = [];
    for (let i = 0; i < baseline.data.length; i++) {
      if (run.ds(start + i) !== baseline.data[i]) {
        bad.push([start + i, run.ds(start + i), baseline.data[i]]);
      }
    }
    if (bad.length) {
      throw new Error(`the ${what} dictionary differs at ` +
        bad.slice(0, 8).map(([a, g, w]) => `0x${a.toString(16)}(0x${g.toString(16)}!=0x${w.toString(16)})`).join(' ') +
        ` (${bad.length} cells)`);
    }
  }
  if (process.env.DICT_DEBUG) console.error({ source: sourceRun.steps(), snapshot: snapRun.steps() });
  if (snapRun.steps() >= sourceRun.steps() && !process.env.DICT_DEBUG) {
    throw new Error('the snapshot boot is no faster than the source boot');
  }

  const bootEntry = final.manifest.dicts.find((d) => d.name === 'boot-dict');
  const report = {
    image_build: img.build,
    forth_build: forth.build,
    build,
    dict_base: dictBase,
    start,
    end: here,
    head_value: headValue,
    words: baseline.data.length,
    name: 'boot-dict',
    first: bootEntry.first,
    count: bootEntry.count,
    limit,
    free_after: limit - here,
    source_steps: sourceRun.steps(),
    snapshot_steps: snapRun.steps(),
    deltas: profiles.slice(1).map((p) => {
      const e = final.manifest.dicts.find((d) => d.name === p.name);
      return {
        name: p.name,
        first: e.first,
        count: e.count,
        words: p.data.length,
        start: p.from,
        end: p.to,
        init: p.meta[14],
      };
    }),
    libheap: {
      ...contentBuild.manifest.objects['lila-heap'],
      start: baseHp,
      end: heapEnd,
    },
  };

  // The shipping BF image omits the content slices (they live on IF), but the
  // manifest keeps their metadata so the chess/UI tests can name them.
  const contentObjects = {};
  for (const [name, o] of Object.entries(contentBuild.manifest.objects)) {
    if (!final.manifest.objects[name] && name !== 'lila-heap') contentObjects[name] = o;
  }
  final.manifest.objects = { ...final.manifest.objects, ...contentObjects };

  if (!check) {
    fs.mkdirSync(path.dirname(outPath), { recursive: true });
    fs.writeFileSync(outPath, final.bytes);
    fs.writeFileSync(manifestPath,
                     JSON.stringify({ ...final.manifest, snapshot: report }, null, 2) + '\n');
    console.log(`  ${path.relative(ROOT, outPath)}  ${final.bytes.length} bytes, ` +
                `${final.manifest.slices} slices`);
    console.log(`  snapshot ${report.name}: ${report.words} words, ${bootEntry.count} slices, ` +
                `0x${start.toString(16)}..0x${here.toString(16)}, build ${forth.build}`);
    for (const d of report.deltas) {
      console.log(`  delta ${d.name}: ${d.words} words, ${d.count} slices, ` +
                  `0x${d.start.toString(16)}..0x${d.end.toString(16)}`);
    }
    console.log(`  boot steps: source ${report.source_steps}, ` +
                `snapshot ${report.snapshot_steps}`);

    // Phase 4 content: the sources, apps, samples, Lila heap and CHESSUI.BIN
    // are written as FAT files for the IF volume. The BF image carries only
    // the boot layer and dict chains.
    writeIfContent(IF_CONTENT_DIR, finalIfFiles);
    const ifPath = path.join(ROOT, 'artifacts', 'image', 'if.bin');
    fs.writeFileSync(ifPath, finalIf.image);
    console.log(`  ${path.relative(ROOT, ifPath)}  ${finalIf.image.length} bytes, ` +
                `${finalIf.files} file(s), ${finalIf.clusters} clusters`);
  }
  return report;
}

await main();
