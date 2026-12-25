// Rank an exported content index with QMD, for scripts/evaluate-retrieval.mjs.
//
//   bun scripts/rank-with-qmd.mjs QMD_PACKAGE_DIR EXPORT/content-index.json questions.json NEW_WORK_DIR [page|section]
//
// Ranks whole notes and single sections, or only the named one. Run the two as
// separate processes with separate work directories to finish sooner.
// QMD is not a dependency: install @tobilu/qmd yourself, outside this repository.
// Its first run downloads about 2 GB of models to XDG_CACHE_HOME; after that,
// everything is local. The work directory receives plaintext copies of the
// exported notes, so keep it as private as the export.
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { basename, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const [qmd, indexPath, questionsPath, work, only] = process.argv.slice(2);
if (!work || ![undefined, 'page', 'section'].includes(only)) { console.error('Usage: bun scripts/rank-with-qmd.mjs QMD_PACKAGE_DIR CONTENT_INDEX_JSON QUESTIONS_JSON NEW_WORK_DIR [page|section]'); process.exit(2); }
const { createStore } = await import(pathToFileURL(resolve(qmd, 'dist/index.js')).href);
const pages = JSON.parse(readFileSync(indexPath, 'utf8')).filter(page => page.sections?.length);
const questions = JSON.parse(readFileSync(questionsPath, 'utf8'));
mkdirSync(work); // refuses an existing directory

for (const unit of only ? [only] : ['page', 'section']) {
  const dir = join(work, unit); mkdirSync(dir);
  const sources = new Map();
  const add = (page, sections, hit) => {
    const name = `${sources.size + 1}.md`;
    const names = page.aliases?.length ? `Also called: ${page.aliases.join(', ')}\n\n` : '';
    writeFileSync(join(dir, name), `# ${page.title}\n\n${names}${sections.map(s => (s.heading ? `## ${s.heading}\n\n` : '') + s.body + '\n').join('\n')}`);
    sources.set(name, hit);
  };
  for (const page of pages) {
    if (unit === 'page') add(page, page.sections, { page: page.url });
    else for (const section of page.sections) add(page, [section], { page: page.url, section: section.heading });
  }
  const store = await createStore({ dbPath: join(work, `${unit}.sqlite`), config: { collections: { notes: { path: resolve(dir), pattern: '**/*.md' } } } });
  await store.update(); await store.embed();
  const hits = results => results.map(result => ({ ...sources.get(basename(result.displayPath ?? result.file)), score: result.score }));
  const firstNonempty = async (queries, search) => { for (const query of queries) { const found = await search(query); if (found.length) return found; } return []; };
  const modes = {
    'keyword-question': item => store.searchLex(item.question, { limit: 5 }),
    'keyword-queries': item => firstNonempty(item.queries ?? [item.question], query => store.searchLex(query, { limit: 5 })),
    vector: item => store.searchVector(item.question, { limit: 5 }),
    hybrid: item => store.search({ query: item.question, limit: 5 }),
  };
  for (const [mode, search] of Object.entries(modes)) {
    const started = performance.now();
    const ranking = {};
    for (const item of questions) ranking[item.id] = hits(await search(item));
    writeFileSync(join(work, `${unit}-${mode}.json`), JSON.stringify(ranking, null, 1));
    console.log(`${unit}-${mode}.json: ${Math.round((performance.now() - started) / questions.length)} ms per question`);
  }
  await store.close();
}
