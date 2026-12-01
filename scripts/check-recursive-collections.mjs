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
  const r = spawnSync(process.env.LATTICE_NATIVE_CLI ? cli : process.execPath,
    [...(process.env.LATTICE_NATIVE_CLI ? [] : [cli]), command, content, '--config', config, '-o', output, ...flags], { encoding: 'utf8' });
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
