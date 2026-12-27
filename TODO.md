# TODO: Lattice as a publishable vault *and* agent memory

Research notes. Started 2026-11-07; revised 2026-11-15 against `origin/main`
at `b49be8e` (#174). This is a direction, not a committed plan.

## The idea in one paragraph

One Markdown vault serves two audiences: a published site and the memory an
agent reads from. Elsewhere the private/public line is enforced
*behaviorally* (a filter plugin, a truthy-ish frontmatter flag, a curated
copy). Lattice's thesis is that integrity properties are *structural*: **one
corpus, two audiences, and a publication boundary the build checks for you.**
Lattice should be the type checker for agent memory, not the database. Agents
already write Markdown with ordinary file tools. The weak step in that loop is
lint.

## Where things stand

The boundary machinery has landed. The PRs below were tested against synthetic
fixtures. A copied public vault has also been checked, but a clean full-vault
import is still unverified.

Done:

- [x] `visibility: public | private` is the single source-selection field. Typed
      and duplicate-checked, it fails closed (#166, `docs/publication-visibility.md`).
      `draft` stays readiness-only; `type: private` / `publish` are not reinterpreted.
- [x] Default builds reject private declarations (#166).
- [x] Explicit static allowlist; references never widen it (#167).
- [x] Fresh, isolated output without deleting old releases (#168).
- [x] `--audience public`: early source projection before aliases, tags,
      backlinks, graph and indexes are derived; cross-boundary wikilinks, local
      links, images and typed refs are errors (#169, `docs/public-audience.md`).
- [x] Body-only Markdown ingestion opt-in (#171), piped CLI output (#172),
      watch retention (#170).
- [x] Authored evidence context: `date`/`updated`, opt-in `observed_at`,
      `valid_from`, `valid_until` (DateTime) and `supersedes` (Ref), plus derived
      `superseded_by`. Never used for ranking or truth (#173).
- [x] `--audience private`: explicit plaintext memory export with required
      `-o`, fresh output, allowlist and content index (#174, `docs/private-audience.md`).
- [x] Strict citation verification, passage retention, publication pairing
      (#162–#164).

Decided by those PRs (previously open questions):

- `visibility` selects sources. `type: private` is organizational metadata.
- Missing visibility is publishable in default mode and excluded in
      `--audience public`. No vault-level `default_visibility`.

## Next steps, in order

### 0. Fix the three review findings (landed in #175–#177)

Found by reproducing on a synthetic vault with the native CLI at `b49be8e`.

- [x] **Private export inherits the public `base_url` and crawler output.** (`aabfdaa`, #175)
      Requires loopback/local `base_url`, skips robots/sitemap/feeds, and refuses destinations inside the configured `output_dir`.
- [x] **Nested folders are silently dropped.** (`aaa4193`, #176)
      Reports uninspected child directories under configured source roots as `private_source_coverage` warnings.
- [x] **A citation to a superseded page can still come back `ready`.** (`ec3b49f`, #177)
      Surfaces the selected page's authored `context` (including `superseded_by`) alongside `citation` at the top level.

### 0.5. Codebase audit & hardening (2026-11-22)

- [x] **Harden `src/serve/serve_native.c`**: anchor `resolve_path` to leading `/` (fixing prefix-confusion traversal), reject backslashes/NULs/`snprintf` truncation, fix unanchored `..` handling, enforce `realpath()` containment on Unix, ignore `SIGPIPE`, loop `sock_write` in `send_file`, and remove redundant condition.
- [x] **Fix HTML attribute escaping in `src/markdown/markdown.mbt`**: use `@strutil.escape_html_attr` instead of `escape_html_body` for footnote `id`/`href` and callout `class` attributes.
- [x] **Fix UTF-16 handling in `@strutil.substr` and `TString`**: make `@strutil.substr` slice directly instead of looping UTF-16 code units through `unsafe_to_char()`, and make `TString(minlen, maxlen)` count Unicode scalar values with safe error-preview truncation.
- [x] **Tighten `TUrl` schema validation in `src/schema/schema.mbt`**: reject bare `http://`/`https://`, protocol-relative `//...`, and whitespace/control characters.
- [x] **Former vault module (since removed)**: preserve literal hyphens in `category_class` (`"in-progress"` → `"in-progress"`) and explicitly document `should_exclude_from_index` as organizational-only (not a publication/visibility boundary).
- [x] **Remove residual `@strutil` helper duplication**: replace local `trim_ws`, `split_lines*`, and `starts_with_collections` in `frontmatter.mbt`, `collections.mbt`, `config.mbt`, and `data.mbt`.
- [x] **Fix native unused-package warning in `src/watch/`**: move `current_unix_second` / `current_millis` / `today_ymd` to shared `watch.mbt` using `@env.now()` so `moon check --target native --deny-warn` is clean.
- [x] **Clean & update docs**: deduplicate `ISSUES.md` and refresh `README.md` project stats.

### 1. Real-vault compatibility pass

Run `check` and `inventory` against a **local copy** of a real vault (never the
original; nothing leaves the machine). Turn every failure into a small synthetic
fixture. The deliverable is a support table: supported / rejected with a clear
error / **silently wrong**. Only the last category is urgent.

- [x] Expose unscanned source boundaries in check and inventory JSON; add opt-in
      `recursive = true` collection discovery. Flat defaults remain unchanged.
- [x] Preserve nested paths in one recursive collection, including duplicate
      `index.md` basenames; support qualified wiki links and reject ambiguous
      bare names. Cross-collection canonical slug conflicts remain errors.
- [x] Verify `[[folder/note]]` path links and public-only basename resolution
      through the CLI. See [recursive collections](docs/recursive-collections.md).
- [x] Obsidian syntax (2026-12-17): `%%comments%%` were published as text and
      are now removed before parsing; block refs `[[note#^id]]`, nested heading
      links, `==highlights==`, `![[image.png|300]]` sizing and alt text, and note
      embeds `![[note]]` / `#Heading` / `#^id`. Heading links with punctuation,
      case-insensitive note names and unquoted dates already behaved correctly.
      See [Obsidian syntax](docs/obsidian-syntax.md).
- [ ] Remaining compatibility: filename/heading edge cases not yet observed in
      a real vault. See the [public vault compatibility pass](docs/public-vault-compatibility.md)
      for observed scalar tags, qualified links and the tested filename-slug behavior.
- [x] Run read-only check and inventory on a copied, unchanged public corpus.
- [x] Account for unchanged public corpora under the same minimal Optional
      schema: 110/110 and 103/103 discovered, zero final planned pages because
      validation blocks each vault. Per-note rejection/blocking details are in
      [the compatibility report](docs/public-vault-compatibility.md).
- [x] Remove echoed diagnostics: a schema-rejected note no longer reports its
      own tags as dangling, and a mistyped tags field is reported once.
- [x] Fix silently wrong tag routes (`"#note"`, `C#`, `what?`, `100%`) and allow
      spaces in schema field names (`creation date`). With a declared schema and
      a seven-line author patch, a disposable copy of the 110-note public vault
      builds completely. See the 2026-12-05 section of the compatibility report.
- [x] Publish links to `.md` source paths as page URLs (110 in that build);
      `check --local-links` on that copy falls from 117 diagnostics to 8.
- [x] `check` audits local links by default (`--no-local-links` opts out), so
      mismatched fragments and links to missing notes no longer pass it.
- [x] `check` audits images in every mode: a missing file, one outside
      `static_dir` or `static_allowlist`, or one linked by a URL other than the
      one it ships at is `E014`. Ordinary `build` is unchanged.
- [x] Opt-in filename titles: `title_fallback = filename` replaces `Untitled`
      (all 110 pages of that build) without changing check or inventory output.
- [x] Collection `exclude` for template folders: `exclude = Templates` removes
      all 134 `Templates/` diagnostics from the Kepano declared-schema check and
      lists excluded notes in inventory.
- [x] Scalar `tags: foo` reads as `[foo]` in the configured tags field only;
      it is never split, and other list fields still require lists.
- [x] Inline `#tags` stay body text. If Obsidian imports need them, add an
      opt-in per collection that keeps the original text visible.
- [x] Frontmatter `Int` uses the exact signed 64-bit range on every target,
      so Unix-millisecond timestamps and 13-digit ISBNs validate as `Int`.
- [ ] Open contract question raised by the declared-schema runs: Obsidian
      Bases/PDF embeds.

### 2. Retrieval benchmark before any retrieval feature

- [x] Scoring tool and a synthetic vault (2026-12-25): 69 notes, 55 questions covering
      paraphrases, renamed notes, superseded facts, and facts that exist only in
      draft or uncollected notes. See [the benchmark](docs/retrieval-benchmark.md).
- [x] Score the lexical + abstention host. With keyword queries: 17 correct ready,
      7 wrong ready, 22 needless abstain, 9 correct abstain. With the question as
      asked it finds nothing.
- [x] Baseline: QMD over the same export. It ranks the right section first for 32 of
      45 questions against 22, and for 10 of 12 paraphrases against 6. That favours
      interop (emit what QMD ingests) over embeddings in MoonBit. QMD does not know
      which note is current and always returns something, so `supersedes` context
      and abstention are still Lattice's part.
- [x] QMD host over the export (`examples/qmd_evidence`): QMD ranks, Lattice supplies
      checked citations and `superseded_by`, and stale rankings are refused.
      See [semantic search with QMD](docs/qmd-evidence.md).
- [x] Test whether `superseded_by` helps. On ten pairs that nothing in the text
      settles, a model cited the current note for 2 from text alone, 5 with dates
      and 10 with the declaration. It never changed ranking.
- [x] Find replacements an author forgot to declare: `scripts/find-similar-sections.mjs`
      lists similarly worded notes for a reader to judge. Word overlap did as well as
      QMD's embeddings, so it needs no model. It never decides which note is current.
- [x] [Review similar sections on two public vaults](docs/retrieval-benchmark.md#public-vault-review).
      The 31 pairs included copied passages and recurring navigation. None
      established a replacement. Keep the script separate from `check`.
- [x] [Dismiss reviewed pairs](docs/retrieval-benchmark.md#dismiss-reviewed-pairs)
      in a local file. A change to either note's URL, title or section text
      brings the pair back for review if it still matches.
- [ ] Repeat the retrieval benchmark on a real vault. The synthetic one is small and
      has a single author. Keep the question set and labels local (they describe
      private content). Only aggregate numbers and synthetic reproductions go in
      the repo.
- [ ] Guardrail: authored metadata (`supersedes`, dates) may *annotate* results
      but must not change ranking or the abstention decision without a separate,
      explicitly opt-in policy.

### 3. `lattice check` as the lint step for agent-written vaults

- [x] Audit `check --format json` for what an agent fix-loop needs. Violations
      carry `code`; duplicate slugs name both files; shortcode errors carry a
      position and the valid names; `W003` says when errors stopped later audits;
      `lattice explain` no longer gives advice that breaks a valid note.
- [x] `check --previous-sitemap` reports old URLs that a move would break. It came
      from a real blog migration that left 17 posts returning 404.
- [ ] Add only rules that step 1 shows are needed. Likely: uncollected Markdown,
      orphan notes, alias/title collisions, `supersedes` cycles or self-references
      (as warnings, not truth checks). Out of scope: contradiction detection.
- [x] Try one loop end to end (2026-12-21): two agents of different sizes each
      repaired the same broken 14-note synthetic vault in 4–5 checks, and neither
      relabelled its private note. The smaller one unlinked a renamed note and
      deleted a missing video's embed, so a clean `check` is not proof of a
      faithful repair. One run per agent, not a benchmark. The vault lives on as
      `scripts/check-fix-loop.mjs`.
- [x] Audit local links and headings even when unrelated notes have errors. `check`
      prepares the site a second time without the failing notes and treats what
      they would publish as unknown, not broken. The experiment's vault now shows
      all 18 remaining problems in one run instead of 13.

### 4. Decide the shape of the private memory export

- [ ] Should private export be a narrow profile (content index plus only the HTML
      that citation validation needs, with no feeds, sitemap, robots, tags or
      graph)? That removes step 0's first finding by design, at the cost of
      generality.
- [ ] Local-origin story for citation validation: a trusted loopback-only server.
      Loopback is not a network sandbox (`docs/private-audience.md`).

### 5. Later, only if steps 1–4 earn it

- [ ] A thin read-only MCP server (search / read passage / follow links /
      inventory) over the content index. The selling point is cited passages plus
      abstention, not storage.
- [ ] An agent write path: probably not a Lattice API. Agents write files and
      Lattice validates. If one is added, use optimistic concurrency on a
      source revision.
- [ ] `kind: fact | inference` or `confidence` fields, only if the benchmark
      shows a need. Same rules as #173: schema-validated, never ranking.

## Open questions

- Is it a leak if a public page's link *label* names a private note? Current
      answer: the reference is an error. Confirm that labels on external links
      are also out of scope (`docs/public-audience.md` says the builder can't judge them).
- Does a private memory view make people more comfortable putting secrets in a
      vault that also publishes? Step 0 should land before private export is promoted.

## Non-goals

- Not a vector DB bolted onto a blog.
- Not an Obsidian Sync replacement or plugin.
- Not deciding truth. Lattice shows where a claim came from, not whether it's
  correct or current.
- Not access control or encryption. Private export is plaintext.

## Landscape (web-sourced, not independently verified)

- **Basic Memory**: Markdown as the source of truth, a rebuildable SQLite index,
  an entity/observation/relation graph, and MCP tools. The closest precedent for
  the memory side. <https://github.com/basicmachines-co/basic-memory>
- **QMD** (Tobi Lütke): local hybrid search (BM25 + vectors + LLM rerank) over
  Markdown with MCP. Retrieval only, with 1–2 GB of models.
  <https://github.com/tobi/qmd>
- **Obsidian Headless**: the official Sync client without the app, pitched for
  agent vault access. It only moves files. <https://help.obsidian.md/headless>
- **Karpathy's LLM Wiki** (April 2026): an Ingest / Query / Lint loop, with the
  agent maintaining Markdown.
  <https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f>
- **Anthropic memory tool**: a client-owned `/memories` directory.
  <https://platform.claude.com/docs/en/agents-and-tools/tool-use/memory-tool>
- **Commonplace review of 129 agent memory systems**: faithfulness testing is
  nearly absent, which supports leading with provenance.
  <https://zby.github.io/commonplace/agent-memory-systems/agentic-memory-systems-comparative-review/>
- **Quartz `ExplicitPublish`**: a behavioral `publish: true` filter. It once
  shipped a `"false"`-is-truthy bug, and it still emits every non-Markdown file.
  <https://quartz.jzhao.xyz/features/private-pages>
