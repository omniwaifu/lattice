// Semantic search over a private or public export, with checked citations.
//
//   node examples/qmd_evidence/run.mjs prepare EXPORT/content-index.json NEW_WORK_DIR
//   node examples/qmd_evidence/run.mjs ask EXPORT/content-index.json WORK_DIR "question" [--limit N] [--hybrid] [--origin URL]
//
// Needs the `qmd` command (https://github.com/tobi/qmd), or its path in QMD.
import { mkdirSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { basename, dirname, join, relative, resolve, isAbsolute } from 'node:path';
import { spawnSync } from 'node:child_process';
import { exportValidator } from '../agent_evidence/evidence.mjs';
import { collectRankedEvidence, sectionFiles } from './evidence.mjs';

const fail = message => { console.error(message); process.exit(1); };
const usage = () => fail('Usage: run.mjs prepare CONTENT_INDEX_JSON NEW_WORK_DIR\n       run.mjs ask CONTENT_INDEX_JSON WORK_DIR "question" [--limit N] [--hybrid] [--origin URL]');
const args = process.argv.slice(2);
const options = { limit: 3 }; const words = [];
while (args.length) {
  const arg = args.shift();
  if (arg === '--hybrid') options.hybrid = true;
  else if (arg === '--limit' && /^([1-9]|[1-4]\d|50)$/.test(args[0] ?? '')) options.limit = Number(args.shift());
  else if (arg === '--origin' && args.length) options.origin = args.shift();
  else if (arg.startsWith('--')) usage(); else words.push(arg);
}
const [command, indexPath, work, question] = words;
if (!work || !(command === 'prepare' ? words.length === 3 : command === 'ask' && words.length === 4 && question.trim())) usage();
const indexJson = readFileSync(indexPath, 'utf8');
const executable = process.env.QMD || 'qmd';
const qmd = (...parameters) => {
  const result = spawnSync(executable, parameters, { cwd: work, encoding: 'utf8', maxBuffer: 1 << 28 });
  if (result.error?.code === 'ENOENT') fail(`Cannot run '${executable}'. Install QMD or set QMD to its path.`);
  if (result.error || result.status !== 0) fail(`qmd ${parameters[0]} failed: ${result.error?.message ?? (result.stderr || result.stdout)}`);
  return result.stdout;
};

if (command === 'prepare') {
  // An export may be served or shared as a whole; a search index must not join it.
  const inside = relative(realpathSync(dirname(indexPath)), join(realpathSync(dirname(resolve(work))), basename(resolve(work))));
  if (inside === '' || (inside !== '..' && !inside.startsWith('../') && !isAbsolute(inside))) fail('Choose a work directory outside the export');
  const files = sectionFiles(JSON.parse(indexJson));
  if (!files.size) fail('The content index has no sections to search');
  mkdirSync(work); mkdirSync(join(work, 'sections'));
  writeFileSync(join(work, '.gitignore'), '*\n');
  for (const [name, { text }] of files) writeFileSync(join(work, 'sections', name), text);
  // A project-local QMD index: nothing is added to the user's own collections.
  qmd('init'); qmd('collection', 'add', './sections', '--name', 'sections'); qmd('embed');
  console.log(`Prepared ${files.size} sections in ${work}`);
} else {
  const rank = async text => {
    // A plain question makes QMD load its two larger models; a `vec:` line only embeds it.
    const line = text.replace(/["\s]+/g, ' ').trim();
    const mode = options.hybrid ? [`expand: ${line}`] : [`vec: ${line}`, '--no-rerank'];
    const output = qmd('query', ...mode, '--json', '--full', '-n', String(options.limit), '-c', 'sections');
    return JSON.parse(output).map(hit => ({ name: basename(hit.file), text: hit.body }));
  };
  const result = await collectRankedEvidence({ indexJson, question, rank, origin: options.origin, validateTarget: exportValidator(dirname(indexPath)) });
  console.log(JSON.stringify(result, null, 2));
  if (result.status !== 'candidates') process.exitCode = 2;
}
