import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, linkSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const script = fileURLToPath(new URL('evaluate-nested-vault.mjs', import.meta.url));
const root = mkdtempSync(join(tmpdir(), 'lattice-evaluator-'));
const corpus = join(root, 'public notes');
const run = (dir, ...flags) => {
  const result = spawnSync(process.execPath, [script, corpus, dir, ...flags], { encoding: 'utf8', timeout: 30_000 });
  assert.ifError(result.error);
  return result;
};
const reject = (dir, reason, ...flags) => {
  const result = run(dir, ...flags);
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stderr, reason);
};
const evaluate = (dir, ...flags) => {
  const result = run(dir, ...flags);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const report = JSON.parse(readFileSync(join(dir, 'accounting.json')));
  const summary = JSON.parse(result.stdout);
  for (const [mode, { notes, ...counts }] of Object.entries(report.modes)) {
    assert.deepEqual(summary.modes[mode], counts);
    assert.equal(notes.length, report.total);
    assert.equal(JSON.parse(readFileSync(join(dir, mode + '-inventory.json'))).ready, counts.ready);
    assert.ok(readFileSync(join(dir, mode + '-check.txt'), 'utf8').length > 0);
  }
  assert.ok(!existsSync(join(dir, 'never-written')));
  return report;
};
const snapshot = () => readdirSync(corpus, { recursive: true, withFileTypes: true })
  .map(e => [join(e.parentPath, e.name), e.isDirectory() ? null : readFileSync(join(e.parentPath, e.name))]).sort();
try {
  mkdirSync(join(corpus, 'folder'), { recursive: true });
  writeFileSync(join(corpus, 'home.md'), 'See [[missing]].');
  writeFileSync(join(corpus, 'draft.MD'), '---\ndraft: true\n---\nPreview only.');
  writeFileSync(join(corpus, '404.md'), 'Page missing.');
  writeFileSync(join(corpus, 'folder', 'extra.md'), '---\npriority: 2\n---\nA project.');
  writeFileSync(join(corpus, 'folder', 'valid.md'), 'A note without a header.');
  const before = snapshot();
  const { modes: { flat, recursive }, sourceDigest } = evaluate(join(root, 'report'));
  const status = mode => Object.fromEntries(mode.notes.map(n => [n.path, n.status]));
  assert.equal(flat.ready, true);
  assert.equal(flat.discoveryBasis, 'inventory');
  assert.deepEqual([flat.discovered, flat.planned, flat.excluded, flat.unscanned, flat.warnings], [3, 2, 1, 2, 1]);
  assert.deepEqual(status(flat), {
    '404.md': 'planned', 'draft.MD': 'excluded', 'home.md': 'planned',
    'folder/extra.md': 'unscanned', 'folder/valid.md': 'unscanned',
  });
  assert.equal(flat.checkRejected, 1);
  assert.ok(flat.notes.find(n => n.path === 'home.md').checkRejected, 'strict check can reject a planned page');

  assert.equal(recursive.ready, false);
  assert.equal(recursive.discoveryBasis, 'filesystem');
  assert.deepEqual([recursive.discovered, recursive.planned, recursive.unscanned], [5, 0, 0]);
  assert.equal(status(recursive)['folder/extra.md'], 'rejected-by-check');
  assert.equal(status(recursive)['folder/valid.md'], 'blocked-by-vault-errors');
  assert.equal(recursive.blockedWithoutCheckErrors + recursive.checkRejected, 5);
  assert.equal(recursive.diagnostics.schema, 1);

  const custom = evaluate(join(root, 'custom'), '--schema', 'priority:Optional[Int]');
  assert.equal(custom.sourceDigest, sourceDigest);
  assert.equal(custom.modes.recursive.ready, true);
  assert.equal(custom.modes.recursive.planned, 4);
  assert.equal(status(custom.modes.recursive)['folder/extra.md'], 'planned');
  assert.equal(status(custom.modes.recursive)['draft.MD'], 'excluded');

  reject(join(root, 'invalid'), /UnknownType/, '--schema', 'title:UnknownType');
  assert.ok(!existsSync(join(root, 'invalid', 'accounting.json')));
  symlinkSync(corpus, join(root, 'alias'), 'dir');
  for (const path of [root, corpus, join(corpus, 'report'), join(root, 'alias', 'nested', 'report')]) {
    reject(path, /outside the corpus/);
  }
  mkdirSync(join(root, 'linked'));
  symlinkSync(join(corpus, 'home.md'), join(root, 'linked/site.cfg'));
  reject(join(root, 'linked'), /linked report file/);
  // The last report is written after the source digest has been checked.
  mkdirSync(join(root, 'hardlinked'));
  linkSync(join(corpus, 'home.md'), join(root, 'hardlinked/accounting.json'));
  reject(join(root, 'hardlinked'), /linked report file/);
  assert.deepEqual(snapshot(), before);
  console.log('Vault evaluator passed flat and recursive accounting, blocked plans, schema overrides and read-only checks');
} finally {
  rmSync(root, { recursive: true, force: true });
}
