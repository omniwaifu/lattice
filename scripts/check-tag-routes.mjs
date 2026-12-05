import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, relative, resolve } from 'node:path';

// Every rendered tag link must name the tag page that build writes and
// inventory plans. `#`, `?` and `%` once leaked into routes, so `#note` linked
// to the tags index and `what?` to a missing page while check passed.
const root = mkdtempSync(join(tmpdir(), 'lattice-tag-routes-'));
try {
  const cli = process.env.LATTICE_NATIVE_CLI ?? process.execPath;
  const args = process.env.LATTICE_NATIVE_CLI ? [] :
    [resolve('_build/js/debug/build/kurisu/lattice/cmd/main/main.js')];
  const content = join(root, 'content');
  const notes = join(content, 'notes');
  const out = join(root, 'dist');
  const cfg = join(root, 'site.cfg');
  const collections = join(root, 'collections.cfg');
  mkdirSync(notes, { recursive: true });
  mkdirSync(join(content, 'data'));
  writeFileSync(cfg, `title = Tag routes\nbase_url = https://example.test\ncollections_file = ${collections}\n`);
  writeFileSync(collections, `[notes]\ndir = ${notes}\nschema = title:String,tags:Optional[Array[String]]\n`);
  const add = (file, title, tags) =>
    writeFileSync(join(notes, file), `---\ntitle: ${title}\ntags: [${tags}]\n---\nText.\n`);
  add('alpha.md', 'Alpha', `"#note", "C#", "what?", "100%", "parent/child", 'a\\b'`);
  add('beta.md', 'Beta', 'note');

  function run(command, ...flags) {
    const result = spawnSync(cli, [
      ...args, command, content, '-o', out, '--config', cfg, ...flags,
    ], { cwd: root, encoding: 'utf8', timeout: 30_000 });
    assert.ifError(result.error);
    return result;
  }
  function ok(command, ...flags) {
    const result = run(command, ...flags);
    assert.equal(result.status, 0, result.stdout + result.stderr);
    return result.stdout;
  }
  const expected = ['tags/note', 'tags/c-', 'tags/what-', 'tags/100-', 'tags/parent/child', 'tags/a/b']
    .map(dir => `${dir}/index.html`);

  ok('check');
  const inventory = JSON.parse(ok('inventory', '--format', 'json'));
  const planned = inventory.entries
    .filter(row => row.status === 'planned' && /^tags\/(?!index\.html$)/.test(row.path))
    .map(row => row.path).sort();
  assert.deepEqual(planned, [...expected].sort());
  assert.equal(existsSync(out), false, 'check and inventory must not write output');

  ok('build');
  const walk = dir => readdirSync(dir, { withFileTypes: true }).flatMap(entry =>
    entry.isDirectory() ? walk(join(dir, entry.name)) : [join(dir, entry.name)]);
  const html = walk(out).filter(path => path.endsWith('.html'));
  const emitted = html.map(path => relative(out, path))
    .filter(path => /^tags\/(?!index\.html$)/.test(path)).sort();
  assert.deepEqual(emitted, planned, 'emitted tag pages must match the inventory plan');

  const hrefs = new Set();
  for (const path of html) {
    for (const [, href] of readFileSync(path, 'utf8').matchAll(/href="(\/tags\/[^"]*)"/g)) hrefs.add(href);
  }
  for (const href of hrefs) {
    assert.doesNotMatch(href, /[#?%\\]/, `tag link ${href} leaves its route`);
    assert.ok(existsSync(join(out, href, 'index.html')), `tag link ${href} has no page`);
  }
  for (const dir of expected.map(path => path.replace(/index\.html$/, ''))) assert.ok(hrefs.has(`/${dir}`));

  // `#note` and `note` are one tag: one page lists both notes.
  const note = readFileSync(join(out, 'tags/note/index.html'), 'utf8');
  assert.match(note, /href="\/notes\/alpha\/"/);
  assert.match(note, /href="\/notes\/beta\/"/);
  assert.doesNotMatch(readFileSync(join(out, 'notes/alpha/index.html'), 'utf8'), />#note</);

  // Routes that would escape or alias a directory are rejected before output.
  rmSync(out, { recursive: true, force: true });
  add('alpha.md', 'Alpha', '"/lead"');
  const rejected = run('check', '--format', 'json');
  assert.notEqual(rejected.status, 0);
  const violations = JSON.parse(rejected.stdout).violations;
  assert.equal(violations.length, 1, rejected.stdout);
  assert.match(violations[0].message, /empty path component/);
  assert.notEqual(run('build').status, 0);
  assert.equal(existsSync(join(out, 'tags/lead/index.html')), false);
  console.log('Tag routes: check, inventory, emitted pages, rendered links and rejected segments passed');
} finally {
  rmSync(root, { recursive: true, force: true });
}
