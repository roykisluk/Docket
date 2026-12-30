# Docket: notes for whoever changes the code

A planner for one user: tasks in a list, dragged onto a timeline. README.md says what it does and how to set it up.

## Parts

- `src/worker.js`: the API, a Cloudflare Worker with a D1 (SQLite) database, `schema.sql`. `src/caldav.js`: the optional
  iCloud calendar. `src/parse.js`: the cue parser ("tmrw 9 30m #paper"), shared with the page.
- `src/client.js` + `web/`: the web page. esbuild bundles it to `web/app.js` and `web/app.css` (not in git) on every
  `wrangler dev` and deploy, by the `[build]` step.
- `app/`: the native app, one iOS target that also builds for the Mac (Mac Catalyst), plus a widget (iPhone and iPad).
  XcodeGen writes the project from `app/project.yml`; never edit `Docket.xcodeproj`. Logic with no screen is in the Swift
  package `app/DocketCore`; what the app and widget share is in `app/Shared`.
- `tools/`: `uitest.sh` (UI tests on two simulators), `reinstall.sh` (free Apple accounts), `clean-check.sh` and
  `pre-push` (nothing personal in the repository), `icon.swift` (draws the icon).
- `landing/` + `tools/site.sh`: the project's website, a static page on its own Cloudflare Pages project (not the planner's Worker). Its
  add box runs `src/parse.js`, so after a change to the parser deploy the site too.

## Private files, each with an example beside it

| File (git-ignored) | Example | Holds |
|---|---|---|
| `wrangler.toml` | `wrangler.toml.example` | database ID, domain, time zone, calendar address |
| `.dev.vars` | `.dev.vars.example` | fake values for local runs |
| `app/Local.xcconfig` | `app/Local.example.xcconfig` | team ID, bundle ID, server |

A change to one of these files' shape goes in its example too. The API token is a Worker secret, plus
`~/.config/docket/token` on the Mac; the iCloud login is two Worker secrets. None of them belongs in a file here.
Before a push run `tools/clean-check.sh` (or install the hook: `ln -s ../../tools/pre-push .git/hooks/pre-push`).

## Run and test

- Once: `npm install`, copy the three example files, `npx wrangler d1 execute docket --local --file schema.sql`.
- Server and page: `npm run dev` (port 8788). Fake iCloud for the calendar tests: `node test/fake-caldav.js` (port 8797).
- `npm test`, with both running: parser, event text, API and calendar tests. They run one file at a time
  (`--test-concurrency=1`): the calendar tests count requests on the shared fake. The calendar tests are skipped when the fake
  is not up. Against another server: `DOCKET_URL=… DOCKET_TOKEN=… DOCKET_TZ=… npm test` (leaves a few deleted rows).
- Two browsers against one server: `scripts/e2e.mjs`; its first lines say how.
- App logic: `swift test --package-path app/DocketCore`.
- App: `xcodegen -s app/project.yml`, then in Xcode, or
  `xcodebuild -project app/Docket.xcodeproj -scheme Docket -destination … -derivedDataPath app/build.noindex build` with
  `platform=macOS,variant=Mac Catalyst` or `generic/platform=iOS`. Without a team, add `CODE_SIGNING_ALLOWED=NO`.
- UI tests: `tools/uitest.sh`, or one class with `-only-testing:DocketUITests/CueTests`. They use demo data. `ServerTests` needs
  `TEST_RUNNER_DOCKET_API` and `TEST_RUNNER_DOCKET_TOKEN`, else it is skipped. Test on a narrow iPhone (393 pt) too.
