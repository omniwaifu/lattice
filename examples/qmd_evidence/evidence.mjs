import { createHash } from 'node:crypto';
import { authoredContexts, resolveTarget, validAuthoredContext } from '../agent_evidence/evidence.mjs';

// Let a semantic ranker find passages, and let the Lattice export say what they
// are: the exact text, a citation checked against the export, and whether the
// author declared a replacement. The ranking itself is never changed.

export function sectionText(page, sections) {
  const names = page.aliases?.length ? `Also called: ${page.aliases.join(', ')}\n\n` : '';
  return `# ${page.title}\n\n${names}${sections.map(s => (s.heading ? `## ${s.heading}\n\n` : '') + s.body + '\n').join('\n')}`;
}

// One file per section. Names depend only on the page and position, and use
// characters no tool rewrites; the text decides whether a hit is still current.
export function sectionFiles(index) {
  const files = new Map();
  const urls = new Set();
  for (const page of index) {
    if (!page.sections?.length) continue;
    if (urls.has(page.url)) throw new Error(`Multiple index records claim ${page.url}`);
    urls.add(page.url);
    for (const [position, section] of page.sections.entries()) {
      if (!section.body.trim()) continue;
      const name = createHash('sha256').update(`${page.url}\0${position}`).digest('hex').slice(0, 32) + '.md';
      files.set(name, { page, section, text: sectionText(page, [section]) });
    }
  }
  return files;
}

// `rank(question)` returns ordered [{ name, text }] over sectionFiles. Scores are not
// passed on: QMD's describe rank, and would read as confidence in an answer.
// Without an `origin`, citation URLs stay relative to the export's root.
export async function collectRankedEvidence({ indexJson, question, rank, validateTarget, origin }) {
  const index = JSON.parse(indexJson);
  if (!validAuthoredContext(index)) return { status: 'invalid_context', question, candidates: [], reason: 'Malformed authored evidence context' };
  const files = sectionFiles(index);
  const contexts = authoredContexts(index);
  const candidates = [];
  for (const hit of await rank(question)) {
    const source = files.get(hit.name);
    // Citing the current section for text found in an older one would be wrong.
    if (!source || source.text.trim() !== hit.text?.trim()) {
      return { status: 'stale_ranking', question, candidates: [], reason: 'The search index was prepared from a different export; prepare it again' };
    }
    const { page, section } = source;
    const target = resolveTarget(origin ?? 'http://127.0.0.1/', page.url, section.fragment);
    const validation = target ? await validateTarget(target, section.fragment, page.publication, { binding: section.retention, heading: section.heading, body: section.body })
      : { ok: false, reason: 'Index URL is not a canonical page' };
    const failed = !validation.ok ? validation.reason
      : ['pairing', 'retention'].filter(check => validation[check]?.status !== 'matched').map(check => `${check} must be matched; received ${validation[check]?.status ?? 'unknown'}`).join('; ');
    const url = origin || !target ? target : target.slice('http://127.0.0.1'.length);
    candidates.push({ title: page.title, section: section.heading, passage: section.body,
      citation: failed ? null : { title: page.title, url }, ...(failed ? { rejected: failed } : {}), context: contexts.get(page) });
  }
  if (!candidates.length) return { status: 'no_results', question, candidates };
  return { status: 'candidates', question, candidates,
    limitation: 'A ranker returns the closest passages even when none answers the question. Read them, and answer only from a passage that does. superseded_by lists pages the author declared as replacements; it does not affect the order.' };
}
