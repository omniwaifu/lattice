// List pairs of notes with similarly worded sections, to find a replacement the
// author forgot to declare, or a fact kept in two places.
//
//   node scripts/find-similar-sections.mjs EXPORT/content-index.json [--limit N] [--format json]
//     [--reviews FILE [--dismiss ID | --restore ID | --show-dismissed]]
//
// Listing is read-only. Only explicit review decisions write to FILE, outside
// the export. A reader decides whether notes disagree and which is current.
// Output quotes the notes, so keep the output of a private export private.
import { createHash } from 'node:crypto';
import { closeSync, constants, fstatSync, lstatSync, openSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { basename, dirname, isAbsolute, join, relative, resolve, sep } from 'node:path';
import { pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';

// Below this, two sections share little more than common words.
const MINIMUM = 0.1;

const segmenter = new Intl.Segmenter('en', { granularity: 'word' });
// Plurals and verb endings vary between two people's notes. Trimming them only
// has to be consistent, not correct.
const words = text => [...segmenter.segment(text.toLowerCase())].filter(part => part.isWordLike)
  .map(({ segment }) => segment.replace(/^([a-z]{3,}?)(ings?|ed|es|s)$/, '$1'));

// Pages joined by any chain of declared replacements are already settled.
function declaredBetween(pages) {
  const next = new Map(pages.map(page => [page.url, (page.supersedes ?? []).map(ref => ref.url)]));
  const older = url => {
    const seen = new Set(); const queue = [url];
    while (queue.length) for (const target of next.get(queue.pop()) ?? []) if (!seen.has(target)) { seen.add(target); queue.push(target); }
    return seen;
  };
  const reach = new Map(pages.map(page => [page.url, older(page.url)]));
  return (a, b) => reach.get(a.url).has(b.url) || reach.get(b.url).has(a.url);
}

// A review covers the whole pair, including sections outside the excerpts.
// Hash each page once. Reordering the index or rebuilding the same text must
// not reopen a decision, even if the pair's rank or best excerpts change.
function pairIds() {
  const digest = value => createHash('sha256').update(JSON.stringify(value)).digest('hex');
  const ids = new Map();
  const pageId = page => {
    if (!ids.has(page)) {
      ids.set(page, digest([page.url, page.title, page.sections.map(s => [s.heading, s.body])]));
    }
    return ids.get(page);
  };
  return pages => digest(pages.map(pageId).sort());
}

// Cosine similarity of the words two sections share, rare words counting most.
// Returns page pairs, closest first, each with its closest section pairs.
// Providing includePairId opts into IDs and filters before applying the limit.
export function similarSections(index, { limit = 20, sectionsPerPair = 3, includePairId } = {}) {
  const pages = index.filter(page => page.kind !== 'collection_index' && page.sections?.length);
  const sections = pages.flatMap((page, order) => page.sections.filter(section => section.body.trim())
    .map(section => ({ page, order, section, counts: new Map() })));
  const containing = new Map(); // word -> { numbers: sections with it, weights: its weight in each }
  for (const [number, item] of sections.entries()) {
    for (const word of words(`${item.page.title} ${item.section.heading} ${item.section.body}`)) item.counts.set(word, (item.counts.get(word) ?? 0) + 1);
    for (const word of item.counts.keys()) {
      if (!containing.has(word)) containing.set(word, { numbers: [], weights: [] });
      containing.get(word).numbers.push(number);
    }
  }
  for (const item of sections) {
    const weights = [...item.counts].map(([word, count]) => (1 + Math.log(count)) * Math.log(sections.length / containing.get(word).numbers.length));
    const length = Math.hypot(...weights) || 1;
    [...item.counts.keys()].forEach((word, at) => containing.get(word).weights.push(weights[at] / length));
  }
  const declared = declaredBetween(pages);
  const pairs = new Map();
  const passed = new Map();
  const scores = new Float64Array(sections.length);
  for (const [number, item] of sections.entries()) {
    scores.fill(0);
    for (const word of item.counts.keys()) {
      const { numbers, weights } = containing.get(word);
      // Sections are visited in the order these lists were filled, so everything
      // before this entry has already been compared.
      const own = passed.get(word) ?? 0;
      passed.set(word, own + 1);
      const weight = weights[own];
      if (weight) for (let next = own + 1; next < numbers.length; next++) scores[numbers[next]] += weight * weights[next];
    }
    for (let other = number + 1; other < sections.length; other++) {
      const score = scores[other];
      if (score < MINIMUM || sections[other].page === item.page) continue;
      const key = item.order * pages.length + sections[other].order;
      let pair = pairs.get(key);
      if (!pair) pairs.set(key, pair = { pages: [item.page, sections[other].page], matches: [] });
      pair.matches.push({ score, sections: [item.section, sections[other].section] });
      pair.matches.sort((a, b) => b.score - a.score).splice(sectionsPerPair);
    }
  }
  const ranked = [...pairs.values()].filter(pair => !declared(...pair.pages))
    .sort((a, b) => b.matches[0].score - a.matches[0].score);
  const idFor = includePairId && pairIds();
  const results = [];
  for (const pair of ranked) {
    if (results.length >= limit) break;
    const id = idFor?.(pair.pages);
    if (includePairId && !includePairId(id)) continue;
    results.push({
      ...(id && { id }),
      notes: pair.pages.map(({ title, url, date, updated }) => ({ title, url, date: date || null, updated: updated || null })),
      sections: pair.matches.map(match => match.sections.map(({ heading, body }) => ({ heading, body }))),
    });
  }
  return results;
}

// One decision per line. Never store the export path, note URLs or text.
function reviewFile(indexPath, path) {
  const absolute = resolve(path);
  const file = join(realpathSync(dirname(absolute)), basename(absolute));
  // A link can point into the export or expose outside files through it.
  // Check the supplied paths as well as their resolved locations.
  const inside = (root, candidate) => {
    const rel = relative(root, candidate);
    return !isAbsolute(rel) && rel !== '..' && !rel.startsWith('..' + sep);
  };
  const roots = [dirname(resolve(indexPath)), realpathSync(dirname(indexPath)), dirname(realpathSync(indexPath))];
  if (roots.some(root => inside(root, absolute) || inside(root, file))) {
    throw Error('Choose a review file outside the export directory');
  }
  const stat = lstatSync(file, { throwIfNoEntry: false });
  const dismissed = new Set();
  if (stat) {
    if (!stat.isFile() || stat.nlink !== 1) throw Error('Choose a regular review file without symlinks or hard links');
    const lines = readFileSync(file, 'utf8').split(/\r?\n/);
    if (lines.pop() !== '') throw Error('Incomplete last line in review file');
    for (const [i, line] of lines.entries()) {
      const match = /^(dismiss|restore) ([a-f0-9]{64})$/.exec(line);
      if (!match) throw Error(`Invalid review file at line ${i + 1}`);
      if (match[1] === 'dismiss') dismissed.add(match[2]);
      else dismissed.delete(match[2]);
    }
  }
  function record(id, dismiss) {
    if (dismissed.has(id) === dismiss) return;
    const line = `${dismiss ? 'dismiss' : 'restore'} ${id}\n`;
    if (!stat) return writeFileSync(file, line, { flag: 'wx', mode: 0o600 });
    // Recheck the opened file before appending. Never truncate a previous decision.
    const fd = openSync(file, constants.O_WRONLY | constants.O_APPEND | constants.O_NOFOLLOW);
    try {
      const now = fstatSync(fd);
      if (now.dev !== stat.dev || now.ino !== stat.ino || now.nlink !== 1 || now.size !== stat.size) {
        throw Error('Review file changed during review. Please retry.');
      }
      writeFileSync(fd, line);
    } finally {
      closeSync(fd);
    }
  }
  return { dismissed, record };
}

function usage() {
  console.error('Usage: node scripts/find-similar-sections.mjs CONTENT_INDEX_JSON [--limit N] [--format json] [--reviews FILE [--dismiss ID | --restore ID | --show-dismissed]]');
  process.exit(2);
}

function options() {
  const string = { type: 'string' };
  const { positionals, values, tokens } = parseArgs({
    options: {
      limit: string, format: string, reviews: string, dismiss: string, restore: string,
      'show-dismissed': { type: 'boolean' },
    },
    allowPositionals: true, tokens: true,
  });
  const flags = tokens.filter(t => t.kind === 'option').map(t => t.name);
  const modes = flags.filter(name => ['dismiss', 'restore', 'show-dismissed'].includes(name));
  const { limit = '20', format, reviews, dismiss, restore } = values;
  if (positionals.length !== 1 || new Set(flags).size !== flags.length) usage();
  if (!/^[1-9]\d{0,4}$/.test(limit) || (format !== undefined && format !== 'json')) usage();
  if (reviews === '' || modes.length > 1 || (modes.length && !reviews)) usage();
  const id = dismiss ?? restore;
  if (id !== undefined && !/^[0-9a-f]{64}$/.test(id)) usage();
  return { indexPath: positionals[0], limit: Number(limit), json: format === 'json', reviews, mode: modes[0], id };
}

function main() {
  const { indexPath, limit, json, reviews, mode, id } = options();
  const index = JSON.parse(readFileSync(indexPath, 'utf8'));
  if (!Array.isArray(index) || !index.some(page => page.sections)) { console.error('Expected a content index with sections'); process.exit(2); }
  const log = reviews && reviewFile(indexPath, reviews);
  if (id) {
    // A user may have copied the ID from a longer list or an older export.
    const pairs = similarSections(index, { limit: 1, includePairId: candidate => candidate === id });
    if (!pairs.length) throw Error('No current matching pair has that ID. List the pairs again.');
    const dismissed = mode === 'dismiss';
    log.record(id, dismissed);
    console.log(json ? JSON.stringify({ id, dismissed }) : `${dismissed ? 'Dismissed' : 'Restored'} pair ${id}`);
    return;
  }
  const show = mode === 'show-dismissed';
  const includePairId = log && (candidate => log.dismissed.has(candidate) === show);
  const pairs = similarSections(index, { limit, includePairId });
  if (json) console.log(JSON.stringify(pairs, null, 2));
  else {
    const quote = ({ heading, body }) => { const text = body.replace(/\s+/g, ' ').trim(); return `${heading ? `"${heading}": ` : ''}${text.length > 240 ? text.slice(0, 239) + '…' : text}`; };
    for (const [number, { id, notes: [a, b], sections }] of pairs.entries()) {
      const when = note => [note.date, note.updated && `updated ${note.updated}`].filter(Boolean).join(', ');
      console.log(`${number + 1}. A ${a.url} (${when(a)})\n   B ${b.url} (${when(b)})`);
      for (const [left, right] of sections) console.log(`     A ${quote(left)}\n     B ${quote(right)}`);
      if (id) console.log(`   --${show ? 'restore' : 'dismiss'} ${id}`);
      console.log();
    }
    console.log(`${pairs.length} pair(s) of notes with similar wording, closest first. Similar is not wrong: look for two answers to one question.`);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try { main(); }
  catch (error) {
    if (error.code?.startsWith('ERR_PARSE_ARGS_')) usage();
    console.error(error instanceof SyntaxError ? 'Invalid content index JSON' : error.message);
    process.exitCode = 1;
  }
}
