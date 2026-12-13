import SwiftUI

// Closed vocabulary only. Never accept raw errors, packets, device names or typed text.
struct Diagnostics {
    enum Event {
        case connecting, pairing, waitingForCode, verifying, invalidCode, connected, disconnected
        case timeout, connectionError, rejected, shortcut, keyboard, seek, seekFailed
        case requested(TVKey, TVKey.Action), sent(TVKey), sendFailed
        case volume(Int?, Int?, Bool?)

        var label: String {
            switch self {
            case .connecting: return "開始連線"
            case .pairing: return "開始配對"
            case .waitingForCode: return "等待輸入配對碼"
            case .verifying: return "驗證配對"
            case .invalidCode: return "配對驗證未通過"
            case .connected: return "已連線"
            case .disconnected: return "連線結束"
            case .timeout: return "連線或配對逾時"
            case .connectionError: return "連線或配對發生錯誤"
            case .rejected: return "電視拒絕操作"
            case .shortcut: return "使用 App 捷徑"
            case .keyboard: return "使用鍵盤傳送文字"
            case .seek: return "要求調整播放進度"
            case .seekFailed: return "無法確認播放進度"
            case let .requested(key, action):
                let verb = action == .tap ? "點按" : (action == .longStart ? "長按" : "放開")
                return "\(verb) · \(key.diagnosticName)"
            case let .sent(key): return "手機已送出 · \(key.diagnosticName)"
            case .sendFailed: return "手機傳送失敗"
            case let .volume(level, max, muted):
                let number = if let level, let max { "\(level)/\(max)" } else { "未知" }
                return "電視回報 · 音量 \(number)" + (muted.map { $0 ? "，靜音" : "，未靜音" } ?? "")
            }
        }
    }

    private var records: [(time: ContinuousClock.Instant, event: Event)] = []

    mutating func record(_ event: Event, at now: ContinuousClock.Instant = .now) {
        records.removeAll { $0.time < now - .seconds(60) }
        if records.count >= 120 { records.removeFirst() }
        records.append((now, event))
    }

    func history(at now: ContinuousClock.Instant = .now) -> [String] {
        records.reversed().compactMap { item in
            let age = item.time.duration(to: now)
            guard age >= .zero, age <= .seconds(60) else { return nil }
            let c = age.components
            return "\(c.seconds).\(c.attoseconds / 100_000_000_000_000_000) 秒前  \(item.event.label)"
        }
    }
}

private extension TVKey {
    var diagnosticName: String {
        switch self {
        case .louder: "音量＋"
        case .quieter: "音量－"
        case .mute: "靜音"
        case .power: "電源"
        case .home: "首頁"
        case .back: "返回"
        case .up: "上"
        case .down: "下"
        case .left: "左"
        case .right: "右"
        case .ok: "確認"
        case .input: "輸入來源"
        case .enter, .delete: "鍵盤"
        case .play: "播放"
        case .pause: "暫停"
        case .playPause: "播放或暫停"
        case .fastForward: "快轉"
        case .rewind: "倒轉"
        }
    }
}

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
        var lines = ["TVRemote \(version) (\(build)) · \(system) \(device.systemVersion)", remote.status]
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

struct ReportSheet: View {
    let report: IssueReport
    @Environment(\.dismiss) private var dismiss
    @State private var issue = "操作異常"
    private let options = ["操作異常", "音量或靜音沒反應", "搜尋或配對失敗", "連線中斷", "按鍵或滑動異常", "播放或進度異常", "其他問題"]

    private var summary: String {
        "TVRemote 問題回報 · \(issue)\n\(report.info)\n\n最近 60 秒（最多 120 筆，由新到舊）\n\(report.history)"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("遇到的問題", selection: $issue) {
                        ForEach(options, id: \.self) { Text($0) }
                    }
                } footer: {
                    Text("只分享下方預覽。請在分享選單選擇收件人，再補充當時的情況。")
                }
                Section {
                    Text(verbatim: summary)
                        .font(.callout.monospacedDigit())
                        .textSelection(.enabled)
                        .accessibilityIdentifier("report-preview")
                } header: {
                    Text("分享內容預覽")
                } footer: {
                    Text("「手機已送出」不代表電視已執行。紀錄不含裝置名稱、網路位址、配對碼、輸入文字或觀看內容。")
                }
            }
            .safeAreaInset(edge: .bottom) {
                ShareLink(item: summary) {
                    Label("分享診斷紀錄", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent).tint(Color(red: 0.05, green: 0.43, blue: 0.41))
                .padding().background(.regularMaterial)
            }
            .navigationTitle("回報問題")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("關閉") { dismiss() } }
            }
        }
    }
}
