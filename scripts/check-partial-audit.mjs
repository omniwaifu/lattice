// Errors in one note must neither hide broken links elsewhere nor invent any:
// everything that note would publish is unknown until it is repaired.
import { executable, cliPrefix } from './cli-under-test.mjs';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { spawnSync } from 'node:child_process';

const root = mkdtempSync(join(tmpdir(), 'lattice-partial-audit-'));
const write = (path, text) => { mkdirSync(dirname(join(root, path)), { recursive: true }); writeFileSync(join(root, path), text); };
const check = (status, args = []) => {
  const result = spawnSync(executable, [...cliPrefix, 'check', '--format', 'json', ...args], { cwd: root, encoding: 'utf8', timeout: 30_000 });
  assert.ifError(result.error);
  assert.equal(result.status, status, result.stdout + result.stderr);
  const report = JSON.parse(result.stdout);
  return { ...report, codes: report.violations.map(v => v.code).sort(), partial: (report.warnings ?? []).some(w => w.code === 'W003') };
};
const messages = report => report.violations.map(v => v.message).join('\n');

try {
  for (const base of ['https://example.test', 'https://example.test/wiki']) {
    const mount = new URL(base).pathname.replace(/\/$/, '');
    write('content/lattice.conf', `title = Partial\nbase_url = ${base}\ntemplates_dir = templates\ndata_dir = data\ncollections_file = collections.cfg\noutput_dir = dist\npage_size = 1\n`);
    write('collections.cfg', '[notes]\ndir = content/notes\nschema = title:String,date:Date,status:Optional[Enum["open","done"]],tags:Optional[Array[String]]\n\n[solo]\ndir = content/solo\nschema = title:String,status:Optional[Enum["open","done"]]\n');
    mkdirSync(join(root, 'data'), { recursive: true });
    for (const name of ['page', 'index']) write(`templates/${name}.html`, '<title>{{title}}</title><main>{{content}}</main>');
    write('content/index.md', '---\ntitle: Home\n---\nWelcome.\n');
    write('content/notes/other.md', '---\ntitle: Other\ndate: 2024-05-01\n---\n## Real\n\nText.\n');
    const broken = (status, fence = '---') => `---\ntitle: Broken\ndate: 2025-05-01\nstatus: ${status}\ntags: [rare]\nredirect_from: [/old-broken/]\n${fence}\n## Section\n\nSee [itself](#section) and [other](other.md#real).\n`;
    const solo = status => `---\ntitle: Only\nstatus: ${status}\n---\n## Alone\n`;
    const links = [
      '[[broken]]', '[[broken#Section]]', '[[only#Alone]]', '[page](broken.md)', '[heading](broken.md#section)',
      ...['/notes/broken/', '/old-broken/', '/tags/rare/', '/tags/', '/notes/', '/notes/page/2/', '/notes/archive/', '/notes/2025/', '/notes/2025/05/', '/solo/', '/solo/only/', '/feed.xml', '/notes/feed.xml', '/sitemap.xml'].map(url => `[x](${mount}${url})`),
    ];
    write('content/notes/hub.md', `---\ntitle: Hub\ndate: 2024-06-01\n---\n${links.join('\n\n')}\n`);

    // Control: with both notes repaired, every one of these links is valid.
    write('content/notes/broken.md', broken('open'));
    write('content/solo/only.md', solo('open'));
    assert.equal(check(0).partial, false);

    // So with them broken, only their own errors may be reported.
    write('content/notes/broken.md', broken('opne'));
    write('content/solo/only.md', solo('opne'));
    let report = check(1);
    assert.deepEqual(report.codes, ['E002', 'E002'], messages(report));
    assert.ok(report.partial, 'unjudged links are announced');

    // The same holds when the frontmatter cannot be read at all.
    write('content/notes/broken.md', broken('open', '').replace('tags: [rare]', 'tags: [rare'));
    report = check(1);
    assert.deepEqual(report.codes, ['E002', 'E003'], messages(report));
    assert.ok(report.partial);

    // Real breakage is reported in the same run, once each, from healthy and
    // set-aside notes alike.
    write('content/notes/broken.md', broken('opne').replace('[itself](#section)', 'itself') + '\n[gone](other.md#nope) ![x](missing.png)\n');
    write('content/solo/only.md', solo('open'));
    write('content/notes/hub.md', `---\ntitle: Hub\ndate: 2024-06-01\n---\n[[other#Unreal]] [[absent]] [a](${mount}/nowhere/) [b](${mount}/notes/brokn/)\n`);
    report = check(1);
    assert.deepEqual(report.codes, ['E002', 'E004', 'E004', 'E014', 'E014', 'E014', 'E014'], messages(report));
    assert.equal(report.violations.filter(v => v.path === 'content/notes/broken.md').length, 3);
    assert.equal(report.partial, false, 'nothing was left unjudged');
    assert.ok(!(report.warnings ?? []).some(w => w.code === 'W002'));
    assert.deepEqual(check(1, ['--no-local-links']).codes, ['E002', 'E004', 'E004']);
  }
  assert.equal(existsSync(join(root, 'dist')), false, 'check must not publish');

  // Ordinary and strict builds still refuse to publish around a broken note.
  for (const args of [[], ['--strict-local-links', '--strict-wikilinks']]) {
    const build = spawnSync(executable, [...cliPrefix, 'build', ...args], { cwd: root, encoding: 'utf8' });
    assert.equal(build.status, 1);
    assert.equal(existsSync(join(root, 'dist')), false);
  }

  // An explicit audience does not audit around errors; it says it stopped.
  write('content/lattice.conf', readFileSync(join(root, 'content/lattice.conf'), 'utf8') + 'static_allowlist = []\n');
  for (const path of ['index', 'notes/other', 'notes/broken', 'notes/hub', 'solo/only']) {
    const file = `content/${path}.md`;
    write(file, readFileSync(join(root, file), 'utf8').replace('---\n', '---\nvisibility: public\n'));
  }
  const audience = check(1, ['--audience', 'public', '-o', 'public']);
  assert.ok(audience.partial, messages(audience));
  console.log('Partial audit: unrelated note errors neither hide nor invent broken links, at the root and below a base path');
} finally {
  rmSync(root, { recursive: true, force: true });
}
