// Link compiled ood16 modules into one image.
//
// OPV16 qualifies every label with its module name (Out_Char, ImportOutL3), so
// linking is plain concatenation: only the .org lines have to go, or the second
// module would restart the image at 0. The first module is the entry point.
//
//   node ood16/link-asm.mjs linked.asm ImportOut.asm OutStub.asm
//
// Module data is NOT relocated: each module numbers its globals from DS offset
// 0, so two modules that both declare globals would share cells. That is a
// silent corruption, so this linker refuses it instead - one module may declare
// globals until the data relocation exists.
import fs from 'node:fs';

const args = process.argv.slice(2);
if (args.length < 2) {
  console.error('usage: node ood16/link-asm.mjs <out.asm> <in.asm>...');
  process.exit(2);
}

const out = args[0];
const inputs = args.slice(1);
const withData = [];

let text = '.org 0\n';
for (const file of inputs) {
  const source = fs.readFileSync(file, 'utf8');
  const cells = Number((source.match(/^;\s*ood16 datacells\s+(\d+)/m) ?? [])[1] ?? 0);
  if (cells > 0) withData.push(`${file} (${cells})`);

  const body = source
    .split('\n')
    .filter((line) => !/^\s*\.org\b/i.test(line))
    .join('\n')
    .trimEnd();
  text += `\n; ---- ${file} ----\n${body}\n`;
}

if (withData.length > 1) {
  console.error('module data is not relocated yet: ' + withData.join(', ')
    + ' all declare globals, and each numbers them from DS offset 0, so they'
    + ' would share cells. Only one linked module may declare globals.');
  process.exit(1);
}

fs.writeFileSync(out, text);
