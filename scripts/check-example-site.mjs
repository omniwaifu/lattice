import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { cliPrefix, executable } from './cli-under-test.mjs';

const repo = fileURLToPath(new URL('../', import.meta.url));
const root = mkdtempSync(join(tmpdir(), 'lattice-example-'));
try {
  for (const drafts of [false, true]) {
    const out = join(root, drafts ? 'preview' : 'published');
    const run = (command, ...flags) => {
      const result = spawnSync(executable, [
        ...cliPrefix, command, './example/content', '--config', './example/site.cfg', '-o', out,
        ...(drafts ? ['--drafts'] : []), ...flags,
      ], { cwd: repo, encoding: 'utf8', timeout: 30_000 });
      assert.ifError(result.error);
      assert.equal(result.status, 0, result.stdout + result.stderr);
      return result.stdout;
    };
    assert.deepEqual(JSON.parse(run('check', '--format', 'json')).violations, []);
    assert.ok(!existsSync(out));
    const plan = JSON.parse(run('inventory', '--fresh-output', '--format', 'json'));
    assert.ok(plan.ready);
    assert.ok(!existsSync(out));
    const draft = 'posts/future-work/index.html';
    assert.equal(plan.entries.find(e => e.path === draft)?.status, drafts ? 'planned' : 'excluded');

    run('build', '--fresh-output', '--strict-wikilinks', '--strict-local-links');
    const files = readdirSync(out, { recursive: true, withFileTypes: true })
      .filter(e => e.isFile()).map(e => relative(out, join(e.parentPath, e.name))).sort();
    assert.deepEqual(files, plan.entries.filter(e => e.status === 'planned').map(e => e.path).sort());
    assert.equal(files.includes(draft), drafts);
    const html = readFileSync(join(out, 'posts/rich-content-demo/index.html'), 'utf8');
    assert.match(html, /<img src="\/static\/img\/lattice-architecture\.png"[^>]+width="800"/);
    assert.match(html, /<figure[^>]*><img src="\/static\/img\/schema-validation\.png"[^>]*><figcaption>/);
    assert.match(html, /"image":\s*"https:\/\/example\.lattice\.test\/static\/social-card\.png"/);
    for (const image of ['img/lattice-architecture.png', 'img/schema-validation.png', 'social-card.png']) {
      const file = join('static', image);
      const bytes = readFileSync(join(out, file));
      assert.equal(bytes.subarray(0, 8).toString('hex'), '89504e470d0a1a0a', file);
      assert.deepEqual(bytes, readFileSync(join(repo, 'example/content', file)));
    }
  }
  console.log('Example site passed strict checks, inventory, draft selection and image publication');
} finally {
  rmSync(root, { recursive: true, force: true });
}
