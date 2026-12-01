// Reads the spindump that XCTest attaches to a test whose UI query timed out, and tells whether the runner stalled.
//
// When XCTest's query of the app's accessibility doesn't answer in time, testmanagerd asks for a spindump of the
// app ("Requested by testmanagerd - XCTest Diagnostics"), and the result bundle has it as the failed test's
// attachment `Spindump_<n>_<id>.txt`. It samples every process of the runner for about 5 seconds, each 10 ms. When
// the runner's VM gets no CPU, no process has a sample: the spindump has a `<…ms gap with no samples>` line, or a
// `Duration Sampled` shorter than its `Duration`. A hang of the app can leave a spindump short of its `Duration`
// too (the add item journey's, by 2.01 s), so time with no samples alone doesn't mark a stall: the checks of the
// app's main thread do. See "XCTest's UI query times out while the runner stalls" in docs/development.md.
//
// The spindump's header names the process that it is of, then each process has a block, `Process: <name> [<pid>]`,
// with a block for each of its threads. A thread's samples are a tree of frames, one line each: its indent, the
// number of samples, the frame, its address, and which samples. A frame in the kernel starts with `*`.

import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

/**
 * The least time with no samples that a stall leaves. The runner's stalls had 2,171 ms, 2.28 s and 2,307 ms
 * missing. Under load, a spindump on CI has gaps of about 100 ms. It is needed, not enough: the add item journey's
 * hang had 2.01 s missing at the end of its spindump, so only the main thread's checks tell a stall from a hang.
 */
export const stallGapMs = 1_000;

/**
 * The most CPU that the app's main thread may have in the spindump, for the app to count as idle. In the sightings
 * of the stall, it had less than 1 ms and 0.048 s. When the app hung after a typed title, it had 2.212 s.
 */
export const idleMainCpuS = 0.5;

/**
 * The least share of the main thread's samples that must wait in its run loop or be in XCTest's own query. In the
 * sign-in sighting, 248 of 254 were.
 */
export const idleMainShare = 0.9;

/** A frame of XCTest's own query of the app's accessibility, which runs on the app's main thread. */
const queryFrame = /XCTElementQuery|XCTPerformOnMainRunLoop/;

/**
 * The frame in which a thread waits for a message. Under the run loop's frames, the run loop has no work. Under one
 * of the app's own frames, the app waits for a synchronous call, such as to XPC or the Keychain, and is blocked.
 */
const waitFrame = /^mach_msg2_trap\b/;

/** The binary of a frame such as `writev + 8 (libsystem_kernel.dylib + 17916)`, or null for `???`. */
const imageOf = (frame) => frame.match(/\((\S+) \+ \d+\)$/)?.[1] ?? null;

/** The seconds in a header line such as `Duration:         4.99s`, or null. */
function seconds(text, label) {
  const match = text.match(new RegExp(`^${label}:\\s+([\\d.]+)s\\b`, 'm'));
  return match === null ? null : Number(match[1]);
}

/**
 * Reads the main thread of a process block: `{ samples, cpuS, querySamples, waitSamples }`, or null when the block
 * has none. `querySamples` are the samples in XCTest's query, and `waitSamples` those whose last frame outside the
 * kernel waits for a message, outside the query, with none of the app's own code above the run loop.
 *
 * The app's binary is `<name>` or, in a Debug build, `<name>.debug.dylib`, where `<name>` is the process's. Every
 * stack starts in the app's binary (its `main`), then goes into the system's run loop. A frame of the app's below
 * that is the app's own code: a wait under it is the app blocked in a call, not idle.
 */
function readMainThread(block, name) {
  const own = (frame) => {
    const image = imageOf(frame);
    return image === name || image === `${name}.debug.dylib`;
  };
  const lines = block.split('\n');
  const start = lines.findIndex((line) => /^ {2}Thread .*DispatchQueue "com\.apple\.main-thread"/.test(line));
  if (start === -1) return null;
  const head = lines[start];
  const samples = Number(head.match(/(\d+) samples?\b/)?.[1] ?? 0);
  // A thread with too little CPU to measure says `cpu time <0.001s`, and one with none says nothing.
  const cpuS = Number(head.match(/cpu time <?([\d.]+)s/)?.[1] ?? 0);
  const nodes = [];
  for (const line of lines.slice(start + 1)) {
    if (/^ {2}Thread /.test(line)) break;
    const match = line.match(/^( +)(\d+)\s+(.+?)\s+\[0x[0-9a-f]+\]/);
    // Annotations (`<…>`) and the kernel's frames (`*<count>`) don't count: a wait ends in the kernel.
    if (match !== null) nodes.push({ indent: match[1].length, count: Number(match[2]), frame: match[3] });
  }
  let querySamples = 0;
  let waitSamples = 0;
  let inQuery = null;
  // Where each frame on the path down to a node is: 0 above the app's `main`, 1 in it, 2 in the system's frames
  // below it, and 3 in the app's own code below those.
  const path = [];
  const step = { 0: [0, 1], 1: [2, 1], 2: [2, 3], 3: [3, 3] };
  for (const [index, node] of nodes.entries()) {
    if (inQuery !== null && node.indent > inQuery) continue;
    inQuery = null;
    while (path.length > 0 && path.at(-1).indent >= node.indent) path.pop();
    const where = step[path.at(-1)?.where ?? 0][own(node.frame) ? 1 : 0];
    path.push({ indent: node.indent, where });
    if (queryFrame.test(node.frame)) {
      querySamples += node.count;
      inQuery = node.indent;
      continue;
    }
    const next = nodes[index + 1];
    const last = next === undefined || next.indent <= node.indent;
    if (last && waitFrame.test(node.frame) && where !== 3) waitSamples += node.count;
  }
  return { samples, cpuS, querySamples, waitSamples };
}

