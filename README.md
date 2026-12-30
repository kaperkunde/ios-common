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

All of it builds on Linux too, so that an app can test its own logic there, except
`URLSessionWebSocket` and `KeychainStore`.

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
    uses: kaperkunde/ios-common/.github/workflows/screenshots.yml@1.0.0
    with:
      runner: '["self-hosted", "macOS"]'
      prepare: xcodegen generate
      scheme: MyApp
      devices: '["iPhone 17", "iPad Pro 13-inch (M5)"]'
      screens: |
        home -sampleData YES -screen home
        settings -sampleData YES -screen settings
```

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

## Work on it

`swift test` runs the tests that need no Apple system. CI runs those, and all of them on an iOS
simulator.

This repository is public. What belongs to one app stays in that app: its names, addresses,
team id, and the requests of its server.

## Make a version

Versions are tags, and an app gets a change only from a new one. Once `main` is green:

```bash
git switch main && git pull
git tag 1.0.0
git push origin 1.0.0
```

The first is `1.0.0`. After that: the last number for a fix, the middle one for something new,
the first when an app has to change its code.
