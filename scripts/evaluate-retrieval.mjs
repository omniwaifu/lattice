// Score retrieval over an exported content index against labelled questions.
//
//   node scripts/evaluate-retrieval.mjs EXPORT/content-index.json questions.json
//     [--ranking results.json] [--details] [--format json]
//
// Without --ranking this runs the evidence host from examples/agent_evidence on
// each question's `queries`, moving to the next only when one finds nothing.
// With --ranking it scores another tool's ordered results for the same labels.
// Only totals are printed unless --details is given, because questions about a
// private vault are themselves private. Nothing is written or fetched.
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { collectEvidence, comparePublication, compareRetention } from '../examples/agent_evidence/evidence.mjs';

const CUTOFFS = [1, 3, 5];
const WRONG_LIMITS = [0, 2, 5];
const same = (target, hit) => hit.page === target.page && hit.section === target.section;
const matches = (targets, hit) => targets.some(target => same(target, hit));

// A wrong label looks exactly like a retrieval failure, so reject it up front.
export function labelProblems(index, questions) {
  const problems = [];
  const ids = new Set();
  const sections = target => index.filter(page => page.url === target.page)
    .flatMap(page => page.sections ?? []).filter(section => section.heading === target.section);
  for (const [position, item] of questions.entries()) {
    const id = item.id ?? `#${position + 1}`;
    if (typeof item.id !== 'string' || ids.has(id)) problems.push(`${id}: needs a unique string id`);
    ids.add(id);
    if (typeof item.question !== 'string' || !item.question.trim()) problems.push(`${id}: needs a question`);
    if (item.queries !== undefined && !(Array.isArray(item.queries) && item.queries.length && item.queries.every(q => typeof q === 'string' && q.trim()))) {
      problems.push(`${id}: queries must be a nonempty list of strings`);
    }
    if (item.expect === 'abstain') {
      if (item.outdated || item.evidence) problems.push(`${id}: abstain takes no evidence or outdated sections`);
      continue;
    }
    if (!Array.isArray(item.expect) || !item.expect.length) { problems.push(`${id}: expect must be "abstain" or a list of sections`); continue; }
    for (const target of [...item.expect, ...item.outdated ?? []]) {
      const found = sections(target).length;
      if (found !== 1) problems.push(`${id}: ${target.page} "${target.section}" matches ${found} indexed sections`);
    }
    if (item.evidence !== undefined && !item.expect.some(target => sections(target).some(section => section.body.includes(item.evidence)))) {
      problems.push(`${id}: no expected section contains "${item.evidence}"`);
    }
  }
  return problems;
}

export function judge(item, result) {
  const ready = result.status === 'ready';
  const candidates = result.candidates ?? [];
  if (item.expect === 'abstain') return { outcome: ready ? 'wrong_ready' : 'correct_abstain' };
  if (!ready) return { outcome: 'needless_abstain', offered: candidates.some(hit => matches(item.expect, hit)) };
  const [hit] = candidates;
  if (matches(item.expect, hit)) return { outcome: 'correct_ready' };
  return { outcome: 'wrong_ready', right_page: item.expect.some(target => target.page === hit.page), outdated: matches(item.outdated ?? [], hit), declared: Boolean(hit.context?.superseded_by.length) };
}

