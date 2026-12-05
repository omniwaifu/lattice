import assert from 'node:assert/strict';
import { mkdirSync, writeFileSync, readFileSync, readdirSync, existsSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';

// Read-only evaluation of an explicitly supplied disposable public corpus.
// Reports/configuration live outside the corpus. This never invokes build.
// The default schema is the minimal one used by the published baselines. Pass
// `--schema` to evaluate the schema an author of that vault would declare.
const defaultSchema = 'title:Optional[String],author:Optional[String],tags:Optional[Array[String]]';
const [corpusArg, reportArg, flag, schemaArg] = process.argv.slice(2);
if (!(process.argv.length === 4 || (process.argv.length === 6 && flag === '--schema' && schemaArg))) {
  throw Error('Usage: node scripts/evaluate-nested-vault.mjs <public-corpus-path> <report-path> [--schema <schema>]');
}
const schema = schemaArg ?? defaultSchema;
const corpus = resolve(corpusArg), reportDir = resolve(reportArg);
const reportRelative = relative(corpus, reportDir);
if (!reportRelative.startsWith('../')) throw Error('The report directory must be outside the corpus');
const scan = () => readdirSync(corpus, { recursive: true, withFileTypes: true })
  .filter(e => e.isFile() && e.name.toLowerCase().endsWith('.md'))
  .map(e => join(e.parentPath, e.name)).sort();
const hash = bytes => createHash('sha256').update(bytes).digest('hex');
const digest = () => hash(JSON.stringify(scan().map(path => [relative(corpus, path), hash(readFileSync(path))])));
const files = scan(), before = digest();
const cli = fileURLToPath(new URL('../_build/js/debug/build/kurisu/lattice/cmd/main/main.js', import.meta.url));
const config = join(reportDir, 'site.cfg'), collections = join(reportDir, 'collections.cfg');
const output = join(reportDir, 'never-written');
assert.equal(existsSync(output), false, 'Evaluation output must not already exist');
mkdirSync(join(reportDir, 'data'), { recursive: true });
writeFileSync(config, `title = Public corpus audit
base_url = https://example.test
collections_file = ${collections}
allow_missing_frontmatter = true
data_dir = ${reportDir}/data
templates_dir = ${reportDir}/templates
standalone_dir = ${reportDir}/standalone
static_allowlist = []
`);
const run = (command, flags = []) => {
  const result = spawnSync(process.execPath,
    [cli, command, corpus, '--config', config, '-o', output, ...flags],
    { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 });
  assert.ifError(result.error);
  assert.ok([0, 1].includes(result.status), result.stderr);
  return result;
};
const countKinds = violations => {
  const counts = {};
  for (const v of violations) counts[v.kind] = (counts[v.kind] ?? 0) + 1;
  return counts;
};
const all = { total: files.length, sourceDigest: before, schema, modes: {} };
for (const recursive of [false, true]) {
  writeFileSync(collections, `[notes]
dir = ${corpus}
recursive = ${recursive}
schema = ${schema}
`);
  const inv = run('inventory', ['--format', 'json']);
  const chk = run('check', ['--format', 'json']), human = run('check');
  const inventory = JSON.parse(inv.stdout), check = JSON.parse(chk.stdout);
  const mode = recursive ? 'recursive' : 'flat';
  writeFileSync(join(reportDir, mode + '-inventory.json'), inv.stdout);
  writeFileSync(join(reportDir, mode + '-check.json'), chk.stdout);
  writeFileSync(join(reportDir, mode + '-check.txt'), human.stdout);

  const discovered = Number(human.stdout.match(/found (\d+) source files/)[1]);
  const selected = files.filter(path => recursive || !relative(corpus, path).includes('/'));
  assert.equal(discovered, selected.length, 'CLI discovery must account for every configured note');
  const rejected = new Set(check.violations.map(v => v.path).filter(path => files.includes(path)));
  const planned = new Set(inventory.entries
    .filter(e => e.kind === 'page' && e.status === 'planned').map(e => e.source));
  all.modes[mode] = {
    discovered, planned: planned.size, checkRejected: rejected.size,
    blockedWithoutCheckErrors: inventory.ready ? 0 : discovered - rejected.size,
    unscanned: files.length - discovered, ready: inventory.ready,
    diagnostics: countKinds(check.violations),
    warnings: inventory.diagnostics.filter(d => d.code === 'source_coverage').length,
    notes: files.map(path => ({
      path: relative(corpus, path),
      status: !selected.includes(path) ? 'unscanned'
        : planned.has(path) ? 'planned'
          : rejected.has(path) ? 'rejected-by-check' : 'blocked-by-vault-errors',
      checkRejected: rejected.has(path),
      diagnostics: countKinds(check.violations.filter(v => v.path === path)),
    })),
  };
}
assert.equal(digest(), before, 'Source set and note bytes must remain unchanged');
assert.equal(existsSync(output), false, 'Read-only commands must not create output');
writeFileSync(join(reportDir, 'accounting.json'), JSON.stringify(all, null, 2) + '\n');
const countsOnly = Object.fromEntries(Object.entries(all.modes).map(([k, v]) => [k, { ...v, notes: undefined }]));
console.log(JSON.stringify({ ...all, modes: countsOnly }, null, 2));
