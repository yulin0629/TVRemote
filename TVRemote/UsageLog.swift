import SwiftUI

/// Opt-in daily totals of remote events, so a tester can share habits longer than a 60-second report.
/// Built only from Diagnostics.Event, which carries no names, addresses, titles or typed text.
/// Nothing here is uploaded.
struct UsageLog: Codable {
    static let days = 7
    private static let key = "usageLog"

    private struct Day: Codable {
        var keys: [String: Int] = [:]
        var events: [String: Int] = [:]
        var timed = 0
        var seconds = 0.0
        var longest = 0.0
    }

    private enum Phase { case idle, connecting(ContinuousClock.Instant), pairing, online }

    private enum CodingKeys: CodingKey { case enabled, log }

    private(set) var enabled = false
    // Local calendar days, such as "2026-12-31".
    private var log: [String: Day] = [:]
    // Follows the connection even when disabled, so turning the log on mid-session stays correct.
    private var phase = Phase.idle

    static func load(from defaults: UserDefaults = .standard) -> Self {
        var usage = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
        usage.prune(.now)
        return usage
    }

    func save(to defaults: UserDefaults = .standard) {
        guard enabled else { defaults.removeObject(forKey: Self.key); return }
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// Turning the log off deletes it.
    mutating func enable(_ on: Bool) {
        enabled = on
        if !on { log = [:] }
    }

    /// `power` marks a connection used to turn a Sony TV on or off. It includes the TV's own
    /// startup, so it is no measure of connecting. Returns false when there is nothing to save.
    @discardableResult
    mutating func count(_ event: Diagnostics.Event, power: Bool = false, on date: Date = .now,
                        at now: ContinuousClock.Instant = .now) -> Bool {
        let before = phase
        switch event {
        case .connecting: phase = .connecting(now)
        // Waiting for a person to pair is not connection time.
        case .pairing, .waitingForCode, .verifying: phase = .pairing
        case .connected: phase = .online
        // An error comes just before its disconnection. Count that attempt once.
        case .disconnected, .connectionError: phase = .idle
        default: break
        }
        guard enabled else { return false }
        var day = log[Self.name(date)] ?? Day()
        func add(_ name: String) { day.events[name, default: 0] += 1 }
        switch event {
        case .connected:
            add(power ? "powered" : "connected")
            if !power, case let .connecting(start) = before {
                let time = start.duration(to: now) / .seconds(1)
                day.timed += 1
                day.seconds += time
                day.longest = max(day.longest, time)
            }
        case .connectionError:
            switch before {
            case .idle: return false
            case .connecting: add("failed")
            case .pairing: add("unpaired")
            case .online: add("dropped")
            }
        case .disconnected:
            guard case .connecting = before else { return false }
            add("abandoned")
        case .timeout: add("timeout")
        case .invalidCode: add("code")
        case .rejected: add("rejected")
        case .sendFailed: add("unsent")
        case .shortcut: add("shortcut")
        case .keyboard: add("keyboard")
        case .seek: add("seek")
        case let .requested(key, action):
            guard action != .longEnd else { return false }
            day.keys[key.diagnosticName, default: 0] += 1
        default: return false
        }
        log[Self.name(date)] = day
        prune(date)
        return true
    }

    private mutating func prune(_ date: Date) {
        let first = Calendar.current.date(byAdding: .day, value: 1 - Self.days, to: date) ?? date
        let range = Self.name(first)...Self.name(date)
        log = log.filter { range.contains($0.key) }
    }

    private static func name(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    /// In Traditional Chinese, like the problem report, because the developer reads it.
    func summary(on date: Date = .now) -> String {
        var recent = self
        recent.prune(date)
        let log = recent.log
        guard !log.isEmpty else { return "尚無紀錄" }
        func total(_ name: String) -> Int { log.values.reduce(0) { $0 + ($1.events[name] ?? 0) } }
        func seconds(_ value: Double) -> String { String(format: "%.1f 秒", value) }

        var lines = ["最近 \(Self.days) 天，有紀錄 \(log.count) 天", "", "連線"]
        let timed = log.values.reduce(0) { $0 + $1.timed }
        let time = log.values.reduce(0) { $0 + $1.seconds }
        lines.append("成功 \(total("connected")) 次" + (timed == 0 ? "" :
            "，平均 \(seconds(time / Double(timed)))，最久 \(seconds(log.values.map(\.longest).max() ?? 0))"))
        lines += ["失敗 \(total("failed")) 次（含自動重試）", "未連上就取消或重試 \(total("abandoned")) 次",
                  "Sony 開關機時重新連上 \(total("powered")) 次", "使用中斷線 \(total("dropped")) 次（含電視關機）",
                  "配對失敗 \(total("unpaired")) 次，配對碼錯誤 \(total("code")) 次", "逾時 \(total("timeout")) 次"]

        let keys = log.values.reduce(into: [String: Int]()) { $0.merge($1.keys, uniquingKeysWith: +) }
        lines += ["", "按鍵（滑動會連續計數，長按算一次）", "開機、語音與 Sony HDMI 直接切換可能未計入"]
        lines += keys.isEmpty ? ["沒有按鍵"] : keys
            .sorted { (-$0.value, $0.key) < (-$1.value, $1.key) }.map { "\($0.key)：\($0.value)" }

        lines += ["", "其他", "App 捷徑：\(total("shortcut"))", "鍵盤傳送文字：\(total("keyboard"))",
                  "調整播放進度：\(total("seek"))", "電視拒絕操作：\(total("rejected"))", "手機傳送失敗：\(total("unsent"))"]

        lines += ["", "每天"]
        lines += log.sorted { $0.key < $1.key }.map { name, day in
            "\(name)　按鍵 \(day.keys.values.reduce(0, +))，連線成功 \(day.events["connected"] ?? 0)，失敗 \(day.events["failed"] ?? 0)，斷線 \(day.events["dropped"] ?? 0)"
        }
        return lines.joined(separator: "\n")
    }
}

struct UsageSheet: View {
    let remote: Remote
    @Environment(\.dismiss) private var dismiss
    @State private var enabled: Bool
    @State private var text: String

    init(remote: Remote) {
        self.remote = remote
        _enabled = State(initialValue: remote.usage.enabled)
        _text = State(initialValue: Self.text(remote))
    }

    private static func text(_ remote: Remote) -> String {
        "TVRemote 使用紀錄\n\(IssueReport.app)\n\(remote.usage.summary())"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("usage_toggle", isOn: $enabled).accessibilityIdentifier("usage-toggle")
                        .onChange(of: enabled) {
                            remote.recordUsage(enabled)
                            text = Self.text(remote)
                        }
                } footer: {
                    Text("usage_notice")
                }
                if enabled {
                    Section {
                        Text("report_format").font(.footnote).foregroundStyle(.secondary)
                        Text(verbatim: text).font(.callout.monospacedDigit()).textSelection(.enabled)
                            .accessibilityIdentifier("usage-preview")
                    }
                }
            }
            .navigationTitle("usage_log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("close") { dismiss() } }
                if enabled {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: text).accessibilityIdentifier("usage-share")
                    }
                }
            }
        }
    }
}
