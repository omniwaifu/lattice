// Damaged, unreadable and changing inputs through the CLI: text that is not
// UTF-8 must stop check and build alike instead of being published with
// characters missing, and other files may come and go in a vault directory.
import { cliPrefix, executable } from './cli-under-test.mjs';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { Worker } from 'node:worker_threads';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';

const root = mkdtempSync(join(tmpdir(), 'lattice-file-reading-'));
const write = (path, data) => { mkdirSync(dirname(join(root, path)), { recursive: true }); writeFileSync(join(root, path), data); };
const latin1 = text => Buffer.from(text, 'latin1');
const lattice = (command, ...args) => {
  const result = spawnSync(executable, [...cliPrefix, command, ...args], { cwd: root, encoding: 'utf8', timeout: 30_000 });
  assert.ifError(result.error);
  return result;
};
const site = (command, ...args) => lattice(command, 'content', '-c', 'site.cfg', ...args);
const output = result => result.stdout + result.stderr;
const passes = (command, ...args) => {
  const result = site(command, ...args);
  assert.equal(result.status, 0, `${command}: ${result.signal ?? ''} ${output(result)}`);
};
const rejects = (path, ...expected) => {
  for (const command of ['check', 'inventory', 'build']) {
    const result = site(command);
    assert.equal(result.status, 1, `${path} ${command}: ${output(result)}`);
    for (const text of [path, ...expected]) assert.ok(output(result).includes(text), `${path} ${command}: ${output(result)}`);
    assert.equal(existsSync(join(root, 'dist')), false, `${path} ${command} must not publish`);
  }
};
const note = body => `---\ntitle: Sample\n---\n${body}\n`;
const inputs = {
  'content/posts/sample.md': `\ufeff${note('café 😀')}`,
  'site.cfg': 'title = Fixture\nbase_url = https://example.test\ntemplates_dir = templates\ndata_dir = data\nstandalone_dir = pages\ncollections_file = collections.cfg\noutput_dir = dist\n',
  'collections.cfg': '[posts]\nschema = title:String\ndir = content/posts\n',
  'data/site.toml': 'owner = "Ada"\n',
  'templates/page.html': '<main>{{content}}</main><footer>{{data.site.owner}}</footer>{{include: part.html}}',
  'templates/part.html': '<p>Shared part</p>',
  'content/about.md': note('About.'),
  'content/404.md': note('Missing.'),
  'pages/standalone.md': note('Standalone.'),
};

try {
  for (const [path, text] of Object.entries(inputs)) write(path, text);
  // Static files are bytes, not text.
  write('content/static/photo.bin', Buffer.from([0xff, 0xfe, 0xe9]));
  for (const command of ['check', 'inventory', 'build']) passes(command);
  const page = join(root, 'dist/posts/sample/index.html');
  const published = readFileSync(page, 'utf8');
  assert.ok(published.includes('café 😀') && published.includes('<footer>Ada</footer><p>Shared part</p>'), published);
  assert.deepEqual([...readFileSync(join(root, 'dist/static/photo.bin'))], [0xff, 0xfe, 0xe9]);

  // A later decoding failure must leave the previous publication intact.
  const statePaths = ['.lattice-manifest.json', '.lattice-cache'].map(name => join(root, 'dist', name));
  const stateBytes = statePaths.map(path => readFileSync(path));
  write('content/posts/sample.md', latin1(note('caf\xe9')));
  const damaged = site('build');
  assert.equal(damaged.status, 1, output(damaged));
  assert.match(output(damaged), /sample\.md: not valid UTF-8/);
  assert.equal(readFileSync(page, 'utf8'), published);
  statePaths.forEach((path, i) => assert.deepEqual(readFileSync(path), stateBytes[i]));
  write('content/posts/sample.md', inputs['content/posts/sample.md']);

  // Lattice's own state files are rebuilt, not trusted or treated as input.
  for (const state of ['.lattice-manifest.json', '.lattice-cache']) {
    assert.ok(existsSync(join(root, 'dist', state)), state);
    write(join('dist', state), latin1('{"caf\xe9'));
    passes('build');
    assert.equal(readFileSync(page, 'utf8'), published);
  }
  rmSync(join(root, 'dist'), { recursive: true });

  for (const [path, text] of Object.entries(inputs)) {
    write(path, Buffer.concat([Buffer.from(text), latin1('\ncaf\xe9 **bold**\nlast line\n')]));
    const line = text.split('\n').length + 1;
    rejects(path, `not valid UTF-8 (line ${line})`);
    write(path, text);
  }
  write('content/posts/sample.md', latin1('sm\xf8\nsecond line\nthird'));
  const report = JSON.parse(site('check', '--format', 'json').stdout);
  const violation = report.violations.find(v => v.message.includes('content/posts/sample.md: not valid UTF-8 (line 1)'));
  assert.equal(violation?.code, 'E011', JSON.stringify(report));
  write('content/posts/sample.md', inputs['content/posts/sample.md']);

  write('old.xml', latin1('https://example.test/caf\xe9/\n'));
  const moved = site('check', '--previous-sitemap', 'old.xml');
  assert.equal(moved.status, 1, output(moved));
  assert.ok(output(moved).includes('old.xml: not valid UTF-8'), output(moved));
  const compared = lattice('inventory-diff', '--before', 'old.xml', '--after', 'old.xml');
  assert.equal(compared.status, 1, output(compared));
  assert.ok(output(compared).includes('old.xml: not valid UTF-8'), output(compared));

  if (process.getuid?.() === 0) {
    console.log('Skipped unreadable directories: root can read every directory');
  } else {
    for (const path of ['content/posts', 'data', 'content/static/locked']) {
      mkdirSync(join(root, path), { recursive: true });
      chmodSync(join(root, path), 0o000);
      try { rejects(path); } finally { chmodSync(join(root, path), 0o755); }
    }
  }
  passes('check');

  // Keep changing directory membership while the CLI lists and watches data/.
  // A shared counter reports progress even while spawnSync blocks the event loop.
  for (let i = 0; i < 3000; i++) write(`data/still-${i}.tmp`, '');
  const rounds = new Int32Array(new SharedArrayBuffer(4));
  const churn = new Worker(`
    const { rmSync, writeFileSync } = require('node:fs');
    const { workerData: { dir, rounds } } = require('node:worker_threads');
    const files = Array.from({ length: 300 }, (_, i) => dir + '/moving-' + i + '.tmp');
    for (;;) {
      for (const path of files) writeFileSync(path, '');
      for (const path of files) rmSync(path);
      Atomics.add(rounds, 0, 1);
      Atomics.notify(rounds, 0);
    }`, { eval: true, workerData: { dir: join(root, 'data'), rounds } });
  try {
    const waitForChange = before => assert.notEqual(
      Atomics.wait(rounds, 0, before, 10_000), 'timed-out', 'directory changes stalled',
    );
    waitForChange(0);
    for (let run = 0; run < 20; run++) {
      const before = Atomics.load(rounds, 0);
      passes(run % 2 ? 'check' : 'build', ...(run % 2 ? [] : ['--force']));
      waitForChange(before);
    }
  } finally {
    await churn.terminate();
  }
  assert.ok(readFileSync(page, 'utf8').includes('<footer>Ada</footer>'));
  console.log('File reading: invalid UTF-8, unreadable directories and concurrent directory changes passed');
} finally {
  rmSync(root, { recursive: true, force: true });
}
