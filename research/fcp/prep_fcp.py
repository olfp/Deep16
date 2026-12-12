#!/usr/bin/env python3
"""Rewrite FCP 1.4 into a file DeepForth can load.

This is not a port.  It resolves FCP's Tools-Extension conditionals for the
capabilities DeepForth actually has, lower-cases words for DeepForth's
case-sensitive dictionary, and adds three small definitions:

  * ms@        - a stub clock (0), because the base kernel has no timer word;
  * foreachxt  - a variable for the forEachPiece shim (see below);
  * the forEachPiece body itself, because FCP's non-DEFER fallback uses
    [IS] even when DEFER is missing.

Usage:
    python3 research/fcp/prep_fcp.py FCP.F out.fth [--doc FORTH.md]

FCP 1.4 is at http://www.quirkster.com/iano/forth/FCP.html.  The expected
SHA-256 is checked so a different file cannot silently pick the wrong
branches; pass --allow-other to override.
"""

import argparse
import hashlib
import pathlib
import re
import sys

FCP_SHA256 = '83c4ba18cab66f9c224dd8d695bb1e0c4e7be9519871c78c0649b6d33c296a29'

# Branch choices that cannot be derived from a word list: FCP switches these on
# literal flags or on a run-time FIND test.  Each entry is (line, condition,
# text the line must contain).
FORCED = {
    97: (True, 'PAD FIND NIP 0='),   # build the bootstrap [UNDEFINED]
    111: (True, 'FALSE [IF]'),       # no SLITERAL/EVALUATE: alias :inline
    251: (False, 'Marcel Hendrix'),  # DeepForth has no LOCALS|
    258: (True, 'unroll loops'),     # use the unrolled iterator
}


def known_words(doc):
    """Words the manual documents, plus primitives its tables spell oddly."""
    words = set(re.findall(r'\| `([^`]+)`', doc))
    words |= {
        'key?', 'parse', 'source', '>in', 'refill', 'find', 'word', 'count',
        'cmove', 'pad', 'bl', 'cell+', 'cells',
    }
    # The prelude below defines ms@, so FCP must skip its own definition.
    words.add('ms@')
    return words


def eval_condition(segment, words):
    """Return (flag, text-before-the-condition) for one [IF]."""
    m = re.search(r'(\[DEFINED\]|\[UNDEFINED\])\s+(\S+)\s*$', segment)
    if m:
        kind, name = m.groups()
        present = name in words
        return (present if kind == '[DEFINED]' else not present), segment[:m.start()]
    m = re.search(r'\b(TRUE|FALSE)\s*$', segment)
    if m:
        return m.group(1) == 'TRUE', segment[:m.start()]
    if re.search(r'PAD FIND NIP 0=\s*$', segment):
        return True, re.sub(r'PAD FIND NIP 0=\s*$', '', segment)
    # No static flag in this segment; FCP does not use that form.
    return True, segment


def resolve_conditionals(text, words):
    out = []
    stack = []  # (parent_active, active, else_seen)

    def active():
        return all(entry[1] for entry in stack)

    for lineno, line in enumerate(text.splitlines(True), 1):
        eol = line.endswith('\n')
        if eol:
            line = line[:-1]
        segment = ''
        i = 0
        while True:
            comment = line.find('\\', i)
            candidates = []
            for directive in ('[ELSE]', '[THEN]', '[IF]'):
                pos = line.find(directive, i)
                if pos != -1 and (comment == -1 or pos < comment):
                    candidates.append((pos, directive))
            if not candidates:
                segment += line[i:]
                break
            pos, directive = min(candidates)
            segment += line[i:pos]
            if directive == '[ELSE]':
                if active():
                    out.append(segment)
                segment = ''
                if stack:
                    parent, act, seen = stack[-1]
                    stack[-1] = (parent, parent and not act, True)
            elif directive == '[THEN]':
                if active():
                    out.append(segment)
                segment = ''
                if stack:
                    stack.pop()
            else:
                flag, segment = eval_condition(segment, words)
                if lineno in FORCED:
                    forced, needle = FORCED[lineno]
                    if needle not in line:
                        sys.exit(f'line {lineno} is not the expected FCP line: {line!r}')
                    flag = forced
                if active():
                    out.append(segment)
                segment = ''
                parent = active()
                stack.append((parent, parent and flag, False))
            i = pos + len(directive)
        if active():
            out.append(segment)
        out.append('\n' if eol else '')

    if stack:
        sys.exit('unbalanced [IF]/[THEN] in the input')
    return ''.join(out)


def lower_words(text):
    """Lower-case Forth words, but keep CHAR and [CHAR] literals verbatim.

    DeepForth's dictionary is case-sensitive, and every word must be lower
    case.  Character literals name pieces and EPD fields, so their case is
    data: `CHAR P` must stay an upper-case P.
    """
    out = []
    i, n = 0, len(text)
    while i < n:
        ch = text[i]
        if ch == '\\':
            j = text.find('\n', i)
            if j == -1:
                j = n
            out.append(text[i:j].lower())
            i = j
            continue
        if ch.isspace():
            out.append(ch)
            i += 1
            continue
        j = i
        while j < n and not text[j].isspace():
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


PRELUDE = '''decimal
: ms@ 0 ;
'''

# FCP's non-DEFER forEachPiece still uses [IS], so replace its body.  A
# variable, not the return stack: the loop's control parameters live there.
FOREACH_PIECE = (
    'variable foreachxt\n'
    ': foreachpiece ( list xt -- )\n'
    '  foreachxt ! dup @ swap cell+ do i @ foreachxt @ execute drop cell +loop ;'
)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('fcp', type=pathlib.Path)
    parser.add_argument('output', type=pathlib.Path)
    parser.add_argument('--doc', type=pathlib.Path,
                        default=pathlib.Path(__file__).resolve().parents[2] / 'FORTH.md')
    parser.add_argument('--allow-other', action='store_true',
                        help='accept a different FCP file than the tested 1.4')
    args = parser.parse_args()

    raw = args.fcp.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    if digest != FCP_SHA256 and not args.allow_other:
        sys.exit(f'{args.fcp}: sha256 {digest}\n'
                 f'expected the tested FCP 1.4: {FCP_SHA256}\n'
                 'pass --allow-other to try anyway')

    words = known_words(args.doc.read_text())
    text = resolve_conditionals(raw.decode('utf-8'), words)
    text = lower_words(text.replace('\t', ' '))
    text = re.sub(r'(?im)^\s*include\s+fcp-book\.f.*$', '', text)
    text = re.sub(r'(?m)^newgame\s*$', '', text)
    text = re.sub(r'(?s): foreachpiece \( list xt -- \).*?cell \+loop ;',
                  FOREACH_PIECE, text)

    args.output.write_text(PRELUDE + text)
    print(f'{args.fcp}: {len(raw)} bytes, sha256 {digest}')
    print(f'{args.output}: {args.output.stat().st_size} bytes, '
          f'{text.count(chr(10)) + 1} lines')


if __name__ == '__main__':
    main()
