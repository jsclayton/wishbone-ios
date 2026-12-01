import assert from 'node:assert/strict';
import { test } from 'node:test';

import { blockedSpindump, busySpindump, stalledSpindump } from './spindump-fixture.mjs';
import { idleMainCpuS, idleMainShare, readSpindump, stallGapMs, stallIn } from './spindump.mjs';

const app = 'com.codemonkeylabs.wishbone';

test("a spindump is read for its process, its time with no samples, and the app's main thread", () => {
  assert.deepEqual(readSpindump(stalledSpindump), {
    identifier: app,
    pid: '38360',
    durationS: 4.99,
    sampledS: null,
    largestGapMs: 2307,
    missingMs: 2307,
    // 51 + 1 samples in XCTest's query, and 3 + 193 waiting in the run loop. The other 6 are neither.
    main: { samples: 254, cpuS: 0.048, querySamples: 52, waitSamples: 196 },
  });
});

test("the time that Duration Sampled leaves out counts as time with no samples, when it is longer than a gap", () => {
  const read = readSpindump(busySpindump);
  assert.equal(read.sampledS, 2.97);
  assert.equal(read.largestGapMs, 103);
  assert.equal(read.missingMs, 2010);
  assert.deepEqual(read.main, { samples: 245, cpuS: 2.212, querySamples: 0, waitSamples: 0 });
});

test("the main thread is the app's, not another process's", () => {
  // SpringBoard's main thread, later in the spindump, has 3.097 s of CPU.
  assert.equal(readSpindump(stalledSpindump).main.cpuS, 0.048);
});

test('text that is not a spindump reads as null', () => {
  assert.equal(readSpindump(''), null);
  assert.equal(readSpindump('{"bug_type":"309"}\n{}'), null);
});

test("the sign-in journey's spindump on CI is the runner's stall", () => {
  assert.deepEqual(stallIn(readSpindump(stalledSpindump), app), {
    stalled: true,
    what: "the spindump has 2.31 s with no samples, and the app's main thread had 0.048 s of CPU, with 98% of its samples in its run loop's wait or in XCTest's query",
  });
});

test("the add item journey's spindump on CI is the app at work, not the stall", () => {
  const { stalled, what } = stallIn(readSpindump(busySpindump), app);
  assert.equal(stalled, false);
  assert.equal(
    what,
    "the spindump has 2.01 s with no samples, and the app's main thread had 2.212 s of CPU, with 0% of its samples in its run loop's wait or in XCTest's query: the app was at work, with more than 0.5 s of CPU",
  );
});

test('no spindump is not the stall', () => {
  assert.deepEqual(stallIn(null, app), { stalled: false, what: 'XCTest attached no spindump' });
});

test('a spindump with no time missing is not the stall, however idle the app', () => {
  const full = stalledSpindump.replaceAll('  <2307ms gap with no samples>\n', '');
  const { stalled, what } = stallIn(readSpindump(full), app);
  assert.equal(stalled, false);
  assert.match(what, /^the spindump has no time with no samples, .*: a stall leaves at least 1\.00 s with no samples$/);
  // A gap of a tenth of a second, as under load, is not the stall either.
  assert.equal(stallIn(readSpindump(stalledSpindump.replaceAll('<2307ms gap', '<103ms gap')), app).stalled, false);
  assert.equal(stallIn(readSpindump(stalledSpindump.replaceAll('<2307ms gap', `<${stallGapMs}ms gap`)), app).stalled, true);
});

test('an app whose main thread had more CPU than the bound is at work, even with its samples in the wait', () => {
  const busy = stalledSpindump.replace('cpu time 0.048s', `cpu time ${idleMainCpuS + 0.001}s`);
  assert.match(stallIn(readSpindump(busy), app).what, /: the app was at work, with more than 0\.5 s of CPU$/);
  assert.equal(stallIn(readSpindump(stalledSpindump.replace('cpu time 0.048s', `cpu time ${idleMainCpuS}s`)), app).stalled, true);
});

test('an app whose main thread was elsewhere in too many samples is at work, even with little CPU', () => {
  // The 193 samples in the wait move to a frame that is neither the wait nor the query.
  const elsewhere = stalledSpindump.replace('                193  mach_msg2_trap + 8', '                193  _platform_strlen + 4');
  const read = readSpindump(elsewhere);
  assert.ok((read.main.querySamples + read.main.waitSamples) / read.main.samples < idleMainShare);
  assert.match(stallIn(read, app).what, /: the app was at work, with less than 90% of its samples there$/);
});

test("a spindump of another process, or with no main thread of the app's, is not the stall", () => {
  assert.equal(stallIn(readSpindump(stalledSpindump), 'com.example.other').what, `the spindump is of ${app}, not the app`);
  const noMain = stalledSpindump.replace('DispatchQueue "com.apple.main-thread"(1)', 'DispatchQueue "com.apple.other"(9)');
  assert.equal(stallIn(readSpindump(noMain), app).what, "the spindump has no main thread of the app's");
});

test('a gap in seconds counts as one in milliseconds', () => {
  const read = readSpindump(stalledSpindump.replaceAll('<2307ms gap', '<2.5s gap'));
  assert.equal(read.largestGapMs, 2500);
});

test("a wait under the app's own code is the app blocked in a call, not idle, even with the stall's gap and little CPU", () => {
  const read = readSpindump(blockedSpindump);
  assert.notEqual(read, null);
  assert.equal(read.missingMs, 2307);
  assert.equal(read.main.cpuS, 0.048);
  // Only the 3 waits under the run loop count. The 193 under SessionModel.restore() don't.
  assert.deepEqual(read.main, { samples: 254, cpuS: 0.048, querySamples: 52, waitSamples: 3 });
  const { stalled, what } = stallIn(read, app);
  assert.equal(stalled, false);
  assert.match(what, /: the app was at work, with less than 90% of its samples there$/);
});

test("the app's own frames are known by the process's name, in a Debug build and in a Release one", () => {
  // A Release build has the app's code in its executable, `Wishbone`, and not in `Wishbone.debug.dylib`.
  const release = blockedSpindump.replace('(Wishbone.debug.dylib + 3439312)', '(Wishbone + 3439312)');
  assert.equal(readSpindump(release).main.waitSamples, 3);
  // Another binary with the app's name in it is not the app's.
  const other = blockedSpindump.replace('(Wishbone.debug.dylib + 3439312)', '(WishboneKit.framework + 3439312)');
  assert.equal(readSpindump(other).main.waitSamples, 196);
  // The app's `main`, above the run loop, is the app's too, and every stack starts there: it doesn't make a wait busy.
  assert.equal(readSpindump(stalledSpindump).main.waitSamples, 196);
});

test("a main thread whose header has no readable sample count is not the stall", () => {
  const unread = stalledSpindump.replace('254 samples (1-254)    priority 47', 'priority 47');
  const read = readSpindump(unread);
  assert.equal(read.main.samples, 0);
  assert.deepEqual(stallIn(read, app), { stalled: false, what: "the spindump has no main thread of the app's" });
});
