import { fileURLToPath } from 'node:url';

export const native = Boolean(process.env.LATTICE_NATIVE_CLI);
export const executable = native ? process.env.LATTICE_NATIVE_CLI : process.execPath;
export const cliPrefix = native ? [] : [
  process.env.LATTICE_CLI ?? fileURLToPath(new URL('../_build/js/debug/build/kurisu/lattice/cmd/main/main.js', import.meta.url)),
];
