import Network
import SwiftUI

// For reports only: the kind of network, never a name or address.
final class NetworkKind {
    private let any = NWPathMonitor()
    private let wifi = NWPathMonitor(requiredInterfaceType: .wifi)

    init() {
        any.start(queue: .global(qos: .utility))
        wifi.start(queue: .global(qos: .utility))
    }

    deinit {
        any.cancel()
        wifi.cancel()
    }

    var label: String {
        let path = any.currentPath
        if wifi.currentPath.status == .satisfied { return "Wi-Fi" }
        // A phone sharing its own hotspot always takes this address.
        if SamsungSearch.LAN.attached().contains(where: { $0.local == 0xAC14_0A01 }) { return "個人熱點" }
        if path.status != .satisfied { return "沒有網路" }
        if path.usesInterfaceType(.wiredEthernet) { return "有線網路" }
        return path.usesInterfaceType(.cellular) ? "行動網路，沒有 Wi-Fi" : "其他網路"
    }
}

struct IssueReport: Identifiable {
    let id = UUID()
    let info: String
    let search: String
    let issue: String
    let history: String

    @MainActor static var app: String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let device = UIDevice.current
        let system = device.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        return "TVRemote \(version) (\(build)) · \(system) \(device.systemVersion)"
    }

    @MainActor init(remote: Remote) {
        var lines = [Self.app, remote.reportStatus]
        if remote.online {
            let control = remote.control
            if !control.features.contains(.volume) {
                lines.append("電視未提供音量控制")
            } else if control.isMuted != nil {
                lines.append("最近一次" + Diagnostics.Event.volume(control.volumeLevel, control.volumeMax, control.isMuted).label)
            } else {
                lines.append("尚未收到音量回報")
            }
            lines.append(remote.playback.playing == nil ? "沒有播放狀態" : "有播放狀態")
        } else if remote.discovery.problem != nil {
            lines.append("區域網路搜尋失敗")
        } else if remote.discovery.devices.isEmpty {
            lines.append("尚未找到電視")
        }
        info = lines.joined(separator: "\n")
        let found = remote.discovery.devices
        let samsung = found.filter(\.samsung).count
        search = Self.search(network: remote.network.label, code: remote.discovery.failureCode,
                             google: found.count - samsung, samsung: samsung, paired: remote.library.known.count)
        issue = !remote.online && remote.library.known.isEmpty ? "搜尋或配對失敗" : "操作異常"
        let events = remote.diagnostics.history()
        history = events.isEmpty ? "這段時間沒有操作紀錄" : events.joined(separator: "\n")
    }

    // Keep these lines and the brand list in sync with Reports/worker.mjs.
    static func search(network: String, code: Int?, google: Int, samsung: Int, paired: Int) -> String {
        ["網路：\(network)", "搜尋錯誤碼：\(code.map(String.init) ?? "無")",
         "找到：Google TV \(min(99, google)) 台、Samsung \(min(99, samsung)) 台",
         "配對過：\(min(99, paired)) 台"].joined(separator: "\n")
    }

    static let noBrand = "未選擇", otherBrand = "其他"
    static let brands = ["Sony", "Samsung", "TCL", "Xiaomi", "BenQ", "Sharp", "Panasonic", "Philips", "Hisense",
                         "Google", "LG"]
}

private final class ReportUpload: NSObject, URLSessionTaskDelegate {
    // Do not forward a diagnostic body to another destination.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func send(_ text: String, to url: URL) async throws -> String {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: ReportUpload(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.upload(for: request, from: Data(text.utf8))
        guard let http = response as? HTTPURLResponse, http.statusCode == 201,
              let id = try JSONDecoder().decode([String: String].self, from: data)["id"],
              id.utf8.count == 12, id.allSatisfy({ $0.isASCII && $0.isHexDigit })
        else { throw URLError(.badServerResponse) }
        return id
    }
}

enum HelpLinks {
    private static let docs = URL(string: "https://github.com/yulin0629/TVRemote/blob/main/docs/")!