/**
 * Reads the text of a spindump.
 *
 * Returns `{ identifier, pid, durationS, sampledS, largestGapMs, missingMs, main }`, or null when the text isn't a
 * spindump. `identifier` and `pid` are of the process that it is of. `sampledS` is null when every moment has
 * samples. `missingMs` is the longest time with no samples: the largest gap, or the time that `Duration Sampled`
 * leaves out, if that is longer. `main` is that process's main thread (see `readMainThread`), or null.
 */
export function readSpindump(text) {
  const durationS = seconds(text, 'Duration');
  if (durationS === null) return null;
  const sampledS = seconds(text, 'Duration Sampled');
  const identifier = text.match(/^Identifier:\s+(\S+)/m)?.[1] ?? null;
  const pid = text.match(/^PID:\s+(\d+)/m)?.[1] ?? null;
  const gaps = [...text.matchAll(/<([\d.]+)(ms|s) gap with no samples/g)].map(([, value, unit]) => Number(value) * (unit === 's' ? 1000 : 1));
  const largestGapMs = Math.max(0, ...gaps);
  const missingMs = Math.max(largestGapMs, sampledS === null ? 0 : Math.round((durationS - sampledS) * 1000));
  const blocks = text.split(/^(?=Process:)/m);
  const block = blocks.find((one) => pid !== null && new RegExp(`^Process:\\s+.+ \\[${pid}\\]`).test(one));
  const name = block?.match(/^Process:\s+(.+?) \[\d+\]/)?.[1];
  return { identifier, pid, durationS, sampledS, largestGapMs, missingMs, main: block === undefined ? null : readMainThread(block, name) };
}

/** A time in milliseconds as seconds, for a line: `2.31 s`. */
const inSeconds = (ms) => `${(ms / 1000).toFixed(2)} s`;

/**
 * Whether a spindump shows the runner's stall, and not the app at work: it is of the app (`appIdentifier`), at
 * least `stallGapMs` of it has no samples, and the app's main thread has at most `idleMainCpuS` of CPU, with at
 * least `idleMainShare` of its samples waiting in its run loop or in XCTest's query.
 *
 * Returns `{ stalled, what }`: `what` says what the gate read, for its line, and why it isn't the stall when it
 * isn't. `spindump` is what `readSpindump` returned, or null for a test with no spindump.
 */
export function stallIn(spindump, appIdentifier) {
  if (spindump === null) return { stalled: false, what: 'XCTest attached no spindump' };
  if (spindump.identifier !== appIdentifier) return { stalled: false, what: `the spindump is of ${spindump.identifier ?? 'no process that it names'}, not the app` };
  const main = spindump.main;
  if (main === null || main.samples === 0) return { stalled: false, what: "the spindump has no main thread of the app's" };
  const gap = spindump.missingMs === 0 ? 'the spindump has no time with no samples' : `the spindump has ${inSeconds(spindump.missingMs)} with no samples`;
  const share = (main.querySamples + main.waitSamples) / main.samples;
  const thread = `the app's main thread had ${main.cpuS.toFixed(3)} s of CPU, with ${Math.round(share * 100)}% of its samples in its run loop's wait or in XCTest's query`;
  const what = `${gap}, and ${thread}`;
  if (spindump.missingMs < stallGapMs) return { stalled: false, what: `${what}: a stall leaves at least ${inSeconds(stallGapMs)} with no samples` };
  if (main.cpuS > idleMainCpuS) return { stalled: false, what: `${what}: the app was at work, with more than ${idleMainCpuS} s of CPU` };
  if (share < idleMainShare) return { stalled: false, what: `${what}: the app was at work, with less than ${Math.round(idleMainShare * 100)}% of its samples there` };
  return { stalled: true, what };
}

/**
 * The text of the spindump that XCTest attached to the failure of the test `name` (`Bundle.Suite/function()`) in
 * the result bundle at `bundle`, or null when it has none, or `xcresulttool` can't export it.
 */
export function readFailureSpindump(bundle, name) {
  const folder = mkdtempSync(path.join(tmpdir(), 'wishbone-gate-spindump-'));
  try {
    // `xcresulttool` knows the test as `Suite/function()`.
    execFileSync('xcrun', ['xcresulttool', 'export', 'attachments', '--path', bundle, '--output-path', folder, '--test-id', name.slice(name.indexOf('.') + 1), '--only-failures'], {
      stdio: 'ignore',
    });
    const manifest = JSON.parse(readFileSync(path.join(folder, 'manifest.json'), 'utf8'));
    const attachment = manifest
      .flatMap((test) => test.attachments ?? [])
      .find((one) => /^Spindump_/.test(one.suggestedHumanReadableName ?? ''));
    return attachment === undefined ? null : readFileSync(path.join(folder, attachment.exportedFileName), 'utf8');
  } catch {
    return null;
  } finally {
    rmSync(folder, { recursive: true, force: true });
  }
}
