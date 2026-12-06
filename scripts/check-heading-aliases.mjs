import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

// GitHub-style heading fragments (#vuejs for "Vue.js") publish as aliases beside
// the canonical IDs, never as a second ID on the page, and check sees them.
const native = process.env.LATTICE_NATIVE_CLI;
const cli = native ?? process.env.LATTICE_CLI ?? fileURLToPath(new URL('../_build/js/debug/build/kurisu/lattice/cmd/main/main.js', import.meta.url));
const root = mkdtempSync(join(tmpdir(), 'lattice-heading-aliases-'));
for (const dir of ['content/notes', 'templates', 'data']) mkdirSync(join(root, dir), { recursive: true });
writeFileSync(join(root, 'collections.cfg'), '[notes]\ndir = content/notes\nschema = title:String\n');
writeFileSync(join(root, 'site.cfg'), 'title = Aliases\nbase_url = https://example.test\ntemplates_dir = templates\ndata_dir = data\ncollections_file = collections.cfg\ncontent_index_file = content-index.json\noutput_dir = dist\n');
// The template's own IDs, as in the bundled reader, are never taken by an alias.
writeFileSync(join(root, 'templates/page.html'), '<html><head><title>{{title}}</title></head><body><form id="lattice-search" role="search"></form><main id = \'mainview\'>{{table_of_contents}}{{content}}{{backlinks}}</main></body></html>');
// An ID built from a slot is unknown, so pages using this template get no aliases.
writeFileSync(join(root, 'templates/dynamic.html'), '<html><body><div id="note-{{title}}">{{content}}</div></body></html>');
// A layout's IDs are the page's too: its #nodejs blocks that alias, not Vue.js's.
writeFileSync(join(root, 'templates/base.html'), '<html><body><nav id="nodejs"></nav>{{body}}</body></html>');
writeFileSync(join(root, 'templates/layered.html'), '{{layout: base.html}}<main>{{content}}</main>');
writeFileSync(join(root, 'templates/404.html'), '<html><body><p id="nodejs">Lost</p>{{content}}</body></html>');
const put = (name, body, fields = '') => writeFileSync(join(root, `content/notes/${name}.md`), `---\ntitle: ${name}\n${fields}---\n${body}\n`);
put('shiny', '## Contents\n[Vue](#vuejs) and [Feedback](#feedback--alert--notification)\n\n### Feedback / Alert / Notification\nText.\n\n### Vue.js\nText.\n\n### Lattice-Sea.rch\nIts GitHub fragment is the template\'s search form.\n\n### Main.view\nIts GitHub fragment is the template\'s main view.\n', 'toc: true\n');
put('linker', '## Node.js\nSee [[shiny]] and [Vue](shiny.md#vuejs), [again](../shiny/#feedback--alert--notification), and [[shiny#Vue.js]].\n');
put('dynamic', '### Vue.js\nText.\n', 'template: dynamic.html\n');
put('layered', '## Vue.js\n\n## Node.js\n', 'template: layered.html\n');
writeFileSync(join(root, 'content/404.md'), '---\ntitle: Missing\n---\n## Vue.js\n\n## Node.js\n');
const run = (command, flags = []) => spawnSync(native ? cli : process.execPath,
  [...(native ? [] : [cli]), command, 'content', '-c', 'site.cfg', '--collections', 'collections.cfg', ...flags],
  { cwd: root, encoding: 'utf8', timeout: 30000 });
const ok = (command, flags = []) => { const r = run(command, flags); assert.equal(r.status, 0, r.stdout + r.stderr); return r; };
const pages = () => Object.fromEntries(readdirSync(join(root, 'dist'), { recursive: true }).filter(path => path.endsWith('.html')).sort().map(path => [path, readFileSync(join(root, 'dist', path), 'utf8')]));
const read = path => readFileSync(join(root, 'dist', path), 'utf8');

assert.deepEqual(JSON.parse(ok('check', ['--format', 'json']).stdout).violations, []);
ok('build');
const shiny = read('notes/shiny/index.html');
assert.ok(shiny.includes('<h3 id="vue-js"><span id="vuejs"></span>Vue.js</h3>'), shiny);
assert.ok(shiny.includes('<h3 id="feedback-alert-notification"><span id="feedback--alert--notification"></span>'), shiny);
assert.ok(shiny.includes('<h3 id="lattice-sea-rch">Lattice-Sea.rch</h3>'), shiny);
assert.ok(shiny.includes('<h3 id="main-view">Main.view</h3>'), shiny); // `id = 'mainview'` in the template
// No emitted page has a repeated ID, including the template's.
for (const [path, html] of Object.entries(pages())) {
  const ids = [...html.matchAll(/\s(?:id|name)\s*=\s*["']([^"']*)["']/g)].map(match => match[1]);
  assert.equal(ids.length, new Set(ids).size, `${path}: ${ids}`);
}
// Canonical IDs drive the table of contents, wikilinks, the content index and backlink fragments.
assert.ok(shiny.includes('href="#vue-js"') && !shiny.includes('href="#vuejs"><'), 'TOC uses canonical IDs');
const linker = read('notes/linker/index.html');
assert.ok(linker.includes('href="/notes/shiny/#vue-js"'), linker);
assert.ok(linker.includes('href="/notes/shiny/#vuejs"'), linker);
const index = JSON.parse(read('content-index.json'));
assert.deepEqual(index.find(entry => entry.url === '/notes/shiny/').headings.map(heading => heading.id), ['contents', 'feedback-alert-notification', 'vue-js', 'lattice-sea-rch', 'main-view']);
assert.match(shiny, /<a href="\/notes\/linker\/#node-js">linker<\/a>/);
// Inventory reports the alias as a real fragment of the page.
const inventory = JSON.parse(ok('inventory', ['--format', 'json']).stdout);
const fragments = inventory.entries.find(entry => entry.path === 'notes/shiny/index.html').fragments;
assert.ok(fragments.includes('vuejs') && fragments.includes('vue-js'), JSON.stringify(fragments));
const layered = read('notes/layered/index.html');
assert.ok(layered.includes('<h2 id="vue-js"><span id="vuejs"></span>Vue.js</h2>') && layered.includes('<h2 id="node-js">Node.js</h2>'), layered);
// A template with a computed ID turns aliases off for its pages, and check says so.
assert.ok(read('notes/dynamic/index.html').includes('<h3 id="vue-js">Vue.js</h3>'));
put('linker', '[Vue](dynamic.md#vuejs)');
const dynamic = run('check', ['--format', 'json']); assert.equal(dynamic.status, 1, dynamic.stdout);
assert.match(JSON.parse(dynamic.stdout).violations[0].message, /fragment 'vuejs' not found in published page '\/notes\/dynamic\/'/);
put('linker', '## Node.js\nSee [[shiny]] and [Vue](shiny.md#vuejs), [again](../shiny/#feedback--alert--notification), and [[shiny#Vue.js]].\n');
// The 404 page uses its own template's IDs.
const missing = read('404.html');
assert.ok(missing.includes('<h2 id="vue-js"><span id="vuejs"></span>Vue.js</h2>') && missing.includes('<h2 id="node-js">Node.js</h2>'), missing);
// Cached and forced builds agree.
ok('build'); const cached = pages(); ok('build', ['--force']); assert.deepEqual(pages(), cached);
console.log(`Heading aliases: GitHub-style fragments resolve beside canonical IDs, template, layout and authored IDs win, unknown template IDs disable aliases, cached and forced builds agree${native ? ' (native)' : ''}`);
