import SwiftUI

struct DeviceSheet: View {
    let remote: Remote
    @Environment(\.dismiss) private var dismiss
    @State private var report: IssueReport?
    @State private var address = ""
    @State private var samsung = false
    @Environment(\.scenePhase) private var phase
    @State private var searchID = 0
    @State private var naming: Television?
    @State private var forgetting: Television?
    @State private var room = ""
    @State private var code = ""
    @FocusState private var editing: Bool

    @ViewBuilder private func actions(_ tv: Television) -> some View {
        Button("忘記此裝置", systemImage: "trash") { forgetting = tv }
            .tint(.red)
        Button("重新命名", systemImage: "pencil") {
            let name = remote.library.name(tv)
            room = name == tv.name ? "" : name
            naming = tv
        }.tint(.indigo)
    }

    private func row(_ tv: Television) -> some View {
        let saved = remote.library.known.contains { $0.id == tv.id }
        let name = remote.library.name(tv)
        return HStack {
            Button { remote.connect(tv) } label: {
                Label {
                    VStack(alignment: .leading) {
                        Text(verbatim: name)
                        if name != tv.name { Text(verbatim: tv.name).font(.caption).foregroundStyle(.secondary) }
                    }
                } icon: {
                    Image(systemName: saved ? "checkmark.circle" : "tv")
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.accessibilityIdentifier("tv-\(tv.name)")
            if saved {
                Menu {
                    actions(tv)
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                }.accessibilityLabel("管理" + name)
            }
        }.buttonStyle(.borderless)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if saved { actions(tv) }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if remote.busy {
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
                        Button("取消連線", role: .cancel) { remote.disconnect(); code = "" }
                    }
                } else {
                    if let tv = remote.selected {
                        Section(remote.library.name(tv)) {
                            if remote.online {
                                Button("中斷連線") {
                                    if remote.quickEnabled { remote.toggleQuick() }
                                    remote.disconnect()
                                }
                            } else {
                                Button("重新連線") { remote.reconnect(tv) }
                            }
                            Button("重新配對") { code = ""; remote.connect(tv, pairAgain: true) }
                        }
                    }
                    Section {
                        ForEach(remote.library.available(remote.discovery.devices), content: row)
                        if let problem = remote.discovery.problem {
                            Text(problem)
                            Link("開啟設定", destination: URL(string: UIApplication.openSettingsURLString)!)
                        } else if remote.discovery.devices.isEmpty {
                            HStack { ProgressView(); Text("正在搜尋附近的電視…") }
                        }
                        Button("重新搜尋") {
                            remote.discovery.start()
                            searchID += 1
                        }
                    } header: { Text("區域網路") } footer: {
                        Text("請連上同一個 Wi-Fi，或讓電視連上這支裝置的個人熱點。找不到電視時，請確認區域網路權限，再點「重新搜尋」。")
                    }
                    let others = remote.library.otherSaved(remote.discovery.devices)
                    if !others.isEmpty {
                        Section("已記住 · 目前未搜尋到") {
                            ForEach(others, content: row)
                        }
                    }
                    Section {
                        Picker("電視類型", selection: $samsung) {
                            Text("Google TV").tag(false)
                            Text("Samsung").tag(true)
                        }.pickerStyle(.segmented).accessibilityIdentifier("tv-brand")
                        TextField(samsung ? "三星電視的區網 IPv4 位址" : "電視的 IP 位址", text: $address)
                            .keyboardType(samsung ? .numbersAndPunctuation : .asciiCapable)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("address")
                        Button("用 IP 連線") {
                            if let tv = samsung ? Television.samsungAddress(address) : Television.manual(address) {
                                editing = false
                                remote.connect(tv)
                            }
                        }.disabled((samsung ? Television.samsungAddress(address) : Television.manual(address)) == nil)
                    } header: { Text("手動連線") } footer: {
                        if samsung, !address.isEmpty, Television.samsungAddress(address) == nil {
                            Text("請輸入區域網路的 IPv4 位址，例如 192.168.1.20。")
                        } else if samsung {
                            Text("在三星電視的「網路狀態」查看 IP 位址，輸入後請在電視上允許 TVRemote。支援有加密遙控功能的 Tizen 機型。")
                        }
                    }
                }
                if let error = remote.error { Text(error).foregroundStyle(.red) }
                Button("回報問題", systemImage: "exclamationmark.bubble") { report = IssueReport(remote: remote) }
                Section {
                    Text(samsung || remote.isSamsung ? "三星電視以按鍵調整音量，請以電視畫面顯示的音量為準。" : "音量、靜音和電源由 Google TV 處理。若原廠遙控器使用紅外線，請改用電視支援的 HDMI-CEC 或 Chromecast 音量控制。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(remote.busy ? "連接電視" : "選擇電視")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") {
                        if remote.busy { remote.disconnect() }
                        dismiss()
                    }
                }
            }
            .sheet(item: $report) { ReportSheet(report: $0) }
            .alert("忘記此裝置？", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                   presenting: forgetting) { tv in
                Button("忘記", role: .destructive) { remote.forget(tv) }
                Button("取消", role: .cancel) {}
            } message: { tv in
                Text("將從本機移除「\(remote.library.name(tv))」的配對資料和自訂名稱。下次連線需重新配對。")
            }
            .alert("電視名稱", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }),
                   presenting: naming) { tv in
                TextField(tv.name, text: $room)
                Button("儲存") { remote.rename(tv, to: room) }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("只更改這台手機或平板上的名稱。留白可恢復原名。")
            }
            .task(id: phase == .active ? searchID : nil) {
                guard phase == .active, !remote.busy else { return }
                await SamsungSearch.search { @MainActor tv in
                    guard !Task.isCancelled else { return }
                    remote.discovery.addSamsung(tv)
                }
            }
            .interactiveDismissDisabled(remote.busy)
            .onChange(of: remote.state) { _, new in
                if new != .code { code = "" }
                // Cancel discovery when pairing starts. Success dismisses this sheet.
                if new == .connecting { searchID += 1 }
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
