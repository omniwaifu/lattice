// Moving a site must not break its old URLs: `check --previous-sitemap` lists
// the ones that would disappear, and following its advice must fix them.
import { executable, cliPrefix } from './cli-under-test.mjs';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { spawnSync } from 'node:child_process';

const root = mkdtempSync(join(tmpdir(), 'lattice-previous-'));
const write = (path, text) => { mkdirSync(dirname(join(root, path)), { recursive: true }); writeFileSync(join(root, path), text); };
const lattice = args => {
  const result = spawnSync(executable, [...cliPrefix, ...args], { cwd: root, encoding: 'utf8', timeout: 30_000 });
  assert.ifError(result.error);
  return result;
};
const check = (status, file = 'old.xml', args = []) => {
  const result = lattice(['check', '--format', 'json', '--previous-sitemap', file, ...args]);
  assert.equal(result.status, status, result.stdout + result.stderr);
  return JSON.parse(result.stdout);
};
const previous = report => report.violations.filter(v => v.code === 'E018');
const sitemap = urls => `<?xml version="1.0"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls.map(url => `<url><loc>${url}</loc></url>`).join('\n')}\n</urlset>\n`;
const config = (base, extra = '') => write('content/lattice.conf', `title = Moved\nbase_url = ${base}\ntemplates_dir = templates\ndata_dir = data\ncollections_file = collections.cfg\noutput_dir = dist\n${extra}`);
const moved = (redirects, title = 'Moved') => write('content/essays/moved.md', `---\ntitle: ${title}\n${redirects}---\n## Text\n`);

