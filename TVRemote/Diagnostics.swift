import SwiftUI

struct IssueReport: Identifiable {
    let id = UUID()
    let info: String
    let history: String

    @MainActor init(remote: Remote) {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let device = UIDevice.current
        let system = device.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        var lines = ["TVRemote \(version) (\(build)) · \(system) \(device.systemVersion)", remote.reportStatus]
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
        let events = remote.diagnostics.history()
        history = events.isEmpty ? "這段時間沒有操作紀錄" : events.joined(separator: "\n")
    }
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
    @State private var issue = "操作異常"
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

    private var endpoint: URL? {
        guard let host = Bundle.main.object(forInfoDictionaryKey: "ReportHost") as? String,
              !host.isEmpty, host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
        else { return nil }
        return URL(string: "https://\(host)/v1/reports")
    }

    private var summary: String {
        "TVRemote 問題回報 · \(issue)\n\(report.info)\n\n最近 60 秒（最多 120 筆，由新到舊）\n\(report.history)"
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
