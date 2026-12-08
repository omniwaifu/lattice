import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, readFileSync, writeFileSync, existsSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { setTimeout as delay } from 'node:timers/promises';

const root = mkdtempSync(join(tmpdir(), 'lattice-native-watch-'));
const cli = process.env.LATTICE_NATIVE_CLI ?? fileURLToPath(new URL('../_build/native/debug/build/kurisu/lattice/cmd/main/main.exe', import.meta.url));
for (const dir of ['content/posts', 'content/static', 'templates', 'data']) mkdirSync(join(root, dir), { recursive: true });
const config = join(root, 'content/lattice.conf');
const template = join(root, 'templates/page.html');
const source = join(root, 'content/posts/note.md');
const asset = join(root, 'content/static/example.txt');
const output = join(root, 'dist/posts/note/index.html');
writeFileSync(config, 'title = Native Watch\nbase_url = https://example.test\ntemplates_dir = templates\ndata_dir = data\ncollections_file = collections.cfg\noutput_dir = dist\n');
writeFileSync(join(root, 'collections.cfg'), '[posts]\ndir = content/posts\nschema = title:String\n');
writeFileSync(template, '<main><h1>{{title}}</h1>{{content}}<footer>{{site_name}}</footer></main>');
const note = text => `---\ntitle: Watch note\n---\n${text}\n`;
writeFileSync(source, note('Initial native passage'));
writeFileSync(asset, 'Initial asset');

function watch(command, extra = [], interval = '100') {
  const child = spawn(cli, [command, '--watch', '--watch-interval', interval, ...extra], {
    cwd: root, stdio: ['ignore', 'pipe', 'pipe'],
  });
  const state = { child, log: '', exited: false, result: null };
  child.stdout.on('data', bytes => { state.log += bytes; });
  child.stderr.on('data', bytes => { state.log += bytes; });
  child.on('error', error => { state.log += error; state.exited = true; });
  state.exit = new Promise(resolve => child.on('exit', (code, signal) => {
    state.exited = true; state.result = { code, signal }; resolve(state.result);
  }));
  return state;
}
async function until(state, predicate, description) {
  const deadline = Date.now() + 15_000;
  while (!predicate()) {
    assert.equal(state.exited, false, `native watch exited waiting for ${description}\n${state.log}`);
    assert.ok(Date.now() < deadline, `timed out waiting for ${description}\n${state.log}`);
    await delay(25);
  }
}
async function stop(state, label = 'idle native watcher') {
  if (state.exited) return;
  const started = Date.now();
  state.child.kill('SIGINT');
  const stopped = await Promise.race([state.exit.then(() => true), delay(3_000).then(() => false)]);
  if (!stopped) { state.child.kill('SIGKILL'); await state.exit; }
  assert.ok(stopped, `SIGINT must stop ${label} promptly (waited ${Date.now() - started}ms)`);
}
const builds = state => (state.log.match(/\[lattice\] built /g) || []).length;
let build;
let check;
let longWait;
try {
  build = watch('build');
  await until(build, () => builds(build) === 1, 'initial build');
  await delay(600);
  assert.equal(builds(build), 1, 'idle native watcher must not rebuild unchanged files');
  writeFileSync(source, note('Edited native passage'));
  await until(build, () => builds(build) === 2, 'source rebuild');
  assert.ok(readFileSync(output, 'utf8').includes('Edited native passage'));
  const lastGood = readFileSync(output, 'utf8');
  writeFileSync(source, '---\ndescription: Missing required title\n---\nInvalid edit\n');
  await until(build, () => build.log.includes('[lattice] build failed:'), 'validation failure');
  assert.equal(readFileSync(output, 'utf8'), lastGood, 'invalid edits preserve the last good page');
  writeFileSync(source, note('Repaired native passage'));
  await until(build, () => builds(build) === 3, 'repair rebuild');
  assert.ok(readFileSync(output, 'utf8').includes('Repaired native passage'));
  writeFileSync(template, readFileSync(template, 'utf8') + '<aside>Template update</aside>');
  writeFileSync(config, readFileSync(config, 'utf8').replace('Native Watch', 'Updated native site'));
  writeFileSync(asset, 'Updated asset');
  await until(build, () => readFileSync(output, 'utf8').includes('Template update') && readFileSync(output, 'utf8').includes('Updated native site') && readFileSync(join(root, 'dist/static/example.txt'), 'utf8') === 'Updated asset', 'template/config/static rebuild');
  await until(build, () => builds(build) >= 4, 'completed rebuild');
  await stop(build, 'native build --watch');

  const checkOutput = join(root, 'check-output');
  check = watch('check', ['-o', checkOutput]);
  await until(check, () => check.log.includes('check passed: no violations'), 'initial read-only check');
  writeFileSync(source, '---\ndescription: Missing title\n---\nCheck edit\n');
  await until(check, () => check.log.includes('check finished in'), 'watch validation diagnostic');
  assert.equal(existsSync(checkOutput), false, 'check --watch must not publish output');
  await stop(check, 'native check --watch');

  // SIGINT must wake nanosleep immediately even during a 60-second poll interval.
  writeFileSync(source, note('Long-interval stop probe'));
  longWait = watch('build', [], '60000');
  await until(longWait, () => builds(longWait) === 1, 'long-interval initial build');
  await delay(150);
  await stop(longWait, '60s-interval native watcher');

  console.log('Native watch: idle stability, source/template/config/static rebuilds, validation recovery, read-only check and immediate SIGINT wakeup passed');
} finally {
  if (build && !build.exited) await stop(build);
  if (check && !check.exited) await stop(check);
  if (longWait && !longWait.exited) await stop(longWait);
  rmSync(root, { recursive: true, force: true });
}
