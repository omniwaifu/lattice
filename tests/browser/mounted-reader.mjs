// A wiki whose base_url carries a path prefix is served only below that prefix.
// Reader assets, the index, catalogue, search hits, local graph and map must all
// stay inside /wiki/; any request outside it is a 404 and fails the test.
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { extname, join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { createServer } from 'node:http';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';

const repo = fileURLToPath(new URL('../../', import.meta.url));
const root = mkdtempSync(join(tmpdir(), 'lattice-mounted-reader-'));
const site = join(root, 'wiki');
const run = (file, args, cwd = repo) => {
  const result = spawnSync(process.execPath, [join(repo, file), ...args], { cwd, encoding: 'utf8', timeout: 60_000 });
  assert.equal(result.status, 0, result.stdout + result.stderr);
};
run('scripts/create-wiki.mjs', [site]);
const conf = join(site, 'content/lattice.conf');
writeFileSync(conf, readFileSync(conf, 'utf8').replace(/^base_url = .*$/m, 'base_url = https://example.test/wiki'));
run('_build/js/debug/build/kurisu/lattice/cmd/main/main.js', ['build'], site);
const output = join(site, 'dist');

const mime = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.wasm': 'application/wasm' };
const outside = [];
const server = createServer((request, response) => {
  const pathname = decodeURIComponent(new URL(request.url, 'http://local').pathname);
  if (!pathname.startsWith('/wiki/')) {
    if (pathname !== '/favicon.ico') outside.push(pathname);
    response.writeHead(404); response.end(); return;
  }
  try {
    let path = join(output, pathname.slice('/wiki'.length));
    if (statSync(path).isDirectory()) path = join(path, 'index.html');
    response.writeHead(200, { 'Content-Type': mime[extname(path)] ?? 'application/octet-stream' });
    response.end(readFileSync(path));
  } catch { response.writeHead(404); response.end(); }
});
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
const origin = `http://127.0.0.1:${server.address().port}`;
const mounted = async (locator, label) => {
  const hrefs = await locator.evaluateAll(links => links.map(link => new URL(link.getAttribute('href'), document.baseURI).href));
  assert.ok(hrefs.length > 0, `${label}: no links rendered`);
  for (const href of hrefs) assert.ok(new URL(href).pathname.startsWith('/wiki/'), `${label}: ${href} is outside /wiki/`);
  return hrefs;
};

const channel = process.env.LATTICE_BROWSER_CHANNEL;
const browser = await chromium.launch({ headless: true, chromiumSandbox: true, ...(channel === 'chrome' ? { channel } : {}) });
try {
  const page = await browser.newPage();
  await page.route('**/*', route => new URL(route.request().url()).origin === origin ? route.continue() : route.abort());
  await page.goto(`${origin}/wiki/Guides/getting-started/`);
  const catalogue = page.locator('#lattice-page-navigation a');
  await catalogue.first().waitFor();
  await mounted(catalogue, 'catalogue');

  await page.locator('.local-graph summary').click();
  await page.locator('.graph-canvas a').first().waitFor();
  await mounted(page.locator('.graph-canvas a'), 'local graph');

  await page.waitForFunction(() => !document.querySelector('#lattice-controls').disabled);
  await page.locator('#lattice-query').fill('wikilinks');
  await page.locator('#lattice-query').press('Enter');
  await page.locator('#lattice-results h2 a').first().waitFor();
  await mounted(page.locator('#lattice-results h2 a'), 'search results');

  // A catalogue visit loads the mounted page into the reading pane.
  await page.locator('#lattice-page-navigation a', { hasText: 'Publishing notes' }).click();
  await page.waitForURL(`${origin}/wiki/Guides/publishing/`);
  await page.locator('h1', { hasText: 'Publishing notes' }).waitFor();
  assert.equal(await page.locator('#lattice-page-navigation a[aria-current="page"]').getAttribute('href'), `${origin}/wiki/Guides/publishing/`);

  await page.goto(`${origin}/wiki/static/search/`);
  await page.locator('#lattice-page-navigation a').first().waitFor();
  await mounted(page.locator('#lattice-page-navigation a'), 'landing catalogue');

  await page.goto(`${origin}/wiki/static/search/map.html`);
  await page.locator('#map-notes a').first().waitFor();
  await mounted(page.locator('#map-notes a'), 'map');
  await page.close();

  assert.deepEqual(outside, [], 'requests escaped the /wiki/ mount');
  console.log('Mounted reader: assets, catalogue, search, local graph, in-pane navigation and map stay under /wiki/.');
} finally {
  await browser.close();
  await new Promise(resolve => server.close(resolve));
}
