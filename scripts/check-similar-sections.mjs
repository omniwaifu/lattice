// Similar sections: every corrected pair in the synthetic vault is listed, also
// when the outdated note is worded differently, and declared pairs are not.
import assert from 'node:assert/strict';
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { executable, cliPrefix } from './cli-under-test.mjs';
import { similarSections } from './find-similar-sections.mjs';

const at = path => fileURLToPath(new URL(path, import.meta.url));
const read = path => JSON.parse(readFileSync(path, 'utf8'));
const corrected = read(at('../tests/retrieval/questions.json')).filter(item => item.outdated);
const key = urls => [...urls].sort().join(' ');
const wanted = new Map(corrected.map(item => [key([item.expect[0].page, item.outdated[0].page]), item]));
assert.equal(wanted.size, 14);
const root = mkdtempSync(join(tmpdir(), 'lattice-similar-'));
const run = (command, args, cwd) => {
  const result = spawnSync(command, args, { cwd, encoding: 'utf8', timeout: 60_000, maxBuffer: 1 << 26 });
  assert.ifError(result.error);
  return result;
};
const exported = (site, name) => {
  const out = join(root, name);
  const built = run(executable, [...cliPrefix, 'build', '.', '-c', 'lattice.conf', '-o', out, '--audience', 'private', '--fresh-output'], site);
  assert.equal(built.status, 0, built.stdout + built.stderr);
  return join(out, 'content-index.json');
};
const found = (index, limit) => similarSections(index, { limit }).filter(pair => wanted.has(key(pair.notes.map(note => note.url))));
const undeclared = index => index.map(({ supersedes, ...page }) => page);
try {
  const site = join(root, 'site');
  cpSync(at('../tests/retrieval/vault-site'), site, { recursive: true });
  const indexPath = exported(site, 'as-written');
  const index = read(indexPath);
  assert.equal(found(undeclared(index), 20).length, 14);
  // Only the laser settings were corrected without declaring it.
  assert.deepEqual(found(index, 1000).map(pair => key(pair.notes.map(note => note.url))), ['/log/2026-11-laser-tube/ /notes/laser-materials/']);

  for (const [name, { title, body }] of Object.entries(read(at('../tests/retrieval/reworded.json')))) {
    const path = join(site, 'vault/notes', `${name}.md`);
    const frontmatter = readFileSync(path, 'utf8').split('---\n')[1].replace(/^title:.*$/m, () => `title: ${JSON.stringify(title)}`);
    writeFileSync(path, `---\n${frontmatter}---\n${body}\n`);
  }
  const reworded = undeclared(read(exported(site, 'reworded')));
  assert.equal(found(reworded, 20).length, 10);
  const all = found(reworded, 50);
  assert.equal(all.length, 14);
  // The passage that disagrees is quoted, not just some similar one.
  for (const pair of all) {
    const { evidence } = wanted.get(key(pair.notes.map(note => note.url)));
    assert.ok(pair.sections.flat().some(section => section.body.includes(evidence)), evidence);
  }

  // Replacement chains count in both directions; one page never pairs with itself.
  const page = (url, supersedes = []) => ({ url, title: url, date: '', supersedes: supersedes.map(target => ({ url: target })),
    sections: [{ heading: 'Kiln', body: 'Fire stoneware to cone six.' }, { heading: 'Glaze', body: 'Fire stoneware to cone six.' }] });
  const other = { url: '/z/', title: 'z', date: '', sections: [{ heading: '', body: 'Unrelated text entirely.' }] };
  const urls = pages => similarSections([...pages, other]).map(pair => key(pair.notes.map(note => note.url)));
  assert.deepEqual(urls([page('/a/'), page('/b/')]), ['/a/ /b/']);
  assert.deepEqual(urls([page('/a/'), page('/b/', ['/a/']), page('/c/', ['/b/'])]), []);
  assert.deepEqual(urls([page('/a/', ['/b/']), page('/b/', ['/a/'])]), [], 'a declared cycle ends');
  assert.deepEqual(similarSections([other]), []);

  const cli = (...args) => run(process.execPath, [at('./find-similar-sections.mjs'), ...args], root);
  const text = cli(indexPath, '--limit', '5');
  assert.equal(text.status, 0, text.stderr);
  assert.match(text.stdout, /^1\. A \/[^ ]+ \(\d{4}-/);
  assert.match(text.stdout, /5 pair\(s\) of notes/);
  assert.deepEqual(JSON.parse(cli(indexPath, '--limit', '5', '--format', 'json').stdout), similarSections(index, { limit: 5 }));
  for (const args of [[], [indexPath, '--limit', '0'], [indexPath, '--limti', '5'], [indexPath, indexPath]]) assert.equal(cli(...args).status, 2, args.join(' '));
  const plain = join(root, 'plain.json');
  writeFileSync(plain, '[{"url":"/a/","title":"A"}]');
  assert.equal(cli(plain).status, 2, 'an index without sections is not a clean vault');
  console.log('Similar sections: corrected pairs, rewording, declared chains and output passed');
} finally {
  rmSync(root, { recursive: true, force: true });
}
