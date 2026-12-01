import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

import { callLimitMs, deadlineMs, deleteRuntimes, forceUnmounts, goneLimitMs, iOSPlatform, localTime, pollMs, recordDeletion, runtimesToDelete, unmountLines } from './runtimes.mjs';

/** A registration as `simctl runtime list --json` gives it. */
const registration = (identifier, platform, runtimeIdentifier, build, kind = 'Patchable Cryptex Disk Image', state = 'Ready') => ({
  identifier,
  platformIdentifier: platform,
  runtimeIdentifier,
  build,
  kind,
  state,
});

const iOS = registration('IOS-27-2', iOSPlatform, 'com.apple.CoreSimulator.SimRuntime.iOS-27-2', '24B8117');
const tvOSCryptex = registration('TVOS-CRYPTEX', 'com.apple.platform.appletvsimulator', 'com.apple.CoreSimulator.SimRuntime.tvOS-27-0', '24J360');
const tvOSImage = registration('TVOS-IMAGE', 'com.apple.platform.appletvsimulator', 'com.apple.CoreSimulator.SimRuntime.tvOS-27-0', '24J360', 'Disk Image', 'Unusable');
const watchOS = registration('WATCHOS', 'com.apple.platform.watchsimulator', 'com.apple.CoreSimulator.SimRuntime.watchOS-27-0', '24R362');
const listOf = (...runtimes) => Object.fromEntries(runtimes.map((runtime) => [runtime.identifier, runtime]));

test('every runtime but the iOS ones is deleted, the duplicate disk image too', () => {
  const picked = runtimesToDelete(listOf(iOS, tvOSCryptex, tvOSImage, watchOS));
  assert.deepEqual(
    picked.map(({ identifier }) => identifier),
    ['TVOS-CRYPTEX', 'TVOS-IMAGE', 'WATCHOS'],
  );
  assert.equal(picked[1].name, 'com.apple.CoreSimulator.SimRuntime.tvOS-27-0 24J360 (Disk Image, Unusable)');
  assert.deepEqual(runtimesToDelete(listOf(iOS)), []);
  assert.deepEqual(runtimesToDelete(undefined), []);
});

test('a runtime that doesn\'t say its platform is kept', () => {
  const { platformIdentifier, ...noPlatform } = registration('NO-PLATFORM', undefined, 'com.apple.CoreSimulator.SimRuntime.iOS-27-1', '24B5');
  assert.equal(platformIdentifier, undefined);
  const emptyPlatform = registration('EMPTY-PLATFORM', '', 'com.apple.CoreSimulator.SimRuntime.iOS-27-0', '24A5');
  assert.deepEqual(
    runtimesToDelete(listOf(iOS, noPlatform, emptyPlatform, watchOS)).map(({ identifier }) => identifier),
    ['WATCHOS'],
  );
});

/** A stand-in for `simctl`: it answers the list from `runtimes`, and a delete takes the runtime out of it after `lag` lists. */
function fakeSimctl(runtimes, { lag = 0, failDelete = new Set() } = {}) {
  const listed = new Map(runtimes.map((runtime) => [runtime.identifier, runtime]));
  const going = new Map();
  const calls = [];
  const simctl = async (args, limitMs) => {
    calls.push({ args, limitMs });
    if (args[1] === 'list') {
      for (const [identifier, left] of going) {
        if (left === 0) {
          listed.delete(identifier);
          going.delete(identifier);
        } else going.set(identifier, left - 1);
      }
      return JSON.stringify(Object.fromEntries(listed));
    }
    if (failDelete.has(args[2])) throw new Error('An error was encountered processing the command');
    going.set(args[2], lag);
    return '';
  };
  return { simctl, calls };
}

const clock = () => {
  let time = 0;
  return { now: () => time, sleep: async (ms) => (time += ms) };
};

