# Development

## Prerequisites

- A Mac with the Xcode version that the project pins: Xcode 27.2, with Swift 6.4.
- [mise](https://mise.jdx.dev), activated in your shell. `mise.toml` pins Node, pnpm, just, Go, actionlint, and shellcheck.
- Go builds the Wishbone server that the tests run against. You don't need to clone the server: the tests fetch and build it themselves.

## First run

```bash
mise trust
mise install
pnpm install     # installs the git hooks (lefthook and commitlint), and the String Catalog's merge driver
```

Then open `Wishbone.xcodeproj` in Xcode, pick a simulator, and run. A simulator build needs no signing team.

To use the app, you need a Wishbone server and a login link. The quickest way is a server on your Mac: follow the server's [development guide](https://github.com/jsclayton/wishbone/blob/main/docs/development.md), make the first user, then make a login link and paste it into the app. The app accepts a plain-HTTP address such as `http://localhost:8080`.

## Signing and build settings

Every target takes its build settings from `Config/Shared.xcconfig`, which is in git. Its last line is `#include? "Local.xcconfig"`, so `Config/Local.xcconfig` overrides it. Git ignores `Config/Local.xcconfig`.

| Setting | In `Shared.xcconfig` | What it does |
|---|---|---|
| `DEVELOPMENT_TEAM` | The maintainer's team | The team that signs the app |
| `WISHBONE_BUNDLE_PREFIX` | `com.codemonkeylabs.wishbone` | Every identifier comes from it (see below) |
| `CODE_SIGN_STYLE` | `Automatic` | |
| `WISHBONE_SENTRY_DSN` | Empty | Where diagnostics go. Empty means that diagnostics never start |
| `WISHBONE_SENTRY_ENVIRONMENT` | `local` | The environment tag of diagnostics. A release build sets `testflight` or `appstore` |
| `WISHBONE_SOURCE_URL` | This repo | The "Source code" row in Settings |
| `WISHBONE_PRIVACY_URL` | This repo's `PRIVACY.md` on GitHub | The privacy policy link on the Share diagnostics screen |
| `WISHBONE_OPERATOR_DOCS_URL` | The server's `docs/operations.md` on GitHub | The "Running Wishbone" link in the For the admin footer of Settings. Empty means no link |
| `WISHBONE_SUPPORT_URL` | The maintainer's Buy Me a Coffee page | The support row in Settings. Empty means no row. The sign-out journey needs it set: it checks the row |
| `WISHBONE_APP_STORE_URL` | Empty | The app's App Store page, which Update Wishbone opens. Empty means a search of the App Store for the app |
| `CURRENT_PROJECT_VERSION` | `1` | Local builds are build 1, so diagnostics can tell them from release builds |

The identifiers that come from `WISHBONE_BUNDLE_PREFIX`:

| What | Identifier |
|---|---|
| The app | `$(WISHBONE_BUNDLE_PREFIX)` |
| The share extension | `$(WISHBONE_BUNDLE_PREFIX).share` |
| The widget extension | `$(WISHBONE_BUNDLE_PREFIX).widget` |
| The app group | `group.$(WISHBONE_BUNDLE_PREFIX)` |
| The Keychain access group | `$(AppIdentifierPrefix)$(WISHBONE_BUNDLE_PREFIX)` |

The settings reach the code through `Info.plist` keys, such as `WishboneSentryDSN = $(WISHBONE_SENTRY_DSN)`.

### Build for your own device

The maintainer's team has registered every identifier under `com.codemonkeylabs.wishbone`, so another team can't sign with them. To run the app on your own iPhone or iPad:

1. Create `Config/Local.xcconfig`.
2. Put your team and your own prefix in it:

   ```xcconfig
   DEVELOPMENT_TEAM = ABCDE12345
   WISHBONE_BUNDLE_PREFIX = com.example.wishbone
   ```

3. Build and run on your device.

Don't set `WISHBONE_SENTRY_DSN`: keep it empty, so your build sends no diagnostics. With a DSN, a Debug build still sends nothing unless it is launched with the argument `-WishboneSendDiagnostics`. To give a build to other people, also read [`TRADEMARKS.md`](../TRADEMARKS.md).

An xcconfig file treats `//` as the start of a comment. To write a URL in one, split the slashes: `https:/$()/example.com`.

## Recipes

`just --list` shows every recipe. The main ones:

| Recipe | What it does |
|---|---|
| `just gate` | Every check that a pull request must pass, in order (see [The gate](#the-gate)) |
| `just build` | Builds the app, both extensions and the test bundles for the simulator, with zero warnings. Then it adds new strings to the String Catalog, and makes the Acknowledgements (see [What the build writes](#what-the-build-writes)) |
| `just server` | Fetches and builds the pinned Wishbone server that the tests run against, or reuses the built one |
| `just test` | The package tests on macOS, with `swift test`. It runs `just server` first |
| `just simulator` | The hosted tests and the journeys, on the gate's own simulator, in the gate slot (see [The simulator tier](#the-simulator-tier)). It runs `just server` first |
| `just lint` | `swift-format lint --strict`, actionlint and shellcheck, the docs check, and the tests of the gate's own scripts |
| `just fmt` | Formats the Swift files with swift-format |
| `just cloud-build` | Starts a TestFlight or App Store build in Xcode Cloud (see [Releases](#releases)) |

To run one package test:

```bash
swift test --package-path WishboneKit --filter TestName
```

## Repo layout

```
Wishbone/           The app target
ShareExtension/     The share extension
WidgetExtension/    The widget extension: the countdown widget and the Add item control
HostedTests/        The hosted test bundle: the tests that need iOS, inside the app
JourneyTests/       The journeys: XCUITests of the whole app
WishboneKit/        The local Swift package: the modules (see architecture.md) and their tests
Config/             Shared.xcconfig, and your own Local.xcconfig
AppStore/           The App Store listing, as files
scripts/            The scripts that the recipes run
ci_scripts/         The scripts that Xcode Cloud runs (see Releases)
docs/               The spec, the ADRs, and the guides
```

[`architecture.md`](architecture.md) says what each module holds and where each rule lives.

## Formatting and lint

- swift-format comes with Xcode. `.swift-format` holds its settings: 2-space indents, 120 columns, ordered imports, `///` doc comments, trailing commas in multi-line collections, and at most one blank line.
- `just fmt` formats in place. `just lint` reports and changes nothing.
- The pre-commit hook runs `swift-format lint --strict` on the staged Swift files. It reports, and never rewrites them.
- There is no SwiftLint. A rule that swift-format can't hold is a fitness test (see [Fitness tests](architecture.md#fitness-tests)).

## What the build writes

`just build` writes two things that are in git. The gate fails when its build changed either one, so commit them with the change that caused it.

- **The String Catalog.** The build adds each new string from the code to `Localizable.xcstrings` in `WishboneUI` (see [The String Catalog](#the-string-catalog)).
- **The Acknowledgements.** The build writes the name and the full license text of each package that the app ships to `Acknowledgements.json` in `WishboneUI`'s resources. It reads each text from the package that the build fetched, at the commit in `Package.resolved`. So a pull request that moves a pin shows the pin's license in its diff, and the texts never go out of date.

### The String Catalog

The catalog is one JSON file, and `xcstringstool` keeps its keys in order. So two branches that each add a string at the same place in that order conflict as text, though their keys don't. Git merges the catalog with a merge driver instead, key by key:

- `.gitattributes` names the driver for each `.xcstrings` file. `scripts/xcstrings-merge.mjs` is the driver, and `scripts/xcstrings.mjs` merges and writes the file.
- `pnpm install` registers the driver in the clone's git config, and so does each `just build`. All worktrees of a clone share it. To see it: `git config merge.xcstrings.driver`.
- The driver takes every key from both sides. Where one side added, removed or changed a key, that change stays. Where the two sides changed different parts of one key, both stay. It writes the file in the order and the format that `xcstringstool` writes, so a merge never reorders a key, and the next build doesn't change the file.
- Where both sides changed one value in different ways, such as the comment of one key, git reports a conflict. The file then has our side, and the driver names each value. Fix those by hand.
- A rebase, `git merge-tree`, and every other merge in your clone run the driver. **GitHub doesn't**: it shows a conflict in the catalog that your clone doesn't have. To clear it, rebase on `origin/main` (`git fetch origin && git rebase origin/main`). The catalog merges by itself, and you don't need to build to put your strings back.

## Tests and the gate

### What to test, and where

- **The session model is the one seam for behavior.** A test calls its public actions (sign in, add, move, mark bought, sync, sign out), and checks what it publishes: the rows that screens read, the reminders that it hands to the notification center, and the widget's file.
- **A test waits for what it reads.** A pull writes each thing when its answer arrives, and the session publishes each write as a change of its own, a moment after the write. So a sync, and a sign-in, can end before the session publishes the last write, and a wait for one write returns before the writes after it show. A test that reads published rows after a sync waits, with `until`, for those rows, or for the whole copy to be in step with the instance. Seen on CI on 2026-11-22: a test waited for Home's data and read a list (run 45004682219 attempt 4), and another waited for the primary list and read another list (run 45028988078 attempt 3).
- The API is on the far side, at the network edge, so the client's encoding and decoding are tested too.
- Pure parts with their own interface, such as the reminder plan and the shift rule, are tested directly.
- Don't test the API client on its own (beyond the contract test), private helpers, or screens.
- Where a test goes:
  - A test that needs only the package goes in the package, and runs under `swift test` on macOS, with a database in memory and the injected clock.
  - A test that needs iOS goes in the hosted test bundle: the session keychain item and its access group, the widget's file in the shared container, and `WishboneUI` pieces with logic, such as the person palette and the words for each error code. The bundle runs inside the app, and reaches the package's modules through the app. It links none of them itself, because a second copy would give the process two of each class.
  - A test of the whole app is a journey (see below).
- There is one test target for each module, and one for the fitness tests.

### A real server

- The session model's tests run against a real Wishbone server, built from a pinned commit (see [ADR 0007](adr/0007-the-tests-run-against-a-real-wishbone-server-built-from-a-pinned-commit.md)).
- One file holds the pinned commit, beside the copy of the server's OpenAPI document and the app's minimum server version. All three change together, in one commit. The file's name starts with `server-pin`: CI finds it by that name.
  - `WishboneKit/Server/server-pin.json` is the pin: the server's release tag, and that tag's commit.
  - `WishboneKit/Server/openapi.json` is the copy.
  - `minimumServerVersion` in `WishboneAPI` is the minimum server version.
- A script fetches the pinned commit over HTTPS, builds it with `-tags e2e`, and stamps its version. An unstamped build reports `dev`, which the app's version check can't read. The check passes such a version, so a test of the check against it would hold nothing. Go's version comes from that commit's `go.mod`, through mise. The built server is reused until the pin moves.
  - `just server` runs the script. `just test` and the gate run it first.
  - The fetch fails if the tag is no longer at the pin's commit.
  - The script uses none of your git settings, so the fetch never needs an SSH key.
- A test that needs the server fails, never skips, when Go or the server is missing. A test that you run with `swift test`, or in Xcode, needs `just server` first.
- The contract test holds the three together: the copy is the document that the pinned server serves, and the pinned server reports the minimum server version.

To move the pin:

1. Put the new release tag and its commit in the pin file.
2. Run `just server-openapi`. It builds the server, and takes the copy again.
3. Set `minimumServerVersion`, and the number in [the spec](spec.md#the-minimum-server-version) and in the README.
4. Commit all of it together.

### Servers in parallel

- Each test process shares one server, because each test seeds its own family. A test that needs its own instance (an empty one, sign-in from setup, an LLM fixture, a low rate limit) starts a private server.
- A test that checks which requests a sync makes, or that compares the whole local copy with the instance, starts a private server too. On the shared one, a row for the whole instance that another test makes is one more thing for a sync to fetch.
- Every test server gets a free port, and a fresh data folder under the run's own temporary root. Nothing is fixed, so two checkouts and CI never collide.
- Every test server runs with `TZ=UTC`, `WISHBONE_LISTEN_ADDRESS=127.0.0.1` so that it is not on the local network, a high `WISHBONE_RATE_LIMIT_REDEEM`, `WISHBONE_E2E_HOOKS=true`, and `WISHBONE_EXTRACT_ALLOW_PRIVATE=true`.
- The package tests run in parallel, at most 8 at a time in each test process. The simulator tests run one at a time.
- A test's time limit counts only its own run, not its wait for one of the 8 places. Without the cap, Swift Testing starts every test of a process at once, so each test's limit counted the work of the whole process, and the tests that ended last failed on a slow runner. Seen on 2026-11-22 on CI (run 44998092929 attempt 1): the 190 session tests started together, a test whose own run takes 0.4 s ended after 42 s, and the five that ended last went past their 60 seconds, at 61 to 69 s. With 8 at a time, a test's own run took a median of 0.5 s and at most 11 s on the maintainer's Mac under a load of 186 (the test of a copy that can't be written, which waits out the database's 5-second busy timeout twice), and the session tests took 31 s in all. The cap is `--experimental-maximum-parallelization-width 8` in `just test`, so a plain `swift test` has no cap.
- `TestHTTP` and the conditioner send each request to a test server on a new connection that no other request used. The test server resets a connection that has carried no request for 10 seconds, so a request that a client puts on an idle pooled connection at that moment is lost: `URLSession` sends a `GET` again, but fails a `POST`, `PATCH`, `PUT` or `DELETE` with `networkConnectionLost`. Each of these requests connects to `127.0.0.1`, not `localhost`, so it doesn't look the name up each time, and sends `Connection: close`, so the server closes first and no client port waits in `TIME_WAIT`.
- At most 16 requests of `TestHTTP` are on their way at once, in each test process. A new connection waits in the server's listen queue until the server accepts it, and macOS caps that queue at 128 (`kern.ipc.somaxconn`). It resets one more connection, and `URLSession` fails the request with `networkConnectionLost` at once, a `GET` too. A test server on a busy machine accepts late, and a test can make 200 users at once for a group of more than one page. The conditioner's forwards take no slot, so a request that the harness sends through the conditioner never waits for its own forward.

### Temporary folders: ScratchDirectory

- `ScratchDirectory` in `TestSupport` is the one place where a test names a temporary folder. A fitness test bans `temporaryDirectory`, `NSTemporaryDirectory(`, and `mkdtemp(` in every other Swift file of the three targets, the package, the hosted tests, and the journeys.
- The hosted bundle links no `TestSupport`, so `ScratchDirectory` is not there. A hosted test makes a folder under `URL.cachesDirectory` with a UUID in its name, and removes it in a `defer`, as `HostedTests/SessionKeychainTests.swift` does. The fitness test doesn't ban `cachesDirectory`.
- Each test process has one root. A folder is removed when its last holder goes, and the root is removed when the process exits. At the next start, the roots of dead processes are removed.
- Each server's data folder is under that root, with its process ID beside it. A server stops when its holder goes, and when its test process exits. The sweep at start-up stops a server whose test process is dead before it removes the root, so a crashed run cleans up too.
- The built server and its source live in the checkout's build folder, under `build/server/`, one for each pin. Moving the pin deletes the old one.

### What a real server can't do: the network conditioner

- Use the real server wherever it can do the job: a 401 (revoke the session), a 403 `user_deactivated`, a 422 `store_blocked`, `found: false`, the LLM through a fixture endpoint, the hourly 429, and a late refusal.
- For the rest, the network conditioner in `TestSupport` passes every request through to the real server, unless a test tells it otherwise. A test can make it:
  - drop everything (offline)
  - hold a matching request until the test releases it (an answer in flight that races a pull)
  - answer a matching route with a canned response (a 5xx, a 410 `api_version_removed`, or a `/health` below the minimum version)
  - lose the connection of the next requests on a route, with no answer and before they reach the server, as a server or a proxy does to a kept connection that it has just closed (`loseConnection`). `URLSession` reports it as `networkConnectionLost`.
  - serve HTTPS with a self-signed certificate that no device trusts (`tls: .untrustedCertificate`). The conditioner makes the certificate with `openssl`, so this works only on macOS, in the package tests.
- The conditioner is a small HTTP server on your Mac, in front of the test server. A test gives the conditioner's address to the code under test as its instance address, so the code needs no seam of its own.
- The conditioner listens at `127.0.0.1` exactly, on a port that the kernel picks, and its address is `http://127.0.0.1:<port>`. A listener at every address isn't safe: the kernel can give it a port that another process listens on at `127.0.0.1` only, and that process then gets every connection to `127.0.0.1` at the port. A socket at the exact address always gets them, so the conditioner is that socket.
- A journey can use the conditioner too. It runs in the journey's runner, in the simulator, and the app signs in through it with `rerouted(_:)` on the login link. It takes a connection only on the loopback interface. It doesn't use `acceptLocalOnly`: in the simulator, that refuses every connection after the client connected, and `URLSession` reports `networkConnectionLost`.
- A hold is at the answer by default: the request reaches the server at once, and the answer waits. A hold at the request keeps the request from the server until the release. A test waits for the hold to catch a request, never for a length of time.
- A request that a drop cuts off before it reached the server never reaches it, also after the network is back.
- What the conditioner is not:
  - A drop closes the connection with no answer. `URLSession` reports a `URLError` such as `networkConnectionLost` or `cannotConnectToHost`, never `notConnectedToInternet`. The client's rule for an unreachable instance must not depend on one code.
  - Every answer has `Connection: close`.
  - Response headers with one name come back joined into one header, and an answer has no `Content-Encoding`.

### Fixtures: the standard family

- The fixture builder in `TestSupport` seeds only through the API, as the admin. The admin makes the users and a login link for each. What only a user can do, such as making a list or claiming an item, the builder does through that user's own session.
- One call seeds the **standard family**: a parent with an active child and a deactivated child (with lists, a list shared with another recipient, a pending invitation, and a given gift), the admin, a user seen only through the admin's access, nested groups, a shared occasion on groups and one marked Everyone, and a blocked store.
- Names are unique for each test, and come back as typed handles. Each person can sign in as their own bearer session.
- Some rows are for the whole instance: an occasion marked Everyone, a blocked store, and every user for the admin. On the shared server, a test sees those rows of other tests too. A test that compares a whole collection picks out its own rows, or starts a private server.
- Small builder calls add anything special. A test that needs less seeds less. Reveal goes through the server's test hook.
- There is no checked-in database, and no snapshot of server state.

### The simulator tier

- The simulator tests run one at a time, on the gate's own simulator: the hosted test bundle, then a few XCUITest journeys against a real test server. `just simulator` runs them. The simulator is named "Wishbone gate". The first run makes it, and each run shuts it down at its end.
- A journey starts the test server itself, from inside the simulator, as a package test does on your Mac.
- A journey launches with a login link passed in as if pasted: the link is in the launch environment, and the app signs in with it through the same call as the paste button. A journey can also ask the app to start signed out, because a simulator keeps the session keychain's item between runs. Each journey launches on the US App Store storefront, because StoreKit gives the simulator's storefront late, or not at all, and Settings' Support Wishbone rows would then come and go from one run to the next. A journey can also make the timer sync every few seconds, in place of every 60, to see a sync while a screen shows. Only a Debug build reads these four variables.
- The journeys are: sign in (and sign in again as a user with no confirmed profile, through the profile gate, and sign in to a server of the journey's own that it then stops, for the line "Can't reach {address}" and the unreachable view), sign in through the network conditioner with the first sync refused, for "Couldn't load your lists from {address}" and Try again, add an item, claim and mark bought as a giver, drop a gift as a giver (from a Giving row's swipe action, and from the gift's page, which closes back to Giving), move an item between lists, keep a list page's Sort open while the app syncs, drag items (to a new place in their list, onto another list's row in the sidebar, onto rows that refuse them, and from another window to a point on a list's page), use the keyboard's shortcuts, add from the share extension, and sign out. The drag journey does what the window allows: the sidebar's rows in a window with the sidebar, as on an iPad in landscape, and the context menu with the drag in a window with the tab bar, as on the gate's iPhone. The drop from another window needs two windows side by side, which only an iPad simulator with Windowed Apps gives. Turn it on once with `xcrun simctl spawn <device> defaults write com.apple.springboard enhancedWindowingEnabled -bool YES`, then shut the simulator down and boot it again. The journey tiles the windows with SpringBoard's window controls, and puts them back at its end. Where the system shows no window controls, as on an iPhone, it says so and leaves that part out.
- XCTest presses keys as a hardware keyboard does (`typeKey`), but its Escape never reaches the app on the simulator, as a press or as a key command. So the hosted tests hold Escape, and the keyboard journey closes Settings with Done.
- Journeys check that things work, not how they look. **There are no snapshot comparisons.** Each journey attaches screenshots as evidence for a person to look at, never as pass or fail.
- Journeys never swipe or drag, except the reorder journey's drag of a handle, the drag journey, and one swipe action. Every other action goes through its button or menu item, which proves that the route exists. A journey scrolls only to bring a row on the screen, as the audit does at the largest text size.

### Accessibility checks

- Each screen that a run's journeys reach is audited with `performAccessibilityAudit` in four settings, once in that run: the default, the largest accessibility text size, dark mode, and Increase Contrast. Any issue fails. An exception is allowed one at a time, in code, with a reason.
- XCTest gives each audit about 15 seconds, and a test can't change that. An audit that XCTest stops at that limit runs again from the start, at most twice, 2 seconds after the stop. That is the named flake [an accessibility audit doesn't complete in time on a CI runner](#named-flakes). Each try is a whole audit, and the issues of a try that was stopped are dropped, so a screen passes only when one audit read all of it.
- The key of a screen is its name in `Audit.run`. The first journey in a run that reaches a screen audits it, and a later journey that reaches it again doesn't. So the run's time grows with the number of different screens, not with the number of journeys. Two screens with one name are one screen to the audit, so each screen gets its own name.
- The settings are the simulator's own, as a person sets them in the Settings app. A test can set dark mode from inside the simulator, but not the text size or Increase Contrast. So `just simulator` runs a small settings helper on your Mac, an HTTP server on the loopback, and gives its address to the journeys. On each screen, a journey asks the helper for each setting in turn, and the helper sets it with `simctl`. So a journey runs its actions once, and audits in all four settings. Before it audits a screen, a journey asks the helper whether the screen is new in the run. The run in the four settings has its own helper, so the screens it remembers are that run's.
- Each journey starts in the default settings: before its test runs, it asks the helper for the default. A journey that fails in a setting stops there, and the next journey's app would launch in it. The helper remembers what it set, so after a journey that ended in the default this makes no `simctl` call.
- Between two settings, the simulator goes back to the default, so each change is of one setting. The helper remembers what it set, so each change is one `simctl` call. Each call has a limit of 30 seconds. A call past its limit is hung, which is the named flake [a `simctl ui` call hangs on a CI runner](#named-flakes). After a hang, the helper records what the Mac was doing, waits 5 seconds, and reads the setting back. If the setting has the value, the hung call did its work. If not, the helper runs the call again. It does this while the change has time left: it never starts a call that could end more than 3 minutes after the change started. A call that still hangs then fails, and the helper answers the journey with an error that names the setting, the `simctl` call, and how many times it hung. So a hung `simctl` shows as itself, not as a request that timed out. The helper answers within 3 minutes, and a journey waits longer than that. The helper changes one setting at a time: a request that comes while a change runs waits for it. After the journeys in the four settings, `just simulator` says how many calls the helper made, their time, and how many of them hung, with each hang's record. Then `just simulator` checks the result bundle of that run: it must have the screenshot of each screen in each of the four settings, once, and its screens must be exactly the screens that the helper said were new. So a screenshot whose name the check can't read, or a setting's label in `Audit.swift` that differs from the gate's, fails, and doesn't pass as a run that audited fewer screens. Every journey reaches at least the signed-out screen, so a run in which the helper audited no screen fails too: the journeys didn't reach the helper. It says how many screens the journeys audited. After each change, the journey waits until the screen differs from what it was before the change, is in the setting's appearance, and two screenshots in a row are the same. The appearance is the screenshot's mean brightness: below 0.25 is dark, above 0.8 is light, and between them is neither, as in the fade from one to the other. Dark mode must be dark, and each other setting light. So the audit never reads a screen that is on its way from one setting to the next, or a screen that a late change of appearance hasn't reached yet. `just simulator` holds the status bar's clock still, so that a still screen gives the same pixels. When no screenshot has shown the change 15 seconds after the helper applied it (each was exactly as before the change, or not in the setting's appearance), the journey sends the change again, at most twice: the helper reads the three options back, then applies the setting before the change and the setting again. That is the named flake [a change of setting doesn't show in the app](#named-flakes). Each send gets 60 seconds to settle. The read and the two changes share the helper's 3 minutes.
- At the largest text size, the journey audits a screen in three parts: first the Dynamic Type check on its own, then every other check but clipped text, on the screen when it is still again, and last the clipped text check on its own. After the change to the largest text size, a screen with a large title was seen with its navigation bar at a height that isn't its own at that size, until the Dynamic Type check, which changes the text size during the audit, made the bar measure itself again. So the other checks read the screen with the bar at its own height. At that size, the Dynamic Type and the clipped text checks each move a list a little, each time that they run, and XCUI can't place an element that moved during the audit. So the checks that don't move the screen run in an audit without them. See [an audit's issue has no element](#named-flakes). The screenshot of the second part has `, after the Dynamic Type check` after the setting, and the third `, the clipped text check`, so neither is one of the screen's four. The audits of a scrolled screen are of Dynamic Type and clipped text only, and come after the three parts. There too, the two checks run apart: each of them can leave a list scrolled far down past its end, with the row gone, so the journey scrolls the row on the screen again between them. After the last scrolled audit, the journey waits for a still screen, and the change back to the default compares with that screen. The journey reads an issue's element after the audit, to see whether an exception allows it. When XCUI can't place the element by then, the issue has no element, and no exception can tell what it was. An audit whose every issue, after the exceptions, has no element runs again from the start, at most twice, 2 seconds after it ends. That is the named flake [an audit's issue has no element](#named-flakes). An issue with no element in each of the three tries fails. An audit with an issue that has an element fails at once, even when it has an issue with no element too, so a retry never hides an issue with an element.
- The Dynamic Type check changes the app's text size itself, during the audit, and measures each text at each size. An audit whose every issue, after the exceptions, is text with its element that the check calls `Dynamic Type font sizes are partially unsupported` runs again from the start, at most twice, 2 seconds after it ends and when the screen is still again. That is the named flake [the Dynamic Type check calls text that scales partially unsupported](#named-flakes). Text that doesn't scale gives the issue in each of the three audits, and fails. An audit with any other issue fails at once, so a retry never hides it.
- Each screenshot that a journey reads goes through `Screenshot.take`. When XCTest doesn't get a screenshot in time, the journey asks again, at most twice, 5 seconds after the time-out. That is the named flake [XCTest doesn't get a screenshot on a CI runner](#named-flakes). A wait for a still screen starts again after a time-out, with no screenshot before it, so the two screenshots in a row that it needs both come after the stall.
- At the largest text size, rows below the fold are not on the screen, so the Dynamic Type check can't measure them. A journey names those rows in `rowsToScrollTo`. In that setting, it scrolls each row on the screen in turn, under the top bar, and audits the screen again with the row on it, for Dynamic Type and clipped text only: a scrolled screen has rows under the top bar, which the system fades, and the audit before the scroll had the other checks. After each drag, it reads the row's place on a still screen, because a list can coast after a drag on a slow runner, and it drags a row that went past the top back down. A row is too tall only when its top is at the top of the content and its bottom is still below the screen. On a scrolled screen, a link inside a line of text that shows in part only, under a bar or off the screen's edge, gives Dynamic Type and clipped text issues with no element, because XCUI doesn't give a link's runs as elements. Those issues are not counted while such a link is on the screen. Every other issue on a scrolled screen counts. The screenshot of each scrolled audit has the row's words after the setting's, and the clipped text check's has `, the clipped text check` after them, so neither is one of the screen's four.
- A journey that you run in Xcode has no helper. It audits once, in the settings that your simulator has. The double-length run has no helper either. With no helper, the journey waits for two screenshots in a row that are the same, in any appearance, before it audits, so the audit never reads a screen that a push or a sheet is still bringing in.
- A second run is in the double-length pseudo-language, in which iOS shows each string of the String Catalog twice. There, the audit finds text that is cut short. A journey finds a control by its words, twice over, so text that is not in the String Catalog fails the journey.
- A unit test checks the accent color and every person color against their backgrounds, in light, dark, and Increase Contrast: 4.5:1 for text, and 3:1 for large text and controls.
- The share extension's view shows inside the app that shared, such as Safari, and an audit of that app doesn't read it: a text of a contrast near 1:1 in the extension passed an audit of Safari, and failed the same audit in the app (2026-11-26). So the add form is audited in the app, and the journey that adds from the share extension audits nothing.
- A test can't show whether VoiceOver and Voice Control make the common tasks possible. A person checks that on a device before each release that claims an accessibility label.

### Strings

- A fitness scan bans `Text(verbatim:)`, `String(format:)`, and text joined into UI strings, outside a short allow list.
- The String Catalog has no stale entry and no key without English.
- Each build adds new strings from the code to the catalog. So the gate fails if the build changed any `.xcstrings` file: build, and commit the catalog.

### The secrecy suite

- One suite, at the session model's seam. Its fixture user is both a recipient (others have claimed items on their lists) and a giver (open gifts with notes and from labels).
- It builds every system surface's payload from the synced copy: the widget's file, the reminders, an item dragged out, and the share extension's target lists.
- An item dragged out to another app is its first store link in the viewer's order and its title (`ItemDragOut`). The suite holds those two fields to an allow list, and holds that they hold no claim state, notes, price, value from the gifts, or the instance's address.
- The drag itself, and its in-app reference, are in `WishboneUI`, which the package's tests on macOS can't build. The hosted `ItemDragTests` hold the reference's fields to an allow list exactly (the item's ID, the instance, the user), and hold that it is visible to the app's own process only. They hold the types that another app is offered to an allow list too: a URL and text, and only the types that each drag has a value for.
- The fields of each payload must **equal an allow list exactly**. A new field fails until someone adds it on purpose.
- A second net: no payload's text holds a value from the fixture's gifts (IDs, notes, from labels, and the names of givers on claims).
- A new system surface joins the suite when it is built.

### The gate

`just gate` runs every check that a pull request must pass. You run it on your Mac before the pull request is ready, and quote its last line in the pull request. A pull request's CI runs only the fast checks (see [CI](#ci)), and the maintainer sets the `gate` status from your result (see [Review and the PR](workflow.md#review-and-the-pr)). Each step has a time limit, and the first failure stops the gate:

1. **Lint:** `swift-format lint --strict`, and the rest of `just lint`.
2. **Server:** builds the pinned test server, or reuses the built one.
3. **Package build:** `just build-package`: the package and its tests, for macOS.
4. **Package:** `just test --skip-build`: the tests that step 3 built, on macOS, in parallel: the contract test, the fitness tests, the session model, the secrecy suite, and the pure units.
5. **Build:** the app, the share extension, the widget, and the test bundles for the simulator, with zero warnings. It is the simulator step's build too. Then the check that the build changed nothing that is in git (see [What the build writes](#what-the-build-writes)).
6. **Simulator:** `just simulator`: the hosted test bundle, then the journeys twice, one at a time, on the gate's own simulator: once with the audit in the four settings, and once in the double-length pseudo-language. It doesn't build: it runs the tests from step 5's `.xctestrun` file. `just simulator` by itself builds first, with the same arguments as `just build`. The result bundles stay inside the checkout, in `build/gate/run/simulator/`, with the log of each run.

The gate reads its own results:

- It counts the tests from Swift Testing's summary for each test target, from XCTest's summary for each test target with an XCTest test, and from each result bundle. XCTest runs before Swift Testing, so only the XCTest part of the log gives the XCTest count.
- The journeys' result bundles hold the same tests, once for each run. So the UI count is the count of one of them, and a bundle that holds other tests than the first fails.
- It fails on any failure or recorded issue, on a bundle with 0 tests, and on a skip that is not on a short named list.
- A known issue is a recorded issue, so it fails too: in Swift Testing (`withKnownIssue`) and in XCTest (`XCTExpectFailure`). The one exception is the named flake "XCTest's record of an app's state lags", in the share extension's journey's activation and at the end of the Claim journey: `allowedKnownIssues` in `scripts/gate/steps.mjs` names each test and the one reason that it gives `XCTExpectFailure`. The gate reads the reason from the result bundle, which has the reason and not the issue's message. A known issue in another test, or with another reason, fails. So does one in a reading with no reasons, from Swift Testing's event stream or XCTest's log.
- An issue recorded with the severity `.warning` (`Issue.record(_:severity:)`) is not a failure, so the gate passes it. Swift Testing leaves a warning out of the event stream that the gate reads.
- A test that cancels itself with `Test.cancel`, or that has a case cancelled, is a skip. So is an XCTest test that throws `XCTSkip`.
- It fails when a count falls below the **floor**: the counts (package, hosted, and UI) in a small file in git, `scripts/gate/floor.json`. A change that adds tests can raise the floor. A commit that lowers it must say why.
- The named list of skips is `allowedSkips` in `scripts/gate/steps.mjs`. Each entry has a comment that says why.
- When the package step or the simulator step fails, the gate keeps the crash reports of its test processes. macOS writes a report to `~/Library/Logs/DiagnosticReports/` when a process crashes, on the Mac or in a simulator. The gate copies each report written since the step started into `build/gate/run/`, so CI's `gate-results` artifact has it. It waits up to 5 seconds for a report that is still to come. The failure line then says where the first process crashed: its name, its signal, and the crashed thread's top frames in the test's own code, for example `GATE FAIL step 4 (package): exit 1 (log: …) · swiftpm-testing-helper crashed (SIGABRT) at NetworkConditioner.Core.forward(_:) (NetworkConditioner.swift:520) ← … (report: build/gate/run/<name>.ips)`. When XCTest's stall handler aborted the process, its crashed thread shows only the abort, so the line names the wait and where the main thread was instead: `JourneyTests-Runner crashed (SIGABRT) in XCTest's stall handler (…): a wait on its main thread, in -[XCAXClient_iOS _loadAccessibility:], passed its time-out, and the main thread was still at <top frame> (<binary>), in <its first frames above the wait>`. Those frames are the test's own when it has some, or else the first ones outside the loader, dispatch and the run loop. A report names a file in the user's folder without its path, so the gate knows a report by its process and its test binary's name (`crashes` in `scripts/gate/main.mjs`). On a shared machine, a crash of the same tests in another checkout at the same time is kept too.
- It ends with one line, for example `GATE PASS package=412 hosted=38 ui=7 · 4m12s`, or `GATE FAIL step 4 (package): 2 failed`, then the names of the failed tests. A pull request quotes that line.
- A gate that passes names each step that it skipped in that line.

What "zero warnings" means in the build step:

- The compiler treats every warning as an error, in the project's targets (`SWIFT_TREAT_WARNINGS_AS_ERRORS` in the project) and in the package's own targets (`treatAllWarnings` in `Package.swift`). So a warning from the compiler fails every build until it is fixed, also in Xcode and under `swift test`. The setting is not on the build's command line, because Xcode builds a remote package such as GRDB with its warnings suppressed, and the two clash.
- The build's log must have no other `warning:` line. These come from what the compiler doesn't own: the linker, the asset catalogs, and the project.
- One line is left out: `Metadata extraction skipped`, from Xcode's App Intents step. It is that step's own log for a target with no App Intents, not a warning about the code.
- Xcode prints a warning from the linker, the asset catalogs, or the project only when it runs that part of the build again. So a build that reuses earlier work can pass where a build from nothing fails. CI always builds from nothing, so CI is the full check. To make the same check locally, run `just clean` before the gate.

Time and load:

- Each step is stopped, with all its child processes, when it passes its time limit. A step past its limit is a hang, not a flake.
- The package build's limit is 8 minutes. On CI, SwiftPM first resolves the packages, and unpacks sentry-cocoa's frameworks from its cache (about 1m10s), then builds (60 to 151 seconds). On 2026-11-23 the two took 1m49s to 3m58s in 13 runs.
- The package step's limit is 12 minutes, for the tests alone. On CI on 2026-11-23, with 394 to 403 tests, they took 2m42s to 5m40s in 12 green runs, and more than 6m18s in one run that the old limit stopped, when the build and the tests shared one step of 10 minutes (run 45187683978 attempt 1). A runner has 3 cores for 8 tests at a time, so the time goes with the runner's speed, and with the tests' CPU. Most of that CPU is the session's own work in a debug build, not the test servers: a private server starts in about 0.2 seconds.
- The lint step's limit is 5 minutes. Most of it is the gate's own tests (`just test-gate`), which take about 10 seconds on a quiet machine, and have taken up to about 140 seconds under a load of 275 to 757.
- A process that a step leaves behind when it ends is stopped too.
- The gate shuts its own simulator down when the simulator step ends, however it ends. The simulator belongs to the system, so stopping the step's processes leaves it running.
- The simulator step's limit is 60 minutes, for the six journeys. On a new CI runner, the simulator's first boot starts hundreds of its own processes, and takes up to about 6 minutes before the first test. That work uses the whole runner, so it can't run beside the other steps. Then the time goes with the screens that the journeys audit: on CI, each screen takes about 1 minute in the four settings, once in the run. The double-length pseudo-language has no helper, so it audits each time that a journey reaches a screen, and pays its 15 seconds or so on each reach. The step's fixed part, its start and the hosted tests, takes about 5m40s to 8 minutes. With both runs, a screen takes about 1m15s, so 19 audited screens take about 32 minutes. The limit also holds a second run of the journeys in the four settings, for the named flake [the app's launch gets no process ID](#named-flakes): with 19 screens that run takes about 17 minutes, and a first try whose launch waits about 3 minutes and then fails late costs nearly as much again. The named flake [a change of setting doesn't show in the app](#named-flakes) sends a change again: about 1m30s when one resend works, and up to about 5 minutes. So the step holds about 19 audited screens with one second run and one resend, and about 40 with neither. Just after that boot, a call that changes a setting can wait minutes, so the calls that put the simulator in the default settings at the step's start have a limit of 5 minutes. The step's other calls at its start, the wait for the boot and the status bar's override, have no limit of their own: the step's limit holds them. When a call at the step's start finds the simulator shut down, the step boots it again, at most twice: the named flake [the gate's simulator shuts down by itself at the step's start](#named-flakes). Each boot again costs a boot and the status bar's override, about 2 to 6 minutes on CI. The step prints a line for each part of the simulator's start, the time that each run's tests took, and each journey's own time, the slowest first, so a slower part shows. On CI, each Gate job's `timeout-minutes` in `ci.yml` stays above the sum of the limits of its part's steps, and a gate test holds it there.
- A gate that is killed, even with `kill -9`, stops its running step. The slot is free only when that step's processes have stopped.
- A step that passes says its time against its limit, for example `── package passed in 6m06s, 61% of its limit of 10m00s`. So a step that comes near its limit shows before it fails. The share is rounded down.
- Each run logs its step times, and each step's limit, to a file that git ignores, `build/gate/times.jsonl`, so a slowdown shows as a trend. The last run's logs are beside it, in `build/gate/run/`.
- **The budget is 5 minutes**, warm, on the maintainer's laptop. A gate over budget passes with a warning. If it stays over, open an issue to fix it. CI starts cold, so the gate gives no warning there.
- The build and simulator steps take a machine-wide slot, so that gates from several checkouts don't overload the machine. A gate waits for its turn, and the wait is not part of its time. The slot's lock folder is `WISHBONE_GATE_SLOT_DIR`, which has a default under your user's cache folder: `~/Library/Caches/wishbone-gate`.
- `just simulator` by itself takes the slot too, so it waits for another checkout's gate, and never breaks it. Under the gate, which holds the slot already, it doesn't take it again: the gate sets `WISHBONE_GATE_SLOT_HELD=1` for each step in the slot.

While you work, run only the suites you touch. Run the full gate once at the end, after your last rebase.

### Rules for writing tests

- Write the test first, and see it fail.
- A test never decides a race by the clock on the wall. Timeouts, the 60-second sync timer, reminder dates, and background refresh run on the injected clock. Every suite has a `.timeLimit`.
- The gate's own tests (`just test-gate`) hold this rule on a busy machine too. A step that is not about its limit gets one far past its work. A test of the limit passes the limit by hand, or gives the step work that lasts far past it. A test waits for what it needs, and gives up only after a long time.
- Red is red. There is no retry, except for a flake named below with its signature.
- Test behavior through public interfaces. Nothing private is opened for a test.

### Named flakes

A flake that the gate retries is named here, with its signature. Each other failure is red.

**A `simctl ui` call hangs on a CI runner.** Signature: in the journeys in the four settings, the line after the run says `` …, and <N> of them hung (the named flake "a `simctl ui` call hangs on a CI runner"). `` When a call hangs until the change has no time left, the journey fails with `simctl ui <device> <option> <value> didn't return within 30s, <N> times in <time>, so the simulator isn't in <setting>`. Seen on 2026-11-21 in four of about thirty CI runs (runs 44908018537 attempt 1, 44909770001 attempt 3, 44912050447 attempt 1, and 44915070644 attempt 1). Each time, it was in the first journey, on any of the three options. The call hung, and the same call run again at once hung too. Then the simulator answered again within about two minutes: the next journey's calls passed. Seen again on 2026-11-26 and 2026-11-27, after the shards began to run side by side. This time the hangs used the whole 3 minutes in four runs: 45893856729 (journeys-3), 45898045293 and 45901661533 (journeys-5), and 45956119178 (journeys-1, `once in 2m53s`), each attempt 1. Runs 45907072555 and 45956119178 each had a hang that the retry rode out.

The cause wasn't found. The helper runs one call at a time, and a journey doesn't audit while a call runs. `simctl ui` and `simctl status_bar` are answered by CoreSimulatorBridge, a daemon inside the simulator. On the maintainer's Mac, a bridge stopped with SIGSTOP gives this signature exactly: every `simctl ui` call, a change or a read, hangs until its limit. But on CI, during a hang, `simctl spawn <device> launchctl …` and `simctl status_bar` hung too (run 45956119178), so there the whole simulator, or the Mac's CoreSimulatorService, stopped answering, and a restart of the bridge from `simctl` can't reach it. The screen recording of run 45901661533's failed journey shows a still screen for the whole hang.

- What the gate does: after each hang, the settings helper records what the Mac was doing, from the Mac alone, with no `simctl` call: the CPU's idle share (`top`), the state and CPU of the simulator's `launchd_sim`, CoreSimulatorBridge and CoreSimulatorService (`ps`), and a sample of CoreSimulatorService for a second. Each of those calls has a hard limit of its own, as each `simctl` call does: at its limit, the call's whole process group is killed, and the helper doesn't wait for its output. Then the helper waits 5 seconds, reads the setting back, and runs the call again, until the change has used its 3 minutes. It doesn't record when the change has less than 25 seconds left. See [Accessibility checks](#accessibility-checks). When a run of the journeys fails only with this flake's error, `just simulator` runs it again, once, as for [the app's launch gets no process ID on a busy machine](#named-flakes): at most one run again for the two flakes together.
- What shows: the line after the journeys in the four settings says how many calls hung, and names this flake. A line for each hang follows: the call, the CPU's idle share, and each of the three processes' pid, `ps` state and CPU, with the top of CoreSimulatorService's stack. The whole record is in `build/gate/run/simulator/hang-<N>.txt`. A run that runs again for this flake says so after its `✗` line, and names each journey that failed. Each run again is a sighting.
- What stays red: a journey that failed in another way beside the hang, a call that failed in another way, and a second run that fails in any way.

**A change of setting doesn't show in the app.** Signature: in the journeys in the four settings, `simctl` applied a change of setting without a hang, and the screen goes on showing exactly what it showed before the change. Seen on 2026-11-21 on CI three times, each time with appearance: in run 44925735621 attempt 5 and run 44964806811 attempt 1, the Gifts screen didn't change to dark mode (`SignInJourney.swift:20` and `:21`: `The screen didn't settle in dark mode within 60.0 seconds.`), and in run 44941327060 attempt 1, the profile gate didn't change back to the default from dark mode (`SignInJourney.swift:33`). The screen recordings of runs 44964806811 and 44941327060 show the app, and the status bar with it, light for the whole 60 seconds after `simctl ui <device> appearance dark` returned, and dark for the whole 60 seconds after `appearance light` returned. Each time, the next journey passed, with a new launch of the app. The screens are a list with no content and a form, which don't move by themselves. So the change reached the simulator's settings or didn't, but not the app's screen. Seen again on 2026-11-22 in run 45004682219 attempt 5, as a change that reached the app late: `Audit.swift:267` in `SignInJourney/testSignIn()`, `Gifts, in Increase Contrast: Contrast failed … (No gifts yet., …)`. The run's screen recording shows Gifts light for about 15 seconds after the change to dark mode, then dark. The change back to the default reached the app about 6 seconds late. The screen in dark mode differed a little from the screenshot in dark mode, so the journey, which then checked only that the screen differed, took it as the default. Increase Contrast was then applied and audited on the screen in dark mode, and the fade to light came during the audit: the contrast check measured grey text on a grey screen. Its screenshot "Gifts, in Increase Contrast" is dark. So the journey now checks the appearance too.

- What the gate does: after 15 seconds in which no screenshot showed the change (each was exactly as before, or not in the setting's appearance), the journey asks the helper to send the change again, by way of the setting before it, at most twice. See [Accessibility checks](#accessibility-checks).
- What shows: after the journeys in the four settings, a line names this flake and how many changes were sent again, then a line for each change with what the simulator read for its three options before it was sent again. So the next sighting says whether the simulator had the setting that the app didn't show.
- What stays red: a screen that doesn't settle after the change was sent again twice, which fails with `The screen didn't settle in <setting> within 60.0 seconds. It showed the screen as it was before the change. The change was sent again twice.` A screen that never showed the change in the setting's appearance, but didn't show exactly the screen before it either, fails with `It never showed the change in <dark or light> appearance.` in place of those words. A screen that showed the change but didn't hold still is not sent again, and fails without those words.

**An accessibility audit doesn't complete in time on a CI runner.** Signature: a journey fails with `Error Domain=com.apple.xcode.xctest.accessibilityAudit Code=-56 "Audit failed to complete in time"`, about 15 seconds after the screenshot of the screen in that setting. Seen on 2026-11-22 on CI in run 45035731171 attempt 3: the audit of Home in the default settings, the first audit after the launch that signs in (`SignInJourney.swift:21`). The screen recording shows Home still for the whole audit. On two other CI runs, that audit and the change of setting after it took 5 and 9 seconds, among the longest of the run, where most screens took 3 to 5. The same runner was slow all through the step: it took 5 minutes to hold the status bar still. The Add screen's audit met the same limit before, from the system keyboard, which the journey now sends away before that audit (see the comment in `SignInJourney.swift`).

- What the gate does: the journey runs the audit again from the start, at most twice, 2 seconds after each stop. See [Accessibility checks](#accessibility-checks).
- What shows: in the run in the four settings, the journey tells the settings helper, and after the run a line names this flake and how many audits ran again, then a line for each with its screen and setting. In the double-length run, which has no helper, the journey's log has the line `The audit of <screen>, in <setting> didn't complete in time. It runs again (<N> of 2).`
- What stays red: an audit that XCTest stops three times in a row, which fails with `The audit of <screen>, in <setting> didn't complete in time, 3 times in a row`. An issue that an audit finds is never retried.

**An audit's issue has no element.** Signature: a journey fails with `<screen>, in <setting>: Contrast failed: Contrast failed for SwiftUI.AccessibilityNode (no element, check contrast)`, or another issue with `no element`. Each issue names the check that gave it. Seen on 2026-11-22 once in a local gate run, and on 2026-11-23 on CI in run 45151826388 attempt 2, `Home, in the largest text size` (`Audit.swift:205`). The run's screenshot shows the Family heading under the tab bar, which the tab bar's exception allows when its element can be read. The audit had given the issue with its element, and for 17 seconds after it, XCUI couldn't find that element on the screen. Seen on 2026-11-25 in four local gate runs, each time in the first audit at the largest text size of Giving, Gifts, and the unreachable view: two issues of the element detection check, `Potentially inaccessible text: … (no element, check element detection)`, that is, text that the check found on the screen and couldn't match to an element. Each audit passed when it ran again.

The sightings of 2026-11-25 most likely come from a navigation bar that is not at its own height. A gate run on 2026-11-25 showed it, with a log of the navigation bar and its title, the segmented control and its segments, and the first eight texts of each screen, before and after its audit at the largest text size. Each screen with a large title, the first time it was audited at the largest size, had its navigation bar at 106 points, a height that isn't its own at that size. The bar's title, the segmented control and the text that the log has below them showed whole, each in its element's frame: for those, the screenshot and the elements agreed. The Dynamic Type check changes the app's text size during the audit, and the bar measured itself again: after each of those audits, the bar was 127 points tall, and everything below it 21 points lower. In one, the bar was still on its way, at 123 points, when the audit ended. Only the three screens of the Gifts tab gave the issue, the screens that have the segmented control under the bar. The audit that ran again, on the bar at 127 points, passed each time. Before that run, an audit with the other checks on their own, without the Dynamic Type check, still gave the issue. Which text the check found, and why the short bar leads to it, isn't known: an issue with no element has no place.

The gate read the app's whole accessibility tree before each audit from 2026-11-25, as the most likely cure then for a tree that wasn't up to date. The read didn't change the bar: it was still 106 points tall after the read, and the issue came in runs with it. The read is gone.

The return of the sighting of 2026-11-23 on 2026-11-26 has another cause, a check that moves the screen during the audit, and the sighting of 2026-11-23 most likely had it too: the same screen, the same heading under the tab bar, and an element that XCUI couldn't find for 17 seconds. That sighting wasn't measured. On 2026-11-26, once the journeys ran in shards, `SignInJourney/testSignIn` audited Home first, after a sign-in, and failed in 3 of 4 CI Gate runs (45893856729, 45901661533, 45907072555) with `Home, in the largest text size: Contrast failed: Contrast failed for SwiftUI.AccessibilityNode (no element, check contrast)`, in each of the three tries. Each run's screenshots show the group's heading starting under the tab bar and going on past the bottom of the screen, which the tab bar's exception allows when its element can be read. They also show Home's list lower after each audit at the largest text size, by the same 3 to 4 points each time, however long the pause between audits. A local gate run on 2026-11-27, with that run's names, on a busy Mac, failed the same way, and its log measured it: each audit at the largest text size moved the list down by 3.67 points, and the heading's element was in the tree, at its new place, after each audit. An audit of each check on its own, on the same screen, showed that only the Dynamic Type and the clipped text checks move the list, each time they run. The contrast check on its own gave the same issue with its element. In one audit with the clipped text check, the list moved during the audit, and the issue had no element in every try, so running it again couldn't help. Why the list moves is not known: it moves past its own top, under a navigation bar whose height doesn't change.

- What the gate does: at the largest text size, the journey runs the Dynamic Type check first, on its own, then the other checks but clipped text, on the screen when it is still again, so the element detection check reads the screen with the bar at its own height, and last the clipped text check, on its own. So no check that moves the screen runs in an audit with the checks whose issues it would lose. See [Accessibility checks](#accessibility-checks). In the first two gate runs with the first part on its own, on 2026-11-25, no audit ran again. When every issue that no exception allows has no element, the journey still runs the audit again from the start, at most twice, 2 seconds after each try. The closure reads each issue's element once, so a lost element costs one read, about 3 seconds, not one for each exception.
- What shows: in the run in the four settings, the journey tells the settings helper, and after the run a line names this flake and how many audits ran again, then a line for each with its screen and setting. The result bundle has a screenshot taken just after each audit with an issue that has no element, named `<screen>, in <setting>, at an issue with no element (try <N>)`. The journey's log, in every run, has the line `The audit of <screen>, in <setting> named an element that was gone from the screen. It runs again (<N> of 2). Its issues: <issues>`, so a retry that then fails in another way, such as a screen that didn't settle, still shows what caused it.
- What stays red: an issue with no element in three audits in a row, which fails with its issues and `The audit named an element that wasn't on the screen 3 times in a row.` The number counts only the audits in a row, up to the last, whose every issue had no element: an audit that ran again for text called partially unsupported in between starts the count again. A last audit with any other issue has no such words. An issue with an element is never a reason to run the audit again, and an audit with one fails at once, so a retry never hides it.

**The Dynamic Type check calls text that scales partially unsupported.** Signature: a journey fails with `<screen>, in <setting>: Dynamic Type font sizes are partially unsupported: …` on text whose font scales, each with its element, and the same screen passes in the attempt before or after. Seen on 2026-11-23 on CI in run 45232630796 attempt 1, `the add form, in the largest text size`: the title and notes fields (two `SwiftUI.UIKitTextField` and two `SwiftUI.VerticalTextView`), on a screen that the journey had waited on until it was still. Seen before that in local runs, on Settings' Support rows, which came in late until the journeys fixed the storefront. Also seen on 2026-11-23 in run 45280072592 attempt 2, on Acknowledgements in the double-length run, which then audited with no wait for a still screen, just after the screen's push. The push was most likely the cause, but no screenshot showed it. The journeys now wait for a still screen there too, which meets the flake either way (see [Accessibility checks](#accessibility-checks)). The check changes the app's text size during the audit. The cause of a still screen's text reading as partially unsupported wasn't found: the run's results had expired before it was looked into.

- What the gate does: when every issue that no exception allows is text, with its element, that the check calls partially unsupported, the journey runs the audit again from the start, at most twice, 2 seconds after each try and when the screen is still. See [Accessibility checks](#accessibility-checks).
- What shows: in the run in the four settings, the journey tells the settings helper, and after the run a line names this flake and how many audits ran again, then a line for each with its screen and setting. The journey's log, in every run, has the line `The audit of <screen>, in <setting> called only text that scales partially unsupported. It runs again (<N> of 2). Its issues: <issues>`, so a retry that then fails in another way, such as a screen that didn't settle, still shows what caused it.
- What stays red: text called partially unsupported in three audits in a row, which fails with its issues and `The audit called the text partially unsupported 3 times in a row.` The number counts only the audits in a row, up to the last, whose every issue was that text, as for an issue with no element. An audit with any other issue, or with an issue that has no element beside one of these, fails at once, so a retry never hides it. Any other words from the Dynamic Type check, such as unsupported with no "partially", are never retried.

**XCTest doesn't get a screenshot on a CI runner.** Signature: a journey fails with `Failed to get screenshot: Timed out while requesting screenshot.` at a line where it asks for a screenshot, about 130 seconds after its last step in the log. Seen on 2026-11-22 on CI in run 45072154826 attempt 1, on `main`: in `SignInJourney/testSignIn()`, on the Add screen, in the wait for the default settings after dark mode (`Audit.swift:445`). The app was idle all through the wait: a spindump of the whole runner, which XCTest took about 40 seconds into it, shows the app's main thread in its run loop, and the runner's processes at little CPU. The same spindump shows macOS's `DumpGPURestart`, started about 33 seconds before: the runner's GPU had restarted, and the simulator draws its screen with that GPU. The screen recording got no frame for 38 seconds, then showed the change to the default, then stopped about 70 seconds before the test's end. The next journey, with a new launch, passed. So the stall is the runner's, not the app's, the keyboard's or the journey's.

- What the gate does: the journey's test case (`JourneyTestCase`) holds back XCTest's time-out while `Screenshot.take` waits for a screenshot, and only then. `Screenshot.take` asks again, at most twice, 5 seconds after each time-out. See [Accessibility checks](#accessibility-checks). Each time-out costs XCTest's own wait, about 130 seconds, so two of them use about 4m30s of the step's limit.
- What shows: in the run in the four settings, the journey tells the settings helper, and after the run a line names this flake and how many screenshots were asked for again, then a line for each with its screen and setting. In the double-length run, which has no helper, the journey's log has the line `XCTest didn't get a screenshot of <screen>, in <setting> in time. It asks again (<N> of 2).`
- What stays red: a screenshot that times out three times in a row, which fails with `XCTest didn't get a screenshot of <screen>, in <setting>, 3 times in a row`. Every other issue that XCTest records while it takes a screenshot, and a time-out anywhere else, is recorded as it is.

**The gate's simulator shuts down by itself at the step's start.** Signature: at the start of the simulator step, after `✓ Booted the gate's simulator` and `✓ Held the simulator's status bar still`, a `simctl` call fails with `Unable to lookup in current state: Shutdown` (CoreSimulator's error 405). Seen on 2026-11-23 on CI in run 45151826388 attempt 1 (PR #187, tooling only): the simulator booted in 56 s, its status bar was held in 1m14s, and then `simctl ui <device> appearance light` failed with `An error was encountered processing the command (domain=com.apple.CoreSimulator.SimError, code=405): Unable to lookup in current state: Shutdown`. Nothing in the gate shuts the simulator down before the step's end. The run's `gate-results` didn't have CoreSimulator's logs, so the cause wasn't found.

- What the gate does: the step boots the simulator again, holds its status bar still again, and puts it in the default settings again, from the start. It does this at most twice. Before each boot again, it keeps the end of CoreSimulator's log (`~/Library/Logs/CoreSimulator/CoreSimulator.log`) and of the simulator's `system.log` in `build/gate/run/simulator/simulator-start-<N>-first.log`. The name ends in `-first.log`, so CI uploads it after a pass too, and the next sighting can say why the simulator shut down.
- What shows: a line that names this flake, says which boot again it is (`1 of 2`), gives the call's error, and says where the logs are. Then the lines of the start again, each with `again`.
- What stays red: a third shutdown at the start, a failure of any other kind at the start, and a shutdown after the start, in the hosted tests or the journeys.

**The app's launch gets no process ID on a busy machine.** Signature: a run of the journeys fails, and each test that failed has only the message `Failed to launch <app> via Xcode: Timed out while launching application via Xcode`, `Application '<bundle ID>' does not have a process ID` or `Failed to get background assertion for target app with pid <pid>`, except a test that Xcode names `<runner> (<pid>) encountered an error`. The three messages come from XCTest's `launch()`, which gave up before the app was ready. In XCUIAutomation's `-[XCUIApplicationImpl _launchWithRequest:]`, `launch()` first asks Xcode (in the gate, `xcodebuild`) to launch the app, and the first message is that request's time-out: the app's process never started. Then `launch()` waits for the app's process, and the second message is that wait's failure: the app's code never ran. After the app's first activation, when the test runner's environment has `LLVM_PROFILE_FILE` (a run with code coverage on), `launch()` asks for a background assertion for the app's process, and the third message is that request's failure. Without it, `launch()` skips the request. Only then does it wait for the app's accessibility and for the app to go idle, so the journey never reached a step on the app's screen. Seen on 2026-11-21 twice on the maintainer's Mac, with a load average of about 534 (the sign-in journey, and then both journeys about 67 s in, at `SignInJourney.swift:37` and `SignOutJourney.swift:36`), and once on CI (run 44925735621 attempt 2: the sign-in journey's `launch()` took about 190 s, then the test runner failed). Seen on 2026-11-23 in a local gate run, with a load average of about 110: two journeys got no process ID, and the claim journey got no background assertion (`ClaimJourney.swift:49`: `Failed to get background assertion for target app with pid 32833: No failure details provided`). Seen on 2026-11-27 on CI in run 45972320145 attempt 1 (journeys-4): the add item journey's first launch, 4.5 s into the test, failed after about 280 s with `Failed to launch <XCUIApplicationImpl: … com.codemonkeylabs.wishbone at …/Wishbone.app> via Xcode: Timed out while launching application via Xcode.` It is filed under this flake, at the step before the other two, on one sighting: the spindump below shows the busy machine of the other sightings. A bug in Xcode's launch path, with no load needed, would give the same picture, with no process of the app. Either way, one run again is the answer, and a second failure stays red. The spindump that XCTest attached at the time-out has no process of the app, only the test runner. `xcodebuild` logged the launch's parameters (`IDELaunchParametersSnapshot`) 3m07s after the request, and in the spindump it was still paging its own code in, under throttled I/O. The runner has 3 CPUs and 7 GB of memory, and the kernel's memory compressor used 2.5 s of CPU in the spindump's 5 s. In the simulator, installd was still at work. The run's other journey passed, and the job's second attempt passed. Part of the cure is a machine under its limit.

- What the gate does: `just simulator` runs that run of the journeys again, once, with a new settings helper. A run that ran again for this flake or for [a `simctl ui` call hangs on a CI runner](#named-flakes) doesn't run a third time. The first run's result bundle and log stay beside the second's, with `-first` at the end of their names. On CI, each Gate job uploads `build/gate/` when its part fails, and also when it passes with a first try kept, so the first try can be read after a pass. The gate reads only the second run, so a second failure of any kind is red. The second run is inside the step's 60 minutes: on CI, with 9 audited screens, the run in the four settings takes about 7m45s and the step about 20 minutes. The limit holds one second run with about 19 audited screens, but a second run of both runs of the journeys may not fit.
- What shows: the run's `✗` line, then a line that names each journey whose launch XCTest gave up on and this flake, and says where the first run is.
- What stays red: a launch that Xcode fails for any other reason than its time-out. A launch that gets its process ID and then crashes has another message. An app that crashes just after its first activation may give the background assertion's message. Then the first run takes it for the flake, and the second run, which crashes again, is red. The test runner's own background assertion, `Failed to get reply to request for background assertion within <time>`, is another failure. The test runner's error with no launch that failed, a journey that failed somewhere else too, and a failed test with no message all stay red.

**A drag to reorder doesn't reach the app on a CI runner.** Signature: `ReorderJourney/testReorder()` drags the last item's handle to the top, and the page then shows the items in the order they had before the drag, while the server still has that order too. Seen on 2026-11-26 on CI in 2 of 5 full release gates: run 45885449080 attempt 2 (journeys-4) and run 45898045293 attempt 1 (journeys-3), each with `ReorderJourney.swift:82`: `The dragged item isn't first on the page.` The second runner was very slow: one query of the app took about 100 seconds before the drag. The synthesized event in each result bundle is as the journey asks: a press of 0.6 seconds at the handle, a drag of about 205 points at about 250 points a second, a hold of 0.6 seconds, and the lift. The screen recordings show the drag land: the item lifts, moves to the top, and the other two move down. It stays at the top for the whole hold. Within 0.1 to 0.2 seconds of the lift, the system puts it back in its old place, and the page shows the old order for the journey's whole 19 seconds of reads.

The cause wasn't found. A page whose data doesn't change keeps the order of a drop, so the snap back means that the system cancelled the drop at the lift, or gave `onMove` a move to the item's own place: the drop never reached the app. A system list's reorder runs as a drag session, whose drop proposals come from the system's drag service, in another process. A lift that comes before the latest proposal is the one way known to give that, and a slow runner makes it more likely, but nothing measured it. On 2026-11-27, at the machine's normal load, a probe journey on the maintainer's Mac couldn't make a drop snap back:

| What the probe did | Drags | Result |
|---|---|---|
| A drag while the runner made the app sync about 18 times, each sync after an item added to another list | 3 | Each landed, on the page and on the server |
| A drag while the runner made the app sync about 18 times, with nothing new to pull | 1 | Landed |
| The app's write of the reorder held back by 0 to 1,500 ms, then 4 and 25 seconds | 15 | Each landed. With no write for 25 seconds, the page kept the order of the drop |
| The write held back 4 and 6 seconds, while 28 and 35 syncs wrote to the copy | 2 | Each landed, and the page kept the order of the drop |
| Holds of 0, 0.05, 0.1, 0.2 and 0.6 seconds, and slow, default and fast drags, on one launch | 16 | Each landed |

So neither a sync during the drag, a late write, nor the drag's hold or speed gives the snap back on a Mac.

- What the gate does: when the page doesn't show the item first, the journey reads the server's order once, and attaches a screenshot named `a list's page after the drag (try <N>)`. When the server has the order from before the drag, the drop never reached the app, and the journey drags again, at most once. The double-length run does the same.
- What shows: after each run of the journeys, a line names this flake and how many drags were made again, then a line for each with the journey, its try and the server's order. In the run in the four settings, the journey tells the settings helper. The double-length run has no helper, so the gate reads the journey's line from that run's log, which CI uploads only when the part fails. The journey's log, in every run, has the line `The dragged item isn't first on the page: the page snapped back, and the server has the old order, so the drop never reached the app. The server's order: <titles>. The journey drags again (1 of 1).` Each retry is a sighting: name its run, its attempt and its line in the hand-off, so the count shows whether the retry hides something frequent.
- What stays red: a second drag that snaps back too, which fails with those words and `It happened 2 times in a row.` A page that doesn't show the item first while the server has any other order fails at once, with `the page and the copy disagree` and the server's order: the app took a drop, and a retry would hide that.

**The Sort menu closes before the journey taps Price on a CI runner.** Signature: `ReorderJourney/testReorder()` taps Price in the list page's Sort, and XCTest fails with `Failed to compute hit point for Button, {{145.2, 211.0}, {242.5, 40.7}}, label: 'Price': Activation point invalid and no suggested hit points based on element frame`, then, at its retries, `no matches found for … "Price" IN identifiers`. Seen on 2026-11-27 on CI in run 46046440049 attempt 1 (journeys-3). The runner was slow: the check that Price existed took about 6 seconds, and XCTest's query of Price before the tap about 12 seconds. The screen recording shows Sort open and still, with Price in it, for about 20 seconds. Then Sort closed by itself, and the menu showed Edit list and Sort again, until the test's end. The UI hierarchy that XCTest attached at the failure has that menu, with no Price. So the page wasn't moving: Sort went while XCTest looked for Price.

The cause was a sync, and the app no longer closes Sort for one. The app syncs every 60 seconds while a window is in the foreground, and the first timer sync started at about the time the journey tapped More. A sync that changed the copy ran the tab frame's body again, and the list page's too, and each declared the toolbar again under the open menu: Sort closed back to More. `MenuAcrossSyncJourney` reproduced it locally on 2026-11-27, and holds that Sort stays open across syncs now. The retries stay, and each one is still a sighting: a Sort that still closes has another cause.

- What the gate does: the journey waits up to 30 seconds until Price can be tapped, reads where Price is from a snapshot, and taps that point. XCTest's own tap queries Price again, and that query can outlast Sort. When Edit is still there 10 seconds later, or Price couldn't be tapped or went before its place was read, the journey opens Sort again, and the menu first if it closed. It opens Sort at most 3 times in all (`sortTries`), so again at most twice. It taps Sort only when no Price shows, because a tap on Sort's own button in an open Sort closes it. The double-length run does the same.
- What shows: after each run of the journeys, a line names this flake and how many times Sort was opened again, then a line for each with the journey, its try and what showed. In the run in the four settings, the journey tells the settings helper (`/sort-retries`). The double-length run has no helper, so the gate reads the journey's line from that run's log. The journey's log, in every run, has the line `Price wasn't chosen in Sort: <what showed>. The journey opens Sort again (<N> of 2).` Each retry is a sighting: name its run, its attempt and its line in the hand-off.
- What stays red: a Price that doesn't sort the list. Edit still shows after each tap, and after the third try the journey fails with `The journey tapped Price in Sort, and Edit still shows: the list isn't sorted by price.` A Price that can't be tapped three times in a row fails with `The journey couldn't tap Price in Sort 3 times in a row.`

**XCTest's record of an app's state lags.** Signature: a journey fails about 60 seconds after `Activate com.codemonkeylabs.wishbone` or `Terminate com.codemonkeylabs.wishbone:<pid>`, while the app answered just before. `activate()` fails with `Failed to activate application 'com.codemonkeylabs.wishbone at …/Wishbone.app' (current state: Running Background)`. `terminate()` fails with `Failed to terminate com.codemonkeylabs.wishbone:<pid>: Failed to terminate com.codemonkeylabs.wishbone:0`. Seen on 2026-11-27 on CI in run 46046440049 attempt 1 (journeys-3), in a release gate, in `ShareExtensionJourney/testAddFromTheShareExtension()` after Add in the share extension. A re-run of the job passed. Seen on 2026-11-27 on the maintainer's Mac, in a local gate on `bafb40f`, in `ClaimJourney/testClaim()` at its end, in the double-length run. A re-run passed.

What the CI run's result bundle shows, in UTC:

| Time | What happened |
|---|---|
| 18:20:13.06 | The journey opens the store's page. testmanagerd starts to watch Safari |
| 18:20:13.67 | SpringBoard: Safari is in the foreground |
| 18:20:20.19 | SpringBoard: the app is in the background |
| 18:21:10.85 | testmanagerd's process monitor gives the runner both states, 57 seconds late. The journey's wait for Safari, then 60 seconds, passed by 3 seconds |
| 18:22:00.76 | After Add, `activate()` asks for the app. SpringBoard executes the request |
| 18:22:01.77 | SpringBoard: the app is in the foreground. From then on, its process runs its UIKit lifecycle and makes network calls |
| 18:22:01.96 | In the runner, the launch "via platform mechanisms" completes after 1.2 seconds. `activate()` then waits 60 seconds for its record to say Running Foreground |
| 18:23:02.03 | `activate()` fails on its record. No state of any app reached the runner after 18:21:10, until the runner ended at 18:23:26 |

So the app came to the front in about a second, and XCTest's record of app states, which testmanagerd keeps from a RunningBoard process monitor, lagged behind it. The cause wasn't found: why testmanagerd's monitor stops updating. The lag began when testmanagerd started to watch Safari. Two launches of the app earlier in the same session updated in seconds. The simulator's log hides the runtime's own words, and its volume was lower in those minutes than before them.

What the local gate's log shows, at the end of the Claim journey, in seconds from the test's start:

| Time | What happened |
|---|---|
| 31.38 | The journey reads the Bought toggle: the app answers XCTest's query |
| 31.47 | The server has the gift bought, and the journey calls `terminate()`: `Terminate com.codemonkeylabs.wishbone:23476` |
| 92.18 | `terminate()` fails with `Failed to terminate com.codemonkeylabs.wishbone:23476: Failed to terminate com.codemonkeylabs.wishbone:0`, 60.7 seconds after it began |

So the app ran 0.1 seconds before `terminate()`, and hadn't gone before it. In XCTest's code, `-[XCUIApplicationProcess terminate:]` asks for the end, then waits on its record of the app's state for `_XCTApplicationStateTimeout`, 60 seconds, as `activate()` does. Then it clears the process's ID, and fails when its record still says the app runs, with the cleared ID in the message: hence `:0`. So it is the same record, lagging at a termination. Whether the app had ended by then isn't known: no crash report or system log of those minutes was kept.

- What the gate does: the share extension's journey waits up to 180 seconds for XCTest's record that Safari is in the foreground. Where a journey waits past the lag (`waitPastStateRecordLag` in `JourneyTests/StateRecordLag.swift`), it turns `continueAfterFailure` on only around the call, inside a non-strict `XCTExpectFailure` that matches only that call's time-out for the app: to come back to the app after the share, `Failed to activate application 'com.codemonkeylabs.wishbone at …'` with `(current state: Running Background)`, and at the end of the Claim journey (`end(_:in:)`), exactly `Failed to terminate com.codemonkeylabs.wishbone:<pid>: Failed to terminate com.codemonkeylabs.wishbone:0`. Then it turns `continueAfterFailure` off again. Its reason is this flake's name, and the two tests are the known issues that `allowedKnownIssues` lets pass. Any other issue in the test is not expected, so the test fails. When the expected time-out came, the journey waits on the record itself until it says Running Foreground or Not Running, up to 180 seconds. The double-length run does the same.
- What shows: after each run of the journeys, a line names this flake and how many time-outs the journeys waited past, then a line for each with the journey, its step and how long the record took. In the run in the four settings, the journey tells the settings helper. The double-length run has no helper, so the gate reads the journey's line from that run's log. The journey's log, in every run, has the line `XCTest's <activation|termination> of the app timed out on its record of the app's state, in <journey>: the record said so after <N> s.` Each one is a sighting: name its run, its attempt and its line in the hand-off.
- What stays red: a record that doesn't catch up within 180 seconds of the call, which fails with `XCTest's record of the app's state didn't say <Running Foreground|Not Running> within 180 seconds of the <activation|termination>.`, and has the line `… the record didn't say so within <N> s.` Any other failure in `activate()` or `terminate()`, or anywhere else, fails as before. The other journeys still end the app with a plain `terminate()`, so the same time-out there stays red.

**Safari's launch cancels the page's load on a busy machine.** Signature: `ShareExtensionJourney/testAddFromTheShareExtension()` fails with `Safari didn't show the page.` after 60 seconds, with Safari in the foreground. Safari shows its Start Page, or a blank page, with the address `127.0.0.1`, and the tab in the UI hierarchy says `IsPageLoaded=false`. Seen on 2026-11-28 on CI in run 46083952515 attempt 1 (journeys-3), in the run in the four settings, where Safari launched for the first time on the simulator. A re-run of the job passed. Seen again on 2026-11-28 in a local `just gate` on a busy Mac, in the double-length run: the recording's last frame shows Safari on `127.0.0.1` with a blank page. The run in the four settings had launched Safari on the same simulator before, and ended it. That run's result bundle wasn't kept, so its log wasn't read. A re-run passed.

The result bundle has the simulator's system log. Its words read only with the string cache of the same runtime: copy `uuidtext/dsc/C54AD6FA9FF23EDB9C8A53A82682D342` from a simulator of iOS 27.2 (24B8117) on a Mac into the archive's `dsc` folder. What it shows, in UTC:

| Time | What happened |
|---|---|
| 00:03:26.4 | The journey opens the store's page. Safari launches, for the first time on this simulator |
| 00:03:36.1 | Safari takes the page as a new tab, and asks WebKit to load it |
| 00:03:45.8 | After a slow start of WebKit's processes, the network process asks the journey's store for the page |
| 00:03:46.1 | The store answers `200`, `text/html`, 428 bytes, 292 ms after the request. Safari decides to show it |
| 00:03:48.8 | Safari: `Reloading non-hibernated tabs due to web content filter change`. It stops the load, which fails with WebKit's error 102, and reloads the tab |
| 00:03:49.6 | The same again. Neither reload sends a request: the tab never committed a page, so it has nothing to load again |
| 00:04:30 | The journey's 60 seconds end, with no other request for the page |

So the store answered, and Safari threw the page away. As it launches, Safari reads its content filter's settings late, and reloads every tab when they come. A tab whose load is still in flight then loses it. On a fast machine the page has loaded by then, and the reload loads it again. On this runner, WebKit's processes took 2 to 5 seconds each to launch, and the load came 19 seconds after Safari's launch, at the same time as the filter's change. The journey ends Safari, so each run of the journeys launches it again: the second sighting, at Safari's second launch, suggests that the reload isn't only the first launch's, though its log wasn't read.

- What the gate does: when Safari shows no title 60 seconds after it came to the front, and the store has a read of the page, the journey opens the page again, at most once, and waits 60 seconds more. By then, Safari's launch is over. The double-length run does the same.
- What shows: after each run of the journeys, a line names this flake and how many pages were opened again, then a line for each with the journey, its try and how many times Safari asked for the page. In the run in the four settings, the journey tells the settings helper (`/page-retries`). The double-length run has no helper, so the gate reads the journey's line from that run's log. The journey's log, in every run, has the line `Safari didn't show the store's page: Safari asked the store for the page once, and shows no page. The journey opens the page again (1 of 1).` Each retry is a sighting: name its run, its attempt and its line in the hand-off.
- What stays red: a page that Safari never asked the store for, which fails at once with `Safari didn't show the store's page, and never asked the store for it.`: a retry would hide that. A page that doesn't show after it was opened again fails with `Safari didn't show the store's page: … It happened 2 times in a row.`

### Seen on CI, not retried

These failures came on CI, and the gate doesn't retry them. Each one stays red. Each sighting is counted, so that a retry can be named when the evidence holds.

**XCTest's UI query times out while the runner stalls.** Signature: a journey fails with `Failed to get matching snapshot: Timed out while evaluating UI query.` (or `snapshots`), after XCTest asked for the app's accessibility snapshot three times, about 30 seconds each. Waits for the app to go idle before it can take 60 seconds each, with `App animations complete notification not received, will attempt to continue.` Seen on 2026-11-26 on CI in run 45907072555 attempt 1, in `PeopleJourney/testPeople()`, on a list's page at the largest text size, in the query for a row after a scroll. Seen on 2026-11-27 in run 45986369104 attempt 1, in `MoveJourney/testMove()`, after the taps on More and on Move to…. Attempt 2 of that run passed.

What was measured: XCTest takes a spindump of the runner at the time-out, and the result bundle has it. In both spindumps, the app does no work. In the first, the app's main thread waits in its run loop with less than 1 ms of CPU, and no process has a sample for 2,171 ms of the 5-second sample. So the whole runner, a VM with 3 CPUs and 7 GB, got no CPU for that time. In the second, only 2.72 seconds of the 5 seconds have samples, and the app's main thread is in XCTest's own query, blocked in the kernel on a log write. So the runner's VM stalled, and the app didn't.

What wasn't measured: a spindump covers only 5 seconds of a wait of about 2 minutes. So it doesn't show that the VM stalled for the whole wait, or why the VM stalled.

To read the next sighting, open the spindump in the failed test's attachments and look for `gap with no samples`, or for `Duration Sampled` shorter than `Duration`.

**The journeys' test runner stops in XCTest's stall handler before its first test.** Signature: a run of the journeys fails with `JourneyTests-Runner (<pid>) encountered an error (The test runner crashed while preparing to run tests: JourneyTests-Runner at -[XCTWaiter(StallHandling) handleStalledWait:])`, and no test started. The gate's line says `JourneyTests-Runner crashed (SIGABRT) in XCTest's stall handler`, and names the wait and where the main thread was. Seen on 2026-11-27 on CI in run 45986369104 attempt 1, in journeys-1, in the run in the four settings. Attempt 2 of that run passed.

What was measured, from the crash report (`JourneyTests-Runner-2026-11-27-111137.ips`) and the simulator's log in the result bundle:

- The runner's main thread was in XCTest's start for UI tests (`XCUIInitializeForUITesting`), in a synchronous wait for accessibility to load (`-[XCAXClient_iOS _loadAccessibility:]`). In that wait, its run loop took a change of an accessibility setting, and UIKit loaded its accessibility bundle (`-[NSBundle loadAndReturnError:]`, from `_accessibilityBundlePrincipalClass`). The main thread was still in that one load, in `dyld_sim`, when XCTest's stall handler aborted the runner. The app hadn't launched, and no code of the app or of the journeys had run.
- The runner launched at 11:08:44 and logged its last line from the main thread at 11:08:50. The abort came at 11:10:54, so the main thread was in the load for about 2 minutes.
- The simulator didn't stall. Its log has 450,831 lines from 11:08:30 to 11:12:00, and no gap longer than 0.33 seconds. So this isn't the VM stall of the UI query's time-out above, whose spindumps have seconds with no samples.
- The simulator's first boot was still at work. The job's step that starts the boot began at 11:02:51, and the runner launched at 11:08:44, 5m53s after it. In the 2 minutes of the load, PosterBoard and its poster extensions logged about 55,000 lines, and PosterBoard's rate grew each minute (803 lines from 11:08:50 to 11:09, 6,313 from 11:09 to 11:10, 11,656 from 11:10 to 11:10:55). apsd logged about 58,000 lines, and runningboardd about 32,000.
- Attempt 2 waited longer and passed. From the start of the boot's step to the start of the journeys' step, attempt 1 took 4m49s (11:02:51 to 11:07:40) and attempt 2 took 5m54s (11:35:01 to 11:40:55), from the job's step times. So attempt 2 gave the boot about a minute more, and the time since the boot alone doesn't give the cause.

What wasn't measured: the CPU and the disk of the runner during the load. So it doesn't show whether the first boot's work starved the load of CPU or of reads, or why the load took 2 minutes.

Why it isn't retried: a run of the journeys again would be safe, as no code of the app ran, but the cause of the slow load isn't proven. A retry needs that, or the maintainer's word.

To read the next sighting: in the crash report, look at the main thread's frames under `XCUIInitializeForUITesting`. Export the result bundle's diagnostics (`xcrun xcresulttool export diagnostics --path <bundle> --output-path <folder>`), and read the simulator's `system.logarchive` with `log show --archive`: the runner's last line, the largest gap between lines, and the processes with the most lines.

**A journey's short wait ends before XCTest's query of the app answers.** Signature: a wait for an element's state fails with the journey's own words, while the screen recording shows the app in that state, and the log shows one `Find` of the element at the wait's start and nothing more until the wait ends. Seen on 2026-11-27 on CI in run 45984048541 attempt 1, in `ClaimJourney/testClaim()` (`The toggle didn't show the gift bought.`): the tap landed on the switch, above the tab bar, and the recording shows the switch on and the row "Bought" within about 0.4 seconds. XCTest's one query of the switch didn't answer in the journey's 10 seconds. The query was too short for XCTest's own time-out, so the result bundle has no spindump, and it doesn't show whether the runner stalled.

- What changed: the Claim journey waits up to 120 seconds for the toggle to read as on, longer than XCTest takes to give up on a query, so a slow query ends in XCTest's own time-out above. When the wait still ends, the journey reads the server once, attaches a screenshot named `Giving after the bought toggle`, and fails with `The toggle didn't show the gift bought in 120 seconds.` and whether the server has the gift bought.
- What stays red: all of it. No step is made again.

**The add form doesn't open after a search, because the app's main thread is in layout for minutes.** Signature: `AddItemJourney/testAddItem()` fails with `Failed to get matching snapshots: Timed out while evaluating UI query.` in the wait for the `Add item` navigation bar after the typed title and Return, and the app's log has `Unable to perform work on main run loop, process main thread busy for 30.0s` for each query. Seen on 2026-11-29 on CI in run 46304127883 attempt 1, in journeys-4, in the run in the four settings, in the default settings.

What was measured, from the result bundle (the spindump, the app's log in the simulator's log archive, and the screen recording):

- The search answered in 51 ms (20:50:33.47 UTC), just after the keyboard hid (`didHide` at 33.60). At 33.80 the scene locked its orientation for the push. Then the main thread logged nothing until 20:57:28, and then it went on: the push ended, and the add form showed its title, prices and notes. So the main thread was busy for about 6 minutes 55 seconds, and it ended by itself. The recording shows the Add screen, with the progress row, for all that time.
- The main thread never went back to its run loop. In the spindump (245 samples in 4.98 s, 2.21 s of CPU), every sample is in one Core Animation commit (`CA::Transaction::commit` → `CA::Layer::layout_and_display_if_needed` → `-[CALayer layoutSublayers]`). The app used 712.88 MB: nothing autoreleased was freed, because the run loop never turned.
- Inside that commit, the layout went round and round. Most samples are in `_UIHostingView.layoutSubviews`, in SwiftUI's layout of the form's rows: stacks, padding, frames, and the text views of the title and the notes (`TextViewAdaptor`, `-[UITextView _performTextKit2LayoutCalculation:inSize:]`, `_UITextLayoutCanvasView`). Every 10 to 50 samples, a layout of a view controller's view takes its insets again from the navigation controller (`-[UIViewController _updateContentOverlayInsetsFromParentIfNecessary]` → `-[UINavigationController _edgeInsetsForChildViewController:insetsAreAbsolute:]`). Within the layout, SwiftUI runs transactions that compute `AddFormScreen.body` and `PriceField.body` again, and `TextViewAdaptor.updateUIView` sets the text views again. So each pass changed something that the next pass read.
- The runner didn't stall: the simulator's log has no gap longer than 0.38 s.

What wasn't measured: what changed from one pass to the next, and what ended the loop after 7 minutes. The frames name the layout, the form's text views and the navigation controller's insets, but no value.

What was tried: a hosted test that does what the journey does at a window's place (Command-N, the title typed into the Add screen's field, Return as the keyboard sends it, a stand-in instance that answers the search) opened the add form 48 times out of 48, on an iPhone 18 Pro simulator of the same runtime, with the search's answer held back 0 to 800 ms, so that the push came before, during and after the keyboard's hide. The form showed 0.2 to 0.4 seconds after each answer. The journey itself passed in the local runs of the gate that pull requests quote, such as #343's. A hosted test has no accessibility client, where a journey has XCTest's, and a Mac is faster than a runner.

To read the next sighting:

- The spindump names the app's own frames, but not the simulator's. Its addresses are in the simulator runtime's shared cache, which a spindump of a simulator lists in the other processes as `Shared Cache: <UUID> slid base address 0x1c0000000`. With the same runtime on a Mac (`xcrun simctl runtime list -v`), the cache is `RuntimeRoot/System/Library/Caches/com.apple.dyld/dyld_sim_shared_cache_arm64` (and its `.01`) in the runtime's bundle. Its base is the same address, so the slide is 0, and its `.map` file names the library of each address. The symbols are in each library's symbol table in the cache. `atos` and `dyld_info` don't read a simulator's cache.
- The log archive shows most of the system's lines as `<compose failure [shared UUID]>`, because it doesn't hold the strings of the simulator's cache. A simulator of the same runtime on a Mac has them: copy `~/Library/Developer/CoreSimulator/Devices/<device>/data/var/db/uuidtext/dsc/<cache UUID>` into the archive's `dsc/` folder. Then `/usr/bin/log show --archive …` shows them (in zsh, `log` is a built-in command).
- Look at the app's log just before the busy time, and at what ends it.

### CI

- On each pull request and each push to `main`, GitHub Actions runs only the fast checks: the docs check, and `just lint` (`swift-format`, actionlint, shellcheck, and the gate's own tests). The list of jobs is in [`workflow.md`](workflow.md#ci).
- The **Gate** runs the gate's steps only when the CI workflow is run by hand: before each release, from `just cloud-build` (see [Releases](#releases)), or from the Actions tab. It runs on GitHub's `xcode-27` image, with the pinned Xcode. Its time limits in [The gate](#the-gate) hold for these runs.
- The Gate runs in parts, side by side, each in a job on a runner of its own (`scripts/gate/parts.mjs`). Each part runs the gate's own steps (`node scripts/gate/main.mjs --part=<name>`), with their limits, their checks, and their named flakes:
  - **Gate: build** runs the lint step, the server step, and the build step. It packs the build's products (`build/DerivedData/Build/Products`) and the built test server into a tar, and hands them on as the run's `gate-build` artifact, for 1 day. A tar keeps the files' modes, which an artifact's zip loses.
  - **Gate: journeys-1** to **journeys-4** each run one shard of the journeys, in the four settings and in the double-length pseudo-language, on a simulator of their own, from the build job's build. One shard runs the hosted tests too. One shard builds the package and its tests for macOS and runs them, first, while its simulator boots. A job starts its simulator's boot just before the gate, when it has the build and the caches, so the boot goes on while the gate starts. Beside a first boot, the download of the build took 3 to 8 minutes, where it takes about 10 seconds alone, and once the job was cancelled in it. The shard that builds the package doesn't: beside a first boot, its build took more than its limit of 8 minutes, where it takes about 2m30s alone. Its simulator step boots the simulator after the package tests.
  - **Gate result** reads each part's record, and adds the counts up. It fails when a part failed or has no record, and when a journey ran in two shards. It holds the sum against the floor, and ends with the gate's line, for example `GATE PASS package=673 hosted=89 ui=12 · 22m10s · in 6 parts side by side`. The time is the parts' span, from the first part's start to the last part's end.
- Each journey is in exactly one shard, as `Class/function` in `shards` in `scripts/gate/parts.mjs`, and a gate test holds that against `JourneyTests/`. So each journey runs once in each setting, as in one run of `just gate`, and the counts of the parts add up to one run's. A shard's run must hold exactly its own journeys: a shard that ran no journey, or another shard's, fails. Each shard's settings helper knows only its own run, so the shards keep one rule: **a screen's first audit stays with the journey that audits it first in one sequential run.** One run of `just gate` audits each screen once, the first time a journey reaches it, in XCTest's order. So ClaimJourney audits Home, a person's page and Giving, and DropGiftJourney, PeopleJourney and the sign-in journey don't. A shard that holds a journey that audits a screen must hold that screen's first auditor too. Otherwise the shard audits the screen in another journey's state, which the sequential run never checks: on CI, the sign-in journey alone in a shard failed Home's audit at the largest text size in 3 runs of 4. A gate test reads the screens that each journey audits from `JourneyTests/` and holds the shards to the rule. A new journey goes in a shard that keeps it.
- A part prints `PART PASS <part> · …` or `PART FAIL <part> · …` as its last line, never `GATE PASS`. It holds no count against the floor, because its counts are only some of the gate's.
- Each shard's simulator step has its own limit (`shardLimitMs` in `scripts/gate/steps.mjs`), about twice what the shard took on CI.
- GitHub runs at most 5 macOS jobs at once on this plan. A Gate run has 5: the build job alone, and then the four shards at once, when it ends. So a run never waits for its own jobs, only for the macOS jobs of other runs, such as a pull request's Lint. On 2026-11-26 the build job took about 5 minutes, a shard's setup about 4 to 7, and its simulator step 13 to 25 minutes. The shard with ClaimJourney's screens is the longest, at about 37 minutes, so a run takes about 40 to 45 minutes. Once the audits that fail outside that order are fixed, the shards can be balanced toward 25 minutes. A run of the Gate is in a concurrency group of its own commit, and a new run never cancels it. On a pull request, a new push cancels the older run.
- `just gate` on a Mac doesn't change: it runs every step, one after another, as one run.
- CI builds unsigned, with no secrets, so a fork's pull request runs every job.
- Each Gate job that runs steps keeps the gate's logs and results (`build/gate/`) and the build's log as an artifact of its own, `gate-results-<part>`, for 7 days. It uploads them when its part fails, and when the part passes after it ran a run of the journeys again, or booted the simulator again, for a named flake: then the artifact holds the first try's result bundle and log, or the simulator's logs at its shutdown, too. A pass with no second run uploads nothing. Each part's record is the artifact `gate-part-<part>`.
- The build job caches the built server, Go's caches, and SwiftPM's, and the shards restore SwiftPM's, keyed on the pin and `Package.resolved`. The workflow finds the pin file by its name (`server-pin`, in any folder) and caches `build/server/`. A pin file with another name, or a server built in another folder, gets no cache and no error.
- The built server's key also holds Go's version and the build script, so a change of either builds the server again.
- The workflows and the required checks are in [`workflow.md`](workflow.md#ci).

## Releases

TestFlight and App Store builds are made in Xcode Cloud. They start only by hand, never on a push. The maintainer starts them with one command, on a Mac where `asc` is signed in to App Store Connect:

```bash
just cloud-build "What to look at in this build"                   # Tester, from main
just cloud-build --branch fix/123-something "What to look at"      # Tester, from another branch
just cloud-build --app-store "What to look at"                     # App Store
```

`scripts/xcode-cloud-build.sh` does the steps in this order:

1. It finds the commit at the head of the branch on GitHub, and checks it with the CI workflow's Gate (the full gate, in parts side by side, see [CI](#ci)):
   - **Tester:** it starts a Gate run on that commit, prints the run's URL, and goes on without waiting. Check the run before you send the build further.
   - **App Store:** it uses a Gate run that passed on that exact commit, or waits for the oldest one under way, or starts one and waits for it (about 25 minutes). A run passed only when GitHub says that it passed and its **Gate result** job passed, so every part is green: a skipped job counts as passed for the run, so the run's result alone isn't enough. A run counts only when it ran from that commit too, so the Gate's jobs and the checked code are one commit. If the Gate fails, it stops with the run's URL and starts no build. To try again after a fix, push the fix and run the command again.
   - `--build-only` follows the rule of the workflow that it builds.
2. It starts the workflow on the branch: **Tester** by default, or **App Store** with `--app-store`. Tester builds go to internal testers only. The App Store workflow needs the explicit flag.
3. It waits for the build run, and for App Store Connect to process the build.
4. It sets the build's What to Test notes. The notes are the command's argument, never a file in the repo.
5. It adds the build to the TestFlight group, which tells the testers. The notes are set first, so the testers get them with the build.

Xcode Cloud builds the head of the branch when step 2 starts it, and a merge can move the branch while the Gate runs. So, for an App Store build:

- Just before step 2, the script finds the head of the branch again. If it moved, it stops, starts no build, and says to run the command again.
- After step 3, it compares the commit that the build run built with the one that the Gate checked. If they differ, it stops before the notes and the group, and says not to send the build to the App Store.

A Tester build doesn't wait for its Gate run, so it only says when the build run built another commit, and goes on.

The script reads the App Store Connect key from `asc` on that Mac (its default profile, or `ASC_PROFILE`), never from the repo. `--build-only` stops after step 3. The script needs `gh`, signed in to GitHub, to start and read the Gate runs. `--help` lists every option.

In Xcode Cloud:

- `ci_scripts/ci_post_clone.sh` writes `Config/Local.xcconfig` on the build machine: the real DSN, from the Xcode Cloud secret `SENTRY_DSN`; the Sentry environment, `testflight` for Tester and `appstore` for App Store; and Xcode Cloud's build number as `CURRENT_PROJECT_VERSION`. A release workflow with no DSN stops. Any other workflow writes nothing, so its build sends no diagnostics.
- `ci_scripts/ci_post_xcodebuild.sh` uploads the archive's dSYMs to Sentry with a pinned `sentry-cli`, checked against the SHA-256 of its release. The upload never fails the build: each problem is a warning. `sentry-cli` reads its token from the Xcode Cloud secret `SENTRY_AUTH_TOKEN`.
- The DSN and the token are Xcode Cloud secrets, never in the repo. Every member of the App Store Connect team can read the build logs, so neither script prints them.
- A local build still sends nothing: `Shared.xcconfig` has no DSN, and git ignores `Config/Local.xcconfig`.
- The app's `Info.plist` says that it uses no non-exempt encryption (it uses only HTTPS and hashing), so App Store Connect asks no export question for each build.

`AppStore/` holds the App Store listing as files. The folder is the source, and App Store Connect is the copy.
