import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { prepareWikiAssets } from './wiki-package.mjs';

// Assemble a release directory that needs only Node (or the native binary) to
// build a site, including the wiki reader assets a site copies into its static
// directory. Every input is read before the new destination is created.
const usage = 'Usage: node scripts/package-release.mjs NEW_DIRECTORY [--native PATH]';
const args = process.argv.slice(2);
if (args.length !== 1 && !(args.length === 3 && args[1] === '--native')) throw new Error(usage);
const destination = resolve(args[0]);
const nativePath = args[2];

const root = new URL('../', import.meta.url);
const git = (...argv) => spawnSync('git', argv, { cwd: root, encoding: 'utf8' });
const revision = git('rev-parse', 'HEAD');
if (revision.status !== 0) throw new Error('Package from a Lattice git checkout');
const dirty = git('status', '--porcelain', '--untracked-files=no').stdout.trim() !== '';
const read = (path) => readFile(new URL(path, root));

const [cli, assets, page, navigation, native, license, clapLicense, coreNotice] = await Promise.all([
  read('_build/js/debug/build/kurisu/lattice/cmd/main/main.js'),
  prepareWikiAssets(),
  read('examples/wiki_search/page.html'),
  read('examples/wiki_search/wiki-navigation.html'),
  nativePath ? readFile(nativePath) : undefined,
  read('LICENSE'),
  read('vendor/clap/LICENSE'),
  read('vendor/moonbit-core/NOTICE'),
]);
const files = [
  ['LICENSE', license],
  ['LICENSE-clap.txt', clapLicense],
  ['NOTICE', coreNotice],
  ['lattice.mjs', cli],
  ...(native ? [['lattice-linux-x64', native]] : []),
  ...assets.map(([name, bytes]) => [`search/${name}`, bytes]),
  ['templates/page.html', page],
  ['templates/wiki-navigation.html', navigation],
  ['REVISION', `${revision.stdout.trim()}${dirty ? '-dirty' : ''}\n`],
  ['README.txt', `Lattice ${revision.stdout.trim()}

lattice.mjs        The Lattice CLI. Run it with Node: node lattice.mjs check
lattice-linux-x64  The same CLI as a native Linux x86-64 executable (glibc), when included.
                   It uses the MoonBit runtime and simdutf under Apache 2.0.
search/            The wiki reader and section-search runtime. Copy this directory to
                   content/static/search in a site that uses the wiki templates.
templates/         The wiki reader's page and navigation templates.
LICENSE            Apache 2.0 for Lattice, MoonBit core and moonbitlang/x.
LICENSE-clap.txt   MIT license for the CLI's TheWaWaR/clap parser.
NOTICE             MoonBit core and third-party attributions.
REVISION           The Lattice commit these files were built from.
SHA256SUMS         Checksums for every other file: sha256sum --check SHA256SUMS

Keep LICENSE.txt and NOTICE.txt with the reader when copying search/.
The reader's search runtime needs a browser with WebAssembly GC support.
`],
];
const sums = files.map(([name, bytes]) => `${createHash('sha256').update(bytes).digest('hex')}  ${name}\n`).join('');
files.push(['SHA256SUMS', sums]);

// Exclusive creation: never replace an existing release directory or file.
await mkdir(destination);
await mkdir(join(destination, 'search'));
await mkdir(join(destination, 'templates'));
for (const [name, bytes] of files) {
  await writeFile(join(destination, name), bytes, { flag: 'wx', mode: name === 'lattice-linux-x64' ? 0o755 : 0o644 });
}
console.log(`Packaged Lattice ${revision.stdout.trim()}${dirty ? ' (uncommitted changes)' : ''} in ${destination}`);
