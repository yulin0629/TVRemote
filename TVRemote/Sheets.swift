import SwiftUI

struct DeviceSheet: View {
    let remote: Remote
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var titleSize = 25.0
    @State private var report: IssueReport?
    @State private var help = false
    @State private var address = ""
    @State private var samsung = false
    @State private var naming: Television?
    @State private var forgetting: Television?
    @State private var renewing: Television?
    @State private var room = ""
    @State private var code = ""
    @State private var scanning = false
    @FocusState private var editing: Bool

    private var accent: Color {
        scheme == .dark ? Color(red: 0.29, green: 0.86, blue: 0.78) : Color(red: 0, green: 0.43, blue: 0.4)
    }

    private var detents: Set<PresentationDetent> {
        if help || remote.busy || typeSize.isAccessibilitySize { return [.large] }
        return [.height(empty ? 353 : 390), .large]
    }

    private var empty: Bool { !remote.online && remote.discovery.devices.isEmpty }
    private var searching: Bool { remote.searching }
    private var manualTarget: Television? {
        samsung ? Television.samsungAddress(address) : Television.manual(address)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if remote.busy {
                pairing
            } else if help {
                assistance
            } else {
                picker
            }
        }
        .presentationDetents(detents)
        .presentationBackground(scheme == .dark ? Color(white: 0.105) : Color.white)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .interactiveDismissDisabled(remote.busy)
        .sheet(item: $report) { ReportSheet(report: $0) }
        .fullScreenCover(isPresented: $scanning) {
            if let id = remote.pairingID {
                PairingScanner(remote: remote, session: id, scanning: $scanning)
            }
        }
        .alert("pair_again_question", isPresented: presented($renewing), presenting: renewing) { tv in
            Button("pair_again") { remote.connect(tv, pairAgain: true) }
            Button("cancel", role: .cancel) {}
        } message: { tv in
            Text(String(format: String(localized: "repairing"), remote.library.name(tv)))
        }
        .alert("forget_question", isPresented: presented($forgetting),
               presenting: forgetting) { tv in
            Button("forget", role: .destructive) { remote.forget(tv) }
            Button("cancel", role: .cancel) {}
        } message: { tv in
            Text(String(format: String(localized: "forget_body"), remote.library.name(tv)))
        }
        .alert("tv_name", isPresented: presented($naming),
               presenting: naming) { tv in
            TextField(tv.name, text: $room)
            Button("save") { remote.rename(tv, to: room) }
            Button("cancel", role: .cancel) {}
        } message: { _ in
            Text("rename_hint")
        }
        .onAppear { remote.searchNearby() }
        .onChange(of: remote.state) { _, state in
            if state != .code {
                code = ""
                scanning = false
            }
        }
    }

    private func presented(_ target: Binding<Television?>) -> Binding<Bool> {
        Binding(get: { target.wrappedValue != nil }, set: { if !$0 { target.wrappedValue = nil } })
    }

    private var header: some View {
        HStack(spacing: 8) {
            if help && !remote.busy {
                Button {
                    editing = false
                    help = false
                } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.accessibilityLabel("back").accessibilityIdentifier("back-to-tvs")
            }
            Text(remote.busy ? String(localized: "connect_tv") : help ? String(localized: "connection_help") : String(localized: "choose_tv"))
                .font(.system(size: titleSize, weight: .bold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !help && !remote.busy {
                Button {
                    remote.searchNearby(refresh: true)
                } label: {
                    Image(systemName: "arrow.clockwise").font(.body.weight(.medium))
                        .symbolEffect(.pulse, isActive: searching)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("search_again")
            }
            Button {
                if remote.busy { remote.disconnect() }
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold))
                    .frame(width: 39, height: 39).background(.gray.opacity(0.13), in: Circle())
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("close")
        }.buttonStyle(.plain).padding(.horizontal, 22).padding(.top, 24).padding(.bottom, 10)
    }

    @ViewBuilder private var picker: some View {
        let rows = remote.library.choices(nearby: remote.discovery.devices, connected: remote.online ? remote.selected : nil)
        List {
            if let error = remote.error {
                Text(error).font(.callout).foregroundStyle(.red).listRowSeparator(.hidden)
            }
            if empty {
                searchStatus.listRowSeparator(.hidden)
            }
            ForEach(rows) { choice in
                row(choice)
                    .listRowInsets(EdgeInsets(top: 0, leading: 26, bottom: 0, trailing: 16))
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 60 }
                    .listRowSeparator(choice.id == rows.last?.id ? .hidden : .visible, edges: .bottom)
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        Divider().padding(.horizontal, 24)
        Button {
            help = true
        } label: {
            HStack {
                Text(empty && !searching ? String(localized: "manual_ip") : String(localized: "missing_tv")).font(.body.weight(.medium))
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }.padding(.horizontal, 26).frame(minHeight: 60).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(accent).accessibilityIdentifier("connection-help")
    }

    private var searchStatus: some View {
        VStack(spacing: 7) {
            if let problem = remote.discovery.problem {
                Text(problem).font(.callout)
                settingsLink
            } else if searching {
                ProgressView()
                Text("searching").font(.subheadline)
            } else {
                Text("none_nearby").font(.headline)
                Text("wifi_check")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }.multilineTextAlignment(.center).padding(.vertical, 12).frame(maxWidth: .infinity)
    }

    private var settingsLink: some View {
        Link("settings", destination: URL(string: UIApplication.openSettingsURLString)!)
    }

    private func row(_ choice: TVLibrary.Choice) -> some View {
        let tv = choice.tv
        let name = remote.library.name(tv)
        let connected = choice.status == .connected
        let missing = choice.status == .missing
        let subtitle = switch choice.status {
        case .connected: remote.standby ? String(localized: "standby") : String(localized: "connected")
        case .paired: String(localized: "paired")
        case .nearby: tv.samsung ? String(localized: "samsung_pair") : String(localized: "google_pair")
        case .missing: String(localized: "not_nearby")
        }
        return HStack(spacing: 8) {
            Button {
                if connected { dismiss() }
                else if missing { remote.reconnect(tv) }
                else { remote.connect(tv) }
            } label: {
                HStack(spacing: 13) {
                    Image(systemName: connected ? "tv.fill" : "tv")
                        .font(.system(size: 20)).foregroundStyle(connected ? accent : .secondary)
                        .frame(width: 47, height: 47)
                        .background((connected ? accent : Color.gray).opacity(0.12), in: RoundedRectangle(cornerRadius: 15))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: name).font(.headline).foregroundStyle(.primary.opacity(missing ? 0.72 : 1))
                            .lineLimit(2)
                        HStack(spacing: 5) {
                            if connected { Image(systemName: "checkmark").font(.caption.bold()) }
                            Text(subtitle).font(.subheadline)
                        }.foregroundStyle(connected ? accent : .secondary)
                    }
                    Spacer(minLength: 0)
                    if choice.status == .nearby {
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary).frame(width: 44)
                    }
                }.padding(.vertical, 10).frame(minHeight: 80).contentShape(Rectangle())
            }.accessibilityIdentifier("tv-\(tv.name)")
            // Bonjour can still list a sleeping TV whose control socket has stopped responding.
            if remote.canWakeFromPicker(choice) {
                Button {
                    guard remote.canWakeFromPicker(choice) else { return }
                    if connected { remote.send(.wake) }
                    else { remote.wakeSaved(tv) }
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 5) {
                            Image(systemName: "power")
                            Text("turn_on")
                        }.font(.subheadline.bold()).padding(.horizontal, 10).fixedSize()
                        Image(systemName: "power").font(.title3.bold())
                    }
                    .frame(minWidth: 44, maxWidth: 94, minHeight: 44)
                    .foregroundStyle(accent).background(accent.opacity(0.12), in: Capsule())
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("turn_on")
                .accessibilityHint(Text(verbatim: name))
                .accessibilityIdentifier("tv-wake-\(tv.name)")
                .disabled(remote.busy || remote.powerBusy)
            }
            if choice.status != .nearby {
                Menu {
                    if connected {
                        Button("disconnect", systemImage: "link.badge.minus") {
                            if remote.quickEnabled { remote.toggleQuick() }
                            remote.disconnectManually()
                        }
                    } else {
                        Button("reconnect", systemImage: "arrow.clockwise") { remote.reconnect(tv) }
                    }
                    Button("pair_again", systemImage: "link") { renewing = tv }
                    Divider()
                    manage(tv)
                } label: {
                    Image(systemName: "ellipsis").font(.headline).foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(String(format: String(localized: "manage"), name))
            }
        }.buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if choice.status != .nearby { manage(tv) }
        }
    }

    @ViewBuilder private func manage(_ tv: Television) -> some View {
        Button("forget_tv", systemImage: "trash") { forgetting = tv }.tint(.red)
        Button("rename", systemImage: "pencil") {
            let name = remote.library.name(tv)
            room = name == tv.name ? "" : name
            naming = tv
        }.tint(.indigo)
    }

    private var pairing: some View {
        Form {
            Section(remote.selected.map(remote.library.name) ?? String(localized: "tv")) {
                if remote.state == .code {
                    if PairingScanner.supported {
                        Button("scan_code", systemImage: "text.viewfinder") {
                            editing = false
                            scanning = true
                        }
                        .accessibilityIdentifier("scan-code")
                    }
                    TextField("tv_code", text: $code)
                        .font(.title2.monospaced()).keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .focused($editing).accessibilityIdentifier("code")
                        .onChange(of: code) { _, value in
                            code = String(value.uppercased().filter { $0.isHexDigit }.prefix(6))
                        }
                        .onAppear { editing = !PairingScanner.supported }
                    Button("pair") { remote.submit(code) }.disabled(code.count != 6)
                } else {
                    HStack { ProgressView(); Text(remote.status) }
                }
                Button("cancel_connection", role: .cancel) { remote.disconnect() }
            }
            if let error = remote.error { Text(error).foregroundStyle(.red) }
        }
    }

    private var assistance: some View {
        Form {
            if let error = remote.error { Text(error).foregroundStyle(.red) }
            Section {
                Picker("tv_type", selection: $samsung) {
                    Text("Google TV").tag(false)
                    Text("Samsung").tag(true)
                }.pickerStyle(.segmented).accessibilityIdentifier("tv-brand")
                TextField(samsung ? String(localized: "samsung_address") : String(localized: "ip_address"), text: $address)
                    .keyboardType(samsung ? .numbersAndPunctuation : .asciiCapable)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($editing).accessibilityIdentifier("address")
                Button("connect_ip") {
                    guard let target = manualTarget else { return }
                    editing = false
                    remote.connect(target)
                }.disabled(manualTarget == nil)
            } header: { Text("manual_connection") } footer: {
                if !address.isEmpty && manualTarget == nil {
                    Text(samsung ? String(localized: "ipv4_example") : String(localized: "invalid_ip"))
                } else if samsung {
                    Text("ip_help")
                }
            }
            Section("missing_tv") {
                Text(String(format: String(localized: "network_help"), Brand.name))
                    .font(.callout)
                settingsLink
                Button("report_issue", systemImage: "exclamationmark.bubble") { report = IssueReport(remote: remote) }
                HelpLinks.support
                HelpLinks.privacy
            }
        }
    }
}

struct KeyboardSheet: View {
    let remote: Remote
    @State private var value = ""
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("type_text", text: $value, axis: .vertical).focused($editing)
                        .lineLimit(1...4).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("send_text") { remote.type(value); value = "" }.disabled(value.isEmpty)
                } footer: { Text("keyboard_help") }
                Section {
                    Button("backspace") { remote.send(.delete) }
                    Button("enter_key") { remote.send(.enter) }
                }
            }
            .navigationTitle("tv_keyboard").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("done") { dismiss() } }
            .onAppear { editing = true }
        }
    }
}
