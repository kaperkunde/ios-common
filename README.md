# ios-common

Kaperkunde common ios tools

A Swift package with what more than one of our iOS apps needs. It has no dependencies.

| | |
|---|---|
| `HTTPTransport`, `URLSessionHTTP` | HTTPS requests, whole or as a stream. Keeps no cookies or cache and follows no redirect. |
| `WebSocketTransport`, `URLSessionWebSocket` | WebSockets over TLS, with headers and subprotocols. |
| `SecretStore`, `KeychainStore` | Secrets in the keychain of this device. |
| `MovedSecretStore` | Reads what an earlier service name or access group still holds. |
| `MemorySecretStore` | Secrets in memory, for tests and previews. |
| `SignInHolder` | Keeps a sign-in and renews its token, once however many ask. |
| `ProblemReporter`, `ProblemReport` | A screen to report a problem, opened by shaking the phone. |
| `PrivateLog` | A log the screen offers too, sent only if the person turns it on. |
| `LogCollector` | The app's last log lines for such a report, without secrets. |

All of it builds on Linux too, so that an app can test its own logic there, except
`URLSessionWebSocket`, `KeychainStore` and `ProblemReporter`.

## Use it in an app

It needs iOS 18 or later. In the `Package.swift` of the package that uses it:

```swift
dependencies: [
  .package(url: "https://github.com/kaperkunde/ios-common.git", from: "1.0.0")
],
targets: [
  .target(name: "MyCore", dependencies: [.product(name: "IOSCommon", package: "ios-common")])
]
```

In an XcodeGen `project.yml`:

```yaml
packages:
  ios-common:
    url: https://github.com/kaperkunde/ios-common.git
    from: 1.0.0
targets:
  MyApp:
    dependencies:
      - package: ios-common
        product: IOSCommon
```

The app gives the names and says how its own server renews a token:

```swift
import IOSCommon

struct Account: SignIn {
  var accessToken: String
  var refreshToken: String
  var expiresAt: Date
}

let http = URLSessionHTTP()
let holder = SignInHolder<Account>(
  key: "account", secrets: KeychainStore(service: "com.example.app"), margin: .seconds(300)
) { old in
  let answer = try await http.send(renewalRequest(for: old))
  if answer.status == 401 { throw SignInError.signedOut }
  return try account(from: answer)
}

try await holder.adopt(newAccount)            // after signing in
let token = try await holder.accessToken()    // before a request
let next = try await holder.accessToken(replacing: token)    // after a 401
```

## Keep people signed in when an app moves here

- `KeychainStore` finds generic passwords by service and account, that are not synced. Give it
  the service name the app used until now, and use the same keys.
- `SignInHolder` stores its type as plain `JSONEncoder` JSON. Keep the property names of what the
  app stored, and it is read as it is.
- For another service name or access group, say where the secrets were:

  ```swift
  MovedSecretStore(
    KeychainStore(service: "com.example.app", accessGroup: group),
    earlier: [KeychainStore(service: "com.example.app")])
  ```

## Let people report a problem by shaking the phone

The screen has a text field and two switches. One is for the versions of app and iOS and the model
of the device, and is on. The other is for the app's log: it is off each time the screen opens and
after each report, so a report has the log only if the person turns it on. They can read it
first. Make one log and one reporter when the app starts, and say how a report is sent:

```swift
import IOSCommon

let log = LogCollector()    // the last hour, and at most 256 KiB

@main struct MyApp: App {
  private let reporter = ProblemReporter(log: log) { report in
    let answer = try await http.send(
      HTTPRequest(
        URL(string: "https://api.example.com/problems")!, method: "POST",
        headers: [
          "Content-Type": "application/json",
          "Idempotency-Key": report.id.uuidString,
        ],
        body: try report.intakeBody()))
    guard answer.status == 201 else { throw ReportRefused() }
    return nil    // or what the person has to know, such as "Open the link we mailed you."
  }

  init() { reporter.listenForShakes() }

  var body: some Scene {
    WindowGroup {
      HomeScreen(reportProblem: reporter.show)    // for a menu item
    }
  }
}

log.write("Sync started")
```

- An app must not hold a key of Kaido: whoever has the app has the key. Send to the app's own
  server, which adds the key and who reports it, or to Kaido's intake without a key.
- `intakeBody()` is the JSON that Kaido's intake takes: `text` and `logs`. A server that passes it
  on has to let 3 MiB through.
- Throw when the report was not taken. It is then kept, and the screen offers to send it again,
  with the same `id`. `unsentCount()` is for a badge on the menu item.
- Have a menu item too. The person can turn shaking off on the screen, and back on only there or
  in the app's settings: `@AppStorage(ProblemReporter.shakeKey) var shakes = true`.
