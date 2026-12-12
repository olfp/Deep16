#!/usr/bin/env node
// Run the FCP 1.4 compatibility evidence suite on DeepForth.
//
//   node research/fcp/prep_fcp.py ... (print usage)
//   node research/fcp/probe.mjs /tmp/fcp-deep.fth > evidence.txt
//
// Boots the D16nano/PSRAM image from tests/dict-harness.js, loads the
// preprocessed source one console line at a time, then exercises the parts of
// FCP that the 16-bit cell breaks.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..', '..');
const { bootConsole, source } = await import(path.join(ROOT, 'tests', 'dict-harness.js'));

const file = process.argv[2];
if (!file) {
  console.error('usage: node research/fcp/probe.mjs <preprocessed.fth>');
  process.exit(2);
}
const text = fs.readFileSync(file, 'utf8');

const log = (...args) => console.log(...args);

// One boot and one loaded dictionary per scenario: a halting search must not
// poison the next test, and FCP keeps a lot of state between commands.
function consoleBoot() {
  const ctx = bootConsole(source.bytes);
  const type = (cmd, cap = 60_000_000) => {
    try { return ctx.type(cmd, cap); } catch (e) { return `THREW: ${e.message}`; }
  };
  return { ctx, type };
}

function boot() {
  const ctx = bootConsole(source.bytes);
  const type = (cmd, cap = 60_000_000) => {
    try { return ctx.type(cmd, cap); } catch (e) { return `THREW: ${e.message}`; }
  };
  for (const line of text.split('\n')) {
    if (!line.trim()) continue;
    const out = type(line, 60_000_000);
    if (/ Err\r?\n|uncaught exception|undefined word|stack underflow/i.test(out)) {
      throw new Error(`load failed at ${JSON.stringify(line)}: ${out.slice(0, 300)}`);
    }
  }
  let buffer = '';
  const drain = () => {
    if (ctx.sim.uartTx.length) buffer += String.fromCharCode(...ctx.sim.uartTxTake());
  };
  // Step by hand so a HALT or a flood ends the wait instead of burning a
  // multi-second cap at the prompt.
  const run = (cmd, cap = 5_000_000, stop = () => false) => {
    const from = buffer.length;
    for (const ch of `${cmd}\n`) ctx.sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    let steps = 0;
    while (steps < cap && ctx.sim.running) {
      ctx.sim.step();
      steps++;
      drain();
      const out = buffer.slice(from);
      if (out.includes('\r\n> ') || stop(out)) break;
    }
    return { out: buffer.slice(from), steps, halted: !ctx.sim.running, depth: buffer.length - from };
  };
  return { run };
}

function section(name) {
  log(`\n########## ${name} ##########`);
}

function commands(booted, cmds) {
  for (const cmd of cmds) {
    const r = booted.run(cmd);
    log(`> ${cmd}`);
    log(r.out.trim());
    log('');
    if (r.halted) break;
  }
}

// Baseline dictionary and the loaded footprint, in separate boots.
{
  section('dictionary');
  const plain = consoleBoot();
  for (const cmd of ['unused .']) {
    log(`> ${cmd}\n${plain.type(cmd).trim()}\n`);
  }
  const b = boot();
  for (const cmd of ['here . unused .']) {
    const r = b.run(cmd);
    log(`> ${cmd}\n${r.out.trim()}\n`);
  }
}

{
  const b = boot();
  section('castling');
  commands(b, [
    'newgame',
    'inmv e2e4 makemove drop',
    'inmv e7e5 makemove drop',
    'inmv g1f3 makemove drop',
    'inmv b8c6 makemove drop',
    'inmv f1c4 makemove drop',
    'inmv g8f6 makemove drop',
    'inmv e1g1 .',
    'inmv e1g1 makemove .board .',
  ]);
}

{
  const b = boot();
  section('en passant');
  commands(b, [
    'newgame',
    'inmv e2e4 makemove drop',
    'inmv a7a6 makemove drop',
    'inmv e4e5 makemove drop',
    'inmv d7d5 makemove drop',
    'ep .',
    'inmv e5d6 .',
    '.board',
  ]);
}

{
  const b = boot();
  section('promotion');
  commands(b, [
    'epd 7k/P7/8/8/8/8/8/4K3 w',
    '.board',
    'inmv a7a8q .',
    'inmv a7a8q makemove .board .',
  ]);
}

{
  const b = boot();
  section('search depth 1');
  const r = b.run('newgame 1 sd go', 100_000_000);
  log(`> newgame 1 sd go  [steps=${r.steps} halted=${r.halted}]`);
  log(r.out.trim());
}

{
  const b = boot();
  section('search depth 2');
  const r = b.run('newgame 2 sd go', 20_000_000);
  log(`> newgame 2 sd go  [steps=${r.steps} halted=${r.halted}]`);
  log(r.out.trim().split('\n').slice(0, 16).join('\n'));
}

{
  const b = boot();
  section('search depth 2, direct');
  const r = b.run('newgame prepsearch 2 to _depth 0 to nodes matescore dup _search . .',
    5_000_000, out => (out.match(/illegal piece on square/g) || []).length > 5);
  const bad = (r.out.match(/illegal piece on square/g) || []).length;
  log(`> newgame prepsearch 2 to _depth 0 to nodes matescore dup _search . .`);
  log(`[steps=${r.steps} halted=${r.halted} illegal-piece messages=${bad}]`);
  log(r.out.trim().split('\n').slice(0, 14).join('\n'));
}