// A page-only ranking (no `section`) is scored on pages; both views are kept so
// a tool that returns whole notes can still be compared with one that does not.
export function scoreRanking(questions, ranking) {
  const answerable = questions.filter(item => item.expect !== 'abstain');
  const unique = list => list.filter((page, i) => list.indexOf(page) === i);
  const at = (hit, pages) => Object.fromEntries(CUTOFFS.map(k => [k, answerable.filter(item => {
    const hits = ranking[item.id] ?? [];
    return pages ? unique(hits.map(h => h.page)).slice(0, k).some(page => item.expect.some(t => t.page === page)) : hits.slice(0, k).some(h => hit(item, h));
  }).length]));
  const right = (item, hit) => item.expect !== 'abstain' && (sectioned ? matches(item.expect, hit) : item.expect.some(t => t.page === hit.page));
  // If the tool answered with its first result only above some score, how many
  // could it get right for a given number of wrong answers? The cut-off is
  // picked on these same questions, so this is an upper bound, not a forecast.
  const firsts = questions.map(item => ({ item, hit: ranking[item.id]?.[0] })).filter(({ hit }) => hit);
  const cutoffs = () => [...new Set(firsts.map(({ hit }) => hit.score))].map(score => {
    const answered = firsts.filter(({ hit }) => hit.score >= score);
    const correct = answered.filter(({ item, hit }) => right(item, hit)).length;
    return { correct, wrong: answered.length - correct };
  });
  const sectioned = Object.values(ranking).flat().every(hit => typeof hit.section === 'string');
  return {
    answerable: answerable.length,
    section_at: sectioned ? at((item, hit) => matches(item.expect, hit)) : null,
    page_at: at(null, true),
    by_category: Object.fromEntries([...new Set(answerable.map(item => item.category ?? 'all'))].map(name => {
      const items = answerable.filter(item => (item.category ?? 'all') === name);
      const top = k => items.filter(item => (ranking[item.id] ?? []).slice(0, k).some(hit => right(item, hit))).length;
      return [name, { total: items.length, top_1: top(1), top_3: top(3) }];
    })),
    best_cutoff: firsts.length && firsts.every(({ hit }) => Number.isFinite(hit.score))
      ? Object.fromEntries(WRONG_LIMITS.map(limit => [limit, Math.max(0, ...cutoffs().filter(c => c.wrong <= limit).map(c => c.correct))])) : null,
    outdated_first: answerable.filter(item => ranking[item.id]?.[0] && (item.outdated ?? []).some(t => sectioned ? same(t, ranking[item.id][0]) : t.page === ranking[item.id][0].page)).length,
    unanswerable: questions.length - answerable.length,
    unanswerable_with_results: questions.filter(item => item.expect === 'abstain' && ranking[item.id]?.length).length,
  };
}

export async function evaluateHost({ indexPath, questions, search }) {
  const indexJson = readFileSync(indexPath, 'utf8');
  const root = dirname(indexPath);
  // The export is on disk, so check citations against its files, not a server.
  const validateTarget = async (href, fragment, publication, passage) => {
    const page = decodeURIComponent(new URL(href).pathname);
    let bytes;
    try { bytes = readFileSync(join(root, page, 'index.html')); } catch { return { ok: false, reason: `${page} is not in the export` }; }
    return { ok: true, pairing: comparePublication(bytes, publication), retention: compareRetention(bytes, passage) };
  };
  const rows = [];
  for (const item of questions) {
    let result; let query;
    for (query of item.queries ?? [item.question]) {
      result = await collectEvidence({ indexJson, query, search, validateTarget, origin: 'http://127.0.0.1/', strictCitations: true });
      if (result.status !== 'no_results') break;
    }
    if (!['ready', 'ambiguous', 'no_results'].includes(result.status)) throw new Error(`${item.id}: host returned ${result.status}: ${result.reason ?? result.error ?? ''}`);
    rows.push({ id: item.id, category: item.category ?? 'all', query, status: result.status, ...judge(item, result),
      hits: result.candidates.map(hit => ({ page: hit.page, section: hit.section })) });
  }
  return rows;
}

const OUTCOMES = ['correct_ready', 'wrong_ready', 'needless_abstain', 'correct_abstain'];
export function summarize(rows) {
  const count = list => ({ total: list.length, ...Object.fromEntries(OUTCOMES.map(name => [name, list.filter(row => row.outcome === name).length])),
    abstained_but_offered: list.filter(row => row.offered).length,
    wrong_section_of_right_page: list.filter(row => row.right_page).length,
    wrong_and_outdated: list.filter(row => row.outdated).length,
    wrong_outdated_but_declared: list.filter(row => row.outdated && row.declared).length });
  return { ...count(rows), categories: Object.fromEntries([...new Set(rows.map(row => row.category))].map(name => [name, count(rows.filter(row => row.category === name))])) };
}

