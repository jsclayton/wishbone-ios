import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { crashReport } from './crash-report-fixture.mjs';
import { eventStream, xctestLog } from './event-stream-fixture.mjs';
import { duration, readFloor, runGate, usedOfLimit } from './gate.mjs';
import { partNames, shards } from './parts.mjs';
import { checkEventStream } from './reading.mjs';
import { gateSteps } from './steps.mjs';

/** A gate in a folder of its own, with what it wrote. */
function gateIn(t) {
  const root = mkdtempSync(path.join(tmpdir(), 'wishbone-gate-test-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const written = [];
  const options = {
    root,
    runDirectory: path.join(root, 'run'),
    slotDirectory: path.join(root, 'slot'),
    timesFile: path.join(root, 'times.jsonl'),
    floor: { package: 0, hosted: 0, ui: 0 },
    out: { write: (text) => written.push(text) },
  };
  return { root, options, lines: () => written.join('').split('\n').filter(Boolean) };
}

// A step that is not about its limit gets one far past its work, so a busy machine doesn't stop it.
const noLimitMs = 60 * 60_000;

const passes = (name, more = {}) => ({ name, command: ['true'], limitMs: noLimitMs, ...more });

/** A step that runs "tests": it writes the event stream that Swift Testing would, and the gate reads it. */
// With `xctest`, the step also writes the lines of an XCTest run (see `xctestLog`) to its output, as `swift test`
// does, and the gate reads them from the step's log.
function testStep(root, tests, { name = 'package', countName = 'package', allowedSkips, exit = 0, ended = true, xctest } = {}) {
  const fixture = path.join(root, `${name}-fixture.jsonl`);
  writeFileSync(fixture, eventStream(tests, { ended }));
  const terminal = path.join(root, `${name}-fixture.log`);
  writeFileSync(terminal, xctest === undefined ? '' : xctestLog(xctest));
  const events = path.join(root, 'run', `${name}-events.jsonl`);
  return {
    name,
    command: ['sh', '-c', `cp "${fixture}" "${events}"; cat "${terminal}"; exit ${exit}`],
    limitMs: noLimitMs,
    counts: [countName],
    check: ({ exit, logPath }) => checkEventStream(events, { exit, countName, allowedSkips, xctestLog: xctest === undefined ? undefined : logPath }),
  };
}

const twoPassing = { 'Tests.Suite/a()/S.swift:1:2': 'pass', 'Tests.Suite/b()/S.swift:2:2': 'pass' };

test('a gate that passes ends with its counts, its time, and the steps it skipped', async (t) => {
  const { root, options, lines } = gateIn(t);
  const steps = [
    passes('lint'),
    { name: 'server', skip: 'not yet' },
    testStep(root, twoPassing),
    passes('build', { slot: true }),
    { name: 'simulator', skip: 'not yet', slot: true, counts: ['hosted', 'ui'] },
  ];
  const result = await runGate({ ...options, steps, floor: { package: 2, hosted: 0, ui: 0 } });
  assert.equal(result.ok, true);
  assert.match(result.line, /^GATE PASS package=2 hosted=0 ui=0 · \d+s · skipped: server, simulator$/);
  assert.equal(lines().at(-1), result.line, 'the result is the last line');
  assert.ok(lines().includes('── step 2 of 5: server · skipped: not yet'));
});

test('a gate with no skipped step names none', async (t) => {
  const { root, options } = gateIn(t);
  const result = await runGate({ ...options, steps: [passes('lint'), testStep(root, twoPassing)] });
  assert.match(result.line, /^GATE PASS package=2 hosted=0 ui=0 · \d+s$/);
});

test('a failing test gives GATE FAIL, with the step and the name of the test', async (t) => {
  const { root, options, lines } = gateIn(t);
  const tests = { ...twoPassing, 'Tests.Suite/adds()/S.swift:3:2': 'fail' };
  const later = path.join(root, 'later-ran');
  const steps = [passes('lint'), testStep(root, tests, { exit: 1 }), { name: 'build', command: ['touch', later], limitMs: noLimitMs }];
  const result = await runGate({ ...options, steps });
  assert.equal(result.ok, false);
  assert.equal(result.line, 'GATE FAIL step 2 (package): 1 failed: Tests.Suite/adds()');
  assert.equal(lines().at(-1), result.line);
  assert.equal(existsSync(later), false, 'the first failure stops the gate');
});

test('a step that fails with nothing to read gives its exit code and its log', async (t) => {
  const { options } = gateIn(t);
  const result = await runGate({ ...options, steps: [{ name: 'lint', command: ['sh', '-c', 'echo bad; exit 7'], limitMs: noLimitMs }] });
  assert.equal(result.line, 'GATE FAIL step 1 (lint): exit 7 (log: run/1-lint.log)');
  assert.equal(readFileSync(path.join(options.runDirectory, '1-lint.log'), 'utf8'), 'bad\n');
});

test('a test run that failed to build gives its exit code', async (t) => {
  const { options } = gateIn(t);
  const events = path.join(options.runDirectory, 'none.jsonl');
  const step = { name: 'package', command: ['false'], limitMs: noLimitMs, check: ({ exit }) => checkEventStream(events, { exit, countName: 'package' }) };
  const result = await runGate({ ...options, steps: [step] });
  assert.equal(result.line, 'GATE FAIL step 1 (package): exit 1 (log: run/1-package.log)');
});

test("a step whose test process crashed keeps the crash report, and the failure line says where it crashed", async (t) => {
  const { root, options, lines } = gateIn(t);
  const reports = path.join(root, 'DiagnosticReports');
  mkdirSync(reports);
  const fixture = path.join(root, 'crash.ips');
  writeFileSync(fixture, crashReport());
  // The step's test process crashes, and macOS writes its report, as `swift test` and ReportCrash do.
  const name = 'swiftpm-testing-helper-2026-11-23-074005.ips';
  const step = {
    name: 'package',
    command: ['sh', '-c', `echo "exited with unexpected signal code 6"; cp "${fixture}" "${path.join(reports, name)}"; exit 1`],
    limitMs: noLimitMs,
    crashes: (report) => report.process === 'swiftpm-testing-helper',
  };
  const result = await runGate({ ...options, steps: [step], crashReports: { directory: reports, waitMs: 0 } });
  assert.equal(
    result.line,
    'GATE FAIL step 1 (package): exit 1 (log: run/1-package.log)' +
      ' · swiftpm-testing-helper crashed (SIGABRT) at NetworkConditioner.Core.forward(_:) (NetworkConditioner.swift:520)' +
      ' ← NetworkConditioner.Core.serve(_:) (NetworkConditioner.swift:475)' +
      ` ← closure #2 in NetworkConditioner.Core.accept(_:) (NetworkConditioner.swift:438) (report: run/${name})`,
  );
  assert.equal(lines().at(-1), result.line);
  assert.equal(readFileSync(path.join(options.runDirectory, name), 'utf8'), crashReport());
});

test('a step that passes keeps no crash report, and a crash report that no step claims is not kept', async (t) => {
  const { root, options } = gateIn(t);
  const reports = path.join(root, 'DiagnosticReports');
  mkdirSync(reports);
  const fixture = path.join(root, 'crash.ips');
  writeFileSync(fixture, crashReport());
  const crashing = (name, exit, more = {}) => ({
    name,
    command: ['sh', '-c', `cp "${fixture}" "${path.join(reports, `${name}.ips`)}"; exit ${exit}`],
    limitMs: noLimitMs,
    ...more,
  });
  const passed = await runGate({ ...options, steps: [crashing('package', 0, { crashes: () => true })], crashReports: { directory: reports, waitMs: 0 } });
  assert.equal(passed.ok, true);
  // A step with no `crashes` claims no report.
  const failing = crashing('lint', 3);
  const failed = await runGate({ ...options, steps: [failing], crashReports: { directory: reports, waitMs: 0 } });
  assert.equal(failed.line, 'GATE FAIL step 1 (lint): exit 3 (log: run/1-lint.log)');
  assert.deepEqual(readdirSync(options.runDirectory).filter((file) => file.endsWith('.ips')), []);
});

test('a test run that passes with no summary fails', async (t) => {
  const { root, options } = gateIn(t);
  const result = await runGate({ ...options, steps: [testStep(root, twoPassing, { ended: false })] });
  assert.equal(result.line, 'GATE FAIL step 1 (package): the test run has no summary');
});

test('a count below the floor fails', async (t) => {
  const { root, options } = gateIn(t);
  const result = await runGate({ ...options, steps: [testStep(root, twoPassing)], floor: { package: 3, hosted: 0, ui: 0 } });
  assert.equal(result.line, 'GATE FAIL step 1 (package): package=2 is below the floor of 3');
});

test('a skipped step fails when the floor expects its tests', async (t) => {
  const { options } = gateIn(t);
  const steps = [passes('lint'), { name: 'simulator', skip: 'not yet', counts: ['hosted', 'ui'] }];
  const result = await runGate({ ...options, steps, floor: { package: 0, hosted: 4, ui: 1 } });
  assert.equal(result.line, 'GATE FAIL step 2 (simulator): hosted=0 is below the floor of 4, ui=0 is below the floor of 1');
});

test('a count above the floor passes, with a note to raise the floor', async (t) => {
  const { root, options, lines } = gateIn(t);
  const result = await runGate({ ...options, steps: [testStep(root, twoPassing)], floor: { package: 1, hosted: 0, ui: 0 }, floorFile: 'floor.json' });
  assert.equal(result.ok, true);
  assert.ok(lines().includes('note: package=2 is above the floor of 1. Raise the floor in floor.json.'));
  assert.equal(lines().at(-1), result.line);
});

test('a bundle with 0 tests fails', async (t) => {
  const { root, options } = gateIn(t);
  const result = await runGate({ ...options, steps: [testStep(root, {}, { name: 'simulator', countName: 'hosted' })] });
  assert.equal(result.line, 'GATE FAIL step 1 (simulator): 0 tests ran');
});

test('a skip that is not on the named list fails, and one that is on it passes', async (t) => {
  const { root, options } = gateIn(t);
  const tests = { ...twoPassing, 'Tests.Suite/off()/S.swift:3:2': 'skip' };
  const unnamed = await runGate({ ...options, steps: [testStep(root, tests)] });
  assert.equal(unnamed.line, 'GATE FAIL step 1 (package): 1 skipped, and not on the named list: Tests.Suite/off()');
  const named = await runGate({ ...options, steps: [testStep(root, tests, { allowedSkips: ['Tests.Suite/off()'] })] });
  assert.match(named.line, /^GATE PASS package=3 /);
});

test('a test that cancels itself fails like a skip, and gives no reason to raise the floor', async (t) => {
  const { root, options, lines } = gateIn(t);
  const tests = { ...twoPassing, 'Tests.Suite/cancels()/S.swift:3:2': 'cancel' };
  const result = await runGate({ ...options, steps: [testStep(root, tests)], floor: { package: 2, hosted: 0, ui: 0 } });
  assert.equal(result.line, 'GATE FAIL step 1 (package): 1 skipped, and not on the named list: Tests.Suite/cancels()');
  assert.equal(lines().some((line) => line.startsWith('note:')), false);
});

test('an XCTest test is counted with the Swift Testing tests', async (t) => {
  const { root, options } = gateIn(t);
  const step = testStep(root, twoPassing, { xctest: { 'Tests.OldTests/testA': 'pass', 'Tests.OldTests/testB': 'pass' } });
  const result = await runGate({ ...options, steps: [step], floor: { package: 4, hosted: 0, ui: 0 } });
  assert.match(result.line, /^GATE PASS package=4 /);
});

test('an XCTest test that throws XCTSkip fails unless it is on the named list', async (t) => {
  const { root, options } = gateIn(t);
  const xctest = { 'Tests.OldTests/testA': 'pass', 'Tests.OldTests/testOff': 'skip' };
  const unnamed = await runGate({ ...options, steps: [testStep(root, twoPassing, { xctest })] });
  assert.equal(unnamed.line, 'GATE FAIL step 1 (package): 1 skipped, and not on the named list: Tests.OldTests/testOff()');
  const named = await runGate({ ...options, steps: [testStep(root, twoPassing, { xctest, allowedSkips: ['Tests.OldTests/testOff()'] })] });
  assert.match(named.line, /^GATE PASS package=4 /);
});

test('a failing XCTest test fails, by name', async (t) => {
  const { root, options } = gateIn(t);
  const step = testStep(root, twoPassing, { exit: 1, xctest: { 'Tests.OldTests/testA': 'pass', 'Tests.OldTests/testB': 'fail' } });
  const result = await runGate({ ...options, steps: [step] });
  assert.equal(result.line, 'GATE FAIL step 1 (package): 1 failed: Tests.OldTests/testB()');
});

test('an XCTest test with a known issue fails, by name', async (t) => {
  const { root, options } = gateIn(t);
  const step = testStep(root, twoPassing, { xctest: { 'Tests.OldTests/testA': 'pass', 'Tests.OldTests/testKnown': 'known' } });
  const result = await runGate({ ...options, steps: [step] });
  assert.equal(result.line, 'GATE FAIL step 1 (package): 1 with a known issue: Tests.OldTests/testKnown()');
});

test('a step past its limit fails the gate, and the next step does not run', async (t) => {
  const { root, options } = gateIn(t);
  const later = path.join(root, 'later-ran');
  const steps = [
    { name: 'package', command: ['sh', '-c', 'sleep 60 & wait'], limitMs: 1_000 },
    { name: 'build', command: ['touch', later], limitMs: noLimitMs },
  ];
  const result = await runGate({ ...options, steps });
  assert.equal(result.line, 'GATE FAIL step 1 (package): stopped at its limit of 1s (log: run/1-package.log)');
  assert.equal(existsSync(later), false);
});

test('two gates at once take turns at the slot', async (t) => {
  const { root, options } = gateIn(t);
  const turns = path.join(root, 'turns');
  const go = path.join(root, 'go');
  // Each gate's slot step writes when it starts and when it ends. Each gate has its own run folder, as two
  // checkouts have, and both share the slot's folder. A slot step ends only when the other gate says that it
  // waits for the slot, so the second gate always comes while the first holds it, however busy the machine is.
  // If the slot let both in, neither would wait, and both steps would stop at their limit.
  const out = { write: (text) => text.includes('waiting for the gate slot') && writeFileSync(go, '') };
  const gate = (name) =>
    runGate({
      ...options,
      out,
      runDirectory: path.join(root, `run-${name}`),
      timesFile: path.join(root, `times-${name}.jsonl`),
      steps: [
        passes('lint'),
        {
          name: 'build',
          slot: true,
          limitMs: noLimitMs,
          command: ['sh', '-c', `echo "${name} starts" >> "${turns}"; while [ ! -e "${go}" ]; do sleep 0.05; done; echo "${name} ends" >> "${turns}"`],
        },
      ],
    });
  const results = await Promise.all([gate('one'), gate('two')]);
  assert.deepEqual(results.map((result) => result.ok), [true, true]);
  const order = readFileSync(turns, 'utf8').trim().split('\n');
  const first = order[0].split(' ')[0];
  const second = first === 'one' ? 'two' : 'one';
  assert.deepEqual(order, [`${first} starts`, `${first} ends`, `${second} starts`, `${second} ends`]);
  const waited = ['one', 'two'].map((name) => JSON.parse(readFileSync(path.join(root, `times-${name}.jsonl`), 'utf8')).waitedMs);
  // A gate says that it waits only after 500 ms of waiting.
  assert.ok(Math.max(...waited) >= 400, `one gate waited for the other (${waited} ms)`);
});

test('a step in the slot is told that the gate holds it, and a step outside it is not', async (t) => {
  const { root, options } = gateIn(t);
  const seen = path.join(root, 'seen');
  const say = (name) => ['sh', '-c', `echo "${name}=\${WISHBONE_GATE_SLOT_HELD:-unset}" >> "${seen}"`];
  const result = await runGate({ ...options, steps: [{ name: 'lint', command: say('lint'), limitMs: noLimitMs }, { name: 'build', slot: true, command: say('build'), limitMs: noLimitMs }] });
  assert.equal(result.ok, true);
  assert.deepEqual(readFileSync(seen, 'utf8').trim().split('\n'), ['lint=unset', 'build=1']);
});

test('an interrupt stops the gate at the step that runs', async (t) => {
  const { options } = gateIn(t);
  const interrupt = new AbortController();
  setTimeout(() => interrupt.abort(), 300);
  const result = await runGate({ ...options, signal: interrupt.signal, steps: [{ name: 'build', command: ['sleep', '60'], limitMs: noLimitMs }] });
  assert.equal(result.line, 'GATE FAIL step 1 (build): interrupted');
});

test('a step that passes says its time against its limit, so a step near its limit shows before it fails', async (t) => {
  const { root, options, lines } = gateIn(t);
  const result = await runGate({ ...options, steps: [passes('lint', { limitMs: 10 * 60_000 }), testStep(root, twoPassing)] });
  assert.equal(result.ok, true);
  assert.ok(
    lines().some((line) => /^── lint passed in \d+s, \d+% of its limit of 10m00s$/.test(line)),
    `no line gives lint's time against its limit in:\n${lines().join('\n')}`,
  );
  assert.ok(lines().some((line) => /^── package passed in \d+s, \d+% of its limit of 60m00s$/.test(line)));
});

test("a step's share of its limit is a whole percent, rounded down, so 99.9% is never 100%", () => {
  assert.equal(usedOfLimit(366_000, 600_000), '6m06s, 61% of its limit of 10m00s');
  assert.equal(usedOfLimit(599_400, 600_000), '9m59s, 99% of its limit of 10m00s');
  assert.equal(usedOfLimit(0, 300_000), '0s, 0% of its limit of 5m00s');
});

test('each run adds a line of step times to the log', async (t) => {
  const { root, options } = gateIn(t);
  await runGate({ ...options, steps: [passes('lint'), testStep(root, twoPassing)] });
  await runGate({ ...options, steps: [{ name: 'lint', command: ['false'], limitMs: noLimitMs }] });
  const records = readFileSync(options.timesFile, 'utf8').trim().split('\n').map((line) => JSON.parse(line));
  assert.deepEqual(records.map((record) => record.result), ['pass', 'fail']);
  assert.deepEqual(Object.keys(records[0].steps), ['lint', 'package']);
  assert.deepEqual(records[0].limits, { lint: noLimitMs, package: noLimitMs }, "the log has each step's limit beside its time");
  assert.deepEqual(records[0].counts, { package: 2, hosted: 0, ui: 0 });
  assert.ok(Number.isInteger(records[0].totalMs) && !Number.isNaN(Date.parse(records[0].at)));
});

test('a gate over its budget passes, with a warning', async (t) => {
  const { options, lines } = gateIn(t);
  const result = await runGate({ ...options, budgetMs: 100, steps: [{ name: 'lint', command: ['sleep', '0.6'], limitMs: noLimitMs }] });
  assert.equal(result.ok, true);
  assert.ok(lines().some((line) => /^warning: the gate took \d+s, over its budget of 0s$/.test(line)));
  assert.equal(lines().at(-1), result.line);
});

test('the run folder holds only the last run', async (t) => {
  const { options } = gateIn(t);
  await runGate({ ...options, steps: [passes('lint'), passes('old')] });
  await runGate({ ...options, steps: [passes('lint')] });
  assert.equal(existsSync(path.join(options.runDirectory, '2-old.log')), false);
});

test('the floor file holds a whole number for each tier, and nothing else', (t) => {
  const { root } = gateIn(t);
  const file = path.join(root, 'floor.json');
  const read = (content) => {
    writeFileSync(file, content);
    return readFloor(file);
  };
  assert.deepEqual(read('{"package": 34, "hosted": 0, "ui": 0}'), { package: 34, hosted: 0, ui: 0 });
  assert.throws(() => read('{"package": 34, "hosted": 0}'), /must hold a whole number for each of package, hosted, ui/);
  assert.throws(() => read('{"package": 34, "hosted": 0, "ui": 0, "more": 1}'), /nothing else/);
  assert.throws(() => read('{"package": "34", "hosted": 0, "ui": 0}'), /whole number/);
  assert.throws(() => read('{"package": -1, "hosted": 0, "ui": 0}'), /whole number/);
  assert.throws(() => read('not json'), /can't read the floor file/);
  assert.throws(() => readFloor(path.join(root, 'missing.json')), /can't read the floor file/);
});

test('a time reads as minutes and seconds', () => {
  assert.equal(duration(42_000), '42s');
  assert.equal(duration(72_000), '1m12s');
  assert.equal(duration(242_400), '4m02s');
  assert.equal(duration(600_000), '10m00s');
});

test("a step's `after` runs however the step ends: it passes, it fails, or it is stopped at its limit", async (t) => {
  for (const [command, limitMs, expected] of [
    [['true'], noLimitMs, /^GATE PASS/],
    [['false'], noLimitMs, /^GATE FAIL step 1 \(simulator\): exit 1/],
    [['sleep', '60'], 200, /^GATE FAIL step 1 \(simulator\): stopped at its limit/],
  ]) {
    const { options } = gateIn(t);
    let ran = 0;
    const steps = [{ name: 'simulator', command, limitMs, after: () => (ran += 1) }, passes('later')];
    const result = await runGate({ ...options, steps });
    assert.match(result.line, expected);
    assert.equal(ran, 1, `after ${command.join(' ')}`);
  }
});

test("a step whose limit grew is held to the grown limit, and its line says what the time is for", async (t) => {
  const minute = 60_000;
  const grow = { when: (line) => line === 'it runs again.', byMs: 30 * minute, what: 'a run again' };
  const { options, lines } = gateIn(t);
  const passed = await runGate({ ...options, steps: [{ name: 'simulator', command: ['echo', 'it runs again.'], limitMs: 40 * minute, grow }] });
  assert.equal(passed.ok, true);
  assert.ok(
    lines().some((line) => /^── simulator passed in \S+, 0% of its limit of 70m00s \(40m00s, and 30m00s more for a run again\)$/.test(line)),
    lines().join('\n'),
  );
  const timesFile = readFileSync(options.timesFile, 'utf8').trim().split('\n').map((line) => JSON.parse(line));
  assert.equal(timesFile.at(-1).limits.simulator, 70 * minute, 'the run records the grown limit');

  const quiet = gateIn(t);
  const kept = await runGate({ ...quiet.options, steps: [{ name: 'simulator', command: ['echo', 'it runs.'], limitMs: 40 * minute, grow }] });
  assert.equal(kept.ok, true);
  assert.ok(quiet.lines().some((line) => /^── simulator passed in \S+, 0% of its limit of 40m00s$/.test(line)), quiet.lines().join('\n'));

  const stopped = gateIn(t);
  const small = { ...grow, byMs: 200 };
  const failed = await runGate({ ...stopped.options, steps: [{ name: 'simulator', command: ['sh', '-c', 'echo it runs again.; sleep 60'], limitMs: 200, grow: small }] });
  assert.match(failed.line, /^GATE FAIL step 1 \(simulator\): stopped at its limit of \S+ \(\S+, and \S+ more for a run again\) \(log: /);
});

test("a step's `after` doesn't run for a step that is skipped", async (t) => {
  const { options } = gateIn(t);
  let ran = 0;
  const result = await runGate({ ...options, steps: [{ name: 'simulator', skip: 'not yet', after: () => (ran += 1) }] });
  assert.equal(result.ok, true);
  assert.equal(ran, 0);
});

// Each Gate job of the CI workflow runs one part of the gate (parts.mjs), and its limit must be above the sum of its
// part's step limits and of the limits of the job's own steps that have one (the runtimes' deletion and the read of
// the force unmounts, in the journeys jobs), with 10 minutes on top for the job's setup and the steps with no limit
// of their own. Then the gate stops a hung step and says which it was, before the runner cancels the job.
test("each Gate job's limit in CI is above the sum of its part's step limits and its own steps' limits, with room for the job's setup", () => {
  const ci = readFileSync(new URL('../../.github/workflows/ci.yml', import.meta.url), 'utf8');
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
  const jobLimits = (job) => {
    const start = ci.indexOf(`\n  ${job}:\n`);
    assert.ok(start >= 0, `the workflow has the job ${job}`);
    const end = ci.slice(start + 1).search(/\n {2}[a-z][\w-]*:\n/);
    const body = end === -1 ? ci.slice(start) : ci.slice(start, start + 1 + end);
    const minutes = Number(/^ {4}timeout-minutes: (\d+)$/m.exec(body)[1]);
    const steps = [...body.matchAll(/^ {8}timeout-minutes: (\d+)$/gm)].reduce((total, match) => total + Number(match[1]), 0);
    return { minutes, steps };
  };
  const jobs = { build: 'gate-build', ...Object.fromEntries(shards.map((shard) => [shard.name, 'gate-journeys'])) };
  assert.deepEqual(Object.keys(jobs), partNames, 'each part has its job');
  assert.ok(jobLimits('gate-journeys').steps >= 7, "the journeys job's own steps' limits are counted");
  for (const part of partNames) {
    // A limit that can grow counts at its largest.
    const sum = gateSteps({ root, runDirectory: '/run', part }).reduce((total, step) => total + (step.limitMs + (step.grow?.byMs ?? 0)) / 60_000, 0);
    const { minutes, steps } = jobLimits(jobs[part]);
    assert.ok(minutes >= sum + steps + 10, `${jobs[part]}'s ${minutes} minutes are not 10 above the ${sum} of the part ${part} and the ${steps} of the job's own steps`);
  }
  // Each limit is in whole minutes, so the sums above are whole too.
  for (const step of gateSteps({ root, runDirectory: '/run' })) assert.equal(step.limitMs % 60_000, 0, `${step.name}'s limit is in whole minutes`);
  for (const part of partNames) {
    for (const step of gateSteps({ root, runDirectory: '/run', part })) {
      assert.equal(step.limitMs % 60_000, 0, `${step.name}'s limit is in whole minutes`);
      assert.equal((step.grow?.byMs ?? 0) % 60_000, 0, `${step.name}'s growth is in whole minutes`);
    }
  }
});

// Swift Testing starts every test of a process at once, unless a width caps it. A test's time limit counts only
// its own run, not the wait for a place in the width. So with no cap, each test's limit counts the whole
// process's work, and a slow runner fails the tests that end last (issue #129).
// A simulator's first boot uses the whole runner: beside it, the build's download took minutes and was once
// cancelled (run 46007974356), where it takes seconds alone. So each journeys job boots after every download.
test("each journeys job in CI starts its simulator's boot after it has the build and the caches", () => {
  const ci = readFileSync(new URL('../../.github/workflows/ci.yml', import.meta.url), 'utf8');
  const start = ci.indexOf('\n  gate-journeys:\n');
  assert.ok(start >= 0, 'the workflow has the job gate-journeys');
  const end = ci.indexOf('\n  gate-result:\n', start);
  const steps = ci
    .slice(start, end === -1 ? undefined : end)
    .split(/\n {6}- /)
    .slice(1);
  const boot = steps.findIndex((step) => step.includes('run: node scripts/gate/boot.mjs'));
  const gate = steps.findIndex((step) => step.includes('run: node scripts/gate/main.mjs'));
  assert.ok(boot >= 0, 'the job starts the boot');
  assert.equal(gate, boot + 1, 'the boot starts just before the gate');
  const fetches = steps
    .map((step, index) => ({ step, index }))
    .filter(({ step }) => /uses: actions\/(download-artifact|cache)|tar -xf|mise-action/.test(step));
  assert.ok(fetches.length >= 3, 'the job gets its tools, the build, and a cache');
  for (const { step, index } of fetches) {
    assert.ok(index < boot, `the boot starts before this step:\n${step.split('\n')[0]}`);
  }
});

test('the package tests run at most 8 at a time, so that a time limit counts one test, not the whole run', () => {
  const main = readFileSync(new URL('./steps.mjs', import.meta.url), 'utf8');
  const justfile = readFileSync(new URL('../../justfile', import.meta.url), 'utf8');
  assert.match(main, /name: 'package',\n\s+command: \['just', 'test',/, 'the package step runs `just test`');
  const recipe = /^test \*args: server\n((?:    .*\n)+)/m.exec(justfile);
  assert.ok(recipe, 'the justfile has the test recipe');
  assert.match(recipe[1], /^    swift test --package-path WishboneKit --experimental-maximum-parallelization-width 8 "\$@"$/m);
});

// The package step's time is the tests' own, so that its limit measures the tests, and the build has a limit of
// its own (issue #199). `--skip-build` runs what the step before built, and fails when it built nothing.
test('the package tests are built in the step before the package step, which runs them without a build', () => {
  const main = readFileSync(new URL('./steps.mjs', import.meta.url), 'utf8');
  const justfile = readFileSync(new URL('../../justfile', import.meta.url), 'utf8');
  const names = [...main.matchAll(/^\s+name: '([a-z-]+)',$/gm)].map((match) => match[1]);
  assert.deepEqual(names, ['lint', 'server', 'package-build', 'package', 'build', 'simulator']);
  assert.match(main, /name: 'package-build',\n\s+command: \['just', 'build-package'\],/);
  assert.match(main, /name: 'package',\n\s+command: \['just', 'test', '--skip-build',/);
  const recipe = /^build-package:\n((?:    .*\n)+)/m.exec(justfile);
  assert.ok(recipe, 'the justfile has the build-package recipe');
  assert.match(recipe[1], /^    swift build --package-path WishboneKit --build-tests$/m);
});
