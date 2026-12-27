# Retrieval benchmark

`scripts/evaluate-retrieval.mjs` scores how well a search tool finds the right
passage in an exported content index, and whether it declines when no passage has
the answer. It reads local files only: nothing is written, fetched or uploaded.

The repository includes a synthetic vault of 69 notes about a fictional community
workshop and 55 labelled questions, in [`tests/retrieval`](../tests/retrieval).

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

| 45 questions with an answer | Right section first | In the top 3 | Paraphrased questions, first |
| --- | --- | --- | --- |
| Lattice, question as asked | 0 | 0 | 0 of 12 |
| Lattice, keyword queries | 22 | 29 | 6 of 12 |
| QMD keyword, same queries | 21 | 34 | 7 of 12 |
| QMD vector, question as asked | 31 | 45 | 10 of 12 |
| QMD hybrid, question as asked | 32 | 45 | 10 of 12 |

Hybrid moves by a question between runs, because its query expansion is generated
each time.

The Lattice host then decides whether to answer. With keyword queries it was right
17 times and wrong 7, declined 22 questions it could have answered, and declined 9
of the 10 with no answer. Three of the wrong citations were the right note but the
wrong section, and three were outdated notes.

What this suggests:

- **Semantic search wins clearly on finding the passage**, mostly because it does
  not need the note's exact words.
- **It does not know which note is current.** Of 16 corrected facts, vector search
  put the outdated section first for 11.
- **It does not say when the vault has no answer.** It returned results for all 10
  unanswerable questions, and no score cut-off separates right from wrong: hybrid
  search could get at most 7 right before giving more than 5 wrong answers.

## Answering from the passages

The [QMD host](qmd-evidence.md) with its defaults puts the right section in its three
passages for all 45 questions. Three runs of one language model then answered all 55
from the same passages, without knowing which had answers. They differed only in
what the host told them about each page.

All three cited the right section for the first 35 answerable questions and declined
all 10 without an answer. The other 10 are *disguised*: two notes give different
answers, nothing in the text says which is current, and the newer one declares
`supersedes`. In half of those pairs the outdated note was edited last, as happens
when someone fixes a typo.

| The reader saw | Cited the current note | Cited the outdated note |
| --- | --- | --- |
| Text only | 2 of 10 | 8 |
| Text, `date` and `updated` | 5 of 10 | 5 |
| Text, dates and `superseded_by` | 10 of 10 | 0 |

- **Without help the reader noticed but could not choose.** It said the notes disagree
  every time, and cited whichever came first.
- **Dates misled it exactly when the outdated note had the later `updated`.**
- **The declaration settled all ten**, and it answered without hedging.

This only helps where an author declares the replacement. When the outdated note
gives itself away, as "Tape backups" does, the reader manages without it.

## Finding undeclared replacements

`scripts/find-similar-sections.mjs` lists pairs of notes with similarly worded
sections, so a person or an agent can declare `supersedes`, correct a note or merge two.

```sh
node scripts/find-similar-sections.mjs "$export_dir/content-index.json"
```

It compares words, giving rare ones more weight, and shows up to three pairs of
sections for each pair of notes. `--limit N` changes how many pairs it lists (20 by
default) and `--format json` gives the complete text. Pairs already connected by
`supersedes`, directly or through other notes, are left out. Listing is read-only.
Keep the output private because it quotes notes. **A match alone cannot tell
you whether two notes disagree or which is current.**

### Dismiss reviewed pairs

Use one local review file per vault. Keep it outside the vault, exports and
served directories. Reuse it when you switch to a fresh export. For the
temporary export above, the following commands put it alongside the export.

```sh
index="$export_dir/content-index.json"
reviews="$(dirname "$export_dir")/reviewed-pairs.txt"
node scripts/find-similar-sections.mjs "$index" --reviews "$reviews"
```

Each result now includes a copyable `--dismiss ID` option. In JSON, use the
pair's `id` field. After reviewing both notes, replace `ID` with the full value.
The number in the list can change between runs.

```sh
node scripts/find-similar-sections.mjs "$index" --reviews "$reviews" --dismiss ID
node scripts/find-similar-sections.mjs "$index" --reviews "$reviews"
```

Dismissals apply before `--limit`, so the next pair moves up without changing
the relative order of the others. To revisit a decision, list currently
matching dismissed pairs and copy the `--restore ID` option from the result.

```sh
node scripts/find-similar-sections.mjs "$index" --reviews "$reviews" --show-dismissed
node scripts/find-similar-sections.mjs "$index" --reviews "$reviews" --restore ID
```

