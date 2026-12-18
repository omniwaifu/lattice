import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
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

  // Authored image and media sources are not rewritten. Below a base path, a
  // root-relative src must include it.
  const media = src => [
    '![Plot](' + src + 'plot.png)', '{{< image src="' + src + 'plot.png" alt="Plot" >}}',
    '{{< figure src="' + src + 'chart.png" alt="Chart" caption="Chart" >}}', '{{< video src="' + src + 'clip.mp4" >}}',
  ];
  for (const [index, line] of media('/static/').entries()) {
    setup('', '', '/wiki', ['plot.png', 'chart.png', 'clip.mp4']);
    mkdirSync(path('content/static'));
    for (const name of ['plot.png', 'chart.png', 'clip.mp4']) write('content/static/' + name, name);
    note('notes/start', line);
    const found = report('check', [], 1).violations;
    assert.ok(found.some(v => v.kind === 'broken_local_link' && v.message.includes('outside the configured publication base path')), index + JSON.stringify(found));
    run('build', ['--strict-local-links'], 1);
    run('build');
    rmSync(path('out'), { recursive: true });
    reject('broken_local_link', 'public');
    // The same source is correct when it includes the mount, or at the domain root.
    note('notes/start', media('/wiki/static/')[index]);
    run('check');
    run('build', ['--strict-local-links']);
    rmSync(path('out'), { recursive: true });
    run('check', ['--audience', 'public']);
    setup('', '', '/', ['plot.png', 'chart.png', 'clip.mp4']);
    mkdirSync(path('content/static'));
    for (const name of ['plot.png', 'chart.png', 'clip.mp4']) write('content/static/' + name, name);
    note('notes/start', line);
    run('check');
    run('check', ['--audience', 'public']);
    // Every check requires an image to ship; ordinary build still publishes as written.
    note('notes/start', media('/static/missing-')[index]);
    const missing = report('check', [], 1).violations;
    assert.ok(missing.some(v => v.code === 'E014' && v.message.includes('no file exists at')), JSON.stringify(missing));
    run('build', ['--strict-local-links'], 1);
    run('build');
    rmSync(path('out'), { recursive: true });
    reject('broken_local_link', 'public');
    // A vault file that static_allowlist leaves out does not ship either.
    setup('', '', '/', []);
    mkdirSync(path('content/static'));
    for (const name of ['plot.png', 'chart.png', 'clip.mp4']) write('content/static/' + name, name);
    note('notes/start', line);
    const withheld = report('check', [], 1).violations;
    assert.ok(withheld.some(v => v.message.includes('static_allowlist does not publish it')), JSON.stringify(withheld));
  }
  // Public pages cannot embed media from a withheld note's route.
  setup();
  note('notes/secret', 'Withheld', '', 'private');
  note('notes/start', '{{< image src="/notes/secret/" alt="Secret" >}}');
  reject('publication_visibility', 'public');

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

  // A collection exclusion withholds Markdown templates below an excluded
  // directory in flat and recursive discovery, as files, includes and layouts.
  // Ordinary HTML templates in the same directory remain usable.
  for (const recursive of ['false', 'true']) {
    for (const [field, template] of [
      ['template: Templates/secret.md\n', null],
      ['template: wrap.html\n', '{{include:Templates/secret.md}}'],
      ['template: wrap.html\n', '{{layout: Templates/secret.md}}{{content}}'],
    ]) {
      setup('', 'exclude = Templates\nrecursive = ' + recursive + '\n');
      write('site.cfg', readFileSync(path('site.cfg'), 'utf8').replace('templates_dir = templates', 'templates_dir = content/notes'));
      mkdirSync(path('content/notes/Templates'));
      note('notes/Templates/secret', 'CANARY {{content}}', '', 'private');
      if (template) write('content/notes/wrap.html', template);
      note('notes/start', 'Begin', field);
      const withheld = report('check', ['--audience', 'public'], 1);
      assert.ok(withheld.violations.some(v => v.message.includes('excluded from the public audience')), JSON.stringify(withheld));
      reject('template_slot', 'public');
    }
    write('content/notes/Templates/plain.html', '<b>{{content}}</b>');
    note('notes/start', 'Begin', 'template: Templates/plain.html\n');
    run('check', ['--audience', 'public']);
    run('build', ['--audience', 'public', '--fresh-output']);
    assert.match(read('notes/start/index.html'), /<b><p>Begin<\/p>/);
    assert.doesNotMatch(read('notes/start/index.html'), /CANARY/);
  }

  // The dedicated 404 is never also a note of a collection rooted at content.
  for (const recursive of ['false', 'true']) {
    setup();
    write('collections.cfg', '[notes]\ndir = content\nschema = title:String,tags:Optional[Array[String]]\nrecursive = ' + recursive + '\n');
    note('404', '[Home](style.css)');
    note('start', 'Start');
    run('check');
    const planned = report('inventory', [], 0).entries.filter(e => e.source === 'content/404.md');
    assert.deepEqual(planned.map(e => e.path), ['404.html']);
    run('build', ['--strict-local-links', '--strict-wikilinks']);
    assert.match(read('404.html'), /href="style.css"/);
    assert.equal(existsSync(path('out/notes/404')), false);
    assert.ok(!JSON.parse(read('content-index.json')).some(e => e.url.includes('404')));
  }

  // A literal % in an excluded filename still identifies its source route.
  setup('', 'exclude = 100%.md\n');
  note('notes/100%', 'Excluded', '', 'private');
  note('notes/start', '[link](/notes/100%25.md)', 'redirect_from: [/notes/100%25.md/]\n');
  reject('publication_visibility', 'public');

  // Generated navigation carries the publication mount, fresh and cached.
  setup('page_size = 1\narchive_pages = true\n', '', '/wiki');
  const theme = '<link rel="stylesheet" href="{{base_path}}/static/style.css"><a href="{{base_path}}/">Home</a>';
  write('templates/page.html', theme + '<nav>{{nav_links}}</nav><main>{{content}}</main>{{related_notes}}<!--lattice-local-graph--><a href="{{prev_post_url}}">p</a><a href="{{next_post_url}}">n</a>');
  write('templates/index.html', theme + '{{content}}<a href="{{prev_page}}">p</a><a href="{{next_page}}">n</a>');
  note('notes/start', '[[end]] [Go](end.md)', 'tags: [alpha]\ndate: 2026-01-01\nrelated: [end]\n');
  note('notes/end', '[[start]]', 'tags: [alpha]\ndate: 2026-01-02\n');
  write('collections.cfg', readFileSync(path('collections.cfg'), 'utf8').replace('tags:Optional[Array[String]]', 'tags:Optional[Array[String]],date:Optional[Date],related:Optional[Array[Ref[notes]]]'));
  const hrefs = () => {
    const found = [];
    const walk = dir => {
      for (const entry of readdirSync(dir, { withFileTypes: true })) {
        const file = join(dir, entry.name);
        if (entry.isDirectory()) walk(file);
        else if (entry.name.endsWith('.html')) {
          for (const match of readFileSync(file, 'utf8').matchAll(/(?:href|src)="(\/[^"]*)"/g)) found.push([file, match[1]]);
        }
      }
    };
    walk(path('out'));
    return found;
  };
  for (const flags of [['--strict-local-links', '--strict-wikilinks'], []]) {
    run('check');
    run('build', flags);
    const found = hrefs();
    for (const page of ['notes/index.html', 'notes/end/index.html', 'tags/alpha/index.html', 'tags/index.html']) {
      assert.ok(found.some(([file]) => file === path('out/' + page)), page);
    }
    for (const [file, href] of found) {
      assert.ok(href.startsWith('/wiki/') && !href.startsWith('/wiki/wiki/'), file + ': ' + href);
    }
    assert.match(read('notes/index.html'), /href="\/wiki\/notes\/page\/2\/"/);
    assert.match(read('notes/end/index.html'), /href="\/wiki\/notes\/start\/"/);
    assert.ok(found.some(([file]) => file.includes('/archive/')), 'archive page');
    assert.match(read('notes/start/index.html'), /class="related-notes"[^]*href="\/wiki\/notes\/end\/"/);
    assert.match(read('notes/start/index.html'), /class="graph-links"><li><a href="\/wiki\/notes\/end\/"/);
    assert.match(read('notes/start/index.html'), /href="\/wiki\/static\/style.css"><a href="\/wiki\/">Home/);
  }
  // At the domain root, {{base_path}} is empty rather than "/".
  for (const base of ['/', 'https://example.test', 'https://example.test/']) {
    setup('', '', base);
    write('templates/page.html', '<link rel="stylesheet" href="{{base_path}}/static/style.css"><a href="{{base_path}}/">Home</a>{{content}}');
    run('build');
    assert.match(read('notes/start/index.html'), /href="\/static\/style.css"><a href="\/">Home/, base);
  }

  // Private coverage checks a child root inside a recursive collection's exclusion.
  setup('standalone_dir = content/notes/pages\n', 'recursive = true\nexclude = pages\n');
  mkdirSync(path('content/notes/pages/folder'), { recursive: true });
  note('notes/pages/about', 'About');
  note('notes/pages/folder/last', 'Nested');
  const covered = d => d.code === 'private_source_coverage' && d.path.endsWith('pages/folder');
  assert.ok(report('check', ['--audience', 'private'], 0).warnings.some(covered));
  assert.ok(report('inventory', ['--audience', 'private', '--fresh-output'], 0).diagnostics.some(covered));

  // Root and standalone pages consume the default page template too.
  setup();
  write('collections.cfg', readFileSync(path('collections.cfg'), 'utf8').replace('tags:Optional[Array[String]]', 'tags:Optional[Array[String]],venue:Optional[String]'));
  note('notes/start', 'Start', 'template: good.html\n');
  write('templates/good.html', '{{content}}');
  write('templates/page.html', '{{page.tilte}}{{content}}');
  note('about', 'About');
  const typo = report('check', [], 1);
  assert.ok(typo.violations.some(v => v.path === 'templates/page.html' && v.kind === 'template_slot' && v.message.includes('tilte')), JSON.stringify(typo));
  // A field guarded for the collection that shares the template remains valid.
  note('notes/start', 'Start');
  write('templates/page.html', '{{?page.venue}}{{page.venue}}{{/?page.venue}}{{content}}');
  run('check');

  // Source links keep syntax the local link audit rejects as written.
  setup('', 'recursive = true\n');
  mkdirSync(path('content/notes/folder'));
  note('notes/folder/end', 'OK');
  for (const link of ['folder%2Fend.md', 'folder//end.md', 'folder%5Cend.md']) {
    note('notes/start', '[Go](' + link + ')');
    assert.ok(report('check', [], 1).violations.some(v => v.kind === 'broken_local_link'), link);
    run('build', ['--strict-local-links'], 1);
    assert.equal(existsSync(path('out')), false);
  }
  note('notes/start', '[Go](folder/end.md)');
  run('build', ['--strict-local-links']);
  assert.match(read('notes/start/index.html'), /href="\/notes\/folder\/end\/"/);
  // The public boundary audit still names the withheld source such a link spells.
  rmSync(path('out'), { recursive: true });
  note('notes/folder/end', 'Withheld', '', 'private');
  for (const link of ['folder%2Fend.md', 'folder//end.md']) {
    note('notes/start', '[Go](' + link + ')');
    const crossing = report('check', ['--audience', 'public'], 1);
    assert.ok(crossing.violations.some(v => v.kind === 'publication_visibility'), JSON.stringify(crossing));
  }

  // The dedicated 404 has no route to redirect to.
  for (const value of ['[/old-error/]', '[relative]']) {
    setup();
    note('404', 'Lost', 'redirect_from: ' + value + '\n');
    reject('output_conflict');
  }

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
console.log('Publication ownership, visibility, link audits, redirects, tags, template checks, mounted navigation, private coverage and embed locations passed');
