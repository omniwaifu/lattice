import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

// A note linked as [[Setup Guide]] or as [Setup](Setup%20Guide.md) is the same
// link. Both spellings resolve to one published page, so backlinks, graph.json
// edges, the local graph and content-index links must not depend on which one
// the author wrote, and writing both must count once.
const root = mkdtempSync(join(tmpdir(), 'lattice-link-graph-'));
try {
  const cli = process.env.LATTICE_NATIVE_CLI ?? process.execPath;
  const args = process.env.LATTICE_NATIVE_CLI ? [] :
    [resolve('_build/js/debug/build/kurisu/lattice/cmd/main/main.js')];
  const template = '<html><head><title>{{title}}</title></head><body><main>{{content}}</main>' +
    '<aside>{{?backlinks}}{{backlinks}}{{/?backlinks}}<!--lattice-local-graph--></aside></body></html>';
  const walk = dir => readdirSync(dir, { withFileTypes: true }).flatMap(entry =>
    entry.isDirectory() ? walk(join(dir, entry.name)) : [join(dir, entry.name)]);

  function site(name, notes, { exclude = '', extra = '', schema = 'title:String,draft:Optional[Bool]' } = {}) {
    const dir = join(root, name);
    const content = join(dir, 'content');
    for (const sub of ['content/notes', 'content/data', 'templates']) mkdirSync(join(dir, sub), { recursive: true });
    writeFileSync(join(dir, 'templates/page.html'), template);
    writeFileSync(join(dir, 'collections.cfg'),
      `[notes]\ndir = ${join(content, 'notes')}\nrecursive = true\nschema = ${schema}\n${exclude}`);
    writeFileSync(join(dir, 'site.cfg'), `title = Links\nbase_url = https://example.test\n` +
      `collections_file = ${join(dir, 'collections.cfg')}\ntemplates_dir = ${join(dir, 'templates')}\n` +
      `content_index_file = content-index.json\n${extra}`);
    for (const [file, text] of Object.entries(notes)) {
      mkdirSync(join(content, 'notes', file, '..'), { recursive: true });
      writeFileSync(join(content, 'notes', file), text);
    }
    const run = (command, ...flags) => {
      const result = spawnSync(cli, [...args, command, content, '--config', join(dir, 'site.cfg'), ...flags],
        { cwd: dir, encoding: 'utf8', timeout: 60_000 });
      assert.ifError(result.error);
      return result;
    };
    return { dir, content, run, out: join(dir, 'dist') };
  }
  const ok = (result) => { assert.equal(result.status, 0, result.stdout + result.stderr); return result; };

  // Wikilinks and Markdown source links that name the same targets, including a
  // fragment, a parent-relative path, a self link, and two notes that share the
  // filename and title `Docker` in different folders.
  const wiki = {
    hub: '[[Guides/Setup Guide#Install|the guide]], [[Tools/Docker]] and [[hub|me]].',
    guide: '[[hub|Back]]',
    docker: '[[Tools/Docker|the other Docker]]',
  };
  const markdown = {
    hub: '[the guide](Guides/Setup%20Guide.md#install), [Docker](Tools/Docker.md) and [me](./hub.md).',
    guide: '[Back](../hub.md)',
    docker: '[the other Docker](../Tools/Docker.md)',
  };
  // Present in every variant: a draft and an excluded template are not targets.
  const unpublished = '[Unfinished](draft.md) [Daily](Templates/Daily.md)';
  const notes = links => ({
    'hub.md': `---\ntitle: Hub\n---\n${links.hub}\n\n${unpublished}\n`,
    'Guides/Setup Guide.md': `---\ntitle: Setup Guide\n---\n## Install\n\n${links.guide}\n`,
    'Tools/Docker.md': '---\ntitle: Docker\n---\nThe tool.\n',
    'Docker/Docker.md': `---\ntitle: Docker\n---\n${links.docker}\n`,
    'draft.md': '---\ntitle: DRAFT_TITLE_CANARY\ndraft: true\n---\nUnfinished.\n',
    'Templates/Daily.md': '---\ntitle: TEMPLATE_TITLE_CANARY\n---\n{{date}}\n',
  });
  // Both spellings in one paragraph. Two identical paragraphs would be an
  // ambiguous backlink context, which is deliberately not quoted.
  const both = Object.fromEntries(Object.keys(wiki).map(key => [key, `${wiki[key]} ${markdown[key]}`]));

  function observe(s) {
    const graph = JSON.parse(readFileSync(join(s.out, 'graph.json'), 'utf8'));
    const edges = graph.edges.map(e => `${e.source} -> ${e.target}`).sort();
    const nodes = graph.nodes.map(n => n.slug).sort();
    const pages = {};
    for (const slug of nodes) {
      const html = readFileSync(join(s.out, 'notes', slug, 'index.html'), 'utf8');
      // The quoted context differs with the authored spelling; the list does not.
      pages[slug] = html.split('<aside>')[1].replace(/<p class="backlink-context">.*?<\/p>/gs, '');
    }
    const index = JSON.parse(readFileSync(join(s.out, 'content-index.json'), 'utf8'));
    assert.ok(Array.isArray(index));
    const links = Object.fromEntries(index.map(entry => [entry.url, [...new Set(entry.links.map(link => link.url))].sort()]));
    return { nodes, edges, pages, links };
  }

  const variants = {};
  for (const [name, links] of [['wiki', wiki], ['markdown', markdown], ['both', both]]) {
    const s = site(name, notes(links), { exclude: 'exclude = Templates\n' });
    ok(s.run('build'));
    variants[name] = { site: s, view: observe(s) };
    for (const path of walk(s.out)) {
      if (path.endsWith('.gz')) continue;
      const text = readFileSync(path, 'utf8');
      assert.doesNotMatch(text, /DRAFT_TITLE_CANARY|TEMPLATE_TITLE_CANARY/, `${name}: ${path}`);
    }
  }
  const { wiki: w, markdown: m, both: b } = variants;
  assert.deepEqual(w.view.edges, [
    'docker/docker -> tools/docker',
    'guides/setup-guide -> hub',
    'hub -> guides/setup-guide',
    'hub -> hub',
    'hub -> tools/docker',
  ]);
  assert.ok(!w.view.nodes.includes('draft') && !w.view.nodes.some(slug => slug.startsWith('templates/')));
  for (const [name, view] of [['markdown', m.view], ['both', b.view]]) {
    assert.deepEqual(view.nodes, w.view.nodes, `${name} nodes`);
    assert.deepEqual(view.edges, w.view.edges, `${name} edges`);
    assert.deepEqual(view.pages, w.view.pages, `${name} backlinks and local graph`);
    assert.deepEqual(view.links, w.view.links, `${name} content-index link targets`);
  }
  // The duplicate title resolves by path: only Tools/Docker is linked.
  assert.match(w.view.pages['tools/docker'], /href="\/notes\/docker\/docker\/"/);
  assert.match(w.view.pages['tools/docker'], /href="\/notes\/hub\/"/);
  assert.doesNotMatch(w.view.pages['docker/docker'], /class="backlinks"/);
  // The two Docker notes keep their titles and URLs; lists that name one show
  // its folder. Unique titles get no context.
  assert.match(w.view.pages['tools/docker'],
    /href="\/notes\/docker\/docker\/">Docker<\/a> <small class="note-path">Docker<\/small>/);
  assert.doesNotMatch(w.view.pages['tools/docker'], /Hub<\/a> <small class="note-path">/);
  const dockerPage = readFileSync(join(w.site.out, 'notes/tools/docker/index.html'), 'utf8');
  assert.match(dockerPage, /<title>Docker \| Links<\/title>/);
  const graphNodes = JSON.parse(readFileSync(join(w.site.out, 'graph.json'), 'utf8')).nodes;
  assert.deepEqual(graphNodes.map(n => [n.slug, n.title, n.path ?? null]).sort(), [
    ['docker/docker', 'Docker', 'Docker'],
    ['guides/setup-guide', 'Setup Guide', null],
    ['hub', 'Hub', null],
    ['tools/docker', 'Docker', 'Tools'],
  ]);
  // A Markdown backlink quotes the block that holds the link.
  assert.match(readFileSync(join(m.site.out, 'notes/guides/setup-guide/index.html'), 'utf8'),
    /<p class="backlink-context">the guide, Docker and me\.<\/p>/);

  // The draft and excluded links reach no page, so the default audit reports them.
  const audit = m.site.run('check', '--format', 'json');
  assert.equal(audit.status, 1);
  assert.deepEqual(JSON.parse(audit.stdout).violations.map(v => v.message.split(':')[0]).sort(),
    ["local link 'Templates/Daily.md'", "local link 'draft.md'"]);

  // Incremental: removing the last Markdown link removes the backlink, and a
  // cached build publishes exactly what a forced build does.
  writeFileSync(join(m.site.content, 'notes/Guides/Setup Guide.md'), '---\ntitle: Setup Guide\n---\n## Install\n\nNo link back.\n');
  ok(m.site.run('build'));
  const cached = observe(m.site);
  assert.ok(!cached.edges.includes('guides/setup-guide -> hub'));
  assert.doesNotMatch(cached.pages.hub.split('<details')[0], /href="\/notes\/guides\/setup-guide\/"/);
  assert.match(cached.pages.hub, /— linked from here/, 'hub still links to the guide');
  const snapshot = () => Object.fromEntries(walk(m.site.out).filter(path => !/lattice-(cache|manifest)/.test(path))
    .map(path => [path, readFileSync(path, 'utf8')]));
  const incremental = snapshot();
  ok(m.site.run('build', '--force'));
  assert.deepEqual(snapshot(), incremental, 'cached and forced builds differ');
  // A new note that shares a title adds context to cached pages that list the
  // existing one, here the hub backlink on Tools/Docker.
  mkdirSync(join(m.site.content, 'notes/Archive'));
  writeFileSync(join(m.site.content, 'notes/Archive/Hub.md'), '---\ntitle: Hub\n---\nOld hub.\n');
  ok(m.site.run('build'));
  assert.match(readFileSync(join(m.site.out, 'notes/tools/docker/index.html'), 'utf8'),
    /href="\/notes\/hub\/">Hub<\/a> <small class="note-path">hub<\/small>/);
  const relabelled = snapshot();
  ok(m.site.run('build', '--force'));
  assert.deepEqual(snapshot(), relabelled, 'cached and forced builds differ after a title collision');
  // Deleting the twin removes the context again on an incremental build.
  rmSync(join(m.site.content, 'notes/Archive/Hub.md'));
  ok(m.site.run('build'));
  assert.doesNotMatch(readFileSync(join(m.site.out, 'notes/tools/docker/index.html'), 'utf8'), /note-path">hub</);
  const unlabelled = snapshot();
  ok(m.site.run('build', '--force'));
  assert.deepEqual(snapshot(), unlabelled, 'cached and forced builds differ after a title collision ends');

  // Public projection: a private note's links create no backlink, node, edge or
  // title on a public page, and a public link to a private note is rejected.
  const visibility = { schema: 'title:String,visibility:Optional[String]', extra: 'static_allowlist = []\n' };
  // A private note sharing the public title must not add folder context, which
  // would reveal that it exists.
  const pub = site('public', {
    'Public.md': '---\ntitle: Public\nvisibility: public\n---\nOpen.\n',
    'Secret.md': '---\ntitle: PRIVATE_TITLE_CANARY\nvisibility: private\n---\n[Public](Public.md) [[Public]]\n',
    'Classified/Public.md': '---\ntitle: Public\nvisibility: private\n---\n[[Public]]\n',
  }, visibility);
  ok(pub.run('build', '--audience', 'public', '--fresh-output'));
  for (const path of walk(pub.out)) {
    assert.doesNotMatch(readFileSync(path, 'latin1'), /PRIVATE_TITLE_CANARY|secret|classified|note-path/i, path);
  }
  const projected = observe(pub);
  assert.deepEqual(projected.nodes, ['public']);
  assert.deepEqual(projected.edges, []);
  assert.doesNotMatch(projected.pages.public, /class="backlinks"/);
  assert.equal(JSON.parse(readFileSync(join(pub.out, 'graph.json'), 'utf8')).nodes[0].path, undefined);
  writeFileSync(join(pub.content, 'notes/Public.md'), '---\ntitle: Public\nvisibility: public\n---\n[Secret](Secret.md)\n');
  rmSync(pub.out, { recursive: true, force: true });
  const rejected = pub.run('build', '--audience', 'public', '--fresh-output');
  assert.notEqual(rejected.status, 0);
  assert.match(rejected.stdout + rejected.stderr, /local link 'Secret\.md'/);
  assert.equal(existsSync(pub.out), false, 'a rejected export must not write output');

  console.log('link graph agreement: wikilinks and Markdown source links give identical edges, backlinks, local graphs and index links; duplicate titles show folders; drafts, exclusions and private notes stay out');
} finally {
  rmSync(root, { recursive: true, force: true });
}
