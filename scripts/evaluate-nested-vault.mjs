import assert from 'node:assert/strict';
import { existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, realpathSync, writeFileSync } from 'node:fs';
import { dirname, isAbsolute, join, relative, resolve, sep } from 'node:path';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { cliPrefix, executable } from './cli-under-test.mjs';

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
// Resolve existing ancestors before creating anything, including when a
// symlink outside the corpus points back into it.
const corpus = realpathSync(corpusArg), requested = resolve(reportArg);
let parent = requested;
while (dirname(parent) !== parent && !existsSync(parent)) parent = dirname(parent);
const reportDir = resolve(realpathSync(parent), relative(parent, requested));
const reportRelative = relative(corpus, reportDir);
// The direct parent can be the project root with its own site.cfg.
if (!isAbsolute(reportRelative) && !reportRelative.startsWith('..' + sep)) {
  throw Error('Choose a separate report directory outside the corpus and distinct from its parent');
}
const scan = () => readdirSync(corpus, { recursive: true, withFileTypes: true })
  .filter(e => e.isFile() && e.name.toLowerCase().endsWith('.md'))
  .map(e => join(e.parentPath, e.name)).sort();
const hash = bytes => createHash('sha256').update(bytes).digest('hex');
const digest = paths => hash(JSON.stringify(paths.map(path => [relative(corpus, path), hash(readFileSync(path))])));
const files = scan(), before = digest(files);
// A reused report directory may have a link to a note at a file we replace.
const writeReport = (path, text) => {
  const entry = lstatSync(path, { throwIfNoEntry: false });
  if (entry && (!entry.isFile() || entry.nlink !== 1)) {
    throw Error(`Refusing to overwrite a non-regular or linked report file: ${path}`);
  }
  writeFileSync(path, text);
};
const config = join(reportDir, 'site.cfg'), collections = join(reportDir, 'collections.cfg');
const output = join(reportDir, 'never-written');
assert.equal(existsSync(output), false, 'Evaluation output must not already exist');
mkdirSync(join(reportDir, 'data'), { recursive: true });
writeReport(config, `title = Public corpus audit
base_url = https://example.test
collections_file = ${collections}
allow_missing_frontmatter = true
data_dir = ${reportDir}/data
templates_dir = ${reportDir}/templates
standalone_dir = ${reportDir}/standalone
static_allowlist = []
`);
const run = (command, flags = []) => {
  const result = spawnSync(executable,
    [...cliPrefix, command, corpus, '--config', config, '-o', output, ...flags],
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
  writeReport(collections, `[notes]
dir = ${corpus}
recursive = ${recursive}
schema = ${schema}
`);
  const inv = run('inventory', ['--format', 'json']);
  const chk = run('check', ['--format', 'json']), human = run('check');
  const inventory = JSON.parse(inv.stdout), check = JSON.parse(chk.stdout);
  const mode = recursive ? 'recursive' : 'flat';
  writeReport(join(reportDir, mode + '-inventory.json'), inv.stdout);
  writeReport(join(reportDir, mode + '-check.json'), chk.stdout);
  writeReport(join(reportDir, mode + '-check.txt'), human.stdout);

  assert.equal(inv.status, inventory.ready ? 0 : 1, inv.stdout);
  assert.equal(chk.status, check.violations.length ? 1 : 0, chk.stdout);
  const setup = check.violations.find(v => ['config', 'collections', 'io'].includes(v.kind));
  if (setup) throw Error(`${mode} evaluation failed at ${setup.path}: ${setup.message}`);

  // A blocked inventory deliberately withholds every row. Only a ready plan
  // can independently confirm the filesystem scan, including excluded drafts.
  const selected = new Set(files.filter(path => recursive || dirname(path) === corpus));
  const pages = inventory.entries.filter(e => e.kind === 'page');
  const sources = new Set(pages.map(e => e.source));
  if (inventory.ready) {
    assert.deepEqual(sources, selected, `${mode} inventory must account for every configured note`);
  } else {
    assert.equal(inventory.entries.length, 0, 'A blocked inventory must have no partial plan');
  }
  const discovered = inventory.ready ? sources.size : selected.size;
  const planned = new Set(pages.filter(e => e.status === 'planned').map(e => e.source));
  const byNote = Map.groupBy(check.violations.filter(v => selected.has(v.path)), v => v.path);
  const status = path => {
    if (!selected.has(path)) return 'unscanned';
    if (inventory.ready) return planned.has(path) ? 'planned' : 'excluded';
    return byNote.has(path) ? 'rejected-by-check' : 'blocked-by-vault-errors';
  };
  all.modes[mode] = {
    discovered, discoveryBasis: inventory.ready ? 'inventory' : 'filesystem',
    planned: planned.size, excluded: sources.size - planned.size, checkRejected: byNote.size,
    blockedWithoutCheckErrors: inventory.ready ? 0 : discovered - byNote.size,
    unscanned: files.length - discovered, ready: inventory.ready,
    diagnostics: countKinds(check.violations),
    warnings: inventory.diagnostics.filter(d => d.code === 'source_coverage').length,
    notes: files.map(path => ({
      path: relative(corpus, path),
      status: status(path),
      checkRejected: byNote.has(path),
      diagnostics: countKinds(byNote.get(path) ?? []),
    })),
  };
}
assert.equal(digest(scan()), before, 'Source set and note bytes must remain unchanged');
assert.equal(existsSync(output), false, 'Read-only commands must not create output');
writeReport(join(reportDir, 'accounting.json'), JSON.stringify(all, null, 2) + '\n');
const countsOnly = Object.fromEntries(Object.entries(all.modes).map(([k, v]) => [k, { ...v, notes: undefined }]));
console.log(JSON.stringify({ ...all, modes: countsOnly }, null, 2));
