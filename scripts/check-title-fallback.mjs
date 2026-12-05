import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { appendFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// Vault notes rarely declare `title`; Obsidian displays the filename. With
// `title_fallback = filename` every derived output must use that name, while
// check and inventory stay byte-identical: the option only changes display.
const root = mkdtempSync(join(tmpdir(), 'lattice-title-fallback-'));
try {
  const cli = process.env.LATTICE_NATIVE_CLI ?? process.execPath;
  const args = process.env.LATTICE_NATIVE_CLI ? [] :
    [resolve('_build/js/debug/build/kurisu/lattice/cmd/main/main.js')];
  const content = join(root, 'content');
  const notes = join(content, 'notes');
  const out = join(root, 'dist');
  const cfg = join(root, 'site.cfg');
  const collections = join(root, 'collections.cfg');
  for (const dir of ['Cloud', 'Daily', 'Café']) mkdirSync(join(notes, dir), { recursive: true });
  mkdirSync(join(content, 'data'));
  writeFileSync(cfg, `title = Vault\nbase_url = https://example.test\ncollections_file = ${collections}\nallow_missing_frontmatter = true\n`);
  writeFileSync(collections, `[notes]\ndir = ${notes}\nrecursive = true\nsort = title:asc\nschema = title:Optional[String],tags:Optional[Array[String]]\n`);
  writeFileSync(join(notes, 'R & D notes.md'), '---\ntags: [lab]\n---\nSee [[Cloud/index]] and [[2021-05-04]].\n');
  writeFileSync(join(notes, 'Cloud', 'index.md'), 'Cloud folder note.\n');
  writeFileSync(join(notes, 'Café', 'README.md'), 'Café folder note.\n');
  writeFileSync(join(notes, 'Daily', '2021-05-04.md'), '# Tuesday, May 2021\n\nDaily note.\n');
  writeFileSync(join(notes, 'alpha.md'), '---\ntitle: Alpha\n---\nAuthored title.\n');

  function run(command, ...flags) {
    const result = spawnSync(cli, [
      ...args, command, content, '-o', out, '--config', cfg, ...flags,
    ], { cwd: root, encoding: 'utf8', timeout: 30_000 });
    assert.ifError(result.error);
    assert.equal(result.status, 0, result.stdout + result.stderr);
    return result.stdout;
  }

  const before = [run('check', '--format', 'json'), run('inventory', '--format', 'json')];
  appendFileSync(cfg, 'title_fallback = filename\n');
  const after = [run('check', '--format', 'json'), run('inventory', '--format', 'json')];
  assert.deepEqual(after, before, 'title_fallback must not change check or inventory');
  assert.equal(existsSync(out), false, 'check and inventory must not write output');

  run('build');
  const page = path => readFileSync(join(out, 'notes', path, 'index.html'), 'utf8');
  assert.match(page('r-&-d-notes'), /<title>R &amp; D notes \| Vault<\/title>/);
  // A nested folder note takes its folder's name; a daily note keeps its
  // filename rather than its repeated heading.
  assert.match(page('cloud/index'), /<title>Cloud \| Vault<\/title>/);
  assert.match(page('daily/2021-05-04'), /<title>2021-05-04 \| Vault<\/title>/);
  assert.match(page('alpha'), /<title>Alpha \| Vault<\/title>/);

  const titles = json => new Set(JSON.parse(json).nodes?.map(node => node.title) ??
    JSON.parse(json).pages?.map(page => page.title));
  const graph = titles(readFileSync(join(out, 'graph.json'), 'utf8'));
  for (const title of ['R & D notes', 'Cloud', 'Café', '2021-05-04', 'Alpha']) assert.ok(graph.has(title), `graph lacks ${title}`);
  const search = readFileSync(join(out, 'search-index.json'), 'utf8');
  for (const title of ['"R & D notes"', '"Cloud"', '"2021-05-04"']) assert.ok(search.includes(title), `search index lacks ${title}`);
  // Backlinks, the collection listing and the tag page read the same titles.
  assert.match(page('cloud/index'), />R &amp; D notes</);
  assert.match(readFileSync(join(out, 'notes', 'index.html'), 'utf8'), />2021-05-04</);
  assert.match(readFileSync(join(out, 'tags', 'lab', 'index.html'), 'utf8'), />R &amp; D notes</);

  const walk = dir => readdirSync(dir, { withFileTypes: true }).flatMap(entry =>
    entry.isDirectory() ? walk(join(dir, entry.name)) : [join(dir, entry.name)]);
  for (const path of walk(out).filter(path => !path.endsWith('.gz'))) {
    assert.doesNotMatch(readFileSync(path, 'utf8'), /Untitled/, path);
  }
  console.log('title fallback: filename titles in pages, lists, graph and search; check and inventory unchanged');
} finally {
  rmSync(root, { recursive: true, force: true });
}
