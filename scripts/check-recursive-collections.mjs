import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const root = mkdtempSync(join(tmpdir(), 'lattice-recursive-'));
const content = join(root, 'content'), output = join(root, 'dist');
const config = join(root, 'site.cfg'), collections = join(root, 'collections.cfg');
const cli = process.env.LATTICE_NATIVE_CLI ?? fileURLToPath(new URL('../_build/js/debug/build/kurisu/lattice/cmd/main/main.js', import.meta.url));
const put = (path, text) => { mkdirSync(dirname(path), { recursive: true }); writeFileSync(path, text); };
const snapshot = dir => readdirSync(dir, { recursive: true, withFileTypes: true }).filter(e => e.isFile()).map(e => [join(e.parentPath, e.name), readFileSync(join(e.parentPath, e.name), 'hex')]).sort();
const run = (command, flags = [], status = 0) => {
  const outputIndex = flags.lastIndexOf('-o');
  const target = outputIndex < 0 ? output : flags[outputIndex + 1];
  flags = flags.filter((_, i) => flags[i] !== '-o' && (i === 0 || flags[i - 1] !== '-o'));
  const r = spawnSync(process.env.LATTICE_NATIVE_CLI ? cli : process.execPath,
    [...(process.env.LATTICE_NATIVE_CLI ? [] : [cli]), command, content, '--config', config, '-o', target, ...flags], { encoding: 'utf8' });
  assert.equal(r.status, status, r.stdout + r.stderr);
  return r.stdout;
};
mkdirSync(join(root, 'data'));
put(config, `title = Nested fixture
base_url = https://example.test
collections_file = ${collections}
templates_dir = ${root}/templates
data_dir = ${root}/data
standalone_dir = ${root}/standalone
allow_missing_frontmatter = true
static_allowlist = []
`);
put(collections, `[notes]\ndir = ${content}/notes\nschema = title:Optional[String]\n`);
put(join(content, 'notes/top.md'), 'Top');
put(join(content, 'notes/a/index.md'), '---\nbroken metadata\nNESTED_CANARY');
put(join(content, 'unconfigured/deeper/note.md'), 'NESTED_CANARY');
const before = snapshot(content);
const inventory = JSON.parse(run('inventory', ['--format', 'json']));
const checked = JSON.parse(run('check', ['--format', 'json']));
const expected = [join(content, 'notes/a'), join(content, 'unconfigured')].sort();
assert.deepEqual(inventory.diagnostics.filter(d => d.code === 'source_coverage').map(d => d.path).sort(), expected);
assert.deepEqual(checked.warnings.map(w => w.path).sort(), expected);
assert.ok(checked.warnings.every(w => w.code === 'source_coverage' && w.message.includes('uninspected child directory')));
assert.deepEqual(checked.warnings.map(w => [w.path, w.message]).sort(), inventory.diagnostics.filter(d => d.code === 'source_coverage').map(d => [d.path, d.message]).sort());
assert.equal(inventory.entries.filter(e => e.kind === 'page' && e.status === 'planned').length, 1);
assert.equal(existsSync(output), false);
assert.deepEqual(snapshot(content), before);
console.log('source coverage CLI parity passed');