- Debug builds take launch arguments: `-demo YES` (12 tasks, no network, nothing saved), `-demoSections YES`, `-demoLong YES`,
  `-api <url> -token <t>` (another server, own file), `-clock 10:00` (pins the time), `-view day|3d|week`, `-calendars YES`,
  `-widgets YES` (the widget's views in a window), `-cheatsheet YES`.

## Rules

- **The server is the truth.** A device sends only the fields it changed, in order, and fetches rows with a higher `rev`.
  Rows are never removed, only marked deleted, so `rev` = `MAX(rev) + 1` always grows.
- **`FIELDS` in `worker.js` is the only list of what a client may write.** A 400 makes the app drop that change and say
  so, so client and server limits must agree: minutes 5 to 1440, titles 5,000 UTF-16 units (`TITLE_MAX` in `parse.js`,
  `TaskItem.titleMax` in Swift).
- **The web page gets no new features unless the owner asks** (2026-12-26: it is not used). It stays online as it is; new features go to
  the app. The Worker behind it is the apps' sync: never take that down. Still keep `parse.js` equal to the Swift parser (the
  Worker's quick-add and the website use it). `suggest.js` may fall behind `Suggest.swift`: then drop the table comparison in
  `suggest.test.js`.
- **Two cue parsers, one behaviour.** `src/parse.js` and `CueParser.swift` change together, with the same cases in both test
  files. The cheatsheet's examples are tested against the Swift parser.
- **Two suggestion lists**, `src/suggest.js` and `Suggest.swift`, with one case table in both test files. Only the app offers sections: on the web page `@name` sets a category and puts nothing in a section.
- **An event exists exactly when a task is open, not deleted, not a section, and has a time** (`reconcile` in `worker.js`). A
  block that already ended keeps its event when it goes back to the list. Docket wins over a change made in Calendar at the
  same time.
- **The calendar is on only when `BLOCKS_URL`, `ICLOUD_USER` and `ICLOUD_APP_PASSWORD` are all set.** The password goes only to
  `icloud.com` (`guard` in `caldav.js`).
- **The log holds no task text**: `Diagnostics.note` takes literal words, whole numbers and a task's ID. A test checks it.
- **The widget's kind, "Docket", never changes**: widgets on a home screen are tied to it.

## What has gone wrong before

Server
- SQLite checks NOT NULL before UPSERT's conflict check, so a one-field `INSERT … ON CONFLICT DO UPDATE` fails on `title`. Hence
  `UPDATE … RETURNING`, then `INSERT` only when no row changed.
- `FIELDS[k]` alone lets `constructor` through to the SQL. Use `Object.hasOwn`.
- For about 20 seconds after a deploy, `/api/*` can still answer from the old Worker. Wait, then test.
- The free plan gives 10 ms of CPU per request. Finding the calendar with a CalDAV library is too much for that, so its
  address is a setting; an encoder call per letter while folding a long title cost 8 ms.
- iCloud answers GET with a weak ETag (`W/"x"`) and PUT with a strong one (`"x"`), and `If-Match` compares strongly. Docket
  stores the bare form; a 412 reads the current ETag and tries again.
- iCalendar lines fold at 75 octets, not characters; a Hebrew letter is 2.

Web page
- FullCalendar 7 hashes its class names and renamed many options: read its own docs, not version 6 examples.
- An outside drop must call `info.revert()` in `eventReceive` and draw from state, or the block shows twice.
- The page never redraws while a finger or mouse is down, so a poll cannot end a drag.

App
- A view that sets its own width from its measured width can shrink by a few points every pass and never settle: the app hung
  at launch, only on a 393 pt iPhone. Put `.frame(maxWidth: .infinity)` before `onGeometryChange`.
- The block's resize handle uses a SwiftUI `DragGesture`; the UIKit long-press drag never fired there.
- `.accessibilityIdentifier` on a container hides its children from UI tests unless it also has
  `.accessibilityElement(children: .contain)`.
- A launch argument such as `-view day` pins that `@AppStorage` value for the whole run; a test that changes it must launch without.
- Synthesized `Codable` leaves nil out, so a field cannot be cleared that way. Changes are sent as `[String: JSONValue]`, with a real null.
- Entitlements are set per SDK. With the Keychain group on the Mac too, the Mac app would need a provisioning profile that
  expires; without it, it needs none. For the same reason the widget is not in the Mac app.
- A `tasks.json` that cannot be read is moved aside (`tasks.damaged-….json`, kept 30 days, at most 5) before anything is saved.
- In an `.xcconfig`, `//` starts a comment: that is why `DOCKET_HOST` has no `https://`.
- Xcode's build tools may open the project with a connected iPhone or iPad as the destination: choose it yourself first.
- 2026-12-25: after a swipe to another day the grid or the all-day row stayed 68 pt to the right of its hours. The swipe set
  `swipeDX` to 30% of the width and then to 0 `withAnimation`; when the new day's calendar events redrew the views in between, one
  of the two missed the second write. The slide is now a keyframe animation (`DaySlide`) that ends at 0. It only
  shows with calendar events on neighbouring days, so the test event is on today and tomorrow.
- 2026-12-25: `CalendarTests` failed once in a parallel run, "test event not found". The recording showed the calendar prompt still
  open: the test tapped Allow 0.4 s after iOS began to show it, and a busy simulator lost the tap. The test now taps until the
  prompt is gone. A failed UI test's recording and system log: `xcrun xcresulttool export attachments` (or `diagnostics`) `--path …`.
- 2026-12-25: the keyboard stayed open after a tap on empty space: SwiftUI does not end editing by itself. `Board.tapAway()` does, called
  from a layer behind the list's rows, the header, `tapSlot` and `tapAllDay`. Not from a gesture around the list or on the root view: a
  double tap on a row then loses its second tap. A header line with small buttons needs `.contentShape(.rect)`, or the layer takes the
  taps just beside them.
- 2026-12-25: the keyboard covered the time of a new block: the grid scrolls only far enough to show the text field, so the time stands
  above the title. `.environment(\.colorScheme, .dark)` on a field also makes its keyboard dark: set the colours directly.
- UI tests: the keyboard covers the lower half of an iPhone, so tap a time above it. The probe's `off=` changes with the keyboard. A
  pinch is saved and moves the blocks of later tests: end with ⌘0.
- 2026-12-25: a time typed alone landed in the past, and a day after the time was missed: the parsers read left to right. Now they find
  the day first, then lengths, then the time, with patterns that are the same letter for letter in `parse.js` and `CueParser.swift`. The
  case table is one text in both test files, and the node test compares them.
- A length outside 5 to 1440 minutes ("swim 2000m") made the server refuse the whole task. The parsers leave it in the title.
- "in 2 hours" on the Worker counts from the real clock (`after`): the shifted one is an hour off on the night the clocks change.
- In Swift patterns write `[0-9]`, not `\d`: that also matches other scripts' digits, JavaScript's does not. Dates use a Gregorian
  calendar, whatever the device shows.
- 2026-12-25: `ServerTests` is skipped without a server, so nobody saw it break when tap-to-place became a setting (off by default).
  It now passes `-tapPlace YES` and closes the keyboard first. Run it with a local server before a push that touches the app or worker.
- 2026-12-26: a task at 23:30 was saved but shown nowhere on the web page: the timeline had fixed 06:00-23:00 limits, and a placed
  task is not in the list either. It now shows 24 hours, like the app. On a phone the week title pushed the Week button and the
  gear off screen: `#title` could shrink but `#bar` could not (a flex item needs `min-width: 0` itself).
- `npm test` gives 401s when `.dev.vars` has your own token: run `npx wrangler dev --port 8788 --env-file .dev.vars.example`.
- Open: `calendar.updateSize()` (gear, layout menu in `client.js`) no longer exists in FullCalendar 7 and throws; settings still open.
- 2026-12-26. The same fault as Margin's installer had, fixed here before it struck. `tools/reinstall.sh` deleted the working profiles before it had
  new ones, so one failed renewal left every later build with none; and with no device registered at Apple ("Your team has no devices")
  the first build, for `generic/platform=iOS`, failed before the one that registers the device again. Now a build that names the device
  follows a failed one, and the old profiles are put aside and go back when no new ones can be made. Tried with stand-ins for
  Apple's tools in a made-up home (renewal with and without a registration, signed out, no profile at all), not yet with Apple.
- 2026-12-26, suggestions (`Completing.swift`, one modifier for the three fields that take cues): a tap on a suggestion beside a new block
  went to the grid under it. The block had a `.contentShape`, which also cuts off what sticks out of the view. The block's background
  takes the taps now. The panel is placed with `.offset`: an `.alignmentGuide` on a view inside an `if` in an overlay did nothing.
- Return on a suggestion is caught in `onSubmit`, not `onKeyPress`: a field that wraps (`axis: .vertical`) submits even when the key press
  was handled, so the new block was added as it was picked.
- An earlier task's section is the header above its `pos`, also for a done or placed task. If sections were moved since, that can be the
  wrong one; the filled text shows it before Return.
- UI tests: the simulator never delivers Escape or `typeKey(.return)`; `typeKey("\n")` is a keyboard's Return, `typeText("\n")` skips
  `onKeyPress`. So Escape (one `.cancelAction` button in `Completing`: hides the suggestions, else drops the new block) has no test.
- 2026-12-28. `tools/reinstall.sh` can reach a device over Tailscale: if a bridge script is at `~/.local/state/device-bridge/bridge.py`, it
  makes the device visible to Xcode while the job runs. The bridge serves one device at a time, so the script asks for it again before each
  use of a device. The job now checks first whether a device needs an install, and looks only for those that do: it used to log
  "not reachable" on every network change. Tried through launchd with the iPad unplugged. The bridge is not in this repository.
- 2026-12-30. "No Accounts" from xcodebuild in `tools/reinstall.sh` means that the Mac is locked, not that Xcode is signed out: macOS then refuses to
  read the login from the keychain (-25308). The script now asks whether the Mac is locked. If so it still installs new work with the
  old profiles, and with 3 days or less left it waits up to 9 hours for the unlock and starts again. The waiting is done by a process of its own, so
  that the bridge is let go of. Tried with stand-ins for Apple's tools in a made-up home, eight cases; not yet with a real unlock.
