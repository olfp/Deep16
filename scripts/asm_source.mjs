// scripts/asm_source.mjs - Node-side include resolver for the assembler.
//
// js/deep16_assembler.js is browser-safe and never touches node:fs. Node
// callers (tests and build scripts) pass the resolver below as
// options.resolveInclude; the browser IDE passes an includeFiles map of the
// same root-relative paths instead.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

// Read one root-relative include. The assembler has already normalized the
// path, so this only has to refuse an escape outside the repository and report
// a missing file in the same shape the assembler uses.
export function makeIncludeResolver(root = ROOT) {
  const base = path.resolve(root);
  return (request) => {
    const rel = String(request).replace(/\\/g, '/');
    const file = path.resolve(base, rel);
    if (file !== base && !file.startsWith(base + path.sep)) {
      throw new Error(`Included file is outside the repository: ${request}`);
    }
    try {
      return fs.readFileSync(file, 'utf8');
    } catch (error) {
      if (error.code === 'ENOENT') throw new Error(`Included file not found: ${request}`);
      throw new Error(`Cannot read included file ${request}: ${error.message}`);
    }
  };
}

export function readAsmSource(relativePath, root = ROOT) {
  return fs.readFileSync(path.join(root, relativePath), 'utf8');
}

export function asmIncludeOptions(root = ROOT) {
  return { resolveInclude: makeIncludeResolver(root) };
}