// Opt in: preserve top-level routes while retaining nested directory identity.
put(collections, `[notes]\ndir = ${content}/notes\nrecursive = true\nschema = title:Optional[String]\n`);
put(join(content, 'notes/top.md'), '[[a/index|First]] [[b/index.md|Second]] [[Deep Folder/🧠 100%|Unicode]] [[unique]]');
put(join(content, 'notes/a/index.md'), 'First index');
put(join(content, 'notes/b/index.md'), 'Second index');
put(join(content, 'notes/a/unique.md'), 'Unique');
put(join(content, 'notes/Deep Folder/🧠 100%.md'), 'Unicode');
let report = JSON.parse(run('inventory', ['--format', 'json']));
assert.ok(report.ready);
assert.deepEqual(report.diagnostics.filter(d => d.code === 'source_coverage').map(d => d.path), [join(content, 'unconfigured')]);
assert.equal(report.entries.filter(e => e.kind === 'page' && e.status === 'planned').length, 5);
run('check');
assert.equal(existsSync(output), false);
run('build', ['--strict-wikilinks']);
for (const route of ['top', 'a/index', 'b/index', 'a/unique', 'deep-folder/🧠-100-']) {
  assert.ok(existsSync(join(output, 'notes', route, 'index.html')), route);
}
let html = readFileSync(join(output, 'notes/top/index.html'), 'utf8');
for (const route of ['a/index', 'b/index', 'a/unique', 'deep-folder/🧠-100-']) {
  assert.ok(html.includes(`href="/notes/${route}/"`), route);
}
// Ambiguity is a hard error even in ordinary build; retain previous bytes.
const published = snapshot(output);
put(join(content, 'notes/top.md'), '[[index]]');
let check = JSON.parse(run('check', ['--format', 'json'], 1));
assert.ok(check.violations.some(v => v.kind === 'broken_wikilink' && v.message.includes('ambiguous target')));
report = JSON.parse(run('inventory', ['--format', 'json'], 1));
assert.ok(report.diagnostics.some(d => d.code === 'E004' && d.message.includes('ambiguous target')));
run('build', [], 1);
assert.deepEqual(snapshot(output), published);
// A top-level basename is ambiguous too; the collection-qualified form works.
put(join(content, 'notes/index.md'), 'Root index');
run('check', [], 1);
put(join(content, 'notes/top.md'), '[[notes/index]] [[a/index]]');
run('check');
run('build', ['--strict-wikilinks']);
html = readFileSync(join(output, 'notes/top/index.html'), 'utf8');
assert.ok(html.includes('href="/notes/index/"'));
assert.ok(html.includes('href="/notes/a/index/"'));
// Public selection must precede basename ambiguity, alias ownership and advice.
const publicNote = body => `---\nvisibility: public\n---\n${body}`;
for (const rel of ['index.md', 'a/index.md', 'b/index.md', 'a/unique.md', 'Deep Folder/🧠 100%.md']) {
  put(join(content, 'notes', rel), publicNote(rel));
}
put(join(content, 'notes/top.md'), publicNote('[[unique]] [[a/unique]]'));
put(join(content, 'notes/private/unique.md'), '---\nvisibility: private\naliases: [unique]\n---\nPRIVATE_CANARY');
const publicOutput = join(root, 'public-release');
const publicFlags = ['--audience', 'public', '-o', publicOutput];
run('check', publicFlags);
report = JSON.parse(run('inventory', ['--format', 'json', '--fresh-output', ...publicFlags]));
assert.ok(report.entries.some(e => e.source?.endsWith('private/unique.md') && e.status === 'excluded'));
run('build', ['--fresh-output', ...publicFlags]);
html = readFileSync(join(publicOutput, 'notes/top/index.html'), 'utf8');
assert.equal((html.match(/href="\/notes\/a\/unique\/"/g) ?? []).length, 2);
assert.ok(!JSON.stringify(snapshot(publicOutput)).includes(Buffer.from('PRIVATE_CANARY').toString('hex')));
put(join(content, 'notes/top.md'), publicNote('[[private/uniqe]]'));
check = JSON.parse(run('check', ['--format', 'json', ...publicFlags, '-o', join(root, 'unused')], 1));
assert.ok(!JSON.stringify(check).includes('Nearby valid targets'));
// Invalid recursive settings must not silently behave as flat mode.
put(collections, `[notes]\ndir = ${content}/notes\nrecursive = maybe\nschema = title:Optional[String]\n`);
assert.match(run('check', [], 1), /recursive must be true or false/);
console.log('recursive collection routes, ambiguity and public projection passed');

// Inline declarations use the same route policy, including mixed-case names.
put(config, readFileSync(config, 'utf8').replace(/^collections_file = .*\n/m, '') +
  `\n[[collections]]\nname = Notes\ndir = ${content}/notes\nrecursive = true\nschema = title:Optional[String]\n`);
put(join(content, 'notes/top.md'), publicNote('[[Notes/a/unique]] [[Notes/index]]'));
const inlineFlags = ['--audience', 'public', '-o', join(root, 'inline-release')];
run('check', inlineFlags);
run('build', ['--fresh-output', ...inlineFlags]);
html = readFileSync(join(root, 'inline-release/Notes/top/index.html'), 'utf8');
assert.ok(html.includes('href="/Notes/a/unique/"'));
assert.ok(html.includes('href="/Notes/index/"'));
console.log('Inline recursive collections preserve mixed-case routes with normalized wiki lookup');
