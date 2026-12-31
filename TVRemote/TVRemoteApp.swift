import SwiftUI

// A Watch message can launch the phone without ever presenting a window.
@MainActor
final class PhoneDelegate: NSObject, UIApplicationDelegate {
    let remote = Remote()
    lazy var bridge = PhoneWatchBridge(remote: remote)

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        bridge.start()
        return true
    }
}

@main
struct TVRemoteApp: App {
    @Environment(\.scenePhase) private var phase
    @UIApplicationDelegateAdaptor(PhoneDelegate.self) private var phone
    private var remote: Remote { phone.remote }

    var body: some Scene {
        WindowGroup {
            RemoteView(remote: remote)
                .onChange(of: phone.bridge.snapshot(), initial: true) { _, _ in phone.bridge.publishSnapshot() }
        }
            .onChange(of: phase, initial: true) { _, newPhase in
                if newPhase == .active { remote.resume() }
                if newPhase != .active && remote.voice.state != .idle { remote.voice.stop() }
                if newPhase == .background { remote.suspend() }
            }
    }
}

struct RemoteView: View {
    let remote: Remote
    @State private var report: IssueReport?
    @State private var usage = false
    @State private var devices = false
    @State private var keyboard = false
    @State private var youtubeSheet: YouTubeLounge?
    @State private var feedback = 0
    @State private var volumeHelp = false
    @State private var quickHelp = false
    @State private var watchHelp = false
    @State private var watchTarget: UUID?
    @AppStorage("offeredWatchAccess") private var offeredWatchAccess = false
    @State private var youtubeHelp = false
    @AppStorage("inlineYouTube") private var youtubeInline = false
    @AppStorage("remoteLayout") private var layout: RemoteLayout = .classic
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var panel: Panel?
    @State private var afterDismiss: (() -> Void)?
    @State private var adjustment: RemoteAdjustment?
    @State private var navigating = false

    private enum Panel: String, Identifiable {
        case more, apps
        var id: String { rawValue }
    }

    private var classic: Bool { layout == .classic }
    private var dark: Bool { scheme == .dark }
    private var ink: Color { dark ? .white : Color(red: 0.14, green: 0.20, blue: 0.22) }
    private var face: Color {
        if dark { return Color(red: 0.165, green: 0.19, blue: 0.22) }
        return Color(red: 1, green: 0.998, blue: 0.982)
    }
    private var accent: Color { dark ? Color(red: 0.58, green: 0.91, blue: 0.87) : Color(red: 0.08, green: 0.39, blue: 0.37) }
    private var usable: Bool { remote.online && !remote.standby && !remote.powerBusy }
    private var unpaired: Bool { remote.library.known.isEmpty && !remote.online }
    private var hasPlayer: Bool { remote.online && !remote.standby && remote.playback.playing != nil }
    private var inlineAllowed: Bool { !classic && hasPlayer && youtubeInline && !remote.isSamsung }
    private var canLaunch: Bool { usable && remote.control.features.contains(.links) }
    private var netflix: Bool { remote.control.appPackage == "com.netflix.ninja" }
    private var presenting: Bool { devices || keyboard || youtubeSheet != nil || report != nil || panel != nil }
    private var editingTime: Bool { adjustment == .time }
    private var playbackTint: Color {
        guard !classic && hasPlayer else { return accent }
        return dark ? Color(red: 1, green: 0.815, blue: 0.635) : Color(red: 0.63, green: 0.28, blue: 0.11)
    }

