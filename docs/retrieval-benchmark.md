# Retrieval benchmark

`scripts/evaluate-retrieval.mjs` scores how well a search tool finds the right
passage in an exported content index, and whether it declines when no passage has
the answer. It reads local files only: nothing is written, fetched or uploaded.

The repository includes a synthetic vault of 49 notes about a fictional community
workshop and 45 labelled questions, in [`tests/retrieval`](../tests/retrieval).

## Run it

Build the CLI and the portable search module, then export and score:

```sh
moon build --target js --deny-warn
moon build examples/wasm_note --target js --deny-warn
export_dir="$(mktemp -d)/export"
(cd tests/retrieval/vault-site &&
  node ../../../_build/js/debug/build/kurisu/lattice/cmd/main/main.js \
    build . -c lattice.conf -o "$export_dir" --audience private --fresh-output)
node scripts/evaluate-retrieval.mjs "$export_dir/content-index.json" tests/retrieval/questions.json
```

The build warns that `inbox/` is outside every collection. That is deliberate:
two of the questions can only be answered from there.

Output is totals only, because questions about a private vault are private too.
`--details` adds one line per question. `--format json` prints the same report as JSON.

## Write questions for your own vault

Keep the file next to the vault, not in a public repository.

```json
[
  { "id": "fees", "category": "superseded",
    "question": "How much is membership per month?",
    "queries": ["standard membership month", "membership fee"],
    "expect": [{ "page": "/notes/membership-fees-2026/", "section": "Rates" }],
    "evidence": "38 euros",
    "outdated": [{ "page": "/notes/membership-fees-2025/", "section": "Rates" }] },
  { "id": "van", "question": "Where do we hire a van?", "expect": "abstain" }
]
```

- `expect` lists every section that answers the question, or is `"abstain"`.
  Text before the first heading has the section name `""`.
- `queries` are keyword searches, tried in order until one finds something.
  Without them the question itself is searched. Have someone who has not read the
  notes write them; queries written from the answer make search look better than it is.
- `evidence` is optional text that must occur in an expected section.
- `outdated` marks sections whose answer used to be right.

Labels that do not match the index stop the run, so a renamed heading is not
counted as a search failure.

## What is counted

The default run uses the [evidence host](agent-evidence.md), which cites a passage
only when exactly one matches.

| Result | Meaning |
| --- | --- |
| right | Cited a section that answers the question |
| WRONG | Cited anything else, or cited something when no note has the answer |
| abstained, answer exists | Declined although a note has the answer |
| abstained correctly | Declined and no note has the answer |
| answer was listed | Declined, but the right section was among the candidates |

`--ranking results.json` scores another tool instead. The file maps each question
id to ordered results, `{ "page": "/notes/a/", "section": "Rates", "score": 0.8 }`.
Leave out `section` for a tool that returns whole notes, and `score` if it has none.

[`scripts/rank-with-qmd.mjs`](../scripts/rank-with-qmd.mjs) produces such files with
[QMD](https://github.com/tobi/qmd). QMD is not a dependency; it is installed
separately and downloads about 2 GB of models.

## Results on the synthetic vault

2026-12-25, QMD 2.9.0 with its default models. QMD searched one file per
section, written from the same export.

| 35 questions with an answer | Right section first | In the top 3 | Paraphrased questions, first |
| --- | --- | --- | --- |
| Lattice, question as asked | 0 | 0 | 0 of 12 |
| Lattice, keyword queries | 20 | 24 | 6 of 12 |
| QMD keyword, same queries | 21 | 29 | 7 of 12 |
| QMD vector, question as asked | 29 | 35 | 10 of 12 |
| QMD hybrid, question as asked | 30 | 35 | 11 of 12 |

A second run gave the same counts except hybrid, which moved from 30 to 29 first: its
query expansion is generated each time.

The Lattice host then decides whether to answer. With keyword queries it was right
17 times and wrong 5, declined 14 questions it could have answered, and declined 9
of the 10 with no answer. Three of the 5 wrong citations were the right note but the
wrong section.

QMD always returns something, including for all 10 unanswerable questions. If it
answered only above a score cut-off, hybrid search would get at most 26 right with
5 wrong, or 23 right with 2 wrong. Those cut-offs were chosen on these same
questions, so expect worse on new ones.

What this suggests:

- **Semantic search wins clearly on finding the passage**, mostly because it does
  not need the note's exact words.
- **It does not know which note is current.** Both QMD modes put an outdated
  section first for 3 of the 6 corrected facts. Lattice already exports the
  `supersedes` declaration for two of those three; the third correction exists only
  as prose in a log entry.
- **It does not say when the vault has no answer.** Something after the search has
  to read the passages and decide.

## Answering from the passages

The [QMD host](qmd-evidence.md) with its defaults puts the right section first for 29
of the 35 questions and in its three passages for all 35. Two runs of one language
model then answered all 45 questions from those passages alone, without knowing
which had answers. One run saw page dates and `superseded_by`; the other did not.

Both cited the right section for all 35 and declined all 10 without an answer. So
three passages and a careful reader are enough here, but **this does not show that
the replacement notices help**: the outdated notes give themselves away with titles
such as "Tape backups" and "Alarm panel (old)". Showing a benefit needs outdated
notes that look current.

## Limits

One author wrote the vault, questions and labels, and one language model wrote the
keyword queries from the questions alone. The vault is small: a perfect top 3 means
these questions are too easy to separate the semantic modes, not that search is
solved. Treat differences of
two or three questions as noise, and repeat this on a real vault before relying on it.