function render(report) {
  const lines = [];
  if (report.host) {
    const columns = ['total', ...OUTCOMES, 'abstained_but_offered'];
    const names = ['questions', 'right', 'WRONG', 'abstained, answer exists', 'abstained correctly', 'answer was listed'];
    const rows = [['', ...names], ...Object.entries({ ...report.host.categories, 'all questions': report.host }).map(([name, item]) => [name, ...columns.map(c => String(item[c]))])];
    const widths = rows[0].map((_, i) => Math.max(...rows.map(row => row[i].length)));
    lines.push(...rows.map(row => row.map((cell, i) => i ? cell.padStart(widths[i]) : cell.padEnd(widths[i])).join('  ').trimEnd()), '');
    if (report.host.wrong_section_of_right_page) lines.push(`${report.host.wrong_section_of_right_page} wrong answer(s) cited the right note but not the section with the answer.`);
    if (report.host.wrong_and_outdated) lines.push(`${report.host.wrong_and_outdated} wrong answer(s) cited an outdated note; ${report.host.wrong_outdated_but_declared} of those carried a superseded_by notice.`);
  }
  const r = report.ranking;
  const rate = (values, n) => CUTOFFS.map(k => `top ${k}: ${values[k]}/${n}`).join('  ');
  if (r.section_at) lines.push(`right section  ${rate(r.section_at, r.answerable)}`);
  lines.push(`right page     ${rate(r.page_at, r.answerable)}`);
  if (!report.host) {
    for (const [name, item] of Object.entries(r.by_category)) lines.push(`  ${name.padEnd(12)} top 1: ${item.top_1}/${item.total}  top 3: ${item.top_3}/${item.total}`);
    if (r.best_cutoff) lines.push(`answering only above the best score cut-off (chosen on these questions): ${WRONG_LIMITS.map(n => `${r.best_cutoff[n]} right with at most ${n} wrong`).join(', ')}`);
  }
  lines.push(`outdated section ranked first: ${r.outdated_first}`);
  lines.push(`unanswerable questions that still returned results: ${r.unanswerable_with_results}/${r.unanswerable}`);
  for (const row of report.details ?? []) lines.push(`${row.id}\t${row.outcome ?? ''}\t${row.query ?? ''}\t${row.hits.slice(0, 3).map(hit => hit.page + (hit.section ? ` "${hit.section}"` : '')).join(' | ')}`);
  return lines.join('\n');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = process.argv.slice(2);
  const usage = 'Usage: node scripts/evaluate-retrieval.mjs CONTENT_INDEX_JSON QUESTIONS_JSON [--ranking RESULTS_JSON] [--details] [--format json]';
  const paths = []; const options = {};
  while (args.length) {
    const arg = args.shift();
    if (arg === '--details') options.details = true;
    else if (arg === '--ranking' && args.length) options.ranking = args.shift();
    else if (arg === '--format' && args[0] === 'json') options.json = Boolean(args.shift());
    else if (arg.startsWith('--')) { console.error(usage); process.exit(2); } else paths.push(arg);
  }
  if (paths.length !== 2) { console.error(usage); process.exit(2); }
  const [indexPath, questionsPath] = paths;
  const questions = JSON.parse(readFileSync(questionsPath, 'utf8'));
  const problems = labelProblems(JSON.parse(readFileSync(indexPath, 'utf8')), questions);
  if (problems.length) { console.error(`Fix these labels first:\n${problems.join('\n')}`); process.exit(2); }
  const report = {};
  if (options.ranking) {
    const ranking = JSON.parse(readFileSync(options.ranking, 'utf8'));
    const missing = questions.filter(item => !Array.isArray(ranking[item.id]));
    if (missing.length) { console.error(`No result list for: ${missing.map(item => item.id).join(', ')}`); process.exit(2); }
    report.ranking = scoreRanking(questions, ranking);
    if (options.details) report.details = questions.map(item => ({ id: item.id, hits: ranking[item.id] }));
  } else {
    const { search_content } = await import('../_build/js/debug/build/kurisu/lattice/examples/wasm_note/wasm_note.js');
    const rows = await evaluateHost({ indexPath, questions, search: async (...a) => JSON.parse(search_content(...a)) });
    report.host = summarize(rows);
    report.ranking = scoreRanking(questions, Object.fromEntries(rows.map(row => [row.id, row.hits])));
    if (options.details) report.details = rows;
  }
  console.log(options.json ? JSON.stringify(report, null, 2) : render(report));
}
