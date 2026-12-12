import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { executable, cliPrefix } from './cli-under-test.mjs';

const root = mkdtempSync(join(tmpdir(), 'lattice-regressions-'));
const path = name => join(root, name);
const write = (file, text) => writeFileSync(path(file), text);
const read = name => readFileSync(path('out/' + name), 'utf8');
const note = (name, body, fields = '', visibility = 'public') =>
  write('content/' + name + '.md', '---\ntitle: ' + name + '\nvisibility: ' + visibility + '\n' + fields + '---\n' + body + '\n');

function setup(settings = '', collection = '', base = '/', assets = []) {
  for (const dir of ['out', 'templates', 'content']) rmSync(path(dir), { recursive: true, force: true });
  for (const dir of ['content/notes', 'content/data', 'templates']) mkdirSync(path(dir), { recursive: true });
  write('site.cfg', 'title = Sample\nbase_url = ' + base + '\ntemplates_dir = templates\n' +
    'collections_file = collections.cfg\nstatic_allowlist = ' + JSON.stringify(assets) + '\ncontent_index_file = content-index.json\n' + settings);
  write('collections.cfg', '[notes]\ndir = content/notes\nschema = title:String,tags:Optional[Array[String]]\n' + collection);
  write('templates/page.html', '<main>{{content}}</main>');
  note('notes/start', 'Start page');
}

function run(command, flags = [], status = 0) {
  const result = spawnSync(executable, [...cliPrefix, command, 'content', '-c', 'site.cfg', '-o', 'out', ...flags],
    { cwd: root, encoding: 'utf8', timeout: 30000 });
  assert.ifError(result.error);
  assert.equal(result.status, status, command + ' ' + flags.join(' ') + '\n' + result.stdout + result.stderr);
  return result.stdout;
}
const report = (command, flags, status) => JSON.parse(run(command, ['--format', 'json', ...flags], status));
function reject(kind, audience = '') {
  const flags = audience ? ['--audience', audience] : [];
  const checked = report('check', flags, 1);
  assert.ok(checked.violations.some(v => v.kind === kind), JSON.stringify(checked));
  if (audience) flags.push('--fresh-output');
  const inventory = report('inventory', flags, 1);
  assert.equal(inventory.ready, false);
  assert.deepEqual(inventory.entries, []);
  run('build', flags, 1);
  assert.equal(existsSync(path('out')), false);
}

