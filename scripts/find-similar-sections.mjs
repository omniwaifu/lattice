// List pairs of notes with similarly worded sections, to find a replacement the
// author forgot to declare, or a fact kept in two places.
//
//   node scripts/find-similar-sections.mjs EXPORT/content-index.json [--limit N] [--format json]
//
// Reads one local file and writes nothing. It cannot tell whether two sections
// disagree, or which is current: that needs a reader. Output quotes the notes, so
// keep the output of a private export private.
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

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

// Cosine similarity of the words two sections share, rare words counting most.
// Returns page pairs, closest first, each with its closest section pairs.
export function similarSections(index, { limit = 20, sectionsPerPair = 3 } = {}) {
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
  return [...pairs.values()].filter(pair => !declared(...pair.pages))
    .sort((a, b) => b.matches[0].score - a.matches[0].score).slice(0, limit)
    .map(pair => ({
      notes: pair.pages.map(({ title, url, date, updated }) => ({ title, url, date: date || null, updated: updated || null })),
      sections: pair.matches.map(match => match.sections.map(({ heading, body }) => ({ heading, body }))),
    }));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = process.argv.slice(2); const paths = []; let limit = 20; let json = false; let bad = false;
  while (args.length) {
    const arg = args.shift();
    if (arg === '--limit' && /^[1-9]\d{0,4}$/.test(args[0] ?? '')) limit = Number(args.shift());
    else if (arg === '--format' && args[0] === 'json') { args.shift(); json = true; }
    else if (arg.startsWith('--')) bad = true; else paths.push(arg);
  }
  if (bad || paths.length !== 1) { console.error('Usage: node scripts/find-similar-sections.mjs CONTENT_INDEX_JSON [--limit N] [--format json]'); process.exit(2); }
  const index = JSON.parse(readFileSync(paths[0], 'utf8'));
  if (!Array.isArray(index) || !index.some(page => page.sections)) { console.error('Expected a content index with sections'); process.exit(2); }
  const pairs = similarSections(index, { limit });
  if (json) console.log(JSON.stringify(pairs, null, 2));
  else {
    const quote = ({ heading, body }) => { const text = body.replace(/\s+/g, ' ').trim(); return `${heading ? `"${heading}": ` : ''}${text.length > 240 ? text.slice(0, 239) + '…' : text}`; };
    for (const [number, { notes: [a, b], sections }] of pairs.entries()) {
      const when = note => [note.date, note.updated && `updated ${note.updated}`].filter(Boolean).join(', ');
      console.log(`${number + 1}. A ${a.url} (${when(a)})\n   B ${b.url} (${when(b)})`);
      for (const [left, right] of sections) console.log(`     A ${quote(left)}\n     B ${quote(right)}`);
      console.log();
    }
    console.log(`${pairs.length} pair(s) of notes with similar wording, closest first. Similar is not wrong: look for two answers to one question.`);
  }
}
