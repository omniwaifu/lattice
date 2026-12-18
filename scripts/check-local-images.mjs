// Plain check reports a local image the published page cannot load, and says
// whether the file is missing, left out of the static directory or allowlist,
// or published under another URL. Ordinary build is unchanged.
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, readdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
const native = process.env.LATTICE_NATIVE_CLI;
const cli = native ?? process.env.LATTICE_CLI ?? fileURLToPath(new URL('../_build/js/debug/build/kurisu/lattice/cmd/main/main.js', import.meta.url));
const root = mkdtempSync(join(tmpdir(), 'lattice-local-images-'));
for (const dir of ['content/notes/assets', 'content/static/figures', 'content/extra', 'content/data', 'templates']) mkdirSync(join(root, dir), { recursive: true });
writeFileSync(join(root, 'collections.cfg'), '[notes]\ndir = content/notes\nschema = title:String\n');
writeFileSync(join(root, 'templates/page.html'), '<html><body>{{content}}</body></html>');
for (const file of ['notes/assets/pic.png', 'static/figures/plot.png', 'extra/pic.png']) writeFileSync(join(root, 'content', file), 'synthetic image');
const configure = (base, extra = '') => writeFileSync(join(root, 'site.cfg'),
  `title = Images\nbase_url = ${base}\ntemplates_dir = templates\ncollections_file = collections.cfg\noutput_dir = dist\n${extra}`);
const put = body => writeFileSync(join(root, 'content/notes/source.md'), `---\ntitle: Source\n---\n${body}\n`);
const run = (command, flags = []) => spawnSync(native ? cli : process.execPath,
  [...(native ? [] : [cli]), command, 'content', '-c', 'site.cfg', ...flags],
  { cwd: root, encoding: 'utf8', timeout: 30000 });
const status = (command, flags, expected) => {
  const r = run(command, flags);
  assert.equal(r.status, expected, `${command} ${flags.join(' ')}\n${r.stdout}${r.stderr}`);
  return r;
};
const snapshot = () => {
  try {
    return Object.fromEntries(readdirSync(join(root, 'dist'), { recursive: true, withFileTypes: true })
      .filter(e => e.isFile()).map(e => [join(e.parentPath, e.name), readFileSync(join(e.parentPath, e.name), 'hex')]));
  } catch { return null; }
};
const vault = file => 'content/' + file;

const broken = [
  ['/', 'missing.png', ['no file exists at', vault('notes/missing.png')]],
  ['/', '/static/absent.png', ['no file exists at', 'content/static/absent.png']],
  ['/', 'assets/pic.png', [vault('notes/assets/pic.png'), "outside the static directory 'static'"]],
  ['/', '/extra/pic.png', ['content/extra/pic.png', "outside the static directory 'static'"]],
  ['/', '../static/figures/plot.png', ["is published at '/static/figures/plot.png', not at '/notes/static/figures/plot.png'"]],
  ['/wiki', '../static/figures/plot.png', ["is published at '/wiki/static/figures/plot.png', not at '/wiki/notes/static/figures/plot.png'"]],
  ['/wiki', '/static/figures/plot.png', ['outside the configured publication base path']],
  ['/', '/static/figures/plot.png', ['static_allowlist does not publish it'], 'static_allowlist = []\n'],
  ['/', '../static/figures/plot.png', ["is published at '/static/figures/plot.png'"], 'static_dir = ./static/\n'],
  ['/', './sub/../../missing.png', ['no file exists at', 'content/missing.png']],
];
for (const [base, src, messages, extra = ''] of broken) {
  configure(base, extra);
  put(`![Plot](${src})`);
  rmSync(join(root, 'dist'), { recursive: true, force: true });
  const checked = status('check', ['--format', 'json'], 1);
  assert.equal(snapshot(), null, 'check wrote output');
  const errors = JSON.parse(checked.stdout).violations;
  assert.equal(errors.length, 1, checked.stdout);
  const [error] = errors;
  assert.equal(error.code, 'E014');
  assert.equal(error.kind, 'broken_local_link');
  assert.equal(error.line, 4);
  for (const message of messages) assert.ok(error.message.includes(message), `${src}: ${error.message}`);
  // A strict build rejects the page before writing; ordinary build publishes as written.
  status('build', ['--strict-local-links'], 1);
  assert.equal(snapshot(), null, 'strict build wrote output');
  status('build', [], 0);
  const page = readFileSync(join(root, 'dist/notes/source/index.html'), 'utf8');
  assert.ok(page.includes(`src="${src}"`), page);
}

// Images that ship pass every mode, including from a mounted site.
for (const [base, src] of [['/', '/static/figures/plot.png'], ['/', '../../static/figures/plot.png'], ['/wiki', '/wiki/static/figures/plot.png']]) {
  configure(base, 'static_allowlist = ["figures/plot.png"]\n');
  put(`![Plot](${src})`);
  rmSync(join(root, 'dist'), { recursive: true, force: true });
  status('check', [], 0);
  status('build', ['--strict-local-links'], 0);
  assert.equal(readFileSync(join(root, 'dist/static/figures/plot.png'), 'utf8'), 'synthetic image');
}

// The audit opt-out still applies.
configure('/');
put('![Plot](missing.png)');
status('check', ['--no-local-links'], 0);
console.log('Local images: missing files, files outside static_dir or static_allowlist, wrong published URLs, base paths, strict-build parity and unchanged ordinary build passed');
