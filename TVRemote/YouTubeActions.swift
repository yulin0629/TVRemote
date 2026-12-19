import SwiftUI

struct YouTubeActions: View {
    let lounge: YouTubeLounge
    let face: Color
    let tint: Color
    let open: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            if lounge.phase == .ready, let video = lounge.video {
                HStack(spacing: 10) {
                    if let captions = lounge.captions {
                        Button {
                            if !captions.isEmpty { lounge.change(.subtitles("")) }
                            else if let language = lounge.lastLanguage { lounge.change(.subtitles(language)) }
                            else { open() }
                        } label: {
                            Label("字幕", systemImage: "captions.bubble").pill(face, tint: captions.isEmpty ? nil : tint)
                        }
                        .accessibilityValue(captions.isEmpty ? "關閉" : captions)
                        .accessibilityIdentifier("inline-captions")
                    }
                    if let speed = lounge.speed {
                        Menu {
                            ForEach([0.75, 1, 1.25, 1.5, 2], id: \.self) { value in
                                Button { lounge.change(.rate(value)) } label: {
                                    if value == speed { Label(value.formatted() + "×", systemImage: "checkmark") }
                                    else { Text(value.formatted() + "×") }
                                }
                            }
                        } label: {
                            Text(speed.formatted() + "×").monospacedDigit().pill(face)
                        }
                        .accessibilityLabel("播放速度").accessibilityValue(speed.formatted() + " 倍")
                        .accessibilityIdentifier("inline-speed")
                    }
                    let count = lounge.queue?.filter { $0 != video }.count
                    Button(action: open) {
                        Label(count.map { "待播 \($0)" } ?? "待播", systemImage: "list.bullet.rectangle")
                            .pill(face)
                    }.accessibilityIdentifier("youtube-settings")
                }
                .disabled(lounge.busy)
                if let notice = lounge.notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            } else {
                Button(action: open) {
                    HStack {
                        if lounge.phase == .connecting { ProgressView() }
                        Text(lounge.phase == .kids ? "YouTube Kids" :
                            lounge.phase == .failed ? "YouTube 未連線 · 重試" : "YouTube 設定")
                    }.pill(face)
                }
                .accessibilityIdentifier("youtube-settings")
            }
        }
    }
}

private extension View {
    func pill(_ face: Color, tint: Color? = nil) -> some View {
        font(.system(size: 16, weight: .semibold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.72)
            .frame(maxWidth: .infinity, minHeight: 57)
            .foregroundStyle(tint ?? Color.primary)
            .background(tint?.opacity(0.16) ?? face, in: Capsule())
    }
}
