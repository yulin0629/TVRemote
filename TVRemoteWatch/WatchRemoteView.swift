import SwiftUI

struct WatchRemoteView: View {
    @Bindable var session: WatchSessionModel

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                status
                dpad
                HStack {
                    action(.back, "arrow.uturn.left", "返回")
                    action(.home, "house.fill", "首頁")
                    if session.snapshot.tv?.capabilities.values.contains(.playback) == true {
                        action(.playPause, "playpause.fill", "播放／暫停")
                    }
                }
                if session.snapshot.tv?.capabilities.values.contains(.volume) == true {
                    HStack {
                        action(.volumeDown, "minus", "音量－")
                        action(.mute, "speaker.slash.fill", "靜音")
                        action(.volumeUp, "plus", "音量＋")
                    }
                }
                if session.snapshot.tv?.capabilities.inputAvailable == true {
                    action(.input, "rectangle.inset.filled.and.person.filled", "輸入來源")
                }
                if session.snapshot.tv?.capabilities.powerAvailable == true {
                    action(.power, "power", "電源")
                }
            }.padding(.horizontal, 8)
        }
    }

    private var status: some View {
        VStack(spacing: 2) {
            Text(session.snapshot.tv?.name ?? "請先在 iPhone 連線").font(.headline).lineLimit(1)
            if isOnline {
                Text(session.delivery.map(label) ?? "已連線")
                    .font(.caption).foregroundStyle(session.delivery == nil ? .green : .secondary)
            } else {
                Button(statusLabel) { session.start() }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                    .accessibilityHint("重新檢查連線")
            }
        }
    }

    private var statusLabel: String {
        session.phoneReachable ? "電視未連線 · 重試" : "iPhone 未連線 · 重試"
    }

    private var isOnline: Bool {
        session.phoneReachable && session.snapshot.tv?.status == .online
    }

    private var dpad: some View {
        VStack(spacing: 2) {
            action(.direction(.up), "chevron.up", "上")
            HStack(spacing: 2) {
                action(.direction(.left), "chevron.left", "左")
                action(.ok, "circle.fill", "OK")
                action(.direction(.right), "chevron.right", "右")
            }
            action(.direction(.down), "chevron.down", "下")
        }
    }

    private func action(_ command: WatchCommand, _ symbol: String, _ label: String) -> some View {
        Button { Task { await session.send(command) } } label: {
            Image(systemName: symbol).frame(maxWidth: .infinity, minHeight: 38)
        }.accessibilityLabel(label).disabled(session.busy || !isOnline)
    }

    private func label(_ delivery: WatchDelivery) -> String {
        switch delivery {
        case .delivered: return "已送達"
        case .offline: return "無法連接 iPhone"
        case .indeterminate: return "請看電視確認"
        case .rejected(.tvSessionUnavailable): return "iPhone 尚未連上電視"
        case .rejected: return "目前無法執行"
        }
    }
}
