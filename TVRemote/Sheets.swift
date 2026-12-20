import SwiftUI

struct DeviceSheet: View {
    let remote: Remote
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var titleSize = 25.0
    @State private var report: IssueReport?
    @State private var help = false
    @State private var address = ""
    @State private var samsung = false
    @State private var searchID = 0
    @State private var searching = true
    @State private var naming: Television?
    @State private var forgetting: Television?
    @State private var renewing: Television?
    @State private var room = ""
    @State private var code = ""
    @FocusState private var editing: Bool

    private var accent: Color {
        scheme == .dark ? Color(red: 0.29, green: 0.86, blue: 0.78) : Color(red: 0, green: 0.43, blue: 0.4)
    }

    private var detents: Set<PresentationDetent> {
        if help || remote.busy || typeSize.isAccessibilitySize { return [.large] }
        return [.height(empty ? 353 : 390), .large]
    }

    private var empty: Bool { !remote.online && remote.discovery.devices.isEmpty }
    private var scanning: Bool { phase == .active && !remote.busy && !help }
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
        .alert("重新配對？", isPresented: presented($renewing), presenting: renewing) { tv in
            Button("重新配對") { remote.connect(tv, pairAgain: true) }
            Button("取消", role: .cancel) {}
        } message: { tv in
            Text("請確認電視是「\(remote.library.name(tv))」。配對成功後才會更新本機的授權。")
        }
        .alert("忘記此裝置？", isPresented: presented($forgetting),
               presenting: forgetting) { tv in
            Button("忘記", role: .destructive) { remote.forget(tv) }
            Button("取消", role: .cancel) {}
        } message: { tv in
            Text("將從本機移除「\(remote.library.name(tv))」的配對資料和自訂名稱。下次連線需重新配對。")
        }
        .alert("電視名稱", isPresented: presented($naming),
               presenting: naming) { tv in
            TextField(tv.name, text: $room)
            Button("儲存") { remote.rename(tv, to: room) }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("只更改這台手機或平板上的名稱。留白可恢復原名。")
        }
        .task(id: scanning ? searchID : nil) {
            guard scanning else { return }
            searching = true
            async let minimum: Void = Task.sleep(for: .seconds(2))
            await SamsungSearch.search { @MainActor tv in
                guard !Task.isCancelled else { return }
                remote.discovery.addSamsung(tv)
            }
            try? await minimum
            if !Task.isCancelled { searching = false }
        }
        .onChange(of: remote.state) { _, state in
            if state != .code { code = "" }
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
                }.accessibilityLabel("返回").accessibilityIdentifier("back-to-tvs")
            }
            Text(remote.busy ? "連接電視" : help ? "連線協助" : "選擇電視")
                .font(.system(size: titleSize, weight: .bold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !help && !remote.busy {
                Button {
                    remote.discovery.start()
                    searching = true
                    searchID += 1
                } label: {
                    Image(systemName: "arrow.clockwise").font(.body.weight(.medium))
                        .symbolEffect(.pulse, isActive: searching)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("重新搜尋")
            }
            Button {
                if remote.busy { remote.disconnect() }
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold))
                    .frame(width: 39, height: 39).background(.gray.opacity(0.13), in: Circle())
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("關閉")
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
                Text(empty && !searching ? "手動輸入 IP" : "找不到電視？").font(.body.weight(.medium))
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
                Text("正在搜尋附近的電視…").font(.subheadline)
            } else {
                Text("附近沒有找到電視").font(.headline)
                Text("請確認電視已開機，並和手機或平板連上同一個 Wi-Fi 或個人熱點。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }.multilineTextAlignment(.center).padding(.vertical, 12).frame(maxWidth: .infinity)
    }

    private var settingsLink: some View {
        Link("開啟設定", destination: URL(string: UIApplication.openSettingsURLString)!)
    }

    private func row(_ choice: TVLibrary.Choice) -> some View {
        let tv = choice.tv
        let name = remote.library.name(tv)
        let connected = choice.status == .connected
        let missing = choice.status == .missing
        let subtitle = switch choice.status {
        case .connected: "已連線"
        case .paired: "已配對"
        case .nearby: tv.samsung ? "Samsung · 點一下配對" : "Google TV · 點一下配對"
        case .missing: "目前未搜尋到"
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
            if choice.status != .nearby {
                Menu {
                    if connected {
                        Button("中斷連線", systemImage: "link.badge.minus") {
                            if remote.quickEnabled { remote.toggleQuick() }
                            remote.disconnectManually()
                        }
                    } else {
                        Button("重新連線", systemImage: "arrow.clockwise") { remote.reconnect(tv) }
                    }
                    Button("重新配對", systemImage: "link") { renewing = tv }
                    Divider()
                    manage(tv)
                } label: {
                    Image(systemName: "ellipsis").font(.headline).foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("管理" + name)
            }
        }.buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if choice.status != .nearby { manage(tv) }
        }
    }

    @ViewBuilder private func manage(_ tv: Television) -> some View {
        Button("忘記此裝置", systemImage: "trash") { forgetting = tv }.tint(.red)
        Button("重新命名", systemImage: "pencil") {
            let name = remote.library.name(tv)
            room = name == tv.name ? "" : name
            naming = tv
        }.tint(.indigo)
    }

    private var pairing: some View {
        Form {
            Section(remote.selected.map(remote.library.name) ?? "電視") {
                if remote.state == .code {
                    TextField("電視畫面上的 6 碼", text: $code)
                        .font(.title2.monospaced()).keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .focused($editing).accessibilityIdentifier("code")
                        .onChange(of: code) { _, value in
                            code = String(value.uppercased().filter { $0.isHexDigit }.prefix(6))
                        }
                        .onAppear { editing = true }
                    Button("確認配對") { remote.submit(code) }.disabled(code.count != 6)
                } else {
                    HStack { ProgressView(); Text(remote.status) }
                }
                Button("取消連線", role: .cancel) { remote.disconnect() }
            }
            if let error = remote.error { Text(error).foregroundStyle(.red) }
        }
    }

    private var assistance: some View {
        Form {
            if let error = remote.error { Text(error).foregroundStyle(.red) }
            Section {
                Picker("電視類型", selection: $samsung) {
                    Text("Google TV").tag(false)
                    Text("Samsung").tag(true)
                }.pickerStyle(.segmented).accessibilityIdentifier("tv-brand")
                TextField(samsung ? "三星電視的區網 IPv4 位址" : "電視的 IP 位址", text: $address)
                    .keyboardType(samsung ? .numbersAndPunctuation : .asciiCapable)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($editing).accessibilityIdentifier("address")
                Button("用 IP 連線") {
                    guard let target = manualTarget else { return }
                    editing = false
                    remote.connect(target)
                }.disabled(manualTarget == nil)
            } header: { Text("手動連線") } footer: {
                if !address.isEmpty && manualTarget == nil {
                    Text(samsung ? "請輸入區域網路的 IPv4 位址，例如 192.168.1.20。" : "請輸入有效的 IP 位址。")
                } else if samsung {
                    Text("在三星電視的「網路狀態」查看 IP 位址。電視顯示「TVRemote」時，請選「允許」。")
                }
            }
            Section("找不到電視？") {
                Text("請確認電視已開機，並連上同一個 Wi-Fi 或這部裝置的個人熱點。請在設定中允許「\(Brand.name)」存取區域網路，然後返回清單重新搜尋。")
                    .font(.callout)
                settingsLink
                Button("回報問題", systemImage: "exclamationmark.bubble") { report = IssueReport(remote: remote) }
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
                    TextField("輸入文字", text: $value, axis: .vertical).focused($editing)
                        .lineLimit(1...4).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("傳送文字") { remote.type(value); value = "" }.disabled(value.isEmpty)
                } footer: { Text("請先在電視選取輸入欄位。部分 App 只接受螢幕鍵盤。") }
                Section {
                    Button("刪除一字") { remote.send(.delete) }
                    Button("送出 Enter") { remote.send(.enter) }
                }
            }
            .navigationTitle("電視鍵盤").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
            .onAppear { editing = true }
        }
    }
}
