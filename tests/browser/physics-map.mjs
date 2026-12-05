import assert from 'node:assert/strict';
import {mkdtempSync, mkdirSync, writeFileSync, readFileSync, readdirSync, existsSync, statSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, dirname, extname} from 'node:path';
import {spawnSync} from 'node:child_process';
import {createServer} from 'node:http';
import {fileURLToPath} from 'node:url';
import {chromium} from 'playwright';

const repo = fileURLToPath(new URL('../../', import.meta.url));
const root = mkdtempSync(join(tmpdir(), 'lattice-physics-map-')), site = join(root, 'wiki');
const run = (script, args) => {
  const result = spawnSync(process.execPath, [join(repo, script), ...args], {cwd: existsSync(site) ? site : repo, encoding: 'utf8', timeout: 60000});
  assert.equal(result.status, 0, result.stdout + result.stderr); return result.stdout;
};
run('scripts/create-wiki.mjs', [site]);
const cli = '_build/js/debug/build/kurisu/lattice/cmd/main/main.js';
const content = join(site, 'content'), output = join(site, 'dist');
const put = (relative, title, body = '', fields = 'visibility: public\n') => {
  const path = join(content, relative); mkdirSync(dirname(path), {recursive: true});
  writeFileSync(path, `---\ntitle: ${title}\ndescription: Synthetic graph note\n${fields}---\n${body}\n`);
};
for (const path of ['index.md', 'guides/getting-started.md', 'guides/publishing.md']) {
  const file = join(content, path); writeFileSync(file, readFileSync(file, 'utf8').replace('---\n', '---\nvisibility: public\n'));
}
put('guides/a/index.md', 'A <img src=x onerror=alert(1)>', '[[b/index]] [[shared]]');
put('guides/b/index.md', 'B index', '[[a/index]]');
put('guides/public/shared.md', 'Shared public', '[[a/index]]');
put('guides/island.md', 'An isolated note');
// Two public notes share a title, so the map labels them with their paths.
for (let i = 0; i < 103; i++) put(`guides/cluster/note-${i}.md`, `Cluster note ${i === 2 ? 1 : i}`, i ? `[[cluster/note-${i - 1}]]` : '[[a/index]]');
put('guides/private/shared.md', 'PRIVATE_TITLE_CANARY', 'PRIVATE_BODY_CANARY [[a/index]]', 'visibility: private\n');
put('guides/private/hidden.md', 'PRIVATE_HIDDEN_CANARY', '[[a/index]]', 'visibility: private\n');
put('guides/draft.md', 'DRAFT_CANARY', '[[a/index]]', 'visibility: public\ndraft: true\n');
const collections = join(site, 'collections.cfg');
writeFileSync(collections, readFileSync(collections, 'utf8').replace('[Guides]', '[guides]\nrecursive = true'));
const config = join(content, 'lattice.conf');
const allow = readdirSync(join(content, 'static/search')).map(name => `search/${name}`);
writeFileSync(config, readFileSync(config, 'utf8') + `\nstatic_allowlist = ${JSON.stringify(allow)}\n`);
const flags = ['--audience', 'public', '--fresh-output'];
const report = JSON.parse(run(cli, ['inventory', ...flags, '--format', 'json']));
assert.equal(report.entries.filter(entry => entry.kind === 'page' && entry.status === 'planned').length, 110);
assert.equal(existsSync(output), false);
run(cli, ['check', '--audience', 'public']);
run(cli, ['build', ...flags, '--strict-wikilinks']);
const graphText = readFileSync(join(output, 'graph.json'), 'utf8'), graph = JSON.parse(graphText);
assert.equal(graph.nodes.length, 110); assert.ok(!/PRIVATE_|DRAFT_CANARY/.test(graphText));
for (const node of graph.nodes) assert.ok(existsSync(join(output, node.url, node.url.endsWith('/') ? 'index.html' : '')));
for (const name of ['map.html', 'map.js', 'map.css', 'map-worker.js']) assert.ok(existsSync(join(output, 'static/search', name)));
assert.ok(graph.nodes.some(node => node.url === '/guides/a/index/'));
assert.ok(graph.nodes.some(node => node.url === '/guides/b/index/'));
assert.deepEqual(graph.nodes.filter(node => node.path).map(node => [node.title, node.path]).sort(), [['Cluster note 1', 'cluster/note-1'], ['Cluster note 1', 'cluster/note-2']]);
// The private note now shares the public note's title; it must not add folder context.
put('guides/private/shared.md', 'Shared public', 'CHANGED_PRIVATE_CANARY [[b/index]] [[island]]', 'visibility: private\n');
run(cli, ['build', ...flags, '-o', join(site, 'second'), '--strict-wikilinks']);
assert.equal(readFileSync(join(site, 'second/graph.json'), 'utf8'), graphText, 'private edits cannot perturb the public graph');
console.log('Map CLI: 110 planned = 110 emitted nodes; nested duplicate indexes, isolated note and private basename invariance passed.');

