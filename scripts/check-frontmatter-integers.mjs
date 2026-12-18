// Frontmatter Int is the exact signed 64-bit range. Unix-millisecond timestamps
// and 13-digit ISBNs validate and render digit for digit, bounds compare
// exactly, and JSON diagnostics carry the authored digits rather than a double.
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
const native = process.env.LATTICE_NATIVE_CLI;
const cli = native ?? process.env.LATTICE_CLI ?? fileURLToPath(new URL('../_build/js/debug/build/kurisu/lattice/cmd/main/main.js', import.meta.url));
const root = mkdtempSync(join(tmpdir(), 'lattice-frontmatter-integers-'));
for (const dir of ['content/events', 'content/data', 'templates']) mkdirSync(join(root, dir), { recursive: true });
writeFileSync(join(root, 'collections.cfg'),
  '[events]\ndir = content/events\nschema = title:String,created:Int(min=1000000000000),isbn:Optional[Int],offset:Optional[Int]\n');
writeFileSync(join(root, 'site.cfg'), 'title = Events\nbase_url = /\ncontent_index_file = content-index.json\ntemplates_dir = templates\ncollections_file = collections.cfg\noutput_dir = dist\n');
writeFileSync(join(root, 'templates/page.html'),
  '<html><body><p id="created">{{page.created}}</p><p id="isbn">{{page.isbn}}</p><p id="offset">{{page.offset}}</p>{{content}}</body></html>');
const put = fields => writeFileSync(join(root, 'content/events/launch.md'), `---\ntitle: Launch\n${fields}---\nLaunched.\n`);
const run = (command, flags = []) => spawnSync(native ? cli : process.execPath,
  [...(native ? [] : [cli]), command, 'content', '-c', 'site.cfg', ...flags], { cwd: root, encoding: 'utf8', timeout: 30000 });

// Values past 2^53 are where a double would silently round.
const values = [
  ['1765929600000', '9781234567890', '-9223372036854775808'],
  ['9007199254740993', '9223372036854775807', '0'],
];
for (const [created, isbn, offset] of values) {
  put(`created: ${created}\nisbn: ${isbn}\noffset: ${offset}\n`);
  rmSync(join(root, 'dist'), { recursive: true, force: true });
  const checked = run('check', ['--format', 'json']);
  assert.equal(checked.status, 0, checked.stdout + checked.stderr);
  const built = run('build');
  assert.equal(built.status, 0, built.stdout + built.stderr);
  const html = readFileSync(join(root, 'dist/events/launch/index.html'), 'utf8');
  assert.ok(html.includes(`<p id="created">${created}</p>`), html);
  assert.ok(html.includes(`<p id="isbn">${isbn}</p>`), html);
  assert.ok(html.includes(`<p id="offset">${offset}</p>`), html);
  // No JSON index writes a frontmatter integer as a rounded number.
  for (const file of ['content-index.json', 'search-index.json', 'graph.json']) {
    const text = readFileSync(join(root, 'dist', file), 'utf8');
    assert.ok(!text.includes('9007199254740992') && !text.includes('1765929600000.0') && !/e\+1[0-9]/.test(text), file);
  }
}

// Bounds compare exactly, and the JSON diagnostic keeps every digit.
const failures = [
  ['created: 999999999999\n', 'created', 'got: 999999999999'],
  ['created: 1765929600000\nisbn: 9223372036854775808\n', 'isbn', 'outside the signed 64-bit range'],
  ['created: -9223372036854775809\n', 'created', 'outside the signed 64-bit range'],
];
for (const [fields, field, message] of failures) {
  put(fields);
  const checked = run('check', ['--format', 'json']);
  assert.equal(checked.status, 1, checked.stdout + checked.stderr);
  const report = JSON.parse(checked.stdout);
  const error = report.violations.find(v => v.kind === 'schema');
  assert.ok(error, checked.stdout);
  assert.ok(error.message.includes(field) && error.message.includes(message), error.message);
  // The raw JSON text, not just the parsed object, carries the exact digits.
  const digits = fields.match(new RegExp(`${field}: (-?\\d+)`))[1];
  assert.ok(checked.stdout.includes(digits), checked.stdout);
}
// An unquoted whole number is a number, however long. Before the 64-bit range,
// IDs past 2^31 were read as text; a String field now needs them quoted.
writeFileSync(join(root, 'collections.cfg'),
  '[events]\ndir = content/events\nschema = title:String,created:Int,isbn:Optional[Int],offset:Optional[Int],id:Optional[String]\n');
put('created: 1765929600000\nid: 202412170930\n');
const unquoted = run('check', ['--format', 'json']);
assert.equal(unquoted.status, 1, unquoted.stdout + unquoted.stderr);
const mismatch = JSON.parse(unquoted.stdout).violations.find(v => v.kind === 'schema');
assert.ok(mismatch.message.includes('found the number 202412170930; quote it to keep it as text'), mismatch.message);
put('created: 1765929600000\nid: "202412170930"\n');
const quoted = run('check');
assert.equal(quoted.status, 0, quoted.stdout + quoted.stderr);
console.log('Frontmatter integers: Unix milliseconds, 13-digit ISBNs, signed 64-bit bounds, exact template output and JSON diagnostics passed');