try {
  config('https://new.example');
  write('collections.cfg', '[essays]\ndir = content/essays\nschema = title:String\n');
  mkdirSync(join(root, 'data'));
  for (const name of ['page', 'index']) write(`templates/${name}.html`, '<title>{{title}}</title><main>{{content}}</main>');
  write('content/index.md', '---\ntitle: Home\n---\nHello.\n');
  write('content/static/guide.pdf', 'synthetic');
  write('content/essays/kept.md', '---\ntitle: Kept\nredirect_from: [/posts/kept/, /old%20name/, /legacy.html]\n---\nText.\n');
  write('content/essays/secret.md', '---\ntitle: Secret\ndraft: true\n---\nText.\n');
  moved('');

  // Served by a page, generated index, static file or redirect; the old domain,
  // scheme and trailing slash do not matter.
  const served = ['https://old.example', 'http://old.example/', 'https://old.example/essays/kept/', 'https://old.example/essays/kept', 'https://old.example/essays/', 'https://old.example/static/guide.pdf', 'https://old.example/posts/kept/', 'https://old.example/old%20name/', 'https://old.example/legacy.html'];
  write('old.xml', sitemap(served));
  assert.deepEqual(check(0).violations, []);

  write('old.xml', sitemap([...served, 'https://old.example/posts/moved/', 'https://old.example/posts/gone/', 'https://old.example/posts/gone/', 'https://old.example/essays/secret/', 'https://old.example/?p=12', 'https://old.example/a&amp;b/']));
  const report = check(1);
  assert.equal(report.violations.length, 5, 'repeated URLs are reported once');
  const by = text => previous(report).find(v => v.message.includes(text));
  assert.deepEqual([by('/posts/moved/').path, by('/posts/moved/').line, by('/posts/moved/').kind], ['old.xml', 12, 'missing_previous_url']);
  assert.equal(by('/posts/moved/').message, "previous URL 'https://old.example/posts/moved/' would no longer exist; add redirect_from: [/posts/moved/] to 'content/essays/moved.md', which has the same name");
  assert.ok(by('/posts/gone/').message.endsWith('redirect_from: [/posts/gone/] to the note that replaces it'));
  assert.ok(by('/essays/secret/').message.endsWith('to the note that replaces it'), 'a draft is not a replacement');
  assert.ok(by('?p=12').message.includes('query string'));
  assert.ok(by('/a&b/').message.includes('[/a&b/]'), 'entities are decoded');

  // Following the advice resolves it, and the redirect is really published.
  const advice = by('/posts/moved/').message.match(/redirect_from: \[[^\]]+\]/)[0];
  moved(advice + '\n');
  write('old.xml', sitemap(['https://old.example/posts/moved/']));
  check(0);
  assert.equal(lattice(['build', '-o', 'out']).status, 0);
  assert.ok(readFileSync(join(root, 'out/posts/moved/index.html'), 'utf8').includes('/essays/moved/'));

  // Only listed page locations count, in their published form.
  write('old.xml', `<urlset>\n<!-- <loc>https://old.example/commented/</loc> -->\n<url>\n<loc>\n  <![CDATA[https://old.example/cdata/]]>\n</loc><image:image><image:loc>https://old.example/p.png</image:loc></image:image></url></urlset>`);
  assert.deepEqual(previous(check(1)).map(v => [v.line, v.message.match(/'([^']+)'/)[1]]), [[4, 'https://old.example/cdata/']]);

  // Plain lists work, with full URLs or paths and Windows line endings.
  write('old.txt', '\ufeffhttps://old.example/essays/kept/\r\n\r\n/posts/kept/\r\n/lost/\r\n');
  assert.deepEqual(previous(check(1, 'old.txt')).map(v => v.line), [4]);

  // A list that cannot be compared is an error, never a silent pass.
  for (const [text, message] of [
    ['', 'no URLs found'],
    ['<urlset></urlset>', 'no URLs found'],
    ['<sitemapindex><sitemap><loc>https://old.example/a.xml</loc></sitemap></sitemapindex>', 'sitemap index'],
    ['<urlset><url><loc>https://old.example/', 'unclosed <loc>'],
    ['posts/relative/\n', 'is not an http(s) URL'],
  ]) {
    write('bad.xml', text);
    const [violation, ...rest] = check(1, 'bad.xml').violations;
    assert.deepEqual([violation.path, violation.code, rest.length], ['bad.xml', 'E011', 0]);
    assert.ok(violation.message.includes(message), violation.message);
  }
  assert.equal(check(1, 'absent.xml').violations[0].path, 'absent.xml');
  const unset = lattice(['check', '--previous-sitemap', '']);
  assert.equal(unset.status, 1);
  assert.match(unset.stdout + unset.stderr, /needs the path/);
  assert.equal(lattice(['build', '--previous-sitemap', 'old.txt', '-o', 'unused']).status, 1);
  assert.equal(existsSync(join(root, 'unused')), false);

  // A note with errors makes its own routes and redirects unknown, not missing.
  write('old.xml', sitemap(['https://old.example/posts/moved/', 'https://old.example/essays/moved/', 'https://old.example/lost/']));
  moved('redirect_from: [/posts/moved/]\n', '[not, text]');
  const partial = check(1);
  assert.deepEqual(previous(partial).map(v => v.line), [5]);
  assert.ok(partial.warnings.some(w => w.code === 'W003'));
  moved('redirect_from: [/posts/moved/]\n');

  // Below a base path, old URLs include it and redirects omit it.
  config('https://new.example/wiki');
  write('old.xml', sitemap(['https://old.example/wiki/essays/kept/', 'https://old.example/wiki/posts/moved/', 'https://old.example/wiki/lost/', 'https://old.example/essays/kept/']));
  const mounted = previous(check(1));
  assert.deepEqual(mounted.map(v => v.line), [5, 6]);
  assert.ok(mounted[0].message.includes('redirect_from: [/lost/]'));
  assert.ok(mounted[1].message.includes("outside this site's base path '/wiki'"));

  // The site's own sitemap always passes against itself.
  assert.equal(lattice(['build', '-o', 'self']).status, 0);
  check(0, 'self/sitemap.xml');
  config('https://new.example/wiki', 'static_allowlist = ["guide.pdf"]\n');
  for (const file of ['index.md', 'essays/kept.md']) {
    const text = readFileSync(join(root, 'content', file), 'utf8');
    write(`content/${file}`, text.replace('---\n', '---\nvisibility: public\n'));
  }
  assert.ok(previous(check(1, 'self/sitemap.xml', ['--audience', 'public', '-o', 'public'])).some(v => v.message.includes('/essays/moved/')), 'an audience is compared with what it publishes');
  assert.match(lattice(['explain', 'E018']).stdout, /redirect_from/);
  console.log('Previous sitemap: lost URLs, moved-page advice, redirects, lists, malformed input, partial sites and base paths passed');
} finally {
  rmSync(root, { recursive: true, force: true });
}
