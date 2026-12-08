import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, symlinkSync, rmSync } from 'node:fs';
import { createServer, connect } from 'node:net';
import { request } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';

const root = mkdtempSync(join(tmpdir(), 'lattice-native-serve-'));
for (const dir of ['content/posts', 'content/static', 'templates', 'data']) mkdirSync(join(root, dir), { recursive: true });
writeFileSync(join(root, 'content/lattice.conf'), 'title = Native Preview\nbase_url = https://example.test\ntemplates_dir = templates\ndata_dir = data\ncollections_file = collections.cfg\noutput_dir = dist\n');
writeFileSync(join(root, 'collections.cfg'), '[posts]\ndir = content/posts\nschema = title:String\n');
writeFileSync(join(root, 'templates/page.html'), '<!doctype html><html><body>{{content}}<script>const marker = "</body>";</script></body></html>');
const source = join(root, 'content/posts/one.md');
const note = text => `---\ntitle: Native Preview\n---\n${text}\n`;
writeFileSync(source, note('First native preview'));
const binary = Buffer.from([0, 255, 13, 10]);
writeFileSync(join(root, 'content/static/blob.bin'), binary);
writeFileSync(join(root, 'content/static/probe.mjs'), 'export const answer = 42;');
writeFileSync(join(root, 'content/static/probe.wasm'), Buffer.from([0, 97, 115, 109, 1, 0, 0, 0]));
writeFileSync(join(root, 'content/static/c++.txt'), 'literal plus ok');
const cli = process.env.LATTICE_NATIVE_CLI ?? fileURLToPath(new URL('../_build/native/debug/build/kurisu/lattice/cmd/main/main.exe', import.meta.url));
const reserve = createServer();
await new Promise(resolve => reserve.listen(0, '127.0.0.1', resolve));
const port = reserve.address().port;
await new Promise(resolve => reserve.close(resolve));
const origin = `http://127.0.0.1:${port}`;
function start() {
  const child = spawn(cli, ['serve', '-p', String(port)], { cwd: root, stdio: ['ignore', 'pipe', 'pipe'] });
  const state = { child, log: '', exited: false, code: null, signal: null };
  child.stdout.on('data', b => { state.log += b; });
  child.stderr.on('data', b => { state.log += b; });
  state.exit = new Promise(resolve => child.on('exit', (code, signal) => {
    state.exited = true; state.code = code; state.signal = signal; resolve(code);
  }));
  return state;
}
async function until(state, predicate, label) {
  const deadline = Date.now() + 15_000;
  while (!predicate()) {
    assert.ok(!state.exited && Date.now() < deadline, `${label}\n${state.log}`);
    await delay(30);
  }
}
const get = (path, options = {}) => fetch(origin + path, { signal: AbortSignal.timeout(5000), ...options });
const raw = path => new Promise((resolve, reject) => {
  const req = request(origin, { path }, res => { res.resume(); res.on('end', () => resolve(res.statusCode)); });
  req.on('error', reject); req.end();
});
const server = start();
let sse;
let idleSocket;
try {
  await until(server, () => server.log.includes('[lattice] built '), 'first build');
  let response = await get('/posts/one/');
  assert.equal(response.status, 200);
  const html = await response.text();
  assert.ok(html.includes('First native preview') && html.includes('/__lattice_reload'));
  assert.ok(
    html.includes('<script>const marker = "</body>";</script><script>new EventSource'),
    'live-reload script must be injected before the final </body>, not inside inline script strings',
  );
  assert.ok(!readFileSync(join(root, 'dist/posts/one/index.html'), 'utf8').includes('/__lattice_reload'), 'injection must not mutate published files');
  response = await get('/static/blob.bin?x=1');
  assert.deepEqual(Buffer.from(await response.arrayBuffer()), binary);
  assert.match((await get('/static/probe.mjs')).headers.get('content-type'), /javascript/);
  assert.match((await get('/static/probe.wasm')).headers.get('content-type'), /application\/wasm/);
  response = await get('/static/c++.txt');
  assert.equal(response.status, 200);
  assert.equal(await response.text(), 'literal plus ok');
  assert.equal(await (await get('/posts/one/', { method: 'HEAD' })).text(), '');
  assert.equal((await get('/missing/')).status, 404);
  assert.equal((await get('/posts/one/', { method: 'POST' })).status, 405);
  for (const path of ['/../collections.cfg', '/%2e%2e/collections.cfg', '/%ZZ']) assert.notEqual(await raw(path), 200, path);
  writeFileSync(join(root, 'outside.txt'), 'outside sentinel');
  symlinkSync(join(root, 'outside.txt'), join(root, 'dist/escape.txt'));
  assert.notEqual((await get('/escape.txt')).status, 200);

  // An idle TCP preconnect socket must not hang subsequent requests or shutdown.
  idleSocket = connect(port, '127.0.0.1');
  idleSocket.on('error', () => {});
  await new Promise(resolve => idleSocket.once('connect', resolve));
  const afterIdle = await get('/posts/one/');
  assert.equal(afterIdle.status, 200);
  assert.ok((await afterIdle.text()).includes('First native preview'));

  let events = '';
  let sseHeaders;
  sse = request(origin + '/__lattice_reload', res => {
    sseHeaders = res.headers;
    assert.match(res.headers['content-type'], /text\/event-stream/);
    assert.equal(res.headers['access-control-allow-origin'], undefined, 'SSE endpoint must not expose wildcard CORS');
    res.on('data', b => { events += b; });
  });
  sse.on('error', () => {}); sse.end();
  await until(server, () => events.includes(': connected'), 'SSE connected');
  assert.ok(sseHeaders);
  await delay(650);
  const before = events;
  writeFileSync(source, note('Second native preview'));
  await until(server, () => events !== before && events.includes('data: reload'), 'reload event');
  assert.ok((await (await get('/posts/one/')).text()).includes('Second native preview'));
  await delay(650);
  const good = events;
  writeFileSync(source, '---\ntitle: 42\n---\nInvalid source\n');
  await until(server, () => server.log.includes('build failed'), 'failed edit');
  await delay(650);
  assert.equal(events, good, 'failed build must not reload browser');
  assert.ok((await (await get('/posts/one/')).text()).includes('Second native preview'));
  writeFileSync(source, note('Repaired native preview'));
  await until(server, () => events !== good, 'repair reload');
  assert.ok((await (await get('/posts/one/')).text()).includes('Repaired native preview'));

  const occupied = start();
  const code = await Promise.race([occupied.exit, delay(8000).then(() => { occupied.child.kill('SIGKILL'); throw Error('occupied-port startup hung'); })]);
  assert.equal(code, 1, occupied.log);
  assert.ok(occupied.log.includes('failed to start dev server'));

  // CLI must still reject --port 0 while the C backend allows 0 for OS-assigned ephemeral ports.
  const cliZero = spawnSync(cli, ['serve', '-p', '0'], { cwd: root, encoding: 'utf8', timeout: 8000 });
  assert.notEqual(cliZero.status, 0, 'CLI serve -p 0 must fail validation');

  const cc = spawnSync('cc', ['-O1', fileURLToPath(new URL('../tests/browser/native-server.c', import.meta.url)), '-lpthread', '-o', join(root, 'native-server-ephemeral')], { encoding: 'utf8', timeout: 15000 });
  assert.equal(cc.status, 0, cc.stderr);
  const ephemeral = spawn(join(root, 'native-server-ephemeral'), [join(root, 'dist')], { stdio: ['pipe', 'pipe', 'pipe'] });
  const assignedPort = await new Promise((resolve, reject) => {
    let buf = '';
    const timer = setTimeout(() => { ephemeral.kill('SIGKILL'); reject(Error('ephemeral native server timed out')); }, 5000);
    ephemeral.stdout.on('data', chunk => {
      buf += chunk;
      const line = buf.split('\n')[0].trim();
      if (/^\d+$/.test(line)) { clearTimeout(timer); resolve(Number(line)); }
    });
    ephemeral.once('exit', c => { clearTimeout(timer); reject(Error(`ephemeral native server exited ${c}`)); });
  });
  assert.ok(assignedPort > 0 && assignedPort <= 65535, `expected ephemeral port, got ${assignedPort}`);
  const ephRes = await fetch(`http://127.0.0.1:${assignedPort}/posts/one/`);
  assert.equal(ephRes.status, 200);
  assert.ok((await ephRes.text()).includes('Repaired native preview'));
  ephemeral.stdin.end('\n');
  const ephExit = await Promise.race([new Promise(r => ephemeral.once('exit', r)), delay(3000).then(() => { ephemeral.kill('SIGKILL'); return -1; })]);
  assert.equal(ephExit, 0, 'ephemeral native server must shut down cleanly');
} finally {
  idleSocket?.destroy();
  sse?.destroy();
  server.child.kill('SIGINT');
  const stopped = await Promise.race([server.exit.then(() => true), delay(3000).then(() => false)]);
  if (!stopped) { server.child.kill('SIGKILL'); await server.exit; }
  rmSync(root, { recursive: true, force: true });
  assert.ok(stopped, 'SIGINT must terminate native serve promptly');
}
await assert.rejects(get('/posts/one/'));
console.log('Native serve: first build, last-</body> injection, literal-plus path, idle preconnect resilience, SSE reload/recovery, containment, occupied port and SIGINT shutdown passed');
