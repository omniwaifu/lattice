// The QMD hookup without QMD: a stand-in executable ranks the prepared files, so
// this covers what Lattice owns: section files, joins, citations and refusals.
import assert from 'node:assert/strict';
import { chmodSync, cpSync, existsSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { executable, cliPrefix } from './cli-under-test.mjs';
import { exportValidator } from '../examples/agent_evidence/evidence.mjs';
import { collectRankedEvidence, sectionFiles } from '../examples/qmd_evidence/evidence.mjs';

const at = path => fileURLToPath(new URL(path, import.meta.url));
const root = mkdtempSync(join(tmpdir(), 'lattice-qmd-'));
const run = (command, args, options = {}) => {
  const result = spawnSync(command, args, { encoding: 'utf8', timeout: 60_000, ...options });
  assert.ifError(result.error);
  return result;
};
try {
  const out = join(root, 'export');
  const built = run(executable, [...cliPrefix, 'build', '.', '-c', 'lattice.conf', '-o', out, '--audience', 'private', '--fresh-output'], { cwd: at('../tests/retrieval/vault-site') });
  assert.equal(built.status, 0, built.stdout + built.stderr);
  const indexPath = join(out, 'content-index.json');
  const indexJson = readFileSync(indexPath, 'utf8');
  const index = JSON.parse(indexJson);
  const files = sectionFiles(index);
  const find = (url, heading) => [...files].find(([, f]) => f.page.url === url && f.section.heading === heading);
  const hit = (url, heading) => { const [name, { text }] = find(url, heading); return { name, text }; };
  const collect = (hits, changes = {}) => collectRankedEvidence({ indexJson, question: 'q', rank: async () => hits, validateTarget: exportValidator(out), ...changes });

  // Order is the ranker's, even when the first passage is declared outdated.
  const old = hit('/notes/membership-fees-2025/', 'Rates'); const current = hit('/notes/membership-fees-2026/', 'Rates');
  const ranked = await collect([old, current]);
  assert.equal(ranked.status, 'candidates');
  assert.deepEqual(ranked.candidates.map(c => c.citation.url), ['/notes/membership-fees-2025/#rates', '/notes/membership-fees-2026/#rates']);
  assert.deepEqual(ranked.candidates[0].context.superseded_by, [{ title: 'Membership fees 2026', url: '/notes/membership-fees-2026/' }]);
  assert.deepEqual(ranked.candidates[1].context.superseded_by, []);
  assert.ok(ranked.candidates[1].passage.includes('38 euros'));
  assert.ok(!('citation' in ranked), 'a ranking never selects the answer');
  assert.equal((await collect([current], { origin: 'https://example.test/' })).candidates[0].citation.url, 'https://example.test/notes/membership-fees-2026/#rates');
  assert.equal((await collect([])).status, 'no_results');

  // Text from another export must not borrow the current section's citation.
  for (const stale of [{ ...current, text: current.text.replace('38', '32') }, { ...current, name: '0'.repeat(32) + '.md' }, { name: current.name }]) {
    const result = await collect([current, stale]);
    assert.equal(result.status, 'stale_ranking'); assert.deepEqual(result.candidates, []);
  }
  // A passage whose published page changed is shown but not cited.
  const tampered = join(root, 'tampered'); cpSync(out, tampered, { recursive: true });
  const page = join(tampered, 'notes/membership-fees-2026/index.html');
  writeFileSync(page, readFileSync(page, 'utf8').replace('38', '39'));
  const rejected = (await collect([current], { validateTarget: exportValidator(tampered) })).candidates[0];
  assert.equal(rejected.citation, null); assert.match(rejected.rejected, /pairing must be matched/);
  assert.throws(() => sectionFiles([...index, index.find(p => p.sections?.length)]), /Multiple index records/);

  // The command line, with a stand-in that returns two named sections.
  const fake = join(root, 'qmd'); const log = join(root, 'log');
  writeFileSync(fake, `#!${process.execPath}
const fs = require('fs'); const args = process.argv.slice(2);
fs.appendFileSync(${JSON.stringify(log)}, JSON.stringify(args) + '\\n');
if (args[0] === 'query') console.log(JSON.stringify(${JSON.stringify([current.name, old.name])}.map(name => ({ file: 'qmd://sections/' + name, body: fs.readFileSync('sections/' + name, 'utf8') }))));
`);
  chmodSync(fake, 0o755);
  const host = (args, qmd = fake) => run(process.execPath, [at('../examples/qmd_evidence/run.mjs'), ...args], { cwd: root, env: { ...process.env, QMD: qmd } });
  const before = readdirSync(out, { recursive: true }).length;
  assert.notEqual(host(['prepare', indexPath, join(out, 'search')]).status, 0, 'a search index must not join the export');
  assert.equal(readdirSync(out, { recursive: true }).length, before);
  const work = join(root, 'work');
  assert.equal(host(['prepare', indexPath, work]).status, 0);
  assert.equal(readdirSync(join(work, 'sections')).length, files.size);
  assert.equal(readFileSync(join(work, '.gitignore'), 'utf8'), '*\n');
  const prepared = readdirSync(join(work, 'sections')).map(name => readFileSync(join(work, 'sections', name), 'utf8')).join('');
  for (const fact of ['24 December', 'sixteen alone', 'Deel & Co']) assert.ok(!prepared.includes(fact), 'drafts and uncollected notes stay out');
  assert.ok(prepared.includes('Also called: The Hive'));
  assert.notEqual(host(['prepare', indexPath, work]).status, 0, 'an existing directory is refused');
  const asked = host(['ask', indexPath, work, 'What does\n"membership cost?', '--limit', '2']);
  assert.equal(asked.status, 0, asked.stderr);
  assert.deepEqual(JSON.parse(asked.stdout).candidates.map(c => c.citation.url), ['/notes/membership-fees-2026/#rates', '/notes/membership-fees-2025/#rates']);
  const calls = readFileSync(log, 'utf8').trim().split('\n').map(line => JSON.parse(line));
  assert.deepEqual(calls.slice(0, 3).map(call => call[0]), ['init', 'collection', 'embed']);
  assert.deepEqual(calls.at(-1), ['query', 'vec: What does membership cost?', '--no-rerank', '--json', '--full', '-n', '2', '-c', 'sections']);
  writeFileSync(join(work, 'sections', current.name), 'edited');
  const stale = host(['ask', indexPath, work, 'cost?']);
  assert.equal(stale.status, 2); assert.equal(JSON.parse(stale.stdout).status, 'stale_ranking');
  const missing = host(['prepare', indexPath, join(root, 'other')], join(root, 'nowhere'));
  assert.notEqual(missing.status, 0); assert.match(missing.stderr, /Install QMD/);
  console.log('QMD evidence: section files, unchanged order, replacements, checked citations, stale and in-export refusals passed');
} finally {
  if (existsSync(root)) rmSync(root, { recursive: true, force: true });
}