    static var privacy: some View {
        Link("privacy", destination: docs.appendingPathComponent("privacy.md"))
    }

    static var support: some View {
        Link("help", destination: docs.appendingPathComponent("support.md"))
    }
}

struct ReportSheet: View {
    let report: IssueReport
    @Environment(\.dismiss) private var dismiss
    @State private var issue: String
    @State private var brand = IssueReport.noBrand
    @State private var sending = false
    @State private var receipt: String?
    @State private var failed = false
    // Keep the service's closed vocabulary independent of the device language.
    private let options: [(id: String, label: String)] = [
        ("操作異常", String(localized: "issue_general")),
        ("音量或靜音沒反應", String(localized: "issue_volume")),
        ("搜尋或配對失敗", String(localized: "issue_pairing")),
        ("連線中斷", String(localized: "issue_connection")),
        ("按鍵或滑動異常", String(localized: "issue_keys")),
        ("播放或進度異常", String(localized: "issue_playback")),
        ("其他問題", String(localized: "issue_other")),
    ]

    init(report: IssueReport) {
        self.report = report
        _issue = State(initialValue: report.issue)
    }

    private var endpoint: URL? {
        guard let host = Bundle.main.object(forInfoDictionaryKey: "ReportHost") as? String,
              !host.isEmpty, host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
        else { return nil }
        return URL(string: "https://\(host)/v1/reports")
    }

    private var summary: String {
        "TVRemote 問題回報 · \(issue)\n\(report.info)\n電視品牌：\(brand)\n\(report.search)\n\n最近 60 秒（最多 120 筆，由新到舊）\n\(report.history)"
    }

    private func submit(_ url: URL) {
        guard !sending, receipt == nil else { return }
        let text = summary
        sending = true
        failed = false
        Task { @MainActor in
            defer { sending = false }
            do { receipt = try await ReportUpload.send(text, to: url) }
            catch { failed = true }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("issue_type", selection: $issue) {
                        ForEach(options, id: \.id) { option in Text(option.label).tag(option.id) }
                    }.disabled(sending || receipt != nil)
                    Picker("tv_brand", selection: $brand) {
                        Text("brand_none").tag(IssueReport.noBrand)
                        ForEach(IssueReport.brands, id: \.self) { Text(verbatim: $0).tag($0) }
                        Text("brand_other").tag(IssueReport.otherBrand)
                    }.disabled(sending || receipt != nil).accessibilityIdentifier("report-tv-brand")
                    HelpLinks.privacy
                } footer: {
                    if endpoint != nil {
                        Text("report_notice")
                    } else {
                        Text("share_notice")
                    }
                }
                Section {
                    Text("report_format").font(.footnote).foregroundStyle(.secondary)
                    Text(verbatim: summary)
                        .font(.callout.monospacedDigit())
                        .textSelection(.enabled)
                        .accessibilityIdentifier("report-preview")
                } header: {
                    Text("report_preview")
                } footer: {
                    Text("report_detail")
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Text("report_excludes").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if let receipt {
                        Label(String(format: String(localized: "received"), receipt), systemImage: "checkmark.circle.fill")
                            .font(.headline.monospacedDigit()).textSelection(.enabled)
                            .accessibilityIdentifier("report-receipt")
                    } else if let endpoint {
                        if failed {
                            Text("not_confirmed").font(.footnote).foregroundStyle(.red)
                        }
                        Button { submit(endpoint) } label: {
                            Label(sending ? String(localized: "sending") : String(localized: "send_report"), systemImage: "paperplane.fill")
                                .frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent).tint(Color(red: 0.05, green: 0.43, blue: 0.41))
                        .disabled(sending)
                    }
                    ShareLink(item: summary) {
                        Label("share_diagnostics", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .disabled(sending)
                }
                .padding(.horizontal).padding(.top, 12).background(.regularMaterial)
            }
            .navigationTitle("report_issue")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(sending)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("close") { dismiss() }.disabled(sending) }
            }
        }
    }
}
