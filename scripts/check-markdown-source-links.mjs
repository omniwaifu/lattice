import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// Vaults link notes by source path, `[Setup](Setup%20Guide.md)`. Those links
// once published unchanged and reached no page. Build must publish them as the
// page URL that inventory plans, and the local link audit must report only the
// links that still name no published page.
const root = mkdtempSync(join(tmpdir(), 'lattice-source-links-'));
try {
  const cli = process.env.LATTICE_NATIVE_CLI ?? process.execPath;
  const args = process.env.LATTICE_NATIVE_CLI ? [] :
    [resolve('_build/js/debug/build/kurisu/lattice/cmd/main/main.js')];
  const content = join(root, 'content');
  const notes = join(content, 'notes');
  const out = join(root, 'dist');
  const cfg = join(root, 'site.cfg');
  const collections = join(root, 'collections.cfg');
  mkdirSync(join(notes, 'Guides'), { recursive: true });
  mkdirSync(join(notes, 'Café'), { recursive: true });
  mkdirSync(join(content, 'data'));
  mkdirSync(join(content, 'standalone'));
  writeFileSync(cfg, `title = Source links\nbase_url = https://example.test\ncollections_file = ${collections}\n`);
  writeFileSync(collections, `[notes]\ndir = ${notes}\nrecursive = true\nschema = title:String\n`);
  const put = (file, text) => writeFileSync(join(notes, file), text);
  put('alpha.md', '---\ntitle: Alpha\n---\n[Setup](Guides/Setup%20Guide.md#install) [Missing][missing] [Dessert](Caf%C3%A9/Cr%C3%A8me%20br%C3%BBl%C3%A9e.md) and [installation][setup].\n\n[missing]: Missing.md\n[setup]: Guides/Setup%20Guide.md#install\n');
  put('Guides/Setup Guide.md', '---\ntitle: Setup Guide\n---\nInstall\n-------\n\n[Back](../alpha.md)\n');
  put('Café/Crème brûlée.md', '---\ntitle: Crème brûlée\n---\nDessert.\n');
  writeFileSync(join(content, 'standalone/manual.md'), '---\ntitle: Manual\n---\n[Guide][g]\n\n[g]: ../notes/Guides/Setup%20Guide.md#install\n');
  // The 404 page sits in the content root, outside the collection.
  writeFileSync(join(content, '404.md'), '---\ntitle: Not found\n---\n[Start][home]\n\n[home]: notes/alpha.md\n');

  function run(command, ...flags) {
    const result = spawnSync(cli, [
      // Relative content beside an absolute collection dir: one source identity.
      ...args, command, 'content', '-o', out, '--config', cfg, ...flags,
    ], { cwd: root, encoding: 'utf8', timeout: 30_000 });
    assert.ifError(result.error);
    return result;
  }
  function ok(command, ...flags) {
    const result = run(command, ...flags);
    assert.equal(result.status, 0, result.stdout + result.stderr);
    return result.stdout;
  }

  // Read-only audit: only the link to a missing source is reported.
  const audit = run('check', '--local-links', '--format', 'json');
  assert.equal(audit.status, 1, audit.stdout + audit.stderr);
  const violations = JSON.parse(audit.stdout).violations;
  assert.deepEqual(violations.map(v => v.kind), ['broken_local_link']);
  assert.match(violations[0].message, /^local link 'Missing\.md': /);
  const planned = new Set(JSON.parse(ok('inventory', '--format', 'json')).entries
    .filter(row => row.status === 'planned').map(row => row.path));
  assert.equal(existsSync(out), false, 'check and inventory must not write output');

  // The strict build rejects the same link before writing anything.
  const strict = run('build', '--strict-local-links');
  assert.notEqual(strict.status, 0);
  assert.match(strict.stdout + strict.stderr, /Missing\.md/);
  assert.equal(existsSync(join(out, 'notes')), false, 'a rejected strict build must not write pages');

  ok('build');
  const alpha = readFileSync(join(out, 'notes/alpha/index.html'), 'utf8');
  const guide = readFileSync(join(out, 'notes/guides/setup-guide/index.html'), 'utf8');
  assert.match(alpha, /<a href="\/notes\/guides\/setup-guide\/#install">Setup<\/a>/);
  assert.match(alpha, /<a href="\/notes\/guides\/setup-guide\/#install">installation<\/a>/);
  assert.match(alpha, /<a href="Missing\.md">Missing<\/a>/, 'unresolved links stay as written');
  assert.match(guide, /<a href="\/notes\/alpha\/">Back<\/a>/);
  assert.match(readFileSync(join(out, 'manual/index.html'), 'utf8'), /<a href="\/notes\/guides\/setup-guide\/#install">Guide<\/a>/);
  const search = JSON.parse(readFileSync(join(out, 'search-index.json'), 'utf8'));
  assert.equal(search.find(row => row.url === '/notes/guides/setup-guide/').excerpt, 'Back');
  assert.equal(search.find(row => row.url === '/notes/alpha/').excerpt, 'Setup Missing Dessert and installation.');
  const dessert = alpha.match(/<a href="([^"]*)">Dessert<\/a>/)[1];
  assert.ok(existsSync(join(out, decodeURIComponent(dessert), 'index.html')), `${dessert} was not emitted`);
  assert.match(readFileSync(join(out, '404.html'), 'utf8'), /<a href="\/notes\/alpha\/">Start<\/a>/);
  // Each rewritten link names a planned page, and its fragment an emitted id.
  for (const [href, page] of [['/notes/guides/setup-guide/', guide], ['/notes/alpha/', alpha]]) {
    assert.ok(planned.has(href.slice(1) + 'index.html'), `${href} is not planned`);
    assert.ok(existsSync(join(out, href, 'index.html')), `${href} was not emitted`);
    if (page === guide) assert.match(page, /id="install"/);
  }

  put('alpha.md', '---\ntitle: Alpha\n---\n[Setup](Guides/Setup%20Guide.md#install)\n');
  ok('check', '--local-links');
  ok('build', '--strict-local-links');

  // A public export never turns a link to an unselected note into a page URL:
  // the link stays unresolved and the export fails before writing.
  writeFileSync(cfg, readFileSync(cfg, 'utf8') + 'static_allowlist = []\n');
  writeFileSync(collections, `[notes]\ndir = ${notes}\nrecursive = true\nschema = title:String,visibility:Optional[String]\n`);
  put('alpha.md', '---\ntitle: Alpha\nvisibility: public\n---\n[Setup][guide]\n\n[guide]: Guides/Setup%20Guide.md\n');
  put('Guides/Setup Guide.md', '---\ntitle: Setup Guide\nvisibility: private\n---\nPrivate.\n');
  rmSync(out, { recursive: true, force: true });
  const exported = run('build', '--audience', 'public', '--fresh-output');
  assert.notEqual(exported.status, 0);
  assert.match(exported.stdout + exported.stderr, /local link 'Guides\/Setup%20Guide\.md'/);
  assert.equal(existsSync(out), false, 'a rejected public export must not write output');
  // An explicit audience always audits; the opt-out cannot hide this link.
  const projected = run('check', '--audience', 'public', '--no-local-links', '--format', 'json');
  assert.equal(projected.status, 1, projected.stdout + projected.stderr);
  assert.ok(JSON.parse(projected.stdout).violations.some(v => v.kind === 'broken_local_link'), projected.stdout);
  console.log('source links: published as planned page URLs; audit reports only unresolved sources');
} finally {
  rmSync(root, { recursive: true, force: true });
}
