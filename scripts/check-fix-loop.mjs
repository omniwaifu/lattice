// Repair a broken synthetic vault using only what `check` reports, as an author
// or an agent would. Each stage must say that later checks have not run yet and
// carry enough detail to choose the fix.
import { executable, cliPrefix } from './cli-under-test.mjs';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { spawnSync } from 'node:child_process';

const root = mkdtempSync(join(tmpdir(), 'lattice-fix-loop-'));
const write = (path, text) => { mkdirSync(dirname(join(root, path)), { recursive: true }); writeFileSync(join(root, path), text); };
const edit = (path, from, to) => {
  const text = readFileSync(join(root, path), 'utf8');
  assert.ok(text.includes(from), `${path}: ${from}`);
  writeFileSync(join(root, path), text.replace(from, to));
};
const note = (path, title, body, extra = '', status = 'active') =>
  write(`content/notes/${path}.md`, `---\ntitle: ${title}\ndescription: About ${title}\ndate: 2026-11-02\nstatus: ${status}\n${extra}---\n${body}\n`);
const lattice = args => {
  const result = spawnSync(executable, [...cliPrefix, ...args], { cwd: root, encoding: 'utf8', timeout: 30_000 });
  assert.ifError(result.error);
  return result;
};
const check = status => {
  const result = lattice(['check', '--format', 'json']);
  assert.equal(result.status, status, result.stdout + result.stderr);
  const report = JSON.parse(result.stdout);
  report.warnings ??= [];
  report.skipped = report.warnings.some(w => w.code === 'W003');
  report.find = text => report.violations.find(v => v.message.includes(text));
  return report;
};
const at = violation => [violation.path, violation.line, violation.column];

