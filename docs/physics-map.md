# A map of published notes

The wiki bundle includes **Map**, at `/static/search/map.html`. It shows every
authored note in the publication's `graph.json`, including isolated notes.
The force simulation is written in MoonBit; a small JavaScript host draws Canvas
and handles browser events. No force-layout or UI library is required.

Drag a node to move its neighbors, or drag the background to pan. Scroll and the
zoom buttons change magnification; **Fit map** brings every node into view.
Click a node to open its published page. Search by title or folder path to select
and center a note, then use **Open note** or **Pin note**. Pins last for this visit;
unpinning releases the node back into the simulation. **Pause** stops the physics;
**Animate** restarts it. Positions are not saved to the vault or browser storage.

The note list exposes the same titles and links without Canvas hit-testing. It
shows 50 matches at a time, with an explicit count and **Show more notes**; this
does not limit the graph. Each entry shows its slug, and a Canvas label for a
[duplicate title](collections.md#duplicate-titles) includes its folder. With
the Canvas focused, arrow keys pan, +/− zoom, and 0 fits the map. Reduced-motion
preferences produce a settled layout without intermediate animation; **Animate**
is an explicit opt-in. The worker suspends computation when the document is hidden
and terminates when leaving the page. Without JavaScript, the page links back to
the overview. The reader's separate [local graph](local-graph.md) still has its
static list fallback.

## Publication contract

The map fetches only `graph.json` relative to the deployed site root. It does not
read Markdown, note bodies, a filesystem, or the private memory export. Existing
public source selection, draft policy, resolved wikilinks, and final output
ownership determine the graph before the browser sees it. Changing an excluded
private note cannot change the public map's nodes, connections or title search.

Nested routes keep their canonical folder identity. Deployment prefixes such as
`/wiki/` are retained in fetches and note links. Titles are inserted as text;
note links must stay within the deployed site. Graph metadata should come from
the same build as the HTML. The map cannot repair an old or mismatched deployment.

Connections represent authored wikilinks and Markdown links to published note
sources, such as `[Setup](Setup%20Guide.md)`; a note that links another both ways
has one connection to it. For physical layout, repeated and reciprocal links
share one spring, and self-links have no spring. They are drawn without
arrowheads; the original directed `graph.json` is unchanged. Other Markdown
links, generated collection/tag pages, related-note suggestions, search scores
and embeddings do not add connections. Distance is a layout result, not
a claim about the meaning or authority of notes.

## Implementation and limits

`src/graph/physics.mbt` owns positions, velocities, pins, degree-weighted springs,
repulsion, centering, damping and cooling. A Barnes–Hut quadtree approximates
distant repulsion with theta 0.8. Subdivision has a depth limit for coincident
positions. Seeds and fixed simulation steps are deterministic for a given graph
order. Each call accepts at most eight steps; the browser uses smaller batches
and yields between them. Cooling stops work after a finite number of steps,
until dragging, unpinning or Animate reheats the simulation.

`examples/local_graph/physics.mbt` exports an owned simulation slot alongside the
existing local layout ABI. Replacing a graph clears the old state first, even if
replacement fails. The worker receives metadata once, then coordinate frames;
rendering and camera movement stay on the main thread. The bundled worker uses
the JavaScript target. The WASM GC target exercises the same core in parity tests.

The browser rejects a graph larger than **8 MiB**, **10,000 notes**, or **50,000
input links**, rather than silently dropping records. Malformed records, duplicate
identities, and missing endpoints also reject the entire graph. Diagnostics start
with `MAP_LIMIT` or `MAP_INVALID`; no graph is represented by `MAP_EMPTY` in the
simulation ABI. Network/worker failures show a retry control. If metadata already
loaded, note links remain usable.

These bounds are safeguards, not a promise of smooth animation at the maximum.
An initial Linux/Node measurement put two steps plus snapshot serialization for
a 110-note chain below 1 ms in the JS target. A 10,000-note chain took about
100 ms for the same operation, before Canvas drawing. Large maps therefore use
one step per worker batch; expect lower frame rates there. The first version
targets ordinary personal vaults. It does not include GPU rendering, persistent
layouts, graph editing, multi-touch pinch gestures, or automatic clustering.

## Package and verify

Build `examples/local_graph --target js` along with the usual search runtime
before running `scripts/create-wiki.mjs` or `scripts/package-search.mjs`.
Both include the map assets. For an existing wiki, copy the fresh bundle and
update `wiki-navigation.html` to expose the Map link. Public-audience builds
must explicitly allow the new static files, just like other reader assets;
packaging does not widen a publication allowlist.

The reliability workflow includes:

- MoonBit tests for deterministic cooling, pin/release behavior, neighbor motion,
  coincident nodes, invalid input and fixed step budgets on all supported targets.
- `scripts/check-physics-map.mjs`: JS/WASM GC parity, replacement invalidation,
  input limits and timings for 110, 1,000, 5,000 and 10,000 notes.
- `tests/browser/physics-map.mjs`: a fresh CLI public build with 110 planned and
  emitted notes, nested duplicate indexes, an isolated note, private basename
  invariance, actual worker/Canvas interaction, root and prefixed routes, mobile
  layout, reduced motion, failed-worker retry and no-JavaScript behavior.

Run these through the existing [pinned reliability workflow](reliability-baseline.md).
