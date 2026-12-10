import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { cliPrefix, executable } from './cli-under-test.mjs';

// The Wasm gates supply an absolute module path for moonrun.
const wasm = process.argv[2];

const root = mkdtempSync(join(tmpdir(), 'lattice-inputs-'));
const write = (file, text) => writeFileSync(join(root, file), text);
const note = (extra = '') => `---\ntitle: Sample\nvisibility: public\n${extra}---\nBody.\n`;
function run(command, audience = false) {
  const flags = audience ? ['--audience', 'public', ...(command === 'check' ? [] : ['--fresh-output'])] : [];
  const r = spawnSync(wasm ? 'moonrun' : executable, [...(wasm ? [wasm] : cliPrefix), command, 'content', '-c', 'site.cfg', '-o', 'out', ...flags], {
    cwd: root, encoding: 'utf8', timeout: 10000,
  });
  assert.ifError(r.error);
  return r;
}
function rejects(message, audience = false) {
  for (const command of ['check', 'inventory', 'build']) {
    const r = run(command, audience);
    assert.equal(r.status, 1, command + ': ' + r.stdout + r.stderr);
    assert.match(r.stdout + r.stderr, message);
    assert.doesNotMatch(r.stdout + r.stderr, /WITHHELD-FIXTURE-TEXT/);
    assert.equal(existsSync(join(root, 'out')), false);
  }
}
try {
  mkdirSync(join(root, 'content/posts'), { recursive: true });
  mkdirSync(join(root, 'content/data'));
  mkdirSync(join(root, 'templates/cards'), { recursive: true });
  write('site.cfg', 'title = Fixture\nbase_url = https://example.test\ntemplates_dir = templates\ncollections_file = collections.cfg\nstatic_allowlist = []\n');
  write('collections.cfg', '[posts]\nschema = title:String\ndir = content/posts\n');
  write('content/posts/sample.md', note('template: cards/card.html\n'));
  write('templates/cards/card.html', '{{include: header.html}}{{content}}');
  write('templates/cards/header.html', '<header>Custom card</header>');
  for (const command of ['check', 'inventory', 'build']) {
    const r = run(command, true);
    assert.equal(r.status, 0, command + ': ' + r.stdout + r.stderr);
  }
  assert.match(readFileSync(join(root, 'out/posts/sample/index.html'), 'utf8'), /<header>Custom card<\/header>/);
  rmSync(join(root, 'out'), { recursive: true });

  write('templates/page.html', '<main data-weight="{{page.weight}}">{{content}}</main>');
  write('content/posts/sample.md', note('weight: 3\n'));
  for (const command of ['check', 'inventory', 'build']) {
    const r = run(command);
    assert.equal(r.status, 0, command + ': ' + r.stdout + r.stderr);
    if (command !== 'build') assert.equal(existsSync(join(root, 'out')), false);
  }
  assert.match(readFileSync(join(root, 'out/posts/sample/index.html'), 'utf8'), /<main data-weight="3">/);
  rmSync(join(root, 'out'), { recursive: true });

  write('elsewhere.html', 'A separate fixture file.');
  symlinkSync(join(root, 'elsewhere.html'), join(root, 'templates/linked.html'));
  symlinkSync(join(root, 'content/posts'), join(root, 'templates/linked-directory'), 'dir');
  for (const name of ['../elsewhere.html', 'linked.html', 'linked-directory/sample.md']) {
    write('content/posts/sample.md', note(`template: ${name}\n`));
    rejects(/failed to load template/);
    rejects(/failed to load template/, true);
  }
  for (const directive of ['include', 'layout']) {
    write('content/posts/sample.md', note('template: cards/card.html\n'));
    write('templates/cards/card.html', `{{${directive}: ../../elsewhere.html}}{{content}}`);
    rejects(/relative file path within the template directory/, true);
  }
  write('content/posts/sample.md', note());
  for (const path of ['content/posts/sample.md', 'content/about.md', 'content/404.md']) {
    write(path, note('draft: "true"\n'));
    rejects(/draft.*Bool/);
    write(path, note());
  }
  for (const value of ['/old/', '[/old/, 4]']) {
    write('content/posts/sample.md', note(`redirect_from: ${value}\n`));
    rejects(/redirect_from.*expected/);
  }

  // Absolute template and relative source paths can identify the same file.
  const collection = '[posts]\nschema = title:String\ndir = ./content/posts\nexclude = omitted.md\n';
  write('collections.cfg', collection);
  write('site.cfg', `title = Fixture\nbase_url = https://example.test\ntemplates_dir = ${join(root, 'content')}\ncollections_file = collections.cfg\nstatic_allowlist = []\n`);
  const excluded = visibility => `---\ntitle: Withheld\n${visibility}---\nWITHHELD-FIXTURE-TEXT\n`;
  write('content/posts/withheld.md', excluded('visibility: private\n'));
  write('content/posts/unlabelled.md', excluded(''));
  write('content/posts/draft.md', excluded('visibility: public\ndraft: true\n'));
  write('content/posts/omitted.md', excluded(''));
  write('content/404.md', excluded('visibility: private\n'));
  const denied = /template input is excluded from the public audience/;
  for (const name of ['posts/withheld.md', 'POSTS/WITHHELD.md', 'posts/unlabelled.md', 'posts/draft.md', 'posts/omitted.md', '404.md']) {
    write('content/posts/sample.md', note(`template: ${name}\n`));
    rejects(denied, true);
  }
  write('content/posts/sample.md', note());
  write('collections.cfg', collection + 'template = content/posts/withheld.md\n');
  rejects(denied, true);
  write('collections.cfg', collection);
  write('content/cards.inc', '{{include: posts/withheld.md}}');
  for (const [path, template] of [
    ['page.html', '{{include: cards.inc}}{{content}}'],
    ['page.html', '{{layout: posts/withheld.md}}{{content}}'],
    ['404.html', '{{include: posts/withheld.md}}{{content}}'],
  ]) {
    write('content/' + path, template);
    rejects(denied, true);
    rmSync(join(root, 'content', path));
  }

  // Markdown remains a valid template extension when the file is a template.
  mkdirSync(join(root, 'content/cards'));
  write('content/cards/page.md', '<article>{{content}}</article>');
  write('content/posts/sample.md', note('template: cards/page.md\n'));
  for (const command of ['check', 'inventory', 'build']) {
    const r = run(command, true);
    assert.equal(r.status, 0, command + ': ' + r.stdout + r.stderr);
  }
  const html = readFileSync(join(root, 'out/posts/sample/index.html'), 'utf8');
  assert.match(html, /<article><p>Body\.<\/p>/);
  assert.doesNotMatch(html, /WITHHELD-FIXTURE-TEXT/);
} finally {
  rmSync(root, { recursive: true, force: true });
}
console.log('Template confinement, reserved metadata diagnostics and publication parity passed');
