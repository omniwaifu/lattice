import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { comparePublication, compareRetention } from '../examples/agent_evidence/evidence.mjs';

// Obsidian syntax through the CLI: %% comments, ^block ids, nested heading
// links, ==highlights== and sized embeds, on a site below a base path, in the
// ordinary and public audiences. Synthetic notes only.
const root = mkdtempSync(join(tmpdir(), 'lattice-obsidian-syntax-'));
const content = join(root, 'content'), config = join(root, 'site.cfg');
const cli = process.env.LATTICE_NATIVE_CLI ?? fileURLToPath(new URL('../_build/js/debug/build/kurisu/lattice/cmd/main/main.js', import.meta.url));
const executable = process.env.LATTICE_NATIVE_CLI ? cli : process.execPath;
const prefix = process.env.LATTICE_NATIVE_CLI ? [] : [cli];
const put = (path, text) => { mkdirSync(dirname(path), { recursive: true }); writeFileSync(path, text); };
const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jS1sAAAAASUVORK5CYII=', 'base64');
let output, sequence = 0;
const run = (command, flags = []) => {
  const r = spawnSync(executable, [...prefix, command, content, '-o', output, '-c', config, ...flags], { cwd: root, encoding: 'utf8', timeout: 30_000 });
  assert.ifError(r.error);
  return r;
};
const ok = (command, flags = []) => {
  const r = run(command, flags);
  assert.equal(r.status, 0, `${command} ${flags.join(' ')}: ${r.stdout}${r.stderr}`);
  return r;
};
const files = dir => readdirSync(dir, { withFileTypes: true }).flatMap(entry =>
  entry.isDirectory() ? files(join(dir, entry.name)) : [join(dir, entry.name)]);
const fresh = () => { output = join(root, `release-${++sequence}`); };

put(join(root, 'templates/page.html'), '<html><body>{{content}}</body></html>');
put(join(root, 'collections.cfg'), `[notes]\nschema = title:String\ndir = ${content}/notes\n`);
put(config, `title = Obsidian syntax\nbase_url = https://example.test/wiki\ntemplates_dir = ${root}/templates\ncollections_file = ${root}/collections.cfg\ndata_dir = ${root}/data\ncontent_index_file = content-index.json\nstatic_dir = static\nstatic_allowlist = ["chart.png"]\n`);
mkdirSync(join(root, 'data'));
put(join(content, 'static/chart.png'), png);
const note = (title, body, visibility = 'public') => `---\ntitle: ${title}\nvisibility: ${visibility}\n---\n${body}\n`;
put(join(content, 'notes/target.md'), note('Target', [
  '## Overview', '', 'Answer paragraph. ^answer', '', '### Detail', '', '- first item ^first', '- second item', '',
  '> Quoted claim.', '', '^claim', '', 'Plain ==highlighted words== here.',
].join('\n')));
const source = join(content, 'notes/source.md');
const sourceBody = [
  '%%SECRETOPENER drafting note%% Visible opening paragraph.', '',
  'See [[target#^answer]], [[target#^first]], [[target#^claim]] and [[target#Overview#Detail]].', '',
  '%%', '# SECRETHEADING', 'SECRETBLOCK [[private-plans]] ![[missing.png]] [x](/wiki/notes/nowhere/)', '%%', '',
  'Inline %%SECRETINLINE [[private-plans]]%% text and `code %%kept%%`.', '',
  '![[chart.png|Monthly chart|320x200]]', '',
  'Same note [[#^local]] link. Local paragraph ^local',
].join('\n');
put(source, note('Source', sourceBody));

