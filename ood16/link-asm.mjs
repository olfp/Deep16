// Link compiled ood16 modules into one image.
//
// OPV16 qualifies every label with its module name (Out_Char, ImportOutL3), so
// linking is plain concatenation: only the .org lines have to go, or the second
// module would restart the image at 0. The first module is the entry point.
//
//   node ood16/link-asm.mjs linked.asm ImportOut.asm OutStub.asm
import fs from 'node:fs';

const args = process.argv.slice(2);
if (args.length < 2) {
  console.error('usage: node ood16/link-asm.mjs <out.asm> <in.asm>...');
  process.exit(2);
}

const out = args[0];
let text = '.org 0\n';
for (const file of args.slice(1)) {
  const body = fs.readFileSync(file, 'utf8')
    .split('\n')
    .filter((line) => !/^\s*\.org\b/i.test(line))
    .join('\n')
    .trimEnd();
  text += `\n; ---- ${file} ----\n${body}\n`;
}
fs.writeFileSync(out, text);
