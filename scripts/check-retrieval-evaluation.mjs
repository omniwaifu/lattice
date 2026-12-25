// The synthetic retrieval benchmark: labels stay true to the vault, the export
// omits what the questions say it must, and the scorer tells the outcomes apart.
// The host's totals are pinned so a retrieval change has to state its effect.
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { executable, cliPrefix } from './cli-under-test.mjs';
import { judge, labelProblems, scoreRanking } from './evaluate-retrieval.mjs';

const at = path => fileURLToPath(new URL(path, import.meta.url));
const questionsPath = at('../tests/retrieval/questions.json');
const questions = JSON.parse(readFileSync(questionsPath, 'utf8'));
const root = mkdtempSync(join(tmpdir(), 'lattice-retrieval-'));
const run = (command, args, cwd) => {
  const result = spawnSync(command, args, { cwd, encoding: 'utf8', timeout: 60_000 });
  assert.ifError(result.error);
  return result;
};
try {
  const out = join(root, 'export');
  const built = run(executable, [...cliPrefix, 'build', '.', '-c', 'lattice.conf', '-o', out, '--audience', 'private', '--fresh-output'], at('../tests/retrieval/vault-site'));
  assert.equal(built.status, 0, built.stdout + built.stderr);
  const indexPath = join(out, 'content-index.json');
  const indexJson = readFileSync(indexPath, 'utf8');
  const index = JSON.parse(indexJson);
  assert.deepEqual(labelProblems(index, questions), []);
  // Unanswerable for the stated reason: the fact is in the vault, not the export.
  for (const [file, fact] of [['vault/notes/winter-opening.md', '24 December'], ['vault/notes/child-policy.md', 'sixteen alone'], ['inbox/van-hire.md', 'Deel & Co'], ['inbox/sound-system.md', 'no higher than 6']]) {
    assert.ok(readFileSync(at(`../tests/retrieval/vault-site/${file}`), 'utf8').includes(fact), file);
    assert.ok(!indexJson.includes(fact), `${file} must stay out of the export`);
  }

  // Disguised pairs differ only in the declaration: neither note may hint that it
  // is old or new, and in half of them the outdated note was edited last.
  const disguised = questions.filter(item => item.category === 'disguised').map(item => [item.outdated[0], item.expect[0]].map(target => index.find(page => page.url === target.page)));
  for (const [old, current] of disguised) {
    assert.deepEqual(current.supersedes.map(ref => ref.url), [old.url]);
    for (const page of [old, current]) assert.doesNotMatch(`${page.title} ${page.body}`, /\b(old|new|now|formerly|previous|replaces?d?|no longer|since|20\d\d)\b/i, page.url);
  }
  assert.equal(disguised.filter(([old, current]) => old.updated > current.date).length, disguised.length / 2);

  // Bad labels are reported, not scored.
  const good = questions[0];
  for (const [change, message] of [
    [{ expect: [{ page: good.expect[0].page, section: 'Nope' }] }, 'matches 0 indexed sections'],
    [{ evidence: 'not in the note' }, 'no expected section contains'],
    [{ expect: [] }, 'expect must be'], [{ queries: [] }, 'queries must be'],
  ]) assert.ok(labelProblems(index, [{ ...good, ...change }])[0].includes(message), message);
  assert.ok(labelProblems(index, [good, good])[0].includes('unique'));

  const target = { page: '/a/', section: 'A' }; const old = { page: '/b/', section: 'A' };
  const item = { id: 'x', expect: [target], outdated: [old] };
  const ready = hit => ({ status: 'ready', candidates: [hit] });
  assert.equal(judge(item, ready(target)).outcome, 'correct_ready');
  assert.deepEqual(judge(item, ready({ ...old, context: { superseded_by: [{}] } })), { outcome: 'wrong_ready', right_page: false, outdated: true, declared: true });
  assert.equal(judge(item, ready({ page: '/a/', section: 'B' })).right_page, true);
  assert.deepEqual(judge(item, { status: 'ambiguous', candidates: [old, target] }), { outcome: 'needless_abstain', offered: true });
  assert.deepEqual(judge(item, { status: 'no_results', candidates: [] }), { outcome: 'needless_abstain', offered: false });
  assert.equal(judge({ expect: 'abstain' }, ready(target)).outcome, 'wrong_ready');
  assert.equal(judge({ expect: 'abstain' }, { status: 'ambiguous', candidates: [target] }).outcome, 'correct_abstain');

  const pair = [item, { id: 'y', expect: 'abstain' }];
  const scored = scoreRanking(pair, { x: [{ ...old, score: 0.9 }, { ...target, score: 0.8 }], y: [{ ...target, score: 0.5 }] });
  assert.deepEqual(scored.section_at, { 1: 0, 3: 1, 5: 1 });
  assert.equal(scored.outdated_first, 1); assert.equal(scored.unanswerable_with_results, 1);
  assert.deepEqual(scored.best_cutoff, { 0: 0, 2: 0, 5: 0 });
  assert.deepEqual(scoreRanking(pair, { x: [{ ...target, score: 0.9 }], y: [{ ...target, score: 0.5 }] }).best_cutoff, { 0: 1, 2: 1, 5: 1 });
  assert.equal(scoreRanking(pair, { x: [{ page: '/a/' }], y: [] }).section_at, null, 'page-only rankings make no section claim');

  const evaluate = (...args) => run(process.execPath, [at('./evaluate-retrieval.mjs'), indexPath, ...args], root);
  const scoredHost = evaluate(questionsPath, '--format', 'json');
  assert.equal(scoredHost.status, 0, scoredHost.stderr);
  const { categories, ...total } = JSON.parse(scoredHost.stdout).host;
  assert.deepEqual(total, { total: 55, correct_ready: 17, wrong_ready: 7, needless_abstain: 22, correct_abstain: 9,
    abstained_but_offered: 12, wrong_section_of_right_page: 3, wrong_and_outdated: 3, wrong_outdated_but_declared: 3 });
  assert.equal(categories.paraphrase.correct_ready, 6);
  // Totals must not reveal what was asked or where the answer lives.
  const text = evaluate(questionsPath).stdout;
  for (const { id, question, evidence, expect } of questions) {
    for (const secret of [id, question, evidence, expect[0].page]) assert.ok(!secret || !text.includes(secret), `default output shows ${secret}`);
  }
  assert.ok(evaluate(questionsPath, '--details').stdout.includes('/notes/welding-bay/ "Fire watch"'));
  const broken = join(root, 'broken.json');
  writeFileSync(broken, JSON.stringify([{ ...good, evidence: 'wrong' }]));
  assert.equal(evaluate(broken).status, 2);
  const ranking = join(root, 'ranking.json');
  writeFileSync(ranking, '{}');
  assert.equal(evaluate(questionsPath, '--ranking', ranking).status, 2, 'missing results are not zero results');
  console.log('Retrieval evaluation: labels, exclusions, outcomes, rankings and pinned host totals passed');
} finally {
  rmSync(root, { recursive: true, force: true });
}