const requests = [];
const server = createServer((req, res) => {
  try {
    const pathname = decodeURIComponent(new URL(req.url, 'http://local').pathname); requests.push(pathname);
    const relative = pathname.startsWith('/wiki/') ? pathname.slice(5) : pathname;
    let path = join(output, relative);
    if (statSync(path).isDirectory()) path = join(path, 'index.html');
    res.setHeader('Content-Type', ({'.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.wasm': 'application/wasm'})[extname(path)] ?? 'application/octet-stream');
    res.end(readFileSync(path));
  } catch { res.writeHead(404); res.end(); }
});
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
const base = `http://127.0.0.1:${server.address().port}`;
const browser = await chromium.launch({chromiumSandbox: true, ...(process.env.LATTICE_BROWSER_CHANNEL ? {channel: process.env.LATTICE_BROWSER_CHANNEL} : {})});
try {
  for (const [prefix, width] of [['', 1280], ['/wiki', 375]]) {
    const page = await browser.newPage({viewport: {width, height: 900}});
    page.setDefaultTimeout(15000);
    const errors = []; page.on('pageerror', error => errors.push(error.message));
    // Observe the real worker protocol without test hooks in production code.
    await page.addInitScript(() => {
      const NativeWorker = Worker;
      window.mapFrames = []; window.mapMessages = [];
      // Record Canvas labels; the map draws them only with fillText.
      window.mapLabels = new Set();
      const fillText = CanvasRenderingContext2D.prototype.fillText;
      CanvasRenderingContext2D.prototype.fillText = function (text, ...rest) { window.mapLabels.add(String(text)); return fillText.call(this, text, ...rest); };
      window.Worker = class extends NativeWorker {
        constructor(...args) {
          super(...args);
          this.addEventListener('message', ({data}) => { if (data.type === 'frame') window.mapFrames.push(data); });
        }
        postMessage(data, ...rest) { window.mapMessages.push(data); return super.postMessage(data, ...rest); }
      };
    });
    if (!prefix) {
      await page.goto(`${base}/static/search/`);
      await page.locator('.map-link').click();
      await page.waitForURL(`${base}/static/search/map.html`);
    } else await page.goto(`${base}${prefix}/static/search/map.html`);
    await page.getByText('110 published notes', {exact: false}).waitFor();
    await page.waitForFunction(() => window.mapFrames.length > 2);
    await page.evaluate(() => {
      Object.defineProperty(document, 'hidden', {configurable: true, value: true});
      document.dispatchEvent(new Event('visibilitychange'));
    });
    await page.waitForFunction(() => window.mapMessages.at(-1)?.type === 'state' && window.mapMessages.at(-1).hidden);
    // Allow one in-flight frame to drain; hidden documents must stop ticking.
    await page.waitForTimeout(100);
    const hiddenFrames = await page.evaluate(() => window.mapFrames.length);
    await page.waitForTimeout(150);
    assert.equal(await page.evaluate(() => window.mapFrames.length), hiddenFrames);
    await page.evaluate(() => { delete document.hidden; document.dispatchEvent(new Event('visibilitychange')); });
    assert.equal(await page.locator('#map-notes li').count(), 50);
    await page.getByRole('button', {name: 'Show more notes'}).click();
    assert.equal(await page.locator('#map-notes li').count(), 100);
    await page.getByRole('button', {name: 'Pause', exact: true}).click();
    await page.waitForFunction(() => document.querySelector('#map-motion-status').textContent === 'Paused');
    await page.locator('#map-query').fill('a/index');
    assert.equal(await page.locator('#map-notes li').count(), 1);
    await page.locator('#map-notes button').click();
    assert.equal(await page.locator('#map-selected-title img').count(), 0);
    assert.equal(await page.locator('#map-open').getAttribute('href'), `${base}${prefix}/guides/a/index/`);
    await page.getByRole('button', {name: 'Pin note', exact: true}).click();
    await page.waitForFunction(() => window.mapMessages.some(message => message.type === 'pin'));
    const index = await page.evaluate(() => window.mapMessages.find(message => message.type === 'pin').index);
    const before = await page.evaluate(() => window.mapFrames.at(-1).positions);
    await page.locator('#map-canvas').scrollIntoViewIfNeeded();
    const box = await page.locator('#map-canvas').boundingBox();
    await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2);
    await page.mouse.down(); await page.mouse.move(box.x + box.width / 2 + 65, box.y + box.height / 2 + 45, {steps: 8}); await page.mouse.up();
    await page.waitForFunction(index => window.mapMessages.filter(message => message.type === 'pin' && message.index === index).length > 1, index);
    assert.equal(new URL(page.url()).pathname, `${prefix}/static/search/map.html`, 'drag must not navigate');
    await page.getByRole('button', {name: 'Animate', exact: true}).click();
    await page.waitForFunction(({before, index}) => window.mapFrames.at(-1).positions.some((value, i) => Math.floor(i / 2) !== index && Math.abs(value - before[i]) > 1), {before, index});
    const after = await page.evaluate(() => window.mapFrames.at(-1).positions);
    assert.ok(Math.abs(after[index * 2] - before[index * 2]) > 10);
    await page.getByRole('button', {name: 'Pause', exact: true}).click();
    await page.getByRole('button', {name: 'Unpin note', exact: true}).click();
    const canvas = page.locator('#map-canvas');
    await canvas.focus();
    const previousDrawing = await canvas.evaluate(element => element.toDataURL());
    await canvas.press('+'); await canvas.press('ArrowRight');
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    assert.notEqual(await canvas.evaluate(element => element.toDataURL()), previousDrawing);
    await canvas.press('0');
    await page.getByRole('button', {name: 'Zoom in', exact: true}).click();
    await page.getByRole('button', {name: 'Fit map', exact: true}).click();
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    assert.equal(await page.locator('.map-layout').evaluate(element => element.getBoundingClientRect().left), 0);
    // Selecting a note labels its neighbors; the duplicate title names its path.
    await page.locator('#map-query').fill('cluster/note-2');
    await page.locator('#map-notes button').filter({has: page.locator('small', {hasText: /^cluster\/note-2$/})}).click();
    await page.waitForFunction(() => [...window.mapLabels].some(label => /^Cluster note 1 · cluster\/note-[12]$/.test(label)));
    assert.deepEqual(await page.evaluate(() => [...window.mapLabels].filter(label => label.includes(' · ') && !label.startsWith('Cluster note 1 · '))), [], 'a unique title has no path');
    await page.locator('#map-query').fill('a/index');
    await page.locator('#map-notes button').click(); // center the selected node
    await canvas.scrollIntoViewIfNeeded();
    await page.evaluate(() => scrollTo(0, 0));
    await page.screenshot({path: join(root, `map-${width}.png`), fullPage: true});
    const centered = await canvas.boundingBox();
    await page.mouse.click(centered.x + centered.width / 2, centered.y + centered.height / 2);
    await page.waitForURL(`${base}${prefix}/guides/a/index/`);
    assert.deepEqual(errors, []);
    await page.goBack(); await page.getByText('110 published notes', {exact: false}).waitFor();
    await page.close();
  }
  const still = await browser.newPage({reducedMotion: 'reduce'});
  await still.addInitScript(() => {
    const NativeWorker = Worker; window.frameCount = 0; window.lastFrame = null;
    window.Worker = class extends NativeWorker { constructor(...args) { super(...args); this.addEventListener('message', ({data}) => { if (data.type === 'frame') { window.frameCount++; window.lastFrame = data; } }); } };
  });
  await still.goto(`${base}/static/search/map.html`);
  await still.waitForFunction(() => window.lastFrame && !window.lastFrame.active);
  assert.equal(await still.evaluate(() => window.frameCount), 2, 'reduced motion emits only seed and settled frame');
  assert.equal(await still.locator('#map-motion').textContent(), 'Animate');
  await still.screenshot({path: join(root, 'map-settled.png'), fullPage: true});
  await still.close();
  const broken = await browser.newPage();
  await broken.route('**/map-worker.js', route => route.abort());
  await broken.goto(`${base}/static/search/map.html`);
  await broken.getByRole('button', {name: 'Retry loading map'}).waitFor();
  await broken.unroute('**/map-worker.js');
  await broken.getByRole('button', {name: 'Retry loading map'}).click();
  await broken.getByText('110 published notes', {exact: false}).waitFor();
  await broken.close();
  const invalid = await browser.newPage();
  await invalid.route('**/graph.json', route => route.fulfill({contentType: 'application/json', body: '{"nodes":[{}],"edges":[]}'}));
  await invalid.goto(`${base}/static/search/map.html`); await invalid.getByText('MAP_INVALID:', {exact: false}).waitFor();
  assert.equal(await invalid.locator('#map-notes li').count(), 0);
  await invalid.close();
  const plain = await browser.newPage({javaScriptEnabled: false});
  await plain.goto(`${base}/static/search/map.html`); await plain.locator('noscript p').waitFor();
  assert.ok(await plain.getByRole('link', {name: 'Back to overview'}).isVisible()); await plain.close();
  assert.ok(!requests.some(path => /private|draft/.test(path)));
  console.log(`Map browser: drag affects neighbors, pins, click navigation, search/pagination, keyboard, root/prefix/mobile, reduced motion, worker retry, malformed graph and no-JS passed. Screenshots: ${root}`);
} finally { await browser.close(); await new Promise(resolve => server.close(resolve)); }