try {
  setup('root_page = start\n');
  note('index', 'Previous homepage');
  run('build');
  const old = read('index.html');
  assert.match(old, /Previous homepage/);
  note('index', 'Withdrawn homepage', 'draft: true\n');
  run('check');
  const plan = report('inventory', [], 0);
  assert.ok(plan.entries.some(e => e.path === 'index.html' && e.status === 'planned' && e.source === 'content/notes/start.md'));
  assert.equal(read('index.html'), old);
  assert.match(run('build'), /\[skip\] notes\/start/);
  const restored = read('index.html');
  assert.match(restored, /Start page/);
  run('build', ['--force']);
  assert.equal(read('index.html'), restored);
  run('build', ['--drafts']);
  assert.match(read('index.html'), /Withdrawn homepage/);
  rmSync(path('content/index.md'));
  run('build');
  assert.equal(read('index.html'), restored);

  setup();
  run('build');
  const cache = read('.lattice-cache');
  const manifest = read('.lattice-manifest.json');
  rmSync(path('out/notes/start/index.html'));
  mkdirSync(path('out/notes/start/index.html'));
  note('other', 'Do not publish');
  for (const command of ['check', 'inventory', 'build']) {
    run(command, [], 1);
    assert.equal(existsSync(path('out/other')), false);
    assert.equal(read('.lattice-cache'), cache);
    assert.equal(read('.lattice-manifest.json'), manifest);
  }

  setup();
  note('start', 'Duplicate');
  reject('duplicate_slug');
  note('start', 'Withheld', '', 'private');
  reject('publication_visibility');

  setup('', 'exclude = closed.md, hidden\nrecursive = true\n');
  mkdirSync(path('content/notes/hidden'));
  for (const name of ['closed', 'hidden/other']) {
    write('content/notes/' + name + '.md', 'Invalid header, deliberately unread.');
    const route = '/notes/' + name + '/';
    note('notes/start', '[Go](' + route + ')', 'redirect_from: [' + route + ']\n');
    reject('publication_visibility', 'public');
  }
  note('notes/start', 'No references');
  run('build', ['--audience', 'public', '--fresh-output']);

  setup('standalone_dir = content/notes/pages\n', 'recursive = true\nexclude = pages\n');
  mkdirSync(path('content/notes/pages'));
  note('notes/pages/about', 'Independent page');
  note('notes/start', '[About](pages/about.md) [[about]]');
  run('check', ['--audience', 'public']);
  run('build', ['--audience', 'public', '--fresh-output']);
  assert.match(read('about/index.html'), /Independent page/);
  assert.equal(read('notes/start/index.html').match(/href="\/about\/"/g).length, 2);
  assert.equal(existsSync(path('out/notes/pages/about/index.html')), false);

  for (const base of ['/wiki', 'https://example.test/wiki/']) {
    setup('', '', base, ['plot.png']);
    mkdirSync(path('content/static'));
    write('content/static/plot.png', 'Selected image');
    note('notes/start', '## Here\n\n[Go](end.md#target) [[end]] [[#Here]] ![[plot.png]]');
    note('notes/end', '## Target');
    run('check');
    run('build', ['--strict-local-links', '--strict-wikilinks']);
    const html = read('notes/start/index.html');
    assert.match(html, /href="\/wiki\/notes\/end\/#target"/);
    assert.match(html, /href="\/wiki\/notes\/end\/"/);
    assert.match(html, /href="#here"/);
    assert.match(html, /<img src="\/wiki\/static\/plot.png"/);
    assert.equal(read('static/plot.png'), 'Selected image');
    assert.match(read('notes/end/index.html'), /id="target"/);
  }

  setup();
  note('notes/end', 'Note, not an image');
  note('notes/start', '[Go](end.md) ![End][ref]\n\n[ref]: end.md');
  for (const audience of ['private', 'public']) reject('broken_local_link', audience);

  setup('require_image_alt = true\n');
  note('404', '[[start]] [[missing]] [dead](/absent/)');
  const broken = report('check', [], 1).violations;
  for (const kind of ['broken_wikilink', 'broken_local_link']) {
    assert.ok(broken.some(v => v.path === 'content/404.md' && v.kind === kind));
  }
  for (const flag of ['--strict-local-links', '--strict-wikilinks']) {
    run('build', [flag], 1);
    assert.equal(existsSync(path('out')), false);
  }
  assert.match(run('build'), /missing/);
  assert.match(read('404.html'), /href="\/notes\/start\/"/);
  rmSync(path('out'), { recursive: true });
  note('404', '![][photo]\n\n[photo]: /chart.png');
  reject('missing_image_alt');
  note('404', '[[start]] [Home](notes/start.md) [[#Here]]\n\n## Here');
  run('check');
  run('build', ['--strict-wikilinks', '--strict-local-links']);
  assert.equal(read('404.html').match(/href="\/notes\/start\/"/g).length, 2);
  assert.match(read('404.html'), /href="#here"/);
  const index = JSON.parse(read('content-index.json'));
  assert.ok(index.some(entry => entry.url === '/notes/start/'));
  assert.ok(!index.some(entry => entry.url === '/404.html'));

  setup();
  for (const value of ['\n  -', '[""]', '["   "]', '[relative]', '["/old name/"]', '[/old?query=yes]', '["/old#here"]', '[/bad%ZZ/]', '[/a%2fb]', '[/a/%2e%2e/b]']) {
    note('notes/start', 'Invalid', 'redirect_from: ' + value + '\n');
    reject('output_conflict');
  }
  note('notes/start', '[Old](/old%20name/)', 'redirect_from: [/old%20name/, /old%20name/index.html]\n');
  run('check');
  assert.ok(report('inventory', [], 0).entries.some(e => e.path === 'old name/index.html'));
  assert.match(run('build', ['--strict-local-links']), /1 redirect\(s\)/);
  assert.match(read('old name/index.html'), /http-equiv="refresh"/);

  setup('page_size = 1\n');
  note('notes/start', 'First', 'tags: [alpha]\n');
  note('notes/end', 'Second', 'tags: ["page/2"]\n');
  reject('output_conflict');
  note('notes/end', 'Second', 'tags: [alpha, "alpha/page/2"]\n');
  reject('output_conflict');

  setup('wikilink_aliases = true\n');
  note('notes/start', 'Alias test', 'aliases: [First]\n');
  write('templates/page.html', '<b>{{page.aliases}}</b>{{content}}');
  run('check');
  run('build');
  assert.match(read('notes/start/index.html'), /<b>First<\/b>/);
  note('notes/start', 'Override', 'template: custom.html\n');
  write('templates/custom.html', '{{page.tilte}}{{content}}');
  const invalid = report('check', [], 1);
  assert.ok(invalid.violations.some(v => v.path === 'templates/custom.html' && v.kind === 'template_slot' && v.message.includes('tilte')));
  write('templates/custom.html', '{{page.title}}{{content}}');
  write('templates/page.html', '{{page.unused}}{{content}}');
  run('check');

  setup();
  const lines = Array.from({ length: 200 }, (_, i) => '![[missing-' + i + '.png]]');
  note('notes/start', lines.join('\n'));
  const errors = report('check', [], 1).violations;
  assert.equal(errors.length, lines.length);
  for (const error of errors) {
    assert.equal(error.column, 1);
    assert.ok(error.message.includes(lines[error.line - 5]), JSON.stringify(error));
  }
  assert.equal(new Set(errors.map(e => e.line)).size, lines.length);
} finally {
  rmSync(root, { recursive: true, force: true });
}
console.log('Publication ownership, visibility, link audits, redirects, tags, template checks and embed locations passed');
