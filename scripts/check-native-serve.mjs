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
writeFileSync(join(root, 'content/404.md'), '---\ntitle: Page missing\n---\nCustom missing page.\n');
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
let ephemeral;
const preconnections = [];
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
  const missing = await get('/missing/');
  assert.equal(missing.status, 404);
  assert.match(await missing.text(), /Custom missing page/);
  const directory = await get('/posts/one?q=1', { redirect: 'manual' });
  assert.equal(directory.status, 301);
  assert.equal(directory.headers.get('location'), '/posts/one/?q=1');
  assert.equal((await get('/posts/one/', { method: 'POST' })).status, 405);
  for (const path of ['/../collections.cfg', '/%2e%2e/collections.cfg', '/%ZZ']) assert.notEqual(await raw(path), 200, path);
  writeFileSync(join(root, 'outside.txt'), 'outside sentinel');
  symlinkSync(join(root, 'outside.txt'), join(root, 'dist/escape.txt'));
  assert.notEqual((await get('/escape.txt')).status, 200);

  // A fragmented request can wait while another connection completes.
  const connectLocal = () => new Promise((resolve, reject) => {
    const socket = connect(port, '127.0.0.1');
    preconnections.push(socket);
    socket.once('connect', () => resolve(socket));
    socket.once('error', reject);
  });
  const partial = await connectLocal();
  let reply = '';
  partial.setEncoding('utf8');
  partial.on('data', chunk => { reply += chunk; });
  const ended = new Promise(resolve => partial.once('end', resolve));
  partial.write('HEAD /miss');
  for (let i = 0; i < 5; i++) await connectLocal();
  const afterIdle = await get('/posts/one/', { signal: AbortSignal.timeout(2000) });
  assert.equal(afterIdle.status, 200);
  partial.write('ing/ HTTP/1.1\r\nHost: localhost\r\n\r\n');
  await Promise.race([ended, delay(3000).then(() => { throw Error('fragmented HEAD response timed out'); })]);
  const [headers, body] = reply.split('\r\n\r\n');
  assert.match(headers, /^HTTP\/1.1 404 /);
  assert.match(headers, /Content-Length: [1-9]\d*/i);
  assert.equal(body, '');
  for (const socket of preconnections) socket.destroy();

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
  assert.ifError(cliZero.error);
  assert.equal(cliZero.signal, null);
  assert.equal(cliZero.status, 1);
  assert.match(cliZero.stdout + cliZero.stderr, /invalid port/);

  const cc = spawnSync('cc', ['-O1', fileURLToPath(new URL('../tests/browser/native-server.c', import.meta.url)), '-lpthread', '-o', join(root, 'native-server-ephemeral')], { encoding: 'utf8', timeout: 15000 });
  assert.equal(cc.status, 0, cc.stderr);
  ephemeral = spawn(join(root, 'native-server-ephemeral'), [join(root, 'dist')], { stdio: ['pipe', 'pipe', 'pipe'] });
  const nextPort = () => new Promise((resolve, reject) => {
    let buf = '';
    const timer = setTimeout(() => { ephemeral.kill('SIGKILL'); reject(Error('ephemeral native server timed out')); }, 5000);
    const data = chunk => {
      buf += chunk;
      if (!buf.includes('\n')) return;
      const line = buf.split('\n')[0].trim();
      if (/^\d+$/.test(line)) {
        clearTimeout(timer);
        ephemeral.stdout.off('data', data);
        ephemeral.off('exit', exit);
        resolve(Number(line));
      }
    };
    const exit = c => { clearTimeout(timer); reject(Error(`ephemeral native server exited ${c}`)); };
    ephemeral.stdout.on('data', data);
    ephemeral.once('exit', exit);
  });
  const assignedPort = await nextPort();
  assert.ok(assignedPort > 0 && assignedPort <= 65535, `expected ephemeral port, got ${assignedPort}`);
  const ephRes = await fetch(`http://127.0.0.1:${assignedPort}/posts/one/`);
  assert.equal(ephRes.status, 200);
  assert.ok((await ephRes.text()).includes('Repaired native preview'));
  const pending = connect(assignedPort, '127.0.0.1');
  await new Promise((resolve, reject) => { pending.once('connect', resolve); pending.once('error', reject); });
  pending.write('GET /posts/one/ HTTP/1.1\r\nHost: localhost\r');
  const pendingClosed = new Promise(resolve => { pending.on('error', () => {}); pending.once('close', resolve); });
  const next = nextPort();
  ephemeral.stdin.write('R');
  const restartedPort = await next;
  await Promise.race([pendingClosed, delay(2000).then(() => { throw Error('pending request survived restart'); })]);
  const fragmented = connect(restartedPort, '127.0.0.1');
  fragmented.setEncoding('utf8');
  let wire = '';
  const received = new Promise((resolve, reject) => {
    fragmented.setTimeout(3000, () => fragmented.destroy(Error('fragmented GET timed out')));
    fragmented.on('error', reject);
    fragmented.on('data', chunk => { wire += chunk; });
    fragmented.on('end', resolve);
  });
  for (const part of ['GET /posts/', 'one/ HTTP/1.1\r\nHost: localhost\r', '\n\r', '\n']) {
    fragmented.write(part);
    await delay(10);
  }
  await received;
  assert.match(wire, /^HTTP\/1.1 200 /);
  assert.match(wire, /Repaired native preview/);
  ephemeral.stdin.end('\n');
  const ephExit = await Promise.race([new Promise(r => ephemeral.once('exit', r)), delay(3000).then(() => { ephemeral.kill('SIGKILL'); return -1; })]);
  assert.equal(ephExit, 0, 'ephemeral native server must shut down cleanly');
} finally {
  if (ephemeral && ephemeral.exitCode === null && ephemeral.signalCode === null) ephemeral.kill('SIGKILL');
  for (const socket of preconnections) socket.destroy();
  sse?.destroy();
  server.child.kill('SIGINT');
  const stopped = await Promise.race([server.exit.then(() => true), delay(3000).then(() => false)]);
  if (!stopped) { server.child.kill('SIGKILL'); await server.exit; }
  rmSync(root, { recursive: true, force: true });
  assert.ok(stopped, 'SIGINT must terminate native serve promptly');
}
await assert.rejects(get('/posts/one/'));
console.log('Native serve: first build, last-</body> injection, literal-plus path, idle preconnect resilience, SSE reload/recovery, containment, occupied port and SIGINT shutdown passed');