- It takes a clear shake, back and forth a few times. A bump, a knock or walking does not open the
  screen. When iOS tells of a shake, the accelerometer runs for two seconds to see how strong it is,
  and never in the background. That asks the person for no permission. In a simulator, **Device >
  Shake** is enough.
- While text is edited, shaking does not open the screen: that is iOS's Shake to Undo.
- The log is in memory and ends with the app. It takes out what looks like a password, a token, a
  key or an address, or is called one. That is a net and no promise: do not write secrets to it, and
  nothing private.
- Say what the log holds in one plain line, which is shown by its switch:
  `ProblemReporter(log: log, logContents: String(localized: "What the app did in the last hour."))`.
  An empty log is not offered.
- Private text, such as what people say to each other, goes to a log of its own. The screen offers
  it with a switch that is off each time, and the person can read it before they turn it on:

  ```swift
  let conversation = LogCollector()

  ProblemReporter(
    log: log,
    privateLogs: [
      PrivateLog(
        name: "conversation.log", title: String(localized: "Attach what was said"),
        log: conversation)
    ]
  ) { report in … }
  ```

  It comes in `report.logs` like the other one. All logs of a report are at most 1 MiB together: if
  they are longer, the oldest lines are left out, of the app's own log first. A report that could
  not be sent is kept with the logs that were turned on for it.
- Call `await reporter.forget()` when a person signs out, so that the next one does not send
  their logs and reports.
- The screen is in English. To translate it, add its texts to the app's string catalog by hand:
  they are the keys in `ProblemReportScreen.swift`. An app that translated them before the log had a
  switch of its own has to add "Attach app version and device details" and "Attach the app's log".
  "Read it first" is now used for the app's log too. "Attach logs and device details", "Look at the
  logs" and "Logs" are gone.

## See an app's screens without a Mac

The workflow `screenshots.yml` builds an app, starts it in the simulator with the launch
arguments you give for each screen, and keeps the pictures as artifacts. Each device is a job of
its own. An app calls it from `.github/workflows/screenshots.yml`:

```yaml
name: Screenshots
on:
  workflow_dispatch:
  push:
    paths: [.github/workflows/screenshots.yml]
permissions:
  contents: read
jobs:
  screenshots:
    uses: kaperkunde/ios-common/.github/workflows/screenshots.yml@c208fe7c3816b8ebc7ea7b160ed183ba7fe9b4e2
    with:
      runner: '["self-hosted", "macOS"]'
      prepare: xcodegen generate
      scheme: MyApp
      devices: '["iPhone 17", "iPad Pro 13-inch (M5)"]'
      screens: |
        home -sampleData YES -screen home
        settings -sampleData YES -screen settings
```

- The workflow is called at a commit of `main`. An app gets a later change to it only when you put
  a newer commit there.
- `runner` has the labels of the Mac. It runs there or not at all. Keep a public app off your own
  Macs: anybody can propose a change to it.
- The app has to read the arguments itself, in a debug build:
  `UserDefaults.standard.bool(forKey: "sampleData")` and `.string(forKey: "screen")` give them.
  Show sample data without a sign-in or a server, and ask for no permission.
- A name has letters, digits, `-` and `_`. An argument cannot contain a space.
- A picture is taken once the screen no longer changes. The job fails, but keeps what it has, if
  a screen stays blank or the app quits. What the app printed is beside its picture.
- Pictures and logs of a public repository are public: sample data only.

To run it on a branch, change the list of screens in that file and push. Once the file is on the
default branch, a dispatch does it too. Then find the run and its jobs:

```bash
repo=<owner>/<app>
gh api -X POST "repos/$repo/actions/workflows/screenshots.yml/dispatches" -f ref=<branch>
gh api "repos/$repo/actions/workflows/screenshots.yml/runs?branch=<branch>" \
  --jq '.workflow_runs[0] | .id, .status, .conclusion'
gh api "repos/$repo/actions/runs/<run id>/jobs" --jq '.jobs[] | [.id, .name, .conclusion] | @tsv'
```

A cloud session often may not download artifacts, as GitHub keeps them on
`*.blob.core.windows.net`. So the log of each device's job has small copies of its pictures:

```bash
gh api "repos/$repo/actions/jobs/<job id>/logs" > job.log
for name in $(grep -oE ' picture:[A-Za-z0-9_-]+:' job.log | cut -d: -f2 | sort -u); do
  sed -n "s/^.* picture:$name://p" job.log | tr -d '\r' | base64 -d > "$name.jpg"
done
```

Where that host is allowed, the artifacts have them in full size, with what the app printed:

```bash
gh api "repos/$repo/actions/runs/<run id>/artifacts" --jq '.artifacts[] | [.id, .name] | @tsv'
gh api "repos/$repo/actions/artifacts/<artifact id>/zip" > screenshots.zip
```

## Send an app to TestFlight