The ID covers both URLs, titles and **all** section headings and bodies,
including text outside the displayed excerpts. Editing any of these creates
a new ID, so a still-similar pair returns for review. Dates, ranking changes
and the order of the two notes do not affect the ID. An ID must match a
current pair to dismiss or restore it.

Only a changed decision creates or appends to the file. Each line contains
the action and a SHA-256 ID. The notes, export and `supersedes` declarations
stay untouched. Omit `--reviews` to ignore all decisions. The script refuses
linked review files and paths inside the content index's directory.

### Synthetic results

The synthetic vault has 14 pairs of notes where one corrects the other. This is how
many appear in the list when none is declared:

| Outdated notes | In the first 20 | In the first 50 |
| --- | --- | --- |
| As written, often close to the current note's wording | 14 | 14 |
| Rewritten in different words by a model that had not seen the current notes | 10 | 14 |

- **Embeddings did not do better.** On the rewritten notes, a prototype using QMD's
  vectors found 11 pairs in its first 20, as did the prototype of this script. The
  script therefore needs no model.
- **An agent could judge the list.** Given the 50 pairs from the rewritten vault, a
  language model reported all 14, though it was unsure of one, and one other pair
  whose advice about offcuts does differ.
- **It still could not always say which note is current.** It answered "cannot tell"
  for the five pairs where the outdated note was edited last. Ask the author.
- **On prose without corrections, the list is mostly noise.** Lattice's own docs and
  a small blog gave a full list of notes that are merely about related things.

### Public vault review

On 2026-12-27, the default lists from two [pinned public vaults](evaluations/nested-public-vaults.json)
contained **no clear case of one note replacing another**. The lists did turn up
copied material. Neither vault has labels for outdated notes, so this review
cannot measure how many replacements the script missed.

| Vault | Markdown files | Indexed notes | Notes with text | Pairs reviewed | Identical file pairs | Other long matches |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Jim Briggs | 110 | 110 | 106 | 20 | 3 | 4 |
| Kepano | 103 | 51 | 11 | 11 | 0 | 0 |

The script compares notes with at least one nonempty section body. The first
three Jim Briggs pairs were byte-for-byte copies, including one folder index.
Four other pairs shared at least 50 consecutive whitespace-separated words
in a rendered section. This cutoff describes long passages after review.
It plays no part in ranking.

Of the other 13 pairs, nine matched on daily-note navigation, three on folder
listings and one on a short instruction common to two platform guides.
At `--limit 50`, 40 pairs involved a daily note or an `index.md`. Removing
both groups before ranking lost the duplicate index and uncovered no new
long matches in the top 20.

Kepano's vault is a template. Of the 51 notes outside `Templates/`, 30 had no
section text left after removing database embeds and ten contained only
metadata. The 11 remaining notes produced just 11 pairs above the script's
cutoff. Shared topics and wording gave no evidence that either note was stale.
Keep this as an optional review tool. A match alone should never fail `check`.

#### Trial setup

The [unchanged vaults](public-vault-compatibility.md#reproduce-without-publication)
both block inventory. For this trial, use separate disposable copies, one
recursive collection per vault, optional fields matching each vault's metadata,
`allow_missing_frontmatter = true`, `title_fallback = filename` and
`content_index_file = content-index.json`.

- In Jim Briggs's `docs/`, keep the visible text of the three ambiguous
  wikilinks in `Changelog.md`, link the PDF instead of embedding it and set
  `static_dir = _assets`.
- In Kepano's vault, exclude `Templates/` (52 files), omit the 40 unsupported
  `.base` embeds and remove two blank properties (`topics` and `rating`) and
  the one non-date `last` value.

Run `check` and `inventory` first. These copies still have unresolved links.
Ordinary `build --fresh-output` produced local indexes with warnings.
Running the script above on the JS and native indexes gave identical results.
No site was deployed. The separate question-answer benchmark still needs a
labelled real vault.

## Limits

One author wrote the synthetic vault, questions and labels. One language model
wrote keyword queries from the questions alone. The disguised pairs are built to be
undecidable from the text, and how often dates mislead was chosen, not observed, so
they show what a declaration can do, not how often a real vault needs one. Each
reader ran once. The vault is small: a perfect top 3 means
these questions are too easy to separate the semantic modes, not that search is
solved. Treat differences of
two or three questions as noise, and repeat this on a real vault before relying on it.
