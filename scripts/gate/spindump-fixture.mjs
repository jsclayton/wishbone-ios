// The text of the spindumps that XCTest attaches to a test whose UI query timed out, for the gate's own tests. Each
// is cut down from a real one, from a Gate run on CI, to the lines that the gate reads and a few around them: the
// header, the app's process, and its main thread, with fewer frames in each stack.

/** The header of a spindump of the app, with `duration` and, when given, `sampled` in seconds. */
function header({ duration, sampled, identifier = 'com.codemonkeylabs.wishbone', pid }) {
  return [
    'Date/Time:        2026-11-29 20:31:48.155 +0000',
    'End time:         2026-11-29 20:31:53.144 +0000',
    'OS Version:       macOS 27.0.1 (Build 26A434)',
    'Incident Identifier: EF71A856-FED9-4B0D-B49C-80A61E275F81',
    '',
    'Data Source:      Stackshots',
    'Reason:           Requested by testmanagerd [8548] - XCTest Diagnostics',
    '',
    'Command:          Wishbone',
    `Identifier:       ${identifier}`,
    'Beta Identifier:  9BA1843A-4FBE-5A78-88B2-DE5FEEF3D90F',
    'Parent:           launchd_sim [6633]',
    `PID:              ${pid}`,
    '',
    `Duration:         ${duration}s`,
    ...(sampled === undefined ? [] : [`Duration Sampled: ${sampled}s (event starts 0.01s before samples, event ends 2.00s after samples)`]),
    'Steps:            254 (10ms sampling interval)',
    '',
    'Hardware model:   VirtualMac2,1',
    'Active cpus:      3',
    '',
    '--------------------------------------------------',
    'Timeline format: stacks are sorted chronologically',
    '--------------------------------------------------',
    '',
  ];
}

/** The frames that every thread of the app starts with, down to the run loop. */
const mainStart = [
  '  {count}  start + 6688 (dyld + 204416) [0x100d5de80] {range}',
  '    {count}  start_sim + 20 (dyld + 66516) [0x100ae03d4] {range}',
  '      {count}  __debug_main_executable_dylib_entry_point + 12 (Wishbone.debug.dylib + 69456) [0x103b54f50] {range}',
  '        {count}  static WishboneApp.$main() + 40 (Wishbone.debug.dylib + 61628) [0x103b530bc] {range}',
  '          {count}  ??? [0x1c01df4d4] {range}',
];

const fill = (lines, count, range) => lines.map((line) => line.replaceAll('{count}', String(count)).replaceAll('{range}', range));

/**
 * The sign-in journey's spindump on CI on 2026-11-29 (run 46304125655 attempt 1, journeys-1): the runner's VM
 * stalled. The whole runner has a gap of 2,307 ms with no samples, and the app's main thread is in XCTest's query,
 * blocked in the kernel on a log write, or waits in its run loop, with 0.048 s of CPU.
 */
export const stalledSpindump = [
  ...header({ duration: '4.99', pid: 38360 }),
  '',
  'Process:          Wishbone [38360]',
  'Identifier:       com.codemonkeylabs.wishbone',
  'Footprint:        54.55 MB',
  'Num samples:      254 (1-254)',
  'CPU Time:         0.064s',
  '',
  '  Thread 0x18c77    DispatchQueue "com.apple.main-thread"(1)    254 samples (1-254)    priority 47 (base 47)    cpu time 0.048s    last ran 0.086s ago',
  '  <process frontmost, thread QoS user interactive (requested user interactive), process unclamped>',
  ...fill(mainStart, 254, '1-254'),
  '            51   ??? [0x1c01e4b20] 1-51',
  '              50   __XCTPerformOnMainRunLoop_block_invoke + 368 (XCTAutomationSupport + 160644) [0x102323384] 1-50',
  '                50   -[XCTElementQuery _firstMatchingSnapshotForInput:transformers:relatedElements:noMatchesMessage:error:] + 764 (XCTAutomationSupport + 46392) [0x102307538] 1-50',
  '                  50   -[XCTAccessibilityFramework attributesForElement:attributes:error:] + 232 (XCTAutomationSupport + 28312) [0x102302e98] 1-50',
  '                    50   writev + 8 (libsystem_kernel.dylib + 17916) [0x100e9c5fc] 1-50',
  '                     *50   lck_mtx_sleep + 212 (kernel.release.vmapple + 522584) [0xfffffe0009f2b958] 1-50',
  '              1    __XCTPerformOnMainRunLoop_block_invoke + 376 (XCTAutomationSupport + 160652) [0x10232338c] 51',
  '                1    getMapId + 0 (libRPAC.dylib + 577060) [0x1e2f8ce24] 51',
  '            3    ??? [0x1c01e4b20] 52-54',
  '              3    ??? [0x1c01e5198] 52-54',
  '               *3    ??? (kernel.release.vmapple + 26028) [0xfffffe0009eb25ac] 52-54',
  '            3    ??? [0x1c01e4674] 55-57',
  '              3    mach_msg + 20 (libsystem_kernel.dylib + 3804) [0x100e98edc] 55-57',
  '                3    mach_msg2_trap + 8 (libsystem_kernel.dylib + 2908) [0x100e98b5c] 55-57',
  '                 *3    ??? (kernel.release.vmapple + 232404) [0xfffffe0009ee4bd4] 55-57',
  '            3    ??? [0x1c01e4b20] 58-60',
  '              3    _platform_strlen + 4 (libsystem_platform.dylib + 2596) [0x100f30a24] 58-60',
  '  <process dropped importance donation from InputUI [6950]>',
  '            193  ??? [0x1c01e4674] 61-253',
  '              193  mach_msg + 20 (libsystem_kernel.dylib + 3804) [0x100e98edc] 61-253',
  '                193  mach_msg2_trap + 8 (libsystem_kernel.dylib + 2908) [0x100e98b5c] 61-253',
  '                 *193  ??? (kernel.release.vmapple + 232404) [0xfffffe0009ee4bd4] 61-253',
  '  <2307ms gap with no samples>',
  '            1    ??? [0x1c01e4b20] 254',
  '              1    __XCTPerformOnMainRunLoop_block_invoke + 368 (XCTAutomationSupport + 160644) [0x102323384] 254',
  '                1    -[XCTElementQuery _firstMatchingSnapshotForInput:transformers:relatedElements:noMatchesMessage:error:] + 1092 (XCTAutomationSupport + 46720) [0x102307684] 254',
  '                  1    writev + 8 (libsystem_kernel.dylib + 17916) [0x100e9c5fc] 254',
  '',
  '  Thread 0x18e88    DispatchQueue "AXBinaryMonitorQueue"(89)    254 samples (1-254)    priority 4 (base 4)    last ran 4.019s ago',
  '  254  ??? [0x1c01e4674] 1-254',
  '    254  mach_msg2_trap + 8 (libsystem_kernel.dylib + 2908) [0x100e98b5c] 1-254',
  '  <2307ms gap with no samples>',
  '',
  'Process:          SpringBoard [6702]',
  'Num samples:      254 (1-254)',
  '',
  '  Thread 0x5901    DispatchQueue "com.apple.main-thread"(1)    254 samples (1-254)    priority 47 (base 47)    cpu time 3.097s',
  '  254  start + 6688 (dyld + 204416) [0x104861e80] 1-254',
  '    254  SBSystemAppMain + 4848 (SpringBoard + 40656) [0x106c99ed0] 1-254',
  '',
].join('\n');

