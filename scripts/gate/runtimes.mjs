// Deletes the simulator runtimes that the gate doesn't use from a CI runner, before its simulator boots, and reads
// afterwards which runtime volumes CoreSimulator's disk image service unmounted by force. CI's journeys jobs run it.
// It is for a runner, which is thrown away after its job: on a Mac it would delete the runtimes that Xcode installed.
//
// Why: GitHub's `xcode-27` image has a tvOS 27.0 and a watchOS 27.0 runtime twice, as a cryptex and as a disk
// image. `simdiskimaged` mounts the disk image, finds the duplicate, and unmounts its volume by force, in a scan when
// the runner's user logs in and in its scan every 10 minutes after it. In run 46064638346, SimLaunchHost loaded a
// library from that volume just before such an unmount, crashed, and took the gate's simulator down mid-run (the named
// flake "the gate's simulator shuts down during the journeys", docs/development.md). The gate uses only an iOS
// runtime (`pickDevice` in simulator.mjs), so every other runtime goes, with its mobile asset. In run 46622243173 the
// deletion took 1m06s to 1m10s in each shard. tvOS 27.0 came back once from its asset, under a new identifier, as one
// registration with no twin, and simdiskimaged unmounted nothing by force after the step, to the end of each job.
//
// `node scripts/gate/runtimes.mjs` deletes them, waits until `simctl runtime list` no longer has them, and writes
// the time it was done to build/gate/runtimes.json. `node scripts/gate/runtimes.mjs --unmounts` prints each force
// unmount in simdiskimaged's log, before and after that time. Neither fails the job: when a deletion fails, the gate
// runs as it did before, and the flake's run again of the journeys still holds.

import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import process from 'node:process';
import { fileURLToPath } from 'node:url';

import { duration } from './gate.mjs';
import { runWithLimit, simctlWithLimit } from './simulator.mjs';

/** The platform of the runtimes that the gate's simulator can use. */
export const iOSPlatform = 'com.apple.platform.iphonesimulator';

/** The limit of each `simctl runtime` call. */
export const callLimitMs = 60_000;

/** How long it waits for the deleted runtimes to leave `simctl runtime list`, after the last deletion. */
export const goneLimitMs = 60_000;

/** The time between two reads of the list, while it waits. */
export const pollMs = 2_000;

/** The limit of the read of simdiskimaged's log. */
export const logLimitMs = 60_000;

/** How far back the read of simdiskimaged's log goes: the whole job, and the runner's login before it. */
export const logWindow = '3h';

/**
 * The runtimes to delete, from what `simctl runtime list --json` gives: each one that isn't an iOS runtime, as
 * `{ identifier, name }`, where `name` says which it is for the job's log.
 */
export function runtimesToDelete(list) {
  return Object.values(list ?? {})
    .filter((runtime) => runtime.platformIdentifier !== iOSPlatform)
    .map((runtime) => ({
      identifier: runtime.identifier,
      name: `${runtime.runtimeIdentifier ?? 'an unknown runtime'} ${runtime.build ?? ''} (${runtime.kind ?? 'unknown kind'}, ${runtime.state ?? 'unknown state'})`.replace('  (', ' ('),
    }));
}

/** The lines of simdiskimaged's log that unmount a volume by force, as `{ time, volume, line }`. */
export function forceUnmounts(log) {
  return log
    .split('\n')
    .map((line) => ({ line, match: /Unmounting (\S+), attempt=\d+, force=true/.exec(line) }))
    .filter(({ match }) => match)
    .map(({ line, match }) => ({ time: /^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d(\.\d+)?/.exec(line)?.[0] ?? null, volume: match[1], line: line.trim() }));
}

/**
 * The job's lines for the force unmounts, split at `settledAt` (an ISO time, or null when the deletion didn't end
 * well). `toLocal` turns that time into the log's own local time, which `log show` prints.
 */
export function unmountLines(unmounts, settledAt, toLocal = localTime) {
  if (settledAt === null) {
    return [`  The runtimes weren't all deleted, so the force unmounts below aren't split at a deletion. ${unmounts.length} force unmounts:`, ...unmounts.map(({ line }) => `    ${line}`)];
  }
  const at = toLocal(settledAt);
  const before = unmounts.filter(({ time }) => time !== null && time < at);
  const after = unmounts.filter((unmount) => !before.includes(unmount));
  return [
    `  simdiskimaged unmounted ${before.length} runtime volumes by force before the runtimes were deleted (${at}), and ${after.length} after it.`,
    ...after.map(({ line }) => `    after: ${line}`),
  ];
}

