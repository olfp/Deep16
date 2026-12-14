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

PRELUDE = r'''decimal
defer draw-board
defer ask-color
defer ask-level
defer ask-move
defer ask-promotion ( -- c )
defer promotion-prompt
defer promotion-echo
defer show-move ( from to -- )
defer show-status
defer thinking
defer search-tick
defer game-over
: noop ;
: on -1 swap ! ;
: off 0 swap ! ;
: at-xy ( x y -- ) 2drop ;
: scroll ;
variable e-adr  variable e-cnt  variable e-max
: upc ( c -- c ) dup 0x61 0x7b within if 0x20 - then ;
\ Standard EXPECT: the characters land at ADDR..ADDR+N-1, which is what
\ INPOS reads.  (DeepForth has no SPAN, and CHESS.F never asks for the count.)
: expect ( addr n -- ) e-max ! e-adr ! 0 e-cnt !
  begin key dup 13 <> while
    upc
    e-cnt @ e-max @ < if e-adr @ e-cnt @ + c! 1 e-cnt +! else drop then
  repeat drop ;
'''


POSTLUDE = r'''variable status-shown
: text-board ( -- ) 0 status-shown ! .board ;
: text-move ( from to -- ) swap .pos ." -" .pos space ;
: text-status ( -- )
  28 spaces
  status-shown @ 0= if
    start c@ if move# @ 3 .r else 4 spaces then
    -1 status-shown !
  then
  ?check check c@ if ."  check" then ;
: text-ask-move ( -- ) inputbuf 5 expect ;
\ ASK-PROMOTION returns the typed letter; PERSON runs PROMOTE on it, so the
\ default reads until the letter names a piece.
: text-promotion ( -- c ) begin key dup promote swap drop until ;
: text-thinking ( -- ) ;
: text-game-over ( -- ) check c@ if ." mate" else ." pat" then ;
' text-board is draw-board
' text-move is show-move
' text-status is show-status
' text-ask-move is ask-move
' text-promotion is ask-promotion
: text-promotion-prompt ." what piece? " ;
: text-promotion-echo emit ;
' text-promotion-prompt is promotion-prompt
' text-promotion-echo is promotion-echo
' text-thinking is thinking
' noop is search-tick
' text-game-over is game-over
' askcolor is ask-color
' asklevel is ask-level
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


def replace_once(text, old, new):
    """Replace one known call site; refuse to run if the source moved."""
    count = text.count(old)
    if count != 1:
        sys.exit(f'prep_chess: expected one occurrence, found {count}:\n{old}')
    return text.replace(old, new, 1)


def replace_call_sites(text):
    """Route the console I/O through the deferred hooks (CHESSGUI.md §4).

    The text defaults in POSTLUDE reproduce the old output, so the text app
    keeps working.  Each replacement is exact: a CHESS.F that no longer matches
    stops the build instead of generating half-hooked source.
    """
    # compmove: move number and check now come from SHOW-STATUS.
    text = replace_once(
        text,
        '  28 spaces\n'
        '  start c@ if 1 move# +! move# @ 3 .r space else 4 spaces then\n'
        '  ?check  check  c@ if ."  check" then\n',
        '  start c@ if 1 move# +! then\n'
        '  show-status\n')
    # The move generator is the search's inner loop: let the GUI tick the
    # thinking sprite from here, because COMPMOVE blocks.
    text = replace_once(
        text,
        ': allmoves ( -- ) \\ generate all moves on the board.',
        ': allmoves ( -- ) search-tick \\ generate all moves on the board.')
    # One allmoves call is seconds of work on this CPU, so tick inside the
    # square scan as well: the hourglass needs enough ticks to turn.
    text = text.replace('\\ eight columns\n',
                        '\\ eight columns\n     search-tick\n')
    # compmove: tell the GUI a search is starting, then draw the status again
    # after the opponent's possible moves (text prints only the check part).
    text = replace_once(
        text,
        " draw-board\n  ['] analyse is tmove\n",
        " draw-board\n  thinking\n  ['] analyse is tmove\n")
    text = replace_once(
        text,
        '   ?check  check  c@ if ."  check" then\n',
        '   show-status\n')
    # compmove: mate/stalemate belongs to GAME-OVER.
    text = replace_once(
        text,
        '  #legal @ 0= if            \\ no move possible?\n'
        '   check  c@ if\n'
        '    ." mate"\n'
        '   else\n'
        '    ." pat"                 \\ pat what is that? stalemate?\n'
        '   then\n'
        '   true endf !              \\ was last move.\n',
        '  #legal @ 0= if            \\ no move possible?\n'
        '   true endf !              \\ was last move.\n'
        '   game-over\n')
    text = replace_once(
        text,
        '   #legal @ 0= if           \\ no moves possible?\n'
        '    check  c@ if\n'
        '     ." mate"\n'
        '    else\n'
        '     ." pat"                \\ pat what is that? stalemate?\n'
        '    then\n'
        '    true endf !             \\ was last move.\n',
        '   #legal @ 0= if           \\ no moves possible?\n'
        '    true endf !             \\ was last move.\n'
        '    game-over\n')
    # select: the chosen move is announced through SHOW-MOVE.
    text = replace_once(
        text,
        '     starting c@ .pos ." -" best c@ .pos space \\ print it out\n',
        '     starting c@ best c@ show-move\n')
    # person: a GUI time forfeit may set ENDF while ASK-MOVE is waiting.
    text = replace_once(
        text,
        ' begin\n   draw-board\n',
        ' begin\n   endf @ if exit then\n   draw-board\n')
    # person: move prompt and status.
    text = replace_once(
        text,
        '   28 spaces\n'
        '   start c@ if 1 move# +! move# @ 3 .r else 3 spaces then\n'
        '\n'
        '   inputbuf 5 expect         \\ ask player for move.\n',
        '   start c@ if 1 move# +! then\n'
        '   show-status\n'
        '   ask-move\n')
    # person: promotion letter comes from ASK-PROMOTION.
    text = replace_once(
        text,
        '    ." what piece? " 0 0 begin drop drop key promote dup until\n'
        '    personmove ! emit\n',
        '    promotion-prompt ask-promotion promote personmove ! promotion-echo\n')
    # person: announce the human move after it has been accepted.
    text = replace_once(
        text,
        '  until                   \\ now legal move entered.\n'
        '  bp1 bp0 c0 cmove        \\ set position in memory\n',
        '  until                   \\ now legal move entered.\n'
        '  startingm @ bestm @ show-move\n'
        '  bp1 bp0 c0 cmove        \\ set position in memory\n')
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
    text = re.sub(r'(?m)^([ \t]+)\.board\b', r'\1draw-board', text)
    text = text.replace('askcolor cr asklevel', 'ask-color ask-level')
    text = replace_call_sites(text)

    banner = (
        '\\ chess.fth - Ultra Technology CHESS.F, preprocessed for DeepForth.\n'
        '\\ Generated by research/chess/prep_chess.py\n'
        f'\\ from CHESS.F, sha256 {digest}\n'
        '\\ Load with:  s" chess" need\n'
        '\n'
    )
    args.output.write_text(banner + PRELUDE + text + POSTLUDE)
    print(f'{args.input}: {len(raw)} bytes, sha256 {digest}')
    print(f'{args.output}: {args.output.stat().st_size} bytes, '
          f'{text.count(chr(10)) + 1} lines')


if __name__ == '__main__':
    main()
