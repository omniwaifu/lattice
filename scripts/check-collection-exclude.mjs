import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// Vaults keep note templates beside notes, full of placeholders such as
// `{{date}}` that fail any schema. A recursive collection's `exclude` list
// leaves those folders out before validation, while inventory still names
// every excluded note so nothing goes missing without a trace.
const root = mkdtempSync(join(tmpdir(), 'lattice-collection-exclude-'));
try {
  const cli = process.env.LATTICE_NATIVE_CLI ?? process.execPath;
  const args = process.env.LATTICE_NATIVE_CLI ? [] :
    [resolve('_build/js/debug/build/kurisu/lattice/cmd/main/main.js')];
  const content = join(root, 'content');
  const notes = join(content, 'notes');
  const out = join(root, 'dist');
  const cfg = join(root, 'site.cfg');
  const collections = join(root, 'collections.cfg');
  for (const dir of ['Templates/Meetings', 'Daily']) mkdirSync(join(notes, dir), { recursive: true });
  mkdirSync(join(content, 'data'));
  const put = (file, text) => writeFileSync(join(notes, file), text);
  put('Templates/Daily.md', '---\ntitle: "{{title}}"\ndate: {{date}}\n---\n[[{{yesterday}}]]\n');
  put('Templates/Meetings/Weekly.md', 'Template without frontmatter.\n');
  put('Templates.md', '---\ntitle: Using templates\n---\nA note beside the folder, not in it.\n');
  put('Daily/2026-01-01.md', '---\ntitle: New year\ndate: 2026-01-01\n---\nSee [[Templates]].\n');
  const site = `title = Vault\nbase_url = https://example.test\n`;
  const section = `dir = ${notes}\nrecursive = true\nschema = title:String,date:Optional[Date]\n`;

  function run(command, ...flags) {
    const result = spawnSync(cli, [
      ...args, command, content, '-o', out, '--config', cfg, ...flags,
    ], { cwd: root, encoding: 'utf8', timeout: 30_000 });
    assert.ifError(result.error);
    return result;
  }
  const json = (command, ...flags) => JSON.parse(run(command, '--format', 'json', ...flags).stdout);

  // Without exclude, the templates are ordinary notes with errors.
  writeFileSync(cfg, `${site}collections_file = ${collections}\n`);
  writeFileSync(collections, `[notes]\n${section}`);
  const control = json('check').violations.map(v => v.path);
  for (const file of ['Templates/Daily.md', 'Templates/Meetings/Weekly.md']) {
    assert.ok(control.some(path => path.endsWith(`notes/${file}`)), `control check lacks ${file}`);
  }

  const excludedRows = [
    'notes/templates/daily/index.html',
    'notes/templates/meetings/weekly/index.html',
  ];
  for (const [form, config] of [
    ['collections.cfg', () => {
      writeFileSync(cfg, `${site}collections_file = ${collections}\n`);
      writeFileSync(collections, `[notes]\n${section}exclude = Templates/\n`);
    }],
    ['inline', () => writeFileSync(cfg, `${site}\n[[collections]]\nname = notes\n${section}exclude = Templates\n`)],
  ]) {
    config();
    const checked = run('check', '--format', 'json');
    assert.equal(checked.status, 0, `${form}: ${checked.stdout}${checked.stderr}`);
    assert.deepEqual(JSON.parse(checked.stdout).violations, []);
    const entries = json('inventory').entries;
    const excluded = entries.filter(row => row.status === 'excluded');
    assert.deepEqual(excluded.map(row => row.path), excludedRows, form);
    assert.ok(excluded.every(row => row.reason === "excluded by the collection's exclude setting"), form);
    assert.ok(entries.some(row => row.status === 'planned' && row.path === 'notes/templates/index.html'), form);
    assert.equal(existsSync(out), false, 'check and inventory must not write output');

    assert.equal(run('build').status, 0, form);
    assert.equal(existsSync(join(out, 'notes/templates/daily')), false, form);
    assert.ok(existsSync(join(out, 'notes/templates/index.html')), form);
    assert.doesNotMatch(readFileSync(join(out, 'search-index.json'), 'utf8'), /\{\{/, form);
    rmSync(out, { recursive: true, force: true });
  }

  // An entry outside the collection is a configuration error in either form.
  for (const config of [
    () => {
      writeFileSync(cfg, `${site}collections_file = ${collections}\n`);
      writeFileSync(collections, `[notes]\n${section}exclude = ../Shared\n`);
    },
    () => writeFileSync(cfg, `${site}\n[[collections]]\nname = notes\n${section}exclude = /Templates\n`),
  ]) {
    config();
    const rejected = run('check');
    assert.notEqual(rejected.status, 0);
    assert.match(rejected.stdout + rejected.stderr, /exclude entries must be relative paths inside the collection/);
  }
  console.log('collection exclude: templates skipped by check and build, listed as excluded by inventory, in both config forms');
} finally {
  rmSync(root, { recursive: true, force: true });
}