/**
 * The add item journey's spindump on CI on 2026-11-29 (run 46304127883 attempt 1, journeys-4): the app hung. Only
 * 2.97 s of the 4.98 s have samples, but the app's main thread has 2.212 s of CPU, at work in SwiftUI's and UIKit's
 * frames, which the spindump has without their symbols, with the add form's body in some samples.
 */
export const busySpindump = [
  ...header({ duration: '4.98', sampled: '2.97', pid: 9825 }),
  '',
  'Process:          Wishbone [9825]',
  'Identifier:       com.codemonkeylabs.wishbone',
  'Footprint:        712.88 MB',
  'Num samples:      245 (1-245)',
  'CPU Time:         2.236s',
  '',
  '  Thread 0x8519    DispatchQueue "com.apple.main-thread"(1)    245 samples (1-245)    priority 47 (base 47)    cpu time 2.212s',
  '  <process frontmost, thread QoS user interactive (requested user interactive), process unclamped>',
  ...fill(mainStart, 245, '1-245'),
  '            245  ??? [0x1c01e4520] 1-245',
  '              245  ??? [0x1c39a348c] 1-245',
  '                4    ??? [0x1c4dba280] 1-4',
  '                  4    ??? [0x1c79bd26c] 1-4',
  '                236  ??? [0x1c4faac08] 5-240',
  '                  3    AddFormScreen.body.getter + 584 (Wishbone.debug.dylib + 6733416) [0x105dbbe68] 17-190',
  '                    3    PriceField.body.getter + 448 (Wishbone.debug.dylib + 10499240) [0x1061b8aa8] 17-190',
  '                  233  ??? [0x1c7377928] 5-240',
  '  <103ms gap with no samples>',
  '                5    ??? [0x1c718d01c] 241-245',
  '',
].join('\n');

/**
 * The sign-in journey's spindump, with the main thread's 193 waits moved under the app's own code: the app is
 * blocked in a synchronous call to the Keychain, which doesn't answer. It has the stall's gap and little CPU, as a
 * stall has, but the app isn't idle. This one is made up, from the real one: no sighting has had it yet.
 */
export const blockedSpindump = stalledSpindump.replace(
  [
    '            193  ??? [0x1c01e4674] 61-253',
    '              193  mach_msg + 20 (libsystem_kernel.dylib + 3804) [0x100e98edc] 61-253',
    '                193  mach_msg2_trap + 8 (libsystem_kernel.dylib + 2908) [0x100e98b5c] 61-253',
    '                 *193  ??? (kernel.release.vmapple + 232404) [0xfffffe0009ee4bd4] 61-253',
  ].join('\n'),
  [
    '            193  ??? [0x1c01e4520] 61-253',
    '              193  SessionModel.restore() + 212 (Wishbone.debug.dylib + 3439312) [0x103e8a1d0] 61-253',
    '                193  SecItemCopyMatching + 300 (Security + 412300) [0x1c9a0b0cc] 61-253',
    '                  193  mach_msg + 20 (libsystem_kernel.dylib + 3804) [0x100e98edc] 61-253',
    '                    193  mach_msg2_trap + 8 (libsystem_kernel.dylib + 2908) [0x100e98b5c] 61-253',
    '                     *193  ??? (kernel.release.vmapple + 232404) [0xfffffe0009ee4bd4] 61-253',
  ].join('\n'),
);