for (const audience of [[], ['--audience', 'public']]) {
  fresh();
  const label = audience.length ? 'public' : 'ordinary';
  // Ordinary builds reject private sources, so the withheld note joins only
  // the public projection; comment links to it must not count either way.
  const privatePath = join(content, 'notes/private-plans.md');
  if (audience.length) put(privatePath, note('Private plans', 'Withheld.', 'private'));
  else rmSync(privatePath, { force: true });
  const check = JSON.parse(ok('check', [...audience, '--format', 'json']).stdout);
  assert.deepEqual(check.violations, [], label);
  const inventoryFlags = audience.length ? ['--fresh-output'] : [];
  const inventory = JSON.parse(ok('inventory', [...audience, ...inventoryFlags, '--format', 'json']).stdout);
  assert.equal(inventory.ready, true, `${label} inventory`);
  assert.equal(existsSync(output), false, 'check and inventory stay read-only');
  ok('build', [...audience, ...(audience.length ? ['--fresh-output'] : [])]);
  // No comment text reaches any published file: pages, index, graph, feeds.
  for (const file of files(output)) {
    const text = readFileSync(file).toString('latin1');
    assert.doesNotMatch(text, /SECRET|drafting note|private-plans/, `${label}: ${file}`);
  }
  const html = readFileSync(join(output, 'notes/source/index.html'), 'utf8');
  assert.match(html, /<p>Visible opening paragraph\.<\/p>/);
  assert.match(html, /<p>Inline  text and <code>code %%kept%%<\/code>\.<\/p>/);
  for (const fragment of ['^answer', '^first', '^claim', 'detail']) {
    assert.ok(html.includes(`href="/wiki/notes/target/#${fragment}"`), `${label}: ${fragment}`);
  }
  assert.match(html, /<p id="\^local">Same note <a href="#\^local">#\^local<\/a> link\. Local paragraph<\/p>/);
  assert.match(html, /<img src="\/wiki\/static\/chart.png" alt="Monthly chart" width="320" height="200" \/>/);
  const target = readFileSync(join(output, 'notes/target/index.html'), 'utf8');
  assert.match(target, /<p id="\^answer">Answer paragraph\.<\/p>/);
  assert.match(target, /<li id="\^first">first item<\/li>/);
  assert.match(target, /<blockquote id="\^claim">/);
  assert.match(target, /<mark>highlighted words<\/mark>/);
  assert.doesNotMatch(target, /\^answer<|\^claim<\/p>/);
  const graph = JSON.parse(readFileSync(join(output, 'graph.json'), 'utf8'));
  assert.deepEqual(graph.edges.map(edge => edge.target).sort(), ['target'], `${label}: comment links are not edges`);
  const index = JSON.parse(readFileSync(join(output, 'content-index.json'), 'utf8'));
  const sourceEntry = index.find(entry => entry.url === '/notes/source/');
  assert.ok(sourceEntry, 'source page is indexed');
  assert.match(sourceEntry.body, /Local paragraph$/, 'the ^id marker is not indexed text');
}

// Missing block ids and headings fail like missing heading fragments.
fresh();
rmSync(join(content, 'notes/private-plans.md'), { force: true });
put(source, note('Source', 'See [[target#^missing]] and [[target#Overview#Nowhere]].'));
const broken = run('check', ['--format', 'json']);
assert.equal(broken.status, 1);
const violations = JSON.parse(broken.stdout).violations;
assert.deepEqual(violations.map(v => [v.kind, v.code, v.line]), [['broken_wikilink', 'E004', 5], ['broken_wikilink', 'E004', 5]]);
assert.match(violations[0].message, /fragment '\^missing' not found/);
assert.match(violations[1].message, /fragment 'nowhere' not found/);

// An unclosed comment hides the rest of the note: an error in check, like a
// broken wikilink, and a warning in build, which still hides the text.
fresh();
put(source, note('Source', 'Shown.\n\nAlso shown %%SECRETTAIL\n\nnever published'));
const unclosed = run('check', ['--format', 'json']);
assert.equal(unclosed.status, 1);
assert.deepEqual(JSON.parse(unclosed.stdout).violations.map(v => [v.kind, v.code, v.line, v.column]), [['unclosed_comment', 'E017', 7, 12]]);
assert.match(ok('build').stderr + ok('build').stdout, /E017/);
assert.doesNotMatch(readFileSync(join(output, 'notes/source/index.html'), 'utf8'), /SECRETTAIL|never published/);
assert.match(readFileSync(join(output, 'notes/source/index.html'), 'utf8'), /<p>Also shown<\/p>/);

// Note embeds: whole notes, heading sections and blocks, rendered in the
// embedded note's own link context, never exposing withheld or draft notes.
const embedHost = join(content, 'notes/host.md');
put(source, note('Source', 'Plain source.'));
put(join(content, 'notes/target.md'), note('Target', [
  'Lead paragraph links [[source]] and [[#Overview|its overview]].', '', '## Overview', '', 'Answer paragraph. ^answer', '',
  '## Later', '', 'Later text.',
].join('\n')));
put(embedHost, note('Host', '# Host\n\n![[target]]\n\n![[target#Overview]]\n\n![[target#^answer]]'));
for (const audience of [[], ['--audience', 'public']]) {
  fresh();
  const flags = audience.length ? [...audience, '--fresh-output'] : [];
  ok('check', audience);
  assert.equal(JSON.parse(ok('inventory', [...flags, '--format', 'json']).stdout).ready, true);
  ok('build', flags);
  const html = readFileSync(join(output, 'notes/host/index.html'), 'utf8');
  assert.equal(html.match(/<div class="note-embed">/g).length, 3);
  assert.match(html, /<p class="note-embed-source"><a href="\/wiki\/notes\/target\/">Target<\/a><\/p>/);
  assert.match(html, /<a href="\/wiki\/notes\/target\/#overview">Target<\/a>/);
  assert.match(html, /<a href="\/wiki\/notes\/target\/#\^answer">Target<\/a><\/p>\n<p>Answer paragraph\.<\/p>/);
  // Links inside keep the embedded note's meaning, including its same-note link.
  assert.ok(html.includes('<a href="/wiki/notes/source/">source</a>'));
  assert.ok(html.includes('<a href="/wiki/notes/target/#overview">its overview</a>'));
  // Embedded headings and blocks carry no ids on the embedding page.
  assert.doesNotMatch(html, /id="overview"|id="\^answer"|id="later"/);
  assert.match(html, /<h2>Overview<\/h2>/);
  const graph = JSON.parse(readFileSync(join(output, 'graph.json'), 'utf8'));
  assert.ok(graph.edges.some(edge => edge.source === 'host' && edge.target === 'target'), 'an embed is a graph edge');
  // The index binds the host page's own published bytes, embedded text included.
  const bytes = readFileSync(join(output, 'notes/host/index.html'));
  const entry = JSON.parse(readFileSync(join(output, 'content-index.json'), 'utf8')).find(item => item.url === '/notes/host/');
  assert.equal(comparePublication(bytes, entry.publication).status, 'matched');
  for (const section of entry.sections) {
    assert.equal(compareRetention(bytes, { binding: section.retention, heading: section.heading, body: section.body }).status, 'matched');
  }
  assert.ok(entry.body.includes('Answer paragraph.'), 'the host indexes the text it shows');
}
// An incremental build refreshes a page when only the note it embeds changes.
ok('build');
put(join(content, 'notes/target.md'), readFileSync(join(content, 'notes/target.md'), 'utf8').replace('Answer paragraph.', 'Revised answer.'));
ok('build');
assert.match(readFileSync(join(output, 'notes/host/index.html'), 'utf8'), /<p>Revised answer\.<\/p>/);
assert.doesNotMatch(readFileSync(join(output, 'notes/host/index.html'), 'utf8'), /Answer paragraph/);
// A fragment that exists only inside embedded content is not a target here.
fresh();
put(source, note('Source', 'See [[host#Overview]].'));
assert.match(run('check').stdout + run('check').stderr, /fragment 'overview' not found in published page '\/notes\/host\/'/);
put(source, note('Source', 'Plain source.'));
// A withheld note cannot be embedded in the public projection.
fresh();
put(join(content, 'notes/private-plans.md'), note('Private plans', 'WITHHELDTEXT', 'private'));
put(embedHost, note('Host', '![[private-plans]]'));
const withheld = run('check', ['--audience', 'public', '--format', 'json']);
assert.equal(withheld.status, 1);
assert.ok(JSON.parse(withheld.stdout).violations.some(v => v.kind === 'publication_visibility' && v.path === embedHost), withheld.stdout);
assert.notEqual(run('build', ['--audience', 'public', '--fresh-output']).status, 0);
assert.equal(existsSync(output), false);
rmSync(join(content, 'notes/private-plans.md'));
// A draft is never shown, even by a build that tolerates the dead reference.
fresh();
put(join(content, 'notes/drafty.md'), `---\ntitle: Drafty\ndraft: true\n---\nDRAFTTEXT\n`);
put(embedHost, note('Host', '![[drafty]]'));
assert.match(run('check').stdout + run('check').stderr, /not in the publication plan/);
ok('build');
for (const file of files(output)) assert.doesNotMatch(readFileSync(file).toString('latin1'), /DRAFTTEXT/, file);
rmSync(join(content, 'notes/drafty.md'));
// Cycles, inline embeds and links that would resolve against the host fail.
fresh();
put(join(content, 'notes/loop.md'), note('Loop', '![[host]]'));
put(join(content, 'notes/relative.md'), note('Relative', 'Read [the paper](paper.pdf).'));
put(embedHost, note('Host', '![[loop]]\n\nInline ![[target]] here.\n\n![[relative]]'));
const failed = JSON.parse(run('check', ['--format', 'json']).stdout).violations.filter(v => v.path === embedHost).sort((a, b) => a.line - b.line);
assert.deepEqual(failed.map(v => [v.line, v.code]), [[5, 'E004'], [7, 'E004'], [9, 'E004']]);
assert.match(failed[0].message, /repeat forever: \/notes\/host\/ → \/notes\/loop\/ → \/notes\/host\//);
assert.match(failed[1].message, /must be on a line of its own/);
assert.match(failed[2].message, /links to 'paper.pdf', which would resolve against this page/);
console.log('Obsidian syntax: comments, block ids, nested headings, highlights, sized embeds and note embeds passed in ordinary and public audiences');
