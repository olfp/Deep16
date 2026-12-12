#!/usr/bin/env node
// Run CHESS.F on DeepForth and record what the engine does.
//
//   python3 research/chess/prep_chess.py CHESS.F chess-deep.fth
//   node research/chess/probe.mjs chess-deep.fth > evidence.txt
//
// Boots the console image from tests/dict-harness.js, loads the preprocessed
// source a line at a time, then plays: the start position, a computer move at
// level 2, a short self-play game, and three positions that exercise the rules
// FCP got wrong (castling, en passant, promotion).
//
// The console takes one line per `type`, so every block is sent line by line;
// sending a multi-line string would queue the rest and shift every result.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..', '..');
const { bootConsole, source } = await import(path.join(ROOT, 'tests', 'dict-harness.js'));

const file = process.argv[2];
if (!file) {
  console.error('usage: node research/chess/probe.mjs <preprocessed.fth>');
  process.exit(2);
}

const text = fs.readFileSync(file, 'utf8');
const ctx = bootConsole(source.bytes);

const log = (...a) => console.log(...a);
const section = (name) => log(`\n########## ${name} ##########`);

const type = (cmd, cap = 600_000_000) => {
  try { return ctx.type(cmd, cap); } catch (e) { return `THREW: ${e.message}`; }
};

function block(src) {
  let out = '';
  for (const line of src.split('\n')) {
    if (!line.trim()) continue;
    const r = type(line);
    if (/ Err\r?\n|uncaught exception|undefined word|stack underflow/i.test(r)) {
      out += `<<FAILED on ${JSON.stringify(line)}>> ${r.slice(0, 200)}\n`;
      return out;
    }
    out += r;
  }
  return out;
}

for (const line of text.split('\n')) {
  if (!line.trim()) continue;
  const out = type(line, 60_000_000);
  if (/ Err\r?\n|uncaught exception|undefined word|stack underflow/i.test(out)) {
    log(`LOAD FAILED at ${JSON.stringify(line)}\n${out.slice(0, 400)}`);
    process.exit(1);
  }
}

// --- helpers built on the program's own words ------------------------------
// No name may start with `(`: DeepForth reads that as a comment.
block(`hex
: clear-bd 8 0 do 8 0 do 0 bp i 10 * + j + 22 + c! loop loop ;
: empty-pos 0 level ! bp0 bpv ! bp c0 87 fill clear-bd
  0 ep c! 0 advance c! 0 inpassing c! 0 pawnmove c! 0 check c! 0 endf ! ;
: play-move ( from to promo -- f ) personmove ! bestm ! startingm !
  ['] legal is tmove 0 #legal ! startingm c@ starting c! ?piecemove
  #legal @ dup if bp1 bp0 c0 cmove changecolor then ;
: gen-count 1 played +! ;
: gen-moves 0 played ! ['] gen-count is tmove allmoves played @ ;
: start-pos 0 level ! bp0 bpv ! bp c0 87 fill
  -7879 alfa ! -7879 beta ! -7879 eval-addr ! -7879 highest !
  -7879 cutoff ! -7879 valuew ! -7879 valueb ! -7879 played !
  4 2 3 6 5 3 2 4 8 0 do bp 22 + i + c! loop
  bp 32 + 8 01 fill bp 42 + 8 00 fill bp 52 + 8 00 fill
  bp 62 + 8 00 fill bp 72 + 8 00 fill bp 82 + 8 81 fill
  84 82 83 86 85 83 82 84 8 0 do bp 92 + i + c! loop
  1 castlew c! 1 castleb c! 1 wlcastle? c! 1 blcastle? c! 0 ep c! 0 advance c!
  80 start c! 96 kingw c! 26 kingb c! 0 move# ! 0 endf ! 0 check c!
  9c0 valuew ! 9c0 valueb ! ;
decimal`);

section('dictionary');
log(type('unused . here .').trim());

section('start position');
type('start-pos');
log(type('.board').trim());
log(`evalboard -> ${type('evalboard .').trim()}`);
log(`generated moves -> ${type('gen-moves .').trim()}`);
log(`in check -> ${type('?check check c@ .').trim()}`);

section('computer move, level 2');
const t0 = Date.now();
const move = type('2 playlevel ! 1 selected ! 0 #legal ! compmove');
const ms = Date.now() - t0;
const picked = move.match(/[A-Ha-h][1-8]-[A-Ha-h][1-8]/g);
log(`move: ${picked ? picked[picked.length - 1] : '(none)'}`);
log(type('.board').trim());
log(`[${ms} ms, ${ctx.steps().toLocaleString('en-US')} simulator steps]`);

section('self-play, level 2');
for (let i = 0; i < 4; i++) {
  const start = Date.now();
  const out = type('1 selected ! 0 #legal ! compmove');
  const mv = out.match(/[A-Ha-h][1-8]-[A-Ha-h][1-8]/g);
  log(`ply ${i + 2}: ${mv ? mv[mv.length - 1] : '(none)'}  [${Date.now() - start} ms]`);
}
log(type('.board').trim());

section('castling');
block(`hex
empty-pos
86 96 b! 84 99 b! 06 26 b!
80 start c! 1 castlew c! 1 castleb c! 1 wlcastle? c! 1 blcastle? c!
96 kingw c! 26 kingb c! 9c0 valuew ! 9c0 valueb ! 0 check c!
decimal`);
log(type('.board').trim());
log(`e1-g1 legal -> ${type('hex 96 98 0 play-move . decimal').trim()}`);
log(type('.board').trim());

section('en passant');
block(`hex
empty-pos
81 56 b! 01 55 b! 06 26 b! 86 96 b!
5 ep c! 80 start c! 0 castlew c! 0 castleb c! 0 wlcastle? c! 0 blcastle? c!
96 kingw c! 26 kingb c! 0 check c!
decimal`);
log(type('.board').trim());
log(`e5-d6 legal -> ${type('hex 56 45 0 play-move . decimal').trim()}`);
log(type('.board').trim());

section('promotion');
block(`hex
empty-pos
81 32 b! 06 29 b! 86 96 b!
80 start c! 0 castlew c! 0 castleb c! 0 wlcastle? c! 0 blcastle? c!
96 kingw c! 29 kingb c! 0 check c!
decimal`);
log(`a7-a8=Q legal -> ${type('hex 32 22 5 play-move . decimal').trim()}`);
log(type('.board').trim());
