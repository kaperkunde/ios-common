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
