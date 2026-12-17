// Gate the fitted GW1NR-9 tile build on its CLS budget. The PnR report is a
// local synthesis artifact (fpga/gowin/impl is not committed), so the test runs
// when `npm run synth:tile` has produced it and skips in a clean checkout.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { ROOT } from './helpers.js';

const BUDGET = 4320;
const REPORT = path.join(ROOT, 'fpga', 'gowin', 'impl', 'pnr',
                          'deep16_board_tile_flash.rpt.txt');

function parseCls(text) {
  const match = text.match(/^\s*CLS\s*\|\s*(\d+)\s*\/\s*(\d+)\s*\|/m);
  assert.ok(match, 'no CLS usage row in the Gowin PnR report');
  return { used: Number(match[1]), limit: Number(match[2]) };
}

test('the fitted Gowin tile build does not exceed the CLS budget', (t) => {
  if (!fs.existsSync(REPORT)) {
    return t.skip(`no Gowin PnR report at ${path.relative(ROOT, REPORT)}; ` +
                  'run `npm run synth:tile` first');
  }
  const { used, limit } = parseCls(fs.readFileSync(REPORT, 'utf8'));
  assert.equal(limit, BUDGET, 'the GW1NR-9 CLS budget changed');
  assert.ok(used <= BUDGET,
              `Gowin tile fit uses ${used}/${BUDGET} CLS ` +
              `(${used - BUDGET} over budget)`);
});
