import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { executable, cliPrefix } from './cli-under-test.mjs';

const root = mkdtempSync(join(tmpdir(), 'lattice-scaffold-publication-'));
const site = join(root, 'site');
const read = path => readFileSync(join(site, path), 'utf8');
function run(cwd, ...args) {
  const r = spawnSync(executable, [...cliPrefix, ...args], { cwd, encoding: 'utf8', timeout: 30000 });
  assert.ifError(r.error);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  return r.stdout;
}
try {
  run(root, 'init', 'site');
  run(site, 'check');
  run(site, 'build');
  assert.match(read('dist/index.html'), /href="\/posts\/welcome\/"/);
  assert.ok(read('dist/index.html').includes('href="https://github.com/omniwaifu/lattice"'), 'footer links to the current Lattice repository');
  assert.match(read('dist/404.html'), /href="\/"/);

  const conf = 'content/lattice.conf';
  writeFileSync(join(site, conf), 'static_allowlist = []\n' + read(conf).replace('title = My Site', 'title = Notes & News'));
  for (const name of readdirSync(join(site, 'content'), { recursive: true }).filter(path => path.endsWith('.md'))) {
    const path = 'content/' + name;
    let text = read(path).replace('---\n', '---\nvisibility: public\n');
    if (name === 'posts/welcome.md') {
      text = text.replace(/^title: .+$/m, 'title: Why <br> & paragraphs differ')
        .replace(/^description: .+$/m, 'description: A "quoted" comparison')
        .replace('author: Lattice', "author: O'Brien & Co.")
        .replace('  - welcome', '  - "HTML <tags>"');
    }
    writeFileSync(join(site, path), text);
  }
  const flags = ['--audience', 'public', '-o', 'release'];
  run(site, 'check', ...flags);
  const inventory = JSON.parse(run(site, 'inventory', ...flags, '--format', 'json', '--fresh-output'));
  for (const path of ['index.html', 'tags/html--tags-/index.html']) {
    assert.ok(inventory.entries.some(entry => entry.path === path && entry.status === 'planned'), path);
  }
  run(site, 'build', ...flags, '--fresh-output');
  const post = read('release/posts/welcome/index.html');
  assert.match(post, /<title>Why &lt;br&gt; &amp; paragraphs differ \| Notes &amp; News<\/title>/);
  assert.match(post, /content="A &quot;quoted&quot; comparison"/);
  assert.match(post, /itemprop="author">O&#39;Brien &amp; Co\.<\/span>/);
  assert.match(read('release/posts/structural-guarantees/index.html'), /post-nav__title">Why &lt;br&gt; &amp; paragraphs differ</);
  assert.match(read('release/tags/html--tags-/index.html'), />#HTML &lt;tags&gt;<\/h1>/);
} finally {
  rmSync(root, { recursive: true, force: true });
}
console.log('Scaffold homepage, public inventory, typed template output and portable tag routes passed');