The workflow `testflight.yml` archives an app, signs it with Apple's cloud signing, uploads it for
internal testers and tags the commit with its version. No Mac has to hold a certificate or a
profile. An app calls it from `.github/workflows/testflight.yml`:

```yaml
name: TestFlight
on:
  workflow_dispatch:
permissions:
  contents: write    # for the tag
jobs:
  testflight:
    uses: kaperkunde/ios-common/.github/workflows/testflight.yml@<commit of main>
    with:
      runner: '["self-hosted", "macOS"]'
      prepare: xcodegen generate
      scheme: MyApp
      entitlements: |
        MyApp.app: MyApp/MyApp.entitlements
        MyWidget.appex: MyWidget/MyWidget.entitlements
    secrets:
      TEAM_ID: ${{ secrets.APPLE_TEAM_ID }}
      ASC_KEY_ID: ${{ secrets.ASC_KEY_ID }}
      ASC_ISSUER_ID: ${{ secrets.ASC_ISSUER_ID }}
      ASC_KEY: ${{ secrets.ASC_KEY }}
```

- Put a full commit there, not a branch: this workflow gets a key to your Apple account. An app
  gets a later change only when you put a newer commit there.
- Start it only by hand or from a branch you trust, never from a pull request.
- The key is a team key of App Store Connect with the role Admin. Apple lets no lesser key use
  cloud signing. `ASC_KEY` is the whole text of its `.p8` file.
- The app has to exist in App Store Connect before the first upload.
- Name each bundle that has entitlements, the app and its extensions. One that is left out is
  uploaded without them, and the run says so. `$(AppIdentifierPrefix)`, `$(TeamIdentifierPrefix)`,
  `$(DEVELOPMENT_TEAM)`, `$(CFBundleIdentifier)` and `$(PRODUCT_BUNDLE_IDENTIFIER)` are filled in.
- The version is the next minor one after the highest tag: `1.4.2` gives `1.5.0`. Without a tag it
  is `1.0.0`, so tag an app that is further with its last version first. Tags like `v1.4.2` need
  `tag-prefix: v`. For a new major version, push a tag like `2.0.0` by hand: the next is `2.1.0`.
- Each `Info.plist` has to have `$(MARKETING_VERSION)` as `CFBundleShortVersionString` and
  `$(CURRENT_PROJECT_VERSION)` as `CFBundleVersion`. XcodeGen writes fixed ones unless
  `project.yml` says so. The run stops before the upload if they do not fit.
- The builds are for internal testers only: they cannot go to external ones or the App Store.
- The commit is tagged after the upload. If only the tag failed, run the failed job again.

## Work on it

`swift test` runs the tests that need no Apple system. CI runs those, and all of them on an iOS
simulator.
`scripts/test-ios.sh` does the latter on a Mac. CI runs for each pull request and on `main`. The
check to require is `CI result`.

This repository is public. What belongs to one app stays in that app: its names, addresses,
team id, and the requests of its server.

## When GitHub has no Mac free

CI's iOS job runs on GitHub's Mac. If that has not started after 5 minutes, or GitHub gave up on
it, `own-mac.yml` queues the same tests on a Mac of our own too. The first to start runs them, and
the other job is cancelled before it does. If our Mac has not started after 30 minutes, it is left
out. The run is then shown as cancelled, and `CI result` says whether the tests passed.

Only a pull request from a branch in this repository gets there. One from a fork waits for
GitHub's Mac, and so does `main`.

It is off until an owner of the organization has done all of this, in this order:

1. The Mac gives each job a new macOS virtual machine and deletes it afterwards. It has Xcode 27
   with an iOS simulator, and `jq`. The machine holds no credentials, and reaches neither the
   Mac's files nor the network at home or in the office. A runner that works on the Mac itself is
   not enough.
2. A runner for this repository alone is in a runner group of its own. Leave the groups of other
   repositories as they are. In the group, choose:
   - **Repository access**: only this repository, with **Allow public repositories** on.
   - **Workflow access**: **Selected workflows**, and only the line after `uses:` of the job
     `own-mac` in `ci.yml`, with the commit at its end.

   This is what keeps a stranger's code off the Mac: a pull request can put any label into a
   workflow of its own. If the group does not offer **Workflow access**, stop here.
3. The runner has a label that no other runner has. The label and the runner's name are public.
4. The repository variable `CI_MAC_RUNNER` has that label. Delete it to turn all of this off.

`ci.yml` calls `own-mac.yml` at a commit, so a change to that file does nothing by itself. Merge it
first. Then put the new commit of `main` into `ci.yml` and into the group's workflow access.

## Make a version

Versions are tags, and an app gets a change only from a new one. Once `main` is green:

```bash
git switch main && git pull
git tag 1.0.0
git push origin 1.0.0
```

The first is `1.0.0`. After that: the last number for a fix, the middle one for something new,
the first when an app has to change its code.