test('it deletes each runtime that the gate doesn\'t use, waits until the list no longer has them, and says so', async () => {
  const { simctl, calls } = fakeSimctl([iOS, tvOSCryptex, tvOSImage, watchOS], { lag: 2 });
  const result = await deleteRuntimes({ simctl, ...clock() });
  assert.equal(result.ok, true);
  assert.deepEqual(
    calls.filter(({ args }) => args[1] === 'delete').map(({ args }) => args[2]),
    ['TVOS-CRYPTEX', 'TVOS-IMAGE', 'WATCHOS'],
  );
  assert.ok(calls.every(({ limitMs }) => limitMs === callLimitMs), 'each call has its limit');
  assert.match(result.lines[0], /^✓ Deleted the simulator runtimes that the gate doesn't use, 3 of 3 by themselves, in /);
  assert.equal(result.lines.filter((line) => line.startsWith('  Deleted ')).length, 3);
});

test('a runner with only iOS runtimes deletes nothing', async () => {
  const { simctl, calls } = fakeSimctl([iOS]);
  const result = await deleteRuntimes({ simctl, ...clock() });
  assert.equal(result.ok, true);
  assert.equal(calls.length, 1);
});

test('a failed deletion, and a runtime that stays listed, are reported and not ok', async () => {
  const failed = await deleteRuntimes({ simctl: fakeSimctl([iOS, tvOSCryptex, watchOS], { failDelete: new Set(['WATCHOS']) }).simctl, ...clock() });
  assert.equal(failed.ok, false);
  assert.match(failed.lines[0], /^✗ Deleted the simulator runtimes that the gate doesn't use, 1 of 2 by themselves/);
  assert.ok(failed.lines.some((line) => line.startsWith("  Couldn't delete com.apple.CoreSimulator.SimRuntime.watchOS-27-0")));

  const time = clock();
  const stayed = await deleteRuntimes({ simctl: fakeSimctl([iOS, tvOSCryptex], { lag: Infinity }).simctl, ...time });
  assert.equal(stayed.ok, false);
  assert.ok(time.now() >= goneLimitMs && time.now() < goneLimitMs + 2 * pollMs, 'it waits up to its limit, and no longer');
  assert.ok(stayed.lines.some((line) => line.includes('still listed after 1m00s')));
});

test('a duplicate that went with its twin is no failure', async () => {
  // The list no longer has the disk image once the cryptex is deleted, as on the xcode-27 image (run 46622243173).
  let cryptexDeleted = false;
  const result = await deleteRuntimes({
    simctl: async (args) => {
      if (args[1] === 'list') return JSON.stringify(cryptexDeleted ? listOf(iOS) : listOf(iOS, tvOSCryptex, tvOSImage));
      if (args[2] === 'TVOS-CRYPTEX') cryptexDeleted = true;
      else throw new Error('No runtime disk images or bundles found matching');
      return '';
    },
    ...clock(),
  });
  assert.equal(result.ok, true);
  assert.match(result.lines[0], /^✓ .*, 1 of 2 by themselves/);
  assert.ok(result.lines.includes('  com.apple.CoreSimulator.SimRuntime.tvOS-27-0 24J360 (Disk Image, Unusable) was gone already, with the runtime it duplicates.'));
});

test("a list that fails isn't ok, and deletes nothing", async () => {
  const result = await deleteRuntimes({
    simctl: async () => {
      throw new Error("didn't return within 1m00s");
    },
    ...clock(),
  });
  assert.equal(result.ok, false);
  assert.deepEqual(result.deleted, []);
});

test('it stops at its deadline, and no call runs past it', async () => {
  // Each call hangs to its limit, as every `simctl` call can on a CI runner, and fails then.
  const time = clock();
  const calls = [];
  const hanging = async (args, limitMs) => {
    calls.push({ args, at: time.now(), limitMs });
    if (args[1] === 'list') return JSON.stringify(listOf(iOS, tvOSCryptex, tvOSImage, watchOS, registration('XROS', 'com.apple.platform.xrsimulator', 'com.apple.CoreSimulator.SimRuntime.xrOS-27-0', '24N5')));
    await time.sleep(limitMs);
    throw Object.assign(new Error("didn't return within its limit"), { timedOut: true });
  };
  const result = await deleteRuntimes({ simctl: hanging, ...time });
  assert.equal(result.ok, false);
  assert.ok(time.now() <= deadlineMs, `it ended at ${time.now()} ms, by its deadline`);
  assert.ok(calls.every(({ at, limitMs }) => limitMs > 0 && at + limitMs <= deadlineMs), "no call's limit runs past the deadline");
  // The first list, then deletes and their lists again, until the deadline: no list after the delete it cut short.
  assert.equal(calls.at(-1).args[1], 'delete');
  assert.ok(result.lines.some((line) => /^ {2}Stopped at the deadline of 3m00s, with \d+ runtimes not tried: /.test(line)));
  assert.match(result.lines[0], /^✗ /);
});

test('the wait for the deleted runtimes ends at the deadline too', async () => {
  const time = clock();
  const { simctl } = fakeSimctl([iOS, tvOSCryptex], { lag: Infinity });
  const result = await deleteRuntimes({ simctl, ...time, deadline: 30_000 });
  assert.equal(result.ok, false);
  assert.ok(time.now() <= 30_000, `it ended at ${time.now()} ms`);
  assert.ok(result.lines.some((line) => line.includes('when the deadline of 30s went')));
});

test("the deletion's record is written when it ended well, and a failure to write it is only a warning", () => {
  const written = [];
  const at = new Date('2026-12-01T10:08:51.000Z');
  assert.deepEqual(recordDeletion({ ok: true }, { file: '/run/runtimes.json', write: (file, text) => written.push([file, text]), now: () => at }), []);
  assert.deepEqual(written, [['/run/runtimes.json', '{"settledAt":"2026-12-01T10:08:51.000Z"}\n']]);

  const failed = recordDeletion({ ok: true }, {
    file: '/run/runtimes.json',
    write: () => {
      throw new Error('EACCES: permission denied');
    },
  });
  assert.deepEqual(failed, ["::warning::Couldn't write the deletion's record (/run/runtimes.json): EACCES: permission denied. The gate runs as before."]);

  let wrote = false;
  const notOk = recordDeletion({ ok: false }, { write: () => (wrote = true) });
  assert.equal(wrote, false);
  assert.match(notOk[0], /^::warning::The runner's other simulator runtimes weren't all deleted/);
});

// The lines as `log show --style compact --info` gives them, from the sighting's simdiskimaged.log (run 46064638346).
const log = [
  '2026-11-27 20:44:05.138 I  simdiskimaged[412:1a2b] Unmounting /Library/Developer/CoreSimulator/Volumes/watchOS_24R362, attempt=2, force=true',
  '2026-11-27 20:51:13.100 I  simdiskimaged[412:1a2b] Unmounting /Library/Developer/CoreSimulator/Volumes/tvOS_24J360, attempt=0, force=false',
  '2026-11-27 20:51:17.150 I  simdiskimaged[412:1a2b] Unmounting /Library/Developer/CoreSimulator/Volumes/tvOS_24J360, attempt=2, force=true',
  '2026-11-27 20:51:17.200 I  simdiskimaged[412:1a2b] Starting minimal (600.0s interval) scan and mount (on <private>)',
].join('\n');

test('the force unmounts are read from simdiskimaged\'s log, and split at the deletion', () => {
  const unmounts = forceUnmounts(log);
  assert.deepEqual(
    unmounts.map(({ time, volume }) => [time, volume]),
    [
      ['2026-11-27 20:44:05.138', '/Library/Developer/CoreSimulator/Volumes/watchOS_24R362'],
      ['2026-11-27 20:51:17.150', '/Library/Developer/CoreSimulator/Volumes/tvOS_24J360'],
    ],
  );
  const lines = unmountLines(unmounts, 'deleted', () => '2026-11-27 20:50:00.000');
  assert.equal(lines[0], '  simdiskimaged unmounted 1 runtime volumes by force before the runtimes were deleted (2026-11-27 20:50:00.000), and 1 after it.');
  assert.match(lines[1], /^ {4}after: .*tvOS_24J360, attempt=2, force=true$/);
  assert.match(unmountLines(unmounts, null)[0], /weren't all deleted.* 2 force unmounts:$/);
});

test("a time reads as `log show` prints it, in the Mac's time zone", () => {
  const date = new Date(2026, 10, 27, 20, 51, 17, 150);
  assert.equal(localTime(date.toISOString()), '2026-11-27 20:51:17.150');
});

// The runtimes go before the boot, so that no volume of another runtime is mounted beside the gate's simulator.
test('each journeys job in CI deletes the other runtimes before its boot, and reads the force unmounts after the gate', () => {
  const ci = readFileSync(new URL('../../.github/workflows/ci.yml', import.meta.url), 'utf8');
  const start = ci.indexOf('\n  gate-journeys:\n');
  const steps = ci
    .slice(start, ci.indexOf('\n  gate-result:\n', start))
    .split(/\n {6}- /)
    .slice(1);
  const index = (pattern) => steps.findIndex((step) => pattern.test(step));
  const runtimes = index(/run: node scripts\/gate\/runtimes\.mjs\n/);
  const boot = index(/run: node scripts\/gate\/boot\.mjs/);
  const gate = index(/run: node scripts\/gate\/main\.mjs/);
  const unmounts = index(/run: node scripts\/gate\/runtimes\.mjs --unmounts/);
  assert.ok(runtimes >= 0 && runtimes < boot, 'the runtimes go before the boot');
  assert.ok(unmounts > gate, 'the force unmounts are read after the gate');
  assert.match(steps[unmounts], /\n\s+if: always\(\)\n/, 'they are read when the gate failed too');
  // Neither step can fail the job or skip the gate: the deletion is a help, and the unmounts a diagnostic.
  for (const step of [runtimes, unmounts]) assert.match(steps[step], /\n\s+continue-on-error: true\n/, `${steps[step].split('\n')[0]} can't fail the job`);
});
