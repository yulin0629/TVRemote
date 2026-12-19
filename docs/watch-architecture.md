# Apple Watch remote

## Decision

Keep TV selection, credentials and both TV protocols on the paired iPhone. The watch has one fixed control surface. The Digital Crown controls TV volume when available. The device name opens a separate detail view for less frequent actions. Samsung exposes separate Play and Pause commands. Only a phone-advertised power capability enables Power.

The watch uses [WatchConnectivity](https://developer.apple.com/documentation/watchconnectivity/transferring-data-with-watch-connectivity) for interactive requests. A standalone TV socket would duplicate pairing and require access to low-level networking that [watchOS restricts](https://developer.apple.com/documentation/technotes/tn3135-low-level-networking-on-watchos). The tradeoff is that the iPhone must be reachable and on the TV network.

## Authorization and lifecycle

- The default path requires the iPhone app's active TV session. Suspending the UI still closes the connection and stops discovery.
- The optional Watch grant covers one TV. It stores a copy of its pinned pairing in the iPhone's local Keychain with [AfterFirstUnlockThisDeviceOnly](https://developer.apple.com/documentation/security/ksecattraccessibleafterfirstunlockthisdeviceonly). The ordinary pairing keeps its original protection. The grant survives a relaunch and remains available after the first unlock following a restart. A manual disconnect, explicit switch, re-pair, forget or opt-out removes it. Restoration favors this TV even if another paired TV advertises first.
- Live Activities and Control Center have a separate limited lifetime and smaller command set. Neither feature grants permission to the other.
- The iPhone activates the bridge at application launch, including launches without a window. With a valid grant, a background key opens a connection to the last selected TV, checks its identity, writes at most one command and closes. This path does not pair, poll in the background or try a different TV.

## Request and response

The shared types in [WatchProtocol.swift](../TVRemote/WatchProtocol.swift) carry the display name, capabilities, status, optional audio feedback, an opaque selection generation and typed requests. No pairing secrets or connection parameters are required on the watch. The watch measures phone reachability locally. A green dot indicates an active TV session. An orange dot indicates permission to attempt a connection when tapped.

- Application context holds the latest snapshot. Activation, recovery and manual retry request a fresh snapshot. Retry never sends a key.
- Only interactive messages carry keys. The phone checks the selection, capability and age. Missing timestamps, commands older than five seconds and clock leads greater than two seconds fail closed. Update both apps together. The watch does not use deferred transfers.
- The watch allows four outstanding replies so a volume tap need not wait for the previous reading. The phone serializes overlapping background operations in arrival order. A following operation can wait at most two seconds before its write, including connection time. A failed predecessor cancels waiting operations. Power cannot wait behind another key. Authorization and freshness are checked again after the handshake.
- Newer state supersedes older replies. A successful socket write does not prove that the TV acted. Volume and mute indicators use receiver feedback. Keys without confirmation remain indeterminate.

[Verification and physical-device limits](verification.md#apple-watch)
