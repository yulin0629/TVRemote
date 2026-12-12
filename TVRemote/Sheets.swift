import SwiftUI

struct DeviceSheet: View {
    let remote: Remote
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var code = ""
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Form {
                if remote.busy {
                    Section(remote.selected?.name ?? "電視") {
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
                        Section(tv.name) {
                            if remote.online {
                                Button("中斷連線") { remote.disconnect() }
                            } else {
                                Button("重新連線") { remote.connect(tv) }
                            }
                            Button("重新配對") { code = ""; remote.connect(tv, pairAgain: true) }
                        }
                    }
                    if remote.online { NetflixSection(sync: remote.netflix) }
                    Section {
                        ForEach(remote.discovery.devices) { tv in
                            Button { remote.connect(tv) } label: {
                                Label(tv.name, systemImage: "tv").frame(maxWidth: .infinity, alignment: .leading)
                            }.accessibilityIdentifier("tv-\(tv.name)")
                        }
                        if let problem = remote.discovery.problem {
                            Text(problem)
                            Link("開啟設定", destination: URL(string: UIApplication.openSettingsURLString)!)
                        } else if remote.discovery.devices.isEmpty {
                            HStack { ProgressView(); Text("正在搜尋附近的電視…") }
                        }
                        Button("重新搜尋") { remote.discovery.start() }
                    } header: { Text("區域網路") } footer: {
                        Text("請連上與電視相同的 Wi-Fi，並允許 TVRemote 存取區域網路。")
                    }
                    Section("手動連線") {
                        TextField("電視的 IP 位址", text: $address).keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("address")
                        Button("用 IP 連線") {
                            if let tv = Television.manual(address) { remote.connect(tv) }
                        }.disabled(Television.manual(address) == nil)
                    }
                }
                if let error = remote.error { Text(error).foregroundStyle(.red) }
                Section {
                    Text("音量、靜音和電源由 Google TV 處理。若原廠遙控器使用紅外線，請改用電視支援的 HDMI-CEC 或 Chromecast 音量控制。")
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
            .interactiveDismissDisabled(remote.busy)
            .onChange(of: remote.state) { _, new in if new != .code { code = "" } }
        }
    }
}

private struct NetflixSection: View {
    let sync: NetflixSync
    @State private var code = ""
    @State private var editing = false

    var body: some View {
        Section {
            if sync.status == .connected {
                Label("已連線", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                if sync.legacy { Text("目前只同步播放與暫停。進度控制需要電視端 TVRemote 1.1 以上版本。") }
            } else if sync.status == .connecting {
                ProgressView("連線中…")
            } else {
                if sync.status == .unavailable { Text("無法連線，請檢查電視端 TVRemote 是否已更新至 1.1 以上，並允許通知存取。") }
                if sync.status == .rejected { Text("配對碼失效或電視端授權已變更，請重新配對。") }
                if sync.status == .storageError { Text("無法儲存配對，請解鎖裝置後重試。") }
                if editing || sync.status == .rejected {
                    SecureField("電視端 TVRemote 的 6 碼", text: $code)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("netflix-code")
                        .onChange(of: code) { _, new in
                            code = String(new.filter { $0.isASCII && $0.isNumber }.prefix(6))
                        }
                    Button("確認同步配對") { sync.connect(code: code); code = "" }
                        .disabled(code.count != 6).accessibilityIdentifier("netflix-confirm")
                } else if sync.linked {
                    Button("重試連線") { sync.connect() }
                } else {
                    Button("配對電視端 TVRemote") { editing = true }
                        .accessibilityIdentifier("netflix-link")
                }
            }
            if sync.linked {
                Button("解除此裝置的同步", role: .destructive) { sync.forget(); editing = false }
            }
        } header: {
            Text("Netflix 播放同步")
        } footer: {
            if sync.status != .connected {
                Text("選用功能。請在 Google TV 開啟 TVRemote 1.1 以上版本，允許通知存取並選取「顯示配對碼」。配對後可取得進度並控制 Netflix。一般遙控不需要這項權限。")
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