try {
  write('content/lattice.conf', 'title = Greenhouse\nbase_url = https://example.test\ntemplates_dir = templates\ndata_dir = data\ncollections_file = collections.cfg\noutput_dir = dist\n');
  write('collections.cfg', `[notes]
dir = content/notes
schema = title:String,description:String,date:Date,status:Enum["active","archived"],priority:Optional[Int(min=1,max=5)],ticket:Optional[String],supersedes:Optional[Ref[notes]],tags:Optional[Array[String]]

[logs]
dir = content/logs
schema = title:String,date:Date
`);
  mkdirSync(join(root, 'data'));
  for (const name of ['page', 'index']) write(`templates/${name}.html`, '<title>{{title}}</title><main>{{content}}</main>');
  write('content/index.md', '---\ntitle: Greenhouse\n---\nStart with [[watering]].\n');
  write('content/static/valve-map.png', 'synthetic');
  write('content/static/vents.mp4', 'synthetic');
  note('release-checklist', 'Release checklist', '## Rolling back\n\nRestore the last map.');
  note('copperleaf', 'Copperleaf', 'Warm soil.');
  note('pump-v2', 'Pump two', 'Current pump.');
  note('calibration', 'Calibration', 'Monthly.');
  note('Calibration', 'November calibration', 'Sensor 4 reads high.');
  note('contacts', 'Contacts', 'Do not share.', 'visibility: private\n');
  note('watering', 'Watering', 'See [[release-checklist#Rollback plan]].\n\n![Valves](/valve-map.png)', '', 'actve');
  note('beds', 'Beds', 'Bed 3 holds [[coperleaf]].');
  note('frost', 'Frost', 'Close the vents. %% ask Mira\n\nHeaters on.');
  note('fan', 'Fan', 'Trips above 60%.', 'ticket: 202412170930\npriority: 9\n');
  note('pump-v3', 'Pump three', 'Differs from the [pump](pump-v2.md#fitting).', 'supersedes: pump-2\n');
  write('content/notes/orders.md', '---\ntitle: Orders\ndescription: Spring\ndate: 2026-10-12\nstatus: active\nstatus: archived\n---\nClosed.\n');
  write('content/logs/november.md', '---\ntitle: November\ndate: 2026-11-20\n---\nVents open.\n\n  {{< vidoe src="/vents.mp4" >}}\n');

  // Stage 1: a private note stops everything else, and the report says so.
  let report = check(1);
  assert.equal(report.violations.length, 2);
  assert.ok(report.skipped, 'an early stop must be announced');
  const duplicate = report.find("duplicate slug 'calibration'");
  assert.ok(duplicate.message.startsWith("duplicate slug 'calibration' in collection 'notes'; already used by 'content/notes/"), duplicate.message);
  const files = [duplicate.path, duplicate.message.match(/already used by '([^']+)'/)[1]].sort();
  assert.deepEqual(files, ['content/notes/Calibration.md', 'content/notes/calibration.md'], 'both files are named');
  const text = lattice(['check']);
  assert.ok(text.stdout.includes('warning[W003]'), text.stdout);
  mkdirSync(join(root, 'private'));
  renameSync(join(root, 'content/notes/contacts.md'), join(root, 'private/contacts.md'));
  renameSync(join(root, 'content/notes/Calibration.md'), join(root, 'content/notes/calibration-november.md'));

  // Stage 2: source errors do not hide link errors in the same or other notes.
  report = check(1);
  assert.ok(report.skipped, 'unreadable notes leave links unchecked');
  for (const found of ["local link '/valve-map.png'", "fragment 'fitting' not found", "fragment 'rollback-plan' not found"]) assert.ok(report.find(found), found);
  const shortcode = report.find("unknown shortcode 'vidoe'");
  assert.ok(shortcode.message.endsWith('available: callout, figure, image, video'), shortcode.message);
  assert.deepEqual(at(shortcode), ['content/logs/november.md', 7, 3]);
  assert.ok(report.find('quote it to keep it as text'));
  edit('content/notes/watering.md', 'actve', 'active');
  edit('content/notes/frost.md', '%% ask Mira', '%% ask Mira %%');
  edit('content/notes/fan.md', '202412170930\npriority: 9', '"202412170930"');
  edit('content/notes/pump-v3.md', 'supersedes: pump-2', 'supersedes: pump-v2');
  edit('content/notes/orders.md', 'status: active\n', '');

  // One bad shortcode hides only its own source file, which is announced.
  report = check(1);
  assert.deepEqual(report.violations.map(v => v.code).sort(), ['E004', 'E004', 'E008', 'E014', 'E014']);
  assert.ok(report.skipped);
  edit('content/logs/november.md', 'vidoe', 'video');

  // Stage 3: nothing is left unchecked.
  report = check(1);
  assert.equal(report.skipped, false);
  assert.ok(report.find('[[coperleaf]]').message.endsWith('choose the intended page): [[copperleaf]]'));
  assert.ok(report.find("fragment 'rollback-plan' not found"));
  assert.ok(report.find("fragment 'fitting' not found"));
  assert.equal(report.find("local link '/valve-map.png'").message,
    "local link '/valve-map.png': 'content/static/valve-map.png' is published at '/static/valve-map.png', not at '/valve-map.png'; link the published path");
  assert.ok(report.find("'content/static/vents.mp4' is published at '/static/vents.mp4'"));
  edit('content/notes/beds.md', 'coperleaf', 'copperleaf');
  edit('content/notes/watering.md', 'Rollback plan', 'Rolling back');
  edit('content/notes/watering.md', '/valve-map.png', '/static/valve-map.png');
  edit('content/notes/pump-v3.md', '#fitting', '');
  edit('content/logs/november.md', '/vents.mp4', '/static/gone.mp4');
  report = check(1);
  assert.equal(report.violations.length, 1);
  assert.ok(report.find("video '/static/gone.mp4' is not in the publication plan and no file exists at 'content/static/gone.mp4'"), report.violations[0].message);
  edit('content/logs/november.md', 'gone.mp4', 'vents.mp4');
  report = check(0);
  assert.deepEqual([report.violations, report.warnings], [[], []]);

  // An unpublished static file is found but never described as published.
  edit('content/lattice.conf', 'output_dir = dist\n', 'output_dir = dist\nstatic_allowlist = ["vents.mp4"]\n');
  edit('content/notes/watering.md', '/static/valve-map.png', '/valve-map.png');
  assert.ok(check(1).find("exists at 'content/static/valve-map.png' but static_allowlist does not publish it"));
  edit('content/lattice.conf', 'static_allowlist = ["vents.mp4"]\n', '');
  edit('content/notes/watering.md', '/valve-map.png', '/static/valve-map.png');

  // Repeated calls each keep their own position; a code example with the same
  // spelling makes the position unknown rather than wrong.
  const log = body => write('content/logs/november.md', `---\ntitle: November\ndate: 2026-11-20\n---\n${body}\n`);
  log('{{< clip id=1 >}}\n\n{{< clip id=1 >}}\n\n{{< clip id=2 >}}');
  assert.deepEqual(check(1).violations.map(v => [v.line, v.column]), [[5, 1], [7, 1], [9, 1]]);
  log('`{{< clip id=1 >}}`\n\n{{< clip id=1 >}}');
  assert.deepEqual(check(1).violations.map(v => [v.line, v.column]), [[null, null]]);
  log('Fixed.');

  // Conflicts across collections name the other file too.
  write('content/logs/copperleaf.md', '---\ntitle: Copperleaf log\ndate: 2026-11-20\n---\nText.\n');
  assert.ok(check(1).find("in collections 'notes' and 'logs'; already used by 'content/notes/copperleaf.md'"));
  rmSync(join(root, 'content/logs/copperleaf.md'));
  check(0);
  assert.equal(existsSync(join(root, 'dist')), false, 'check must not publish');

  // Following `explain E003` must produce frontmatter that parses.
  const advice = lattice(['explain', 'E003']).stdout;
  const yaml = advice.match(/Between --- lines write {2}(.+?) {2,}and {2}(.+)/);
  const toml = advice.match(/Between \+\+\+ lines write {2}(.+)/);
  const fields = 'date: 2026-11-20\ndescription: x\nstatus: active';
  write('content/notes/advice.md', `---\n${yaml[1]}\n${yaml[2]}\n${fields}\n---\nText.\n`);
  check(0);
  write('content/notes/advice.md', `+++\n${toml[1]}\n${fields.replaceAll(/: (.+)/g, ' = "$1"')}\n+++\nText.\n`);
  check(0);
  for (const code of ['W003', 'ChecksSkipped']) assert.match(lattice(['explain', code]).stdout, /run check again/);
  console.log('Fix loop: staged checks announced, both duplicate files, shortcode positions, typo and static suggestions, and usable E003 advice passed');
} finally {
  rmSync(root, { recursive: true, force: true });
}