/** An ISO time as `log show` prints it: `2026-11-27 20:51:17.150`, in the Mac's own time zone. */
export function localTime(iso) {
  const date = new Date(iso);
  const pad = (number, width = 2) => String(number).padStart(width, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}.${pad(date.getMilliseconds(), 3)}`;
}

/**
 * Deletes each runtime that `runtimesToDelete` picks, and waits until the list no longer has them. Resolves with
 * `{ ok, lines, deleted, left }`: `ok` is false when a call failed or a runtime stayed, and `lines` say what happened.
 */
export async function deleteRuntimes({
  simctl = (args, limitMs) => simctlWithLimit(args, limitMs),
  now = Date.now,
  sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
} = {}) {
  const lines = [];
  const list = async () => JSON.parse(await simctl(['runtime', 'list', '--json'], callLimitMs));
  const start = now();
  let picked;
  try {
    picked = runtimesToDelete(await list());
  } catch (error) {
    return { ok: false, lines: [`  Couldn't list the simulator runtimes: ${error.message}`], deleted: [], left: [] };
  }
  if (picked.length === 0) return { ok: true, lines: ['  The runner has no simulator runtime but iOS ones, so none was deleted.'], deleted: [], left: [] };
  let ok = true;
  const deleted = [];
  for (const runtime of picked) {
    const one = now();
    try {
      await simctl(['runtime', 'delete', runtime.identifier], callLimitMs);
      deleted.push(runtime);
      lines.push(`  Deleted ${runtime.name} in ${duration(now() - one)}.`);
    } catch (error) {
      // A duplicate's twin can take it along: on the xcode-27 image, the Unusable disk image of tvOS 27.0 went with
      // the deletion of its Ready cryptex, and its own delete then found nothing (run 46622243173).
      const listed = await list().catch(() => null);
      if (listed !== null && !(runtime.identifier in listed)) {
        lines.push(`  ${runtime.name} was gone already, with the runtime it duplicates.`);
        continue;
      }
      ok = false;
      lines.push(`  Couldn't delete ${runtime.name}: ${error.message}`);
    }
  }
  const waitStart = now();
  let left = deleted;
  for (;;) {
    try {
      const listed = new Set(Object.keys(await list()));
      left = deleted.filter((runtime) => listed.has(runtime.identifier));
    } catch (error) {
      lines.push(`  Couldn't list the simulator runtimes again: ${error.message}`);
    }
    if (left.length === 0 || now() - waitStart >= goneLimitMs) break;
    await sleep(pollMs);
  }
  if (left.length > 0) {
    ok = false;
    lines.push(`  ${left.length} deleted runtimes were still listed after ${duration(goneLimitMs)}: ${left.map(({ name }) => name).join('; ')}`);
  }
  lines.unshift(`${ok ? '✓' : '✗'} Deleted the simulator runtimes that the gate doesn't use, ${deleted.length - left.length} of ${picked.length} by themselves, in ${duration(now() - start)}`);
  return { ok, lines, deleted, left };
}

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const record = path.join(root, 'build', 'gate', 'runtimes.json');

async function main() {
  if (process.argv[2] === '--unmounts') {
    let settledAt = null;
    try {
      settledAt = JSON.parse(readFileSync(record, 'utf8')).settledAt ?? null;
    } catch {
      // No record: the deletion didn't run, or didn't end well.
    }
    let log;
    try {
      log = await runWithLimit('/usr/bin/log', ['show', '--last', logWindow, '--info', '--style', 'compact', '--predicate', 'process == "simdiskimaged"'], logLimitMs);
    } catch (error) {
      console.log(`::warning::Couldn't read simdiskimaged's log: ${error.message}`);
      return;
    }
    for (const line of unmountLines(forceUnmounts(log), settledAt)) console.log(line);
    return;
  }
  const result = await deleteRuntimes();
  for (const line of result.lines) console.log(line);
  if (result.ok) {
    mkdirSync(path.dirname(record), { recursive: true });
    writeFileSync(record, `${JSON.stringify({ settledAt: new Date().toISOString() })}\n`);
  } else {
    console.log("::warning::The runner's other simulator runtimes weren't all deleted. The gate runs as before.");
  }
  const after = await simctlWithLimit(['runtime', 'list'], callLimitMs).catch((error) => `Couldn't list them: ${error.message}`);
  console.log(`  The runtimes left:\n${after.trim().replace(/^/gm, '    ')}`);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) await main();
