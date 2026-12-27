// Similar sections: every corrected pair in the synthetic vault is listed, also
// when the outdated note is worded differently, and declared pairs are not.
import assert from 'node:assert/strict';
import { cpSync, existsSync, linkSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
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

  // Three copies of the same text still represent three distinct pairs.
  const copies = ['/a/', '/b/', '/c/'].map(url => ({ ...page(url), title: 'Kiln' }));
  const list = (pages, skip) => similarSections([...pages, other], { includePairId: id => id !== skip });
  const ids = list(copies).map(pair => pair.id);
  assert.equal(new Set(ids).size, 3);
  assert.deepEqual(list(copies, ids[0]).map(pair => pair.id), ids.slice(1));
  for (const field of ['title', 'heading', 'body']) {
    const edited = structuredClone(copies);
    if (field === 'title') edited[1].title += ' revised';
    else edited[1].sections[0][field] += ' revised';
    assert.equal(list(edited, ids[0]).length, 3, field);
  }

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

  const reviews = join(root, 'reviewed pairs.txt');
  const opts = ['--reviews', reviews];
  const json = (source, ...args) => {
    const result = cli(source, ...opts, '--format', 'json', ...args);
    assert.equal(result.status, 0, result.stderr);
    return JSON.parse(result.stdout);
  };
  const reject = (...args) => {
    const result = cli(indexPath, ...args);
    assert.notEqual(result.status, 0, args.join(' '));
    assert.equal(result.stdout, '');
    assert.doesNotMatch(result.stderr, /\n    at /);
  };
  const before = readFileSync(indexPath);
  const initial = json(indexPath, '--limit', '25');
  const [first, second] = initial;
  assert.match(first.id, /^[0-9a-f]{64}$/);
  assert.deepEqual(initial.map(({ id, ...pair }) => pair), similarSections(index, { limit: 25 }));
  assert.ok(cli(indexPath, ...opts, '--limit', '1').stdout.includes('--dismiss ' + first.id));
  assert.ok(!existsSync(reviews), 'listing must not create a file');
  reject('--dismiss', first.id);
  reject('--show-dismissed');
  reject(...opts, '--dismiss', '1');
  reject(...opts, '--dismiss', '0'.repeat(64));
  reject(...opts, '--dismiss', first.id, '--restore', second.id);
  reject(...opts, '--dismiss', first.id, '--dismiss', second.id);
  reject(...opts, '--show-dismissed', '--restore', second.id);
  assert.ok(!existsSync(reviews));

  // Dismiss before limiting, preserving all other pairs and their order.
  assert.equal(json(indexPath, '--dismiss', first.id).dismissed, true);
  assert.deepEqual(json(indexPath, '--limit', '2'), [second, initial[2]]);
  assert.deepEqual(json(indexPath, '--show-dismissed'), [first]);
  assert.ok(cli(indexPath, ...opts, '--show-dismissed').stdout.includes('--restore ' + first.id));
  const saved = readFileSync(reviews, 'utf8');
  assert.equal(saved, 'dismiss ' + first.id + '\n', 'no paths, titles or passages in the review file');
  json(indexPath, '--dismiss', first.id);
  assert.equal(readFileSync(reviews, 'utf8'), saved, 'repeating a decision is harmless');
  assert.equal(cli(indexPath, '--limit', '5').stdout, text.stdout, 'reviews are opt-in');
  assert.deepEqual(readFileSync(indexPath), before);

  // IDs identify the reviewed versions, independent of rank or export order.
  const next = join(mkdtempSync(join(root, 'fresh-')), 'content-index.json');
  const reordered = read(indexPath).reverse();
  const note = reordered.find(p => p.url === first.notes[0].url);
  note.updated = '2027-01-01';
  writeFileSync(next, JSON.stringify(reordered));
  assert.deepEqual(json(next, '--show-dismissed').map(p => p.id), [first.id]);
  note.sections.push({ heading: 'New guidance', body: 'Another instruction outside the quoted matches.' });
  writeFileSync(next, JSON.stringify(reordered));
  assert.deepEqual(json(next, '--show-dismissed'), []);
  const pairKey = pair => key(pair.notes.map(n => n.url));
  const returned = json(next, '--limit', '1000').find(p => pairKey(p) === pairKey(first));
  assert.ok(returned && returned.id !== first.id);
  assert.notEqual(cli(next, ...opts, '--dismiss', first.id).status, 0);
  assert.equal(readFileSync(reviews, 'utf8'), saved);

  // An ID from beyond the default first 20 still selects that exact pair.
  json(indexPath, '--dismiss', initial[24].id);
  assert.deepEqual(json(indexPath, '--show-dismissed'), [first, initial[24]]);
  assert.equal(json(indexPath, '--restore', first.id).dismissed, false);
  assert.deepEqual(json(indexPath, '--show-dismissed'), [initial[24]]);
  assert.deepEqual(json(indexPath, '--limit', '1'), [first]);

  const unsafe = file => reject('--reviews', file, '--dismiss', second.id);
  const inExport = join(root, 'as-written', 'reviews');
  symlinkSync(join(root, 'as-written'), join(root, 'alias'), 'dir');
  unsafe(indexPath);
  assert.deepEqual(readFileSync(indexPath), before);
  unsafe(inExport);
  unsafe(join(root, 'alias', 'reviews'));
  assert.ok(!existsSync(inExport));
  const outside = mkdtempSync(join(root, 'outside-'));
  symlinkSync(outside, join(root, 'as-written', 'outside'), 'dir');
  unsafe(join(root, 'as-written', 'outside', 'decisions'));
  assert.ok(!existsSync(join(outside, 'decisions')), 'a path through the export is still exposed');
  symlinkSync(reviews, join(root, 'linked'));
  linkSync(reviews, join(root, 'hardlinked'));
  const decisions = readFileSync(reviews);
  unsafe(join(root, 'linked'));
  unsafe(join(root, 'hardlinked'));
  assert.deepEqual(readFileSync(reviews), decisions);
  const unrelated = join(root, 'notes.md');
  writeFileSync(unrelated, 'Keep this note intact.\n');
  unsafe(unrelated);
  assert.equal(readFileSync(unrelated, 'utf8'), 'Keep this note intact.\n');
  const partial = join(root, 'incomplete.log');
  writeFileSync(partial, 'dismiss ' + first.id);
  unsafe(partial);
  assert.equal(readFileSync(partial, 'utf8'), 'dismiss ' + first.id);
  console.log('Similar sections: corrected pairs, rewording, declared chains, review decisions and output passed');
} finally {
  rmSync(root, { recursive: true, force: true });
}
