#!/usr/bin/env python3
"""Turn CHESS.F (Ultra Technology's ANS Forth chess) into a file DeepForth can load.

Three changes, all mechanical:

  * lower-case words for DeepForth's case-sensitive dictionary, leaving
    `." ... "` text and CHAR/[CHAR] operands alone;
  * a prelude for the words the program expects and DeepForth lacks
    (noop, on, off, at-xy, scroll, expect);
  * `(eval)` and `(attacktest)` renamed, because DeepForth treats any
    token starting with `(` as a comment, so those two words were silently
    never called.

DEFER, IS and [IS] come from `forth/start.fth`, so the source's own
`defer`/`is` lines are left alone.

Usage:
    python3 research/chess/prep_chess.py CHESS.F chess-deep.fth

CHESS.F ships in http://www.ultratechnology.com/chess.zip (24,986 bytes,
CRLF line endings); the SHA-256 is checked so a different copy cannot
silently take a different rewrite path.
"""

import argparse
import hashlib
import pathlib
import re
import sys

CHESS_SHA256 = '048da228e6843674fa761ab68b39845d04677d56247794d20cf4c446a48634d4'

PRELUDE = '''decimal
: noop ;
: on -1 swap ! ;
: off 0 swap ! ;
: at-xy ( x y -- ) 2drop ;
: scroll ;
variable e-adr  variable e-cnt  variable e-max
: expect ( addr n -- ) e-max ! e-adr ! 0 e-cnt !
  begin key dup 13 <> while
    e-cnt @ e-max @ < if e-adr @ 1+ e-cnt @ + c! 1 e-cnt +! else drop then
  repeat drop e-cnt @ e-adr c! ;
'''


def lower_words(text):
    """Lower-case Forth words; keep CHAR operands and ." strings verbatim."""
    out = []
    i, n = 0, len(text)
    while i < n:
        ch = text[i]
        if ch == '\\\\':
            j = text.find('\n', i)
            j = n if j == -1 else j
            out.append(text[i:j].lower())
            i = j
            continue
        if ch in ' \t\n':
            out.append(ch)
            i += 1
            continue
        if ch == '"' and ''.join(out[-3:]).rstrip().endswith('.'):
            j = text.find('"', i + 1)
            j = n if j == -1 else j + 1
            out.append(text[i:j])
            i = j
            continue
        j = i
        while j < n and text[j] not in ' \t\n':
            j += 1
        token = text[i:j].lower()
        out.append(token)
        i = j
        if token in ('char', '[char]'):
            while i < n and text[i] in ' \t':
                out.append(text[i])
                i += 1
            if i < n:
                out.append(text[i])
                i += 1
    return ''.join(out)


# Words whose names start with `(`.  DeepForth's `(` is a comment word that
# looks at the character, not the dictionary, so `(eval)` never runs: the
# interpreter skips to the closing paren.  Rename them in the source.
RENAMES = {
    '(eval)': 'eval-addr',
    '(attacktest)': 'attacktest-word',
}


def rename_paren_words(text):
    for old, new in RENAMES.items():
        text = re.sub(r'(?<![\w-])' + re.escape(old) + r'(?![\w-])', new, text)
    return text


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('input', type=pathlib.Path)
    parser.add_argument('output', type=pathlib.Path)
    args = parser.parse_args()

    raw = args.input.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    if CHESS_SHA256 and digest != CHESS_SHA256:
        sys.exit(f'{args.input}: sha256 {digest}\nexpected {CHESS_SHA256}')

    text = raw.decode('utf-8').replace('\r\n', '\n')
    text = lower_words(text)
    text = rename_paren_words(text)

    args.output.write_text(PRELUDE + text)
    print(f'{args.input}: {len(raw)} bytes, sha256 {digest}')
    print(f'{args.output}: {args.output.stat().st_size} bytes, '
          f'{text.count(chr(10)) + 1} lines')


if __name__ == '__main__':
    main()
