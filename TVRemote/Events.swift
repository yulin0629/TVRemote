import Foundation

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

    var onRecord: ((Event) -> Void)?
    private var records: [(time: ContinuousClock.Instant, event: Event)] = []

    mutating func record(_ event: Event, at now: ContinuousClock.Instant = .now) {
        records.removeAll { $0.time < now - .seconds(60) }
        if records.count >= 120 { records.removeFirst() }
        records.append((now, event))
        onRecord?(event)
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

extension TVKey {
    var diagnosticName: String {
        switch self {
        case .louder: "音量＋"
        case .quieter: "音量－"
        case .mute: "靜音"
        case .power, .wake: "電源"
        case .home: "首頁"
        case .back: "返回"
        case .up: "上"
        case .down: "下"
        case .left: "左"
        case .right: "右"
        case .ok: "確認"
        case .input, .hdmi1, .hdmi2, .hdmi3, .hdmi4: "輸入來源"
        case .enter, .delete: "鍵盤"
        case .play: "播放"
        case .pause: "暫停"
        case .playPause: "播放或暫停"
        case .fastForward: "快轉"
        case .rewind: "倒轉"
        }
    }
}