    private var remoteScreen: some View {
        GeometryReader { geometry in
            let m = RemoteMetrics(size: geometry.size, classic: classic)
            VStack(spacing: m.gap) {
                header
                    .frame(height: m.header)
                if remote.showingStandby && !classic {
                    standbyPanel(compact: geometry.size.height < 450)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if m.wide {
                    HStack(spacing: m.margin) {
                        workspace(m)
                        commands(m).frame(width: m.rail)
                    }
                } else {
                    workspace(m)
                    commands(m)
                }
            }
            .padding(.horizontal, m.margin)
            .padding(.vertical, m.inset)
            .frame(width: min(m.limit, geometry.size.width), height: geometry.size.height)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(presenting)
            .allowsHitTesting(!presenting)
        }
        .background(layout.background(dark: dark, playing: hasPlayer && !navigating).ignoresSafeArea())
        .foregroundStyle(ink)
        .buttonStyle(RemotePress())
        .sensoryFeedback(.impact(weight: .light), trigger: feedback)
    }

    private var interactiveScreen: some View {
        remoteScreen
        .onChange(of: presenting) { _, visible in
            if visible { remote.stopDrift(); remote.voice.stop(); adjustment = nil }
        }
        .sheet(item: $panel, onDismiss: {
            let action = afterDismiss
            afterDismiss = nil
            action?()
        }) { sheet in
            options(sheet)
        }
        .onChange(of: remote.playback.position?.trackID) {
            navigating = false
            if editingTime { adjustment = nil }
        }
        .onChange(of: layout) {
            adjustment = nil
            navigating = false
            remote.stopDrift()
            remote.endHold()
        }
        .onChange(of: remote.watchSelection) {
            adjustment = nil
            navigating = false
            afterDismiss = nil
            watchHelp = false
        }
        .onChange(of: phase) { if phase != .active { adjustment = nil } }
        .onChange(of: inlineAllowed) {
            if !inlineAllowed && youtubeSheet == nil { remote.playback.youtube?.close() }
        }
        .task(id: inlineAllowed ? remote.playback.youtube?.id : nil) {
            if inlineAllowed { remote.playback.youtube?.startIfNeeded() }
        }
    }

    private var screenWithPanels: some View {
        interactiveScreen
        .alert("volume_question", isPresented: $volumeHelp) {
            Button("got_it", role: .cancel) {}
        } message: {
            Text("volume_guide")
        }
        .task(id: watchOffer) {
            guard let target = watchOffer else { return }
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            guard !Task.isCancelled, watchOffer == target else { return }
            offerWatch()
        }
        .alert("watch_prompt", isPresented: $watchHelp) {
            Button("enable") {
                guard watchTarget == remote.watchSelection, remote.watchID == nil else { return }
                remote.toggleWatch()
            }
            Button("cancel", role: .cancel) {}
        } message: {
            Text("watch_permission")
        }
        .alert("lock_prompt", isPresented: $quickHelp) {
            Button("enable") { remote.toggleQuick() }
            Button("cancel", role: .cancel) {}
        } message: {
            Text("lock_permission")
        }
        .sheet(item: $report) { ReportSheet(report: $0) }
        .sheet(isPresented: $usage) { UsageSheet(remote: remote) }
        .sheet(isPresented: $devices) { DeviceSheet(remote: remote) }
        .sheet(isPresented: $keyboard) { KeyboardSheet(remote: remote) }
    }

    var body: some View {
        screenWithPanels
        .alert("youtube_prompt", isPresented: $youtubeHelp) {
            Button("show_controls") { youtubeInline = true }
            Button("open_once") { youtubeSheet = remote.playback.youtube }
            Button("cancel", role: .cancel) {}
        } message: {
            Text("youtube_permission")
        }
        .sheet(item: $youtubeSheet, onDismiss: {
            if !inlineAllowed { remote.youtube?.close() }
        }) { lounge in
            YouTubeSheet(lounge: lounge, remote: remote) { key in
                guard remote.youtube === lounge, lounge.phase == .kids else { return }
                press(key)
            }
        }
        .onChange(of: remote.youtube?.id) {
            youtubeSheet = nil
            youtubeHelp = false
        }
        .onChange(of: remote.control.keyboardRequest) { _, count in
            guard count > 0, remote.online, !devices, panel == nil, report == nil, youtubeSheet == nil,
                  remote.voice.state == .idle else { return }
            keyboard = true
        }
        .onChange(of: remote.control.appPackage) { _, _ in
            if remote.control.keyboardRequest == 0 { keyboard = false }
        }
        .onChange(of: remote.standby) { _, sleeping in
            if sleeping { panel = nil; devices = false; keyboard = false; youtubeSheet = nil }
        }
        .onChange(of: remote.state) { _, state in
            if state == .online { devices = false }
            if state != .online { keyboard = false }
            if state == .code { devices = true }
        }
    }

    private var watchOffer: UUID? {
        guard remote.hasWatch, !offeredWatchAccess, remote.online, !remote.inBackground, !remote.standby,
              remote.watchID == nil, !presenting, !watchHelp, !volumeHelp, !quickHelp, !youtubeHelp else { return nil }
        return remote.watchSelection
    }

    private func offerWatch() {
        offeredWatchAccess = true
        watchTarget = remote.watchSelection
        watchHelp = true
    }

    private var statusText: String {
        guard usable else { return remote.status }
        if remote.isSamsung { return remote.youtube == nil ? String(localized: "connected_samsung") : String(localized: "connected_youtube") }
        switch remote.voice.state {
        case .waiting: return String(localized: "voice_wait")
        case .listening: return String(localized: "voice_speak")
        case .finishing, .processing: return String(localized: "finishing_voice")
        case .idle: break
        }
        if let playing = remote.playback.playing {
            let state = playing ? String(localized: "playing") : String(localized: "paused")
            if let app = remote.playback.appName { return "\(app) · \(state)" }
            return state
        }
        switch remote.control.appPackage {
        case "com.google.android.youtube.tv": return String(localized: "connected_youtube")
        case "com.netflix.ninja": return String(localized: "connected_netflix")
        case "com.google.android.apps.tv.launcherx": return String(localized: "connected_home")
        default: return remote.status
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { devices = true } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(remote.selected.map(remote.library.name) ?? String(localized: "choose_tv"))
                            .font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.66)
                        Image(systemName: "chevron.down").font(.footnote.bold())
                    }
                    HStack(spacing: 6) {
                        Circle().fill(remote.showingStandby ? Color.orange : remote.online ? .green : .secondary)
                            .frame(width: 7, height: 7)
                        Text(statusText).font(.footnote).foregroundStyle(ink.opacity(0.78))
                            .lineLimit(1).minimumScaleFactor(0.68)
                    }
                }
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }.accessibilityIdentifier("devices")
            Spacer(minLength: 0)
            if usable && remote.control.features.contains(.voice) { voiceButton }
            let showPower = remote.showSavedPower
            if (remote.state == .offline && !remote.standby) || showPower, let tv = remote.selected {
                if showPower {
                    Button { remote.wake(tv) } label: {
                        Image(systemName: "power").font(.title3.bold()).frame(width: 46, height: 46)
                            .foregroundStyle(.white).background(Color(red: 0.13, green: 0.47, blue: 0.38), in: Circle())
                    }
                    .accessibilityLabel("turn_on").accessibilityIdentifier("wake-saved")
                }
                if remote.state == .offline {
                    Button("retry_connection") { remote.reconnect(tv) }
                        .font(.headline).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 11)
                        .frame(minHeight: 44).background(face, in: Capsule()).disabled(remote.powerBusy)
                }
            } else if remote.showingStandby && !classic {
                moreButton(label: false).frame(width: 48, height: 46)
            } else {
                let wake = remote.showingStandby
                let supported = remote.control.features.contains(.power) && remote.control.powerOn != nil
                    && (!wake || remote.control.canWake != false)
                Button {
                    guard supported, !remote.powerBusy else { return }
                    feedback += 1
                    remote.send(wake ? .wake : .power)
                } label: {
                    Group {
                        if remote.powerBusy { ProgressView() }
                        else { Image(systemName: "power").font(.system(size: 22, weight: .semibold)) }
                    }
                    .frame(width: 48, height: 48)
                    .foregroundStyle(wake && supported ? .white : supported ? Color.red : ink.opacity(0.65))
                    .background(wake && supported ? Color(red: 0.13, green: 0.47, blue: 0.38) : face, in: Circle())
                    .shadow(color: .black.opacity(0.09), radius: 3, y: 2)
                }
                .accessibilityLabel(wake ? String(localized: "turn_on") : String(localized: "power"))
                .disabled(!supported || remote.powerBusy || (!remote.online && !wake))
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func standbyPanel(compact: Bool) -> some View {
        let diameter: CGFloat = compact ? 82 : 122
        let spacing: CGFloat = compact ? 8 : 15
        return VStack(spacing: compact ? 8 : 20) {
            if remote.control.canWake != false {
                Button {
                    feedback += 1
                    remote.send(.wake)
                } label: {
                    VStack(spacing: compact ? 7 : 17) {
                        Image(systemName: "power").font(.system(size: compact ? 34 : 48, weight: .medium))
                            .frame(width: diameter, height: diameter)
                            .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.21))
                            .background(Color(red: 0.72, green: 0.84, blue: 0.98), in: Circle())
                            .background {
                                ForEach(1...4, id: \.self) { step in
                                    Circle().stroke(ink.opacity(0.25 - Double(step) * 0.045), lineWidth: 1)
                                        .padding(-CGFloat(step) * spacing)
                                }
                            }
                            .padding(.vertical, spacing * 4)
                        Text(remote.powerBusy ? "checking_power" : "turn_on").font(.title2.bold())
                    }
                }.accessibilityLabel("turn_on").disabled(remote.powerBusy)
                if remote.isSony {
                    if remote.error == nil {
                        Text(remote.powerBusy ? "waiting_tv" : "wake_support")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    Text(remote.isSamsung ? String(localized: "wake_support") : String(localized: "cec"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                Label("no_wake", systemImage: "tv").font(.title2.bold())
                Text("power_retry").foregroundStyle(.secondary)
            }
            if let error = remote.error { Text(error).foregroundStyle(.red).font(.footnote) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .multilineTextAlignment(.center)
    }

    private var notice: String? {
        if let text = remote.error ?? remote.voice.notice { return text }
        if remote.standby && remote.control.canWake == false { return String(localized: "cannot_wake") }
        return nil
    }

    private func workspace(_ m: RemoteMetrics) -> some View {
        GeometryReader { g in
            let track = !classic && hasPlayer ? remote.playback.position : nil
            ZStack {
                Group {
                    if let track, !navigating {
                        PlaybackScene(remote: remote, position: track, accent: playbackTint,
                                      adjustment: $adjustment, controls: { youtubeControls },
                                      directions: { switchPlayer() })
                            .disabled(!usable || presenting)
                            .id(track.trackID)
                    } else {
                        navigation(m, size: g.size, track: track)
                    }
                }
                .frame(width: g.size.width, height: g.size.height)
                .opacity(adjustment == nil || editingTime ? 1 : 0)
                .allowsHitTesting(adjustment == nil || editingTime)
                .accessibilityHidden(adjustment != nil && !editingTime)
                if case let .volume(level, maximum) = adjustment {
                    VolumeReadout(level: level, maximum: maximum, accent: accent)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                if let notice, adjustment == nil {
                    Text(notice)
                        .font(.footnote.weight(.medium)).multilineTextAlignment(.center)
                        .padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        .frame(maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func navigation(_ m: RemoteMetrics, size: CGSize, track: CastPosition?) -> some View {
        let player = track != nil
        let compact = size.height < 325
        let shortcuts = !classic && canLaunch && !hasPlayer && !netflix && !compact
        let controls = !classic && hasPlayer && !player && remote.playback.youtube != nil && !compact
        let heading = player && !compact && remote.playback.title != nil
        let top: CGFloat = shortcuts ? (size.height >= 430 ? 105 : 64) : controls ? 72 : heading ? 44 : 0
        let footer: CGFloat = player ? 54 : 0
        let available = max(1, size.height - top - footer)
        let diameter = min(m.pad, size.width, available)
        return VStack(spacing: 0) {
            if shortcuts {
                VStack(alignment: .leading, spacing: 10) {
                    if top > 70 {
                        Text("frequent_apps").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        ForEach(remote.shortcuts.prefix(3)) { shortcut($0) }
                    }.frame(height: min(59, top - 10))
                }.frame(height: top)
            } else if controls {
                youtubeControls.frame(height: top)
            } else if heading, let title = remote.playback.title {
                Text(verbatim: title).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: top)
            }
            if unpaired {
                connectPad(diameter)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                DirectionPad(size: diameter, face: face, accent: accent, remote: remote,
                             press: press, dynamic: !classic)
                    .environment(\.layoutDirection, .leftToRight)
                    .disabled(!usable || adjustment != nil || presenting)
                    .opacity(usable ? 1 : 0.42)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: shortcuts ? .bottom : .center)
                    .id(remote.selected?.id)
            }
            if player {
                switchPlayer().frame(width: min(116, size.width * 0.43))
                    .frame(maxWidth: .infinity, minHeight: footer, alignment: .trailing)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    // Until a TV is paired the pad has nothing to control, so it becomes the way in.
    private func connectPad(_ size: CGFloat) -> some View {
        let roomy = size >= 270
        return Button { devices = true } label: {
            VStack(spacing: 14) {
                if roomy {
                    Image(systemName: "tv").font(.system(size: size * 0.13, weight: .medium)).foregroundStyle(accent)
                }
                Text("connect_tv").font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(dark ? Color(red: 0.08, green: 0.12, blue: 0.15) : .white)
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    .frame(width: size * (roomy ? 0.66 : 0.82))
                    .background(accent, in: Capsule())
                if roomy {
                    VStack(spacing: 3) {
                        Text("setup_wifi")
                        Text("setup_no_app")
                    }
                    .font(.footnote).foregroundStyle(ink.opacity(0.78)).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.7).frame(width: size * 0.68)
                }
            }
            .frame(width: size, height: size)
            .background(face, in: Circle())
            .shadow(color: .black.opacity(0.13), radius: 8, y: 6)
            .contentShape(Circle())
        }
        .accessibilityLabel("connect_tv")
        .accessibilityHint(Text("setup_wifi"))
        .accessibilityIdentifier("connect-tv")
    }

    private func switchPlayer() -> some View {
        Button {
            remote.stopDrift()
            remote.endHold()
            navigating.toggle()
        } label: {
            Label(navigating ? "return_player" : "directions", systemImage: navigating ? "play.rectangle" : "dpad")
                .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.65)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(playbackTint).background(playbackTint.opacity(0.11), in: Capsule())
        }
        .accessibilityIdentifier(navigating ? "show-player" : "show-directions")
        .disabled(!usable || adjustment != nil)
    }

    @ViewBuilder private var youtubeControls: some View {
        if let lounge = remote.playback.youtube {
            if youtubeInline {
                YouTubeActions(lounge: lounge, face: face, tint: playbackTint) { youtubeSheet = lounge }
            } else {
                Button { youtubeHelp = true } label: {
                    Label("youtube_settings", systemImage: "play.rectangle.fill")
                        .font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 15)
                        .frame(minHeight: 44).background(face, in: Capsule())
                }.accessibilityIdentifier("youtube-settings")
            }
        }
    }

    @ViewBuilder
    private func commands(_ m: RemoteMetrics) -> some View {
        VStack(spacing: m.gap) {
            if classic {
                HStack(spacing: 12) {
                    utilityKey(.back, "arrow.uturn.left", "back")
                    utilityKey(.home, "house.fill", "home")
                    moreButton(label: true)
                }.frame(height: m.row)
                HStack(spacing: 12) {
                    transportEdge(back: true)
                    mediaButton
                    transportEdge(back: false)
                }.frame(height: m.row)
                    .environment(\.layoutDirection, .leftToRight)
                    .disabled(!usable)
            } else {
                HStack(spacing: 4) {
                    utilityKey(.back, "arrow.uturn.left", "back")
                    utilityKey(.home, "house.fill", "home")
                    mediaButton.frame(width: remote.isSamsung ? 100 : min(104, max(68, m.rail * 0.25)))
                        .disabled(!usable)
                    Button { panel = .apps } label: {
                        Image(systemName: "square.grid.2x2").keyIcon()
                    }.accessibilityLabel("apps").accessibilityIdentifier("remote-apps")
                        .disabled(!usable || (!canLaunch && remote.youtube == nil))
                    moreButton(label: false)
                }.frame(height: m.row)
                    .opacity(adjustment == nil || editingTime ? 1 : 0.16)
                    .allowsHitTesting(adjustment == nil)
            }
            // A partial Kids sheet exposes the underlying controls to UIAccessibility.
            // Leave their space in the layout but mount only the sheet's volume controls.
            if youtubeSheet?.phase == .kids {
                Color.clear.frame(height: m.row)
            } else {
                VolumePanel(remote: remote, control: remote.control, accent: accent, press: press,
                            classic: classic, adjustment: $adjustment)
                    .frame(height: m.row)
                    .environment(\.layoutDirection, .leftToRight)
                    .disabled(!usable || !remote.control.features.contains(.volume) || editingTime || presenting)
                    .opacity(usable && remote.control.features.contains(.volume) ? 1 : 0.45)
                    .id(remote.selected?.id)
            }
            if classic {
                HStack(spacing: 12) {
                    if remote.isSamsung {
                        Button {
                            guard let lounge = remote.youtube else { return }
                            youtubeSheet = lounge
                        } label: {
                            Label("youtube_settings", systemImage: "play.rectangle.fill").remoteKey(face)
                        }
                        .accessibilityLabel("youtube_settings")
                        .accessibilityIdentifier(remote.youtube == nil ? "youtube-unavailable" : "youtube-settings")
                        .disabled(remote.youtube == nil)
                        inputButton
                    } else {
                        shortcut(.youtube)
                        shortcut(.netflix)
                    }
                }
                .frame(height: m.row).disabled(!usable)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: .infinity)
    }

    private func utilityKey(_ key: TVKey, _ name: String, _ label: LocalizedStringKey) -> some View {
        Button { press(key) } label: {
            if classic { Label(label, systemImage: name).remoteKey(face) }
            else { Image(systemName: name).keyIcon() }
        }.accessibilityLabel(Text(label)).disabled(!usable)
    }

    private func moreButton(label: Bool) -> some View {
        Button { panel = .more } label: {
            if label { Label("more", systemImage: "ellipsis").remoteKey(face) }
            else { Image(systemName: "ellipsis").keyIcon() }
        }
        .accessibilityLabel("more")
        .accessibilityIdentifier("more")
    }

    private var voiceButton: some View {
        let state = remote.voice.state
        let listening = if case .listening = state { true } else { false }
        return Button {
            feedback += 1
            remote.toggleVoice()
        } label: {
            Group {
                if state != .idle && !listening { ProgressView().tint(.white) }
                else { Image(systemName: listening ? "stop.fill" : "mic.fill").font(.system(size: 20)) }
            }
            .foregroundStyle(Color.white)
            .frame(width: 46, height: 46)
            .background(listening ? Color.red : Color(red: 0.1, green: 0.41, blue: 0.39), in: Circle())
        }
        .accessibilityLabel(state == .idle ? String(localized: "voice_search") : listening ? String(localized: "end_voice") : String(localized: "cancel_voice"))
        .accessibilityHint(state == .idle ? String(localized: "voice_hint") : "")
        .accessibilityIdentifier("voice-search")
    }

    @ViewBuilder private var mediaButton: some View {
        if remote.isSamsung {
            HStack(spacing: 5) {
                ForEach([TVKey.play, .pause], id: \.rawValue) { key in
                    Button { press(key) } label: {
                        Image(systemName: key == .play ? "play.fill" : "pause.fill")
                            .font(.system(size: 17, weight: .bold))
                            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
                            .foregroundStyle(mediaInk)
                            .background(mediaFace, in: Capsule())
                    }.accessibilityLabel(key == .play ? String(localized: "play") : String(localized: "pause"))
                }
            }.environment(\.layoutDirection, .leftToRight)
        } else {
            let playing = hasPlayer ? remote.playback.playing : nil
            Button(action: togglePlayback) {
                Image(systemName: playing.map { $0 ? "pause.fill" : "play.fill" } ?? "playpause.fill")
                    .font(.system(size: 21, weight: .bold)).contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: 52, maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
                    .foregroundStyle(classic || hasPlayer ? mediaInk : playbackTint)
                    .background(classic || hasPlayer ? mediaFace : ink.opacity(0.09), in: Capsule())
            }
            .accessibilityLabel(playing.map { $0 ? String(localized: "pause") : String(localized: "play") } ?? String(localized: "play_pause"))
            .accessibilityIdentifier(netflix && !hasPlayer ? "netflix-toggle" : "media-toggle")
        }
    }

    private var mediaInk: Color { dark ? Color(red: 0.08, green: 0.12, blue: 0.15) : .white }
    private var mediaFace: Color { classic && !dark ? Color(red: 0.16, green: 0.32, blue: 0.31) : playbackTint }

    private func transportEdge(back: Bool) -> some View {
        let track = hasPlayer ? remote.playback.position : nil
        let symbol = track == nil ? (back ? "backward.fill" : "forward.fill") : (back ? "gobackward.10" : "goforward.10")
        return Button {
            if let track {
                skip(back ? -10 : 10, from: track)
            } else {
                press(back ? .rewind : .fastForward)
            }
        } label: {
            Image(systemName: symbol).font(.system(size: track == nil ? 19 : 25, weight: .medium))
                .remoteKey(face)
        }
        .accessibilityLabel(back ? String(localized: "rewind") : String(localized: "fast_forward"))
        .accessibilityIdentifier(back ? "transport-back" : "transport-forward")
        .accessibilityValue(track == nil ? "" : Duration.seconds(10).formatted(.units(allowed: [.seconds])))
        .disabled(!remote.isSamsung && track == nil)
    }

    private func skip(_ delta: Double, from position: CastPosition) {
        guard usable, phase == .active else { return }
        feedback += 1
        remote.playback.seek((remote.playback.seekTarget ?? position.current) + delta, from: position)
    }

    private func shortcut(_ app: AppShortcut) -> some View {
        let name = app.name
        let current = remote.online && remote.control.appPackage == app.package
        return Button {
            guard canLaunch else { return }
            feedback += 1
            remote.launch(app.link)
            panel = nil
        } label: {
            HStack(spacing: 6) {
                if name == "YouTube" {
                    Image(systemName: "play.rectangle.fill").foregroundStyle(.red)
                }
                Text(verbatim: name).font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(name == "NETFLIX" ? .red : ink)
                if current { Circle().fill(accent).frame(width: 7, height: 7) }
            }.remoteKey(face)
        }
        .accessibilityLabel(name)
        .accessibilityValue(current ? String(localized: "active") : "")
        .disabled(current || !canLaunch)
    }

    private var inputButton: some View {
        Button { press(.input) } label: {
            Label("input_source", systemImage: "rectangle.portrait.and.arrow.forward").remoteKey(face)
        }
        .accessibilityLabel("input_source")
    }

    private func togglePlayback() {
        guard usable else { return }
        feedback += 1
        if let playing = remote.playback.playing {
            remote.send(playing ? .pause : .play)
            remote.playback.refreshAfterKey()
        } else {
            remote.send(.playPause)
        }
    }

    private func showAfterClosing(_ action: @escaping () -> Void) {
        afterDismiss = action
        panel = nil
    }

    private func options(_ sheet: Panel) -> some View {
        NavigationStack {
            List {
                if sheet == .more {
                    Section("remote_layout") {
                        LayoutPicker(selection: $layout) { panel = nil }
                            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                }
                if usable {
                    if sheet == .apps && canLaunch {
                        Section {
                            LazyVGrid(columns: [GridItem(spacing: 10), GridItem()], spacing: 10) {
                                ForEach(remote.shortcuts) { shortcut($0).frame(height: 56) }
                            }.buttonStyle(.plain)
                        }
                    }
                    if sheet == .more && remote.control.features.contains(.ime) {
                        Button("keyboard", systemImage: "keyboard") { showAfterClosing { keyboard = true } }
                    }
                    if let lounge = remote.youtube {
                        Section {
                            Button("youtube_settings", systemImage: "play.rectangle.fill") {
                                showAfterClosing {
                                    guard remote.youtube === lounge else { return }
                                    if !classic && hasPlayer && !youtubeInline && !remote.isSamsung { youtubeHelp = true }
                                    else { youtubeSheet = lounge }
                                }
                            }.accessibilityIdentifier("youtube-settings")
                        }
                    }
                }
                if sheet == .more {
                    moreControls
                    Section {
                        HelpLinks.support
                        HelpLinks.privacy
                        Button("report_issue", systemImage: "exclamationmark.bubble") {
                            showAfterClosing { report = IssueReport(remote: remote) }
                        }
                        Button("usage_log", systemImage: "chart.bar") { showAfterClosing { usage = true } }
                            .accessibilityIdentifier("usage-log")
                    }
                }
            }
            .task(id: usable && sheet == .more ? remote.selected?.id : nil) {
                if usable && sheet == .more { await remote.loadHDMIInputs() }
            }
            .onDisappear { if sheet == .more { remote.closeInputs() } }
            .navigationTitle(sheet == .more ? Text("more") : Text("apps"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("done") { panel = nil } }
            }
        }
        .tint(accent)
        .presentationDetents(sheet == .more ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var inputSection: some View {
        Section {
            Button("switch_input", systemImage: "rectangle.portrait.and.arrow.forward") { press(.input); panel = nil }
                .disabled(remote.sonyInputs?.busy == true)
            if let inputs = remote.sonyInputs, !inputs.ports.isEmpty {
                SonyInputControls(inputs: inputs) { key in
                    guard remote.sonyInputs === inputs else { return }
                    press(key)
                    panel = nil
                }
                .id(ObjectIdentifier(inputs))
            }
        } footer: {
            if let notice = remote.sonyInputs?.notice {
                Text(notice).foregroundStyle(.primary).accessibilityIdentifier("sony-notice")
            } else if remote.sonyInputs?.ports.isEmpty ?? true {
                Text("input_requires")
            }
        }
    }

    @ViewBuilder private var moreControls: some View {
        if usable {
            if remote.control.sony == true { inputSection }
            Section {
                if !classic, let track = remote.playback.position {
                    Button("rewind", systemImage: "gobackward.10") { skip(-10, from: track); panel = nil }
                    Button("fast_forward", systemImage: "goforward.10") { skip(10, from: track); panel = nil }
                } else if !hasPlayer && (!classic || !remote.isSamsung) {
                    Button("rewind", systemImage: "backward.fill") { press(.rewind); panel = nil }
                    Button("fast_forward", systemImage: "forward.fill") { press(.fastForward); panel = nil }
                }
                if !classic && remote.control.features.contains(.volume) {
                    Button("quieter", systemImage: "minus") { press(.quieter) }
                    Button("louder", systemImage: "plus") { press(.louder) }
                }
                if remote.control.volumeUnavailable {
                    Button("volume_help", systemImage: "info.circle") { showAfterClosing { volumeHelp = true } }
                        .accessibilityIdentifier("volume-help")
                } else if !remote.control.features.contains(.volume) {
                    Text("no_volume")
                }
                if !remote.control.features.contains(.power) { Text("no_power") }
            }
            if remote.control.sony != true { inputSection }
        }
        Section {
            if youtubeInline && !remote.isSamsung {
                Button("collapse_youtube", systemImage: "rectangle.compress.vertical") {
                    youtubeInline = false
                    panel = nil
                }
            }
            if remote.watchID != nil {
                Button("background_off", systemImage: "applewatch.slash") { remote.toggleWatch(); panel = nil }
            } else if remote.online && UIDevice.current.userInterfaceIdiom == .phone {
                Button("background_control", systemImage: "applewatch") { showAfterClosing { offerWatch() } }
            }
            if remote.quickEnabled {
                Button("lock_off", systemImage: "lock.slash") { remote.toggleQuick(); panel = nil }
            } else if usable {
                Button("lock_remote", systemImage: "lock.rectangle") { showAfterClosing { quickHelp = true } }
            }
        }
    }

    private func press(_ key: TVKey) {
        guard usable else { return }
        feedback += 1
        remote.send(key)
    }

}

private struct RemotePress: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.66)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
