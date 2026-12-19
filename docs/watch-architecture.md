# Apple Watch TVRemote architecture synthesis

## Problem

Apple Watch needs frequent TV controls while the existing iPhone `Remote` remains the only owner of pairing, Keychain identities, reconnect, TV selection and TV protocols. WatchConnectivity can be intermittent, and iOS currently calls `remote.suspend()` outside the active scene. The design must show honest reachability and delivery without copying credentials or silently queuing stale TV actions.

## Usage (caller's view)

The Watch app shows the selected TV name, phone reachability, TV online/offline state and a last command result. The first surface has direction keys, OK, Back, Home, Play/Pause, volume and mute. Power and input appear only when the phone snapshot advertises support for them.

```swift
@State private var session = WatchSessionModel()
@Environment(\.scenePhase) private var phase

var body: some View {
    WatchRemoteView(session: session)
        .onChange(of: phase, initial: true) { _, phase in
            if phase == .active { session.start() }
        }
}
```

```swift
Task { lastResult = await session.send(.direction(.up)) }
Task { lastResult = await session.send(.playPause) }
```

The iPhone bridge validates every command against the current selected TV and current capabilities. It returns `.delivered`, `.rejected`, `.offline`, or `.indeterminate`. A queued WatchConnectivity transfer is never reported as delivered.

## Shape

Use Candidate B's typed result and capability model as the base, with Candidate A's injected Watch transport and a deeper single phone adapter. The implementation has four concentrated boundaries.

1. `WatchProtocol.swift` is framework-free and compiled by the iOS and watch targets. It contains typed `WatchCommand`, `WatchCommandEnvelope`, `WatchDelivery`, `WatchSnapshot`, `WatchCapabilities`, and typed rejection reasons. It does not contain `TVKey`, raw host, port, certificate, private key, pairing code, or Keychain data. Direction is a dedicated four-case `WatchDirection` enum.
2. `WatchBridge.swift` is iOS-only and owns `WCSession`. It validates a command against the current selected TV and calls the existing `Remote` action. The existing fire-and-forget send maps to `.indeterminate` because TV receipt is not proven. No TV protocol code is imported by the Watch target.
3. `WatchSessionModel.swift` owns local reachability, pending command and last result. `WatchSessionTransport` is injectable for tests. The phone publishes TV selection, capabilities and TV status. The watch measures phone reachability locally.
4. `WatchRemoteView.swift` is status-first and maps only the typed model. It never sees dictionaries or `WCSession`.

Use `WCSession.sendMessage` for control requests because it gives an immediate reply or an explicit unreachable state. Use `updateApplicationContext` only for the latest `WatchSnapshot`. Do not use `transferUserInfo` for controls. The bridge includes a `selectionGeneration` in the phone snapshot and envelope. The phone rejects a command if the watch sent an older generation after the user switched TVs.

The phone's background policy is explicit. The first slice accepts commands only while `Remote.online` is true. If the iPhone scene has suspended the TV connection, the bridge returns `.rejected(.tvSessionUnavailable)` and the Watch shows that the iPhone app must reconnect. We do not silently change the existing lifecycle or wake a TV session from a background Watch request in this slice.

Public Watch API:

```swift
@MainActor
final class WatchSessionModel {
    init(transport: WatchSessionTransport? = nil)
    func start()
    func send(_ command: WatchCommand) async -> WatchDelivery
}

protocol WatchSessionTransport {
    var isReachable: Bool { get }
    func activate()
    func refresh()
    func snapshot() -> WatchSnapshot?
    func request(_ envelope: WatchCommandEnvelope, completion: @escaping (WatchDelivery) -> Void)
    func observe(_ handler: @escaping (WatchSnapshot) -> Void)
}
```

Phone-only surface:

```swift
@MainActor
final class PhoneWatchBridge {
    init(remote: Remote)
    func start()
    func stop()
    func publishSnapshot()
}
```

The bridge validates the current `Remote` directly. A command maps directly to one existing `Remote` action. `WatchDelivery` owns every externally visible failure. No extra `RemoteOperation` enum mirrors the public command list.

## Synthesis decision

Base: Candidate B, because both independent judges scored it higher for typed boundaries, capability gating and honest uncertain delivery. Grafted from Candidate A: injectable `WatchSessionTransport`, no silent command queue, and a single cohesive phone adapter. Rejected B's hand-synced `RemoteOperation`, duplicate `lastResult` ownership, public raw `WatchInputID` initializer and overlapping reply-loss reasons. Added a selection generation and an explicit foreground/background policy because both judges identified those gaps.

## Tradeoffs accepted

- We accept that the first slice works only while the iPhone has an online TV session. This preserves the existing iOS lifecycle and avoids inventing a background reconnect policy.
- We accept that the current `Remote.send` cannot prove TV receipt for every key. The Watch reports `indeterminate` where the channel is fire-and-forget instead of claiming delivery.
- We accept one opaque selected-TV generation rather than Watch-side TV selection. This keeps identity and pairing on iOS and prevents stale commands after a TV switch.
- We accept a small framework-free protocol copy in the two targets because it keeps WatchConnectivity and iOS implementation details out of the Watch UI.

## Alternatives considered

- Copying `RemoteIdentity` and opening TLS from the Watch was rejected because it duplicates pairing, exposes private credentials and fails when the Watch is off the TV LAN.
- Using `transferUserInfo` as a command queue was rejected because delayed direction, power or volume actions are unsafe and cannot truthfully indicate TV delivery.
- Reusing `QuickAccess` was rejected because it only supports a short-lived subset of playback and volume and has a different lifecycle from an interactive Watch session.

## Open questions and risks

- A future release may need an explicit iPhone background reconnect mode if Watch control while the phone is locked is required.
- Current `Remote` send methods do not expose per-key TV acknowledgements, so `.indeterminate` will be common until that protocol is extended.

## Implemented first slice

The iOS target embeds a watchOS 10 single-target app. The phone publishes the selected TV through `updateApplicationContext`. The watch reads `receivedApplicationContext` after activation and asks for a fresh snapshot via `sendMessage` when active, when reachability returns, or on retry. A newer context supersedes an outstanding reply. The app also refreshes after a stale selection or a disconnected TV. Only a user action sends a control command. The phone rejects commands with a missing or stale selection, an offline TV, or an unsupported capability. The combined play/pause key is hidden on Samsung. No command is queued for later delivery.
