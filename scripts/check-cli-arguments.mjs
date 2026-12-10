import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

// Surplus operands and unknown options used to be ignored: `build content out`
// built into the configured `dist`. They must fail before any file is written.
const native = process.env.LATTICE_NATIVE_CLI;
const cli = native ?? process.env.LATTICE_CLI ?? fileURLToPath(new URL('../_build/js/debug/build/kurisu/lattice/cmd/main/main.js', import.meta.url));
const root = mkdtempSync(join(tmpdir(), 'lattice-cli-arguments-'));
for (const dir of ['content/posts', 'templates', 'data']) mkdirSync(join(root, dir), { recursive: true });
writeFileSync(join(root, 'site.cfg'), 'title = Args\nbase_url = https://example.test\ntemplates_dir = templates\ndata_dir = data\ncollections_file = collections.cfg\noutput_dir = dist\n');
writeFileSync(join(root, 'collections.cfg'), '[posts]\ndir = content/posts\nschema = title:String\n');
writeFileSync(join(root, 'templates/page.html'), '<html><head><title>{{title}}</title></head><body>{{content}}</body></html>');
writeFileSync(join(root, 'content/posts/note.md'), '---\ntitle: Note\n---\nBody.\n');
const run = (args) => {
  const result = spawnSync(native ? cli : process.execPath, [...(native ? [] : [cli]), ...args], { cwd: root, encoding: 'utf8', timeout: 30000 });
  assert.ifError(result.error);
  return result;
};
const listing = () => readdirSync(root, { recursive: true }).sort();
const before = listing();
const refused = (args, message) => {
  const result = run(args), output = result.stdout + result.stderr;
  assert.equal(result.status, 1, `${args.join(' ')}\n${output}`);
  assert.ok(output.includes(message), `${args.join(' ')}\n${output}`);
  assert.deepEqual(listing(), before, `${args.join(' ')} changed files`);
};
const site = ['-c', 'site.cfg', '--collections', 'collections.cfg'];
refused(['build', 'content', 'out', ...site], "unexpected argument 'out': lattice build takes one <content-dir>; set the output directory with -o out (--output-dir out)");
refused(['build', 'content', ...site, 'out', '--force'], "unexpected argument 'out'");
refused(['build', 'content', ...site, '--output-dir=out'], "write '--output-dir out', not '--output-dir=out'");
refused(['build', 'content', ...site, '--strict-local-link'], "unknown option '--strict-local-link' for lattice build");
refused(['build', '--strict-local-link', ...site], "unknown option '--strict-local-link' for lattice build");
refused(['build', 'content', ...site, '--force=true'], "'--force' is a flag and takes no value");
refused(['check', 'content', 'extra', ...site], "unexpected argument 'extra': lattice check takes one <content-dir>");
refused(['inventory', 'content', 'extra', ...site, '--format', 'json'], "unexpected argument 'extra'");
refused(['stats', 'content', 'extra', ...site], "unexpected argument 'extra'");
refused(['init', 'first', 'second'], "unexpected argument 'second': lattice init takes one <name>");
refused(['new', 'posts', 'extra', '--name', 'draft', ...site], "unexpected argument 'extra': lattice new takes one <collection>");
refused(['explain', 'E004', 'E014'], "unexpected argument 'E014'");
for (const port of ['', 'abc', '8080x', '0', '65536', '4294975376']) {
  refused(['serve', '-p', port], 'invalid port');
}
for (const command of ['check', 'build']) {
  for (const interval of ['', 'abc', '0', '2147483648']) {
    refused([command, '--watch-interval', interval], 'invalid watch interval');
  }
}
// The supported spellings still work and write only where asked.
const help = run(['build', '--help']);
assert.equal(help.status, 0, help.stdout + help.stderr); assert.match(help.stdout, /output-dir/);
assert.match(help.stdout, /\[CONTENT-DIR\](?!\.\.\.)/);
const built = run(['build', 'content', '-o', 'out', ...site]);
assert.equal(built.status, 0, built.stdout + built.stderr);
assert.ok(existsSync(join(root, 'out/posts/note/index.html')));
assert.equal(existsSync(join(root, 'dist')), false);
console.log(`CLI arguments: surplus operands, unknown options and option=value spellings fail before any write${native ? ' (native)' : ''}`);
