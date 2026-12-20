import SwiftUI
import WidgetKit
import ActivityKit

@main
struct RemoteWidgets: WidgetBundle {
    var body: some Widget {
        RemoteLiveWidget()
        if #available(iOS 18, *) {
            PlaybackControl()
            VolumeDownControl()
            VolumeUpControl()
        }
    }
}

private struct RemoteLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RemoteActivity.self) { context in
            VStack(spacing: 12) {
                HStack {
                    Label(context.attributes.room, systemImage: "tv").privacySensitive().lineLimit(1)
                    Spacer()
                    Text(context.state.failure ? String(localized: "failed") : Brand.name).foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.medium))
                actions(context)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .foregroundStyle(.white)
            .activityBackgroundTint(Color(red: 0.045, green: 0.075, blue: 0.08))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    Label(context.attributes.room, systemImage: "tv").privacySensitive()
                }
                DynamicIslandExpandedRegion(.bottom) { actions(context) }
            } compactLeading: { Image(systemName: "tv") }
              compactTrailing: { Image(systemName: context.state.failure ? "exclamationmark.circle" : "playpause.fill") }
              minimal: { Image(systemName: "tv") }
        }
    }

    @ViewBuilder private func actions(_ context: ActivityViewContext<RemoteActivity>) -> some View {
        if context.isStale {
            Text("remote_ended")
        } else {
            HStack(spacing: 12) {
                if context.attributes.volume { button(.quieter, "minus", String(localized: "quieter"), context.attributes.token) }
                button(.playback, "playpause.fill", String(localized: "play_pause"), context.attributes.token)
                if context.attributes.volume { button(.louder, "plus", String(localized: "louder"), context.attributes.token) }
            }
        }
    }

    private func button(_ key: QuickKey, _ image: String, _ title: String, _ token: String) -> some View {
        Button(intent: RemoteIntent(key, token: token)) {
            Image(systemName: image).font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(key == .playback ? Color.black : .white)
                .background(key == .playback ? Color.mint : .white.opacity(0.13), in: Capsule())
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

@available(iOS 18, *)
private struct PlaybackControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "TVRemote.playback") {
            ControlWidgetButton(action: RemoteIntent(.playback)) { Label("play_pause", systemImage: "playpause.fill") }
        }.displayName("play_pause").description("widget_hint")
    }
}

@available(iOS 18, *)
private struct VolumeDownControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "TVRemote.quieter") {
            ControlWidgetButton(action: RemoteIntent(.quieter)) { Label("quieter", systemImage: "speaker.minus.fill") }
        }.displayName("widget_down").description("widget_hint")
    }
}

@available(iOS 18, *)
private struct VolumeUpControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "TVRemote.louder") {
            ControlWidgetButton(action: RemoteIntent(.louder)) { Label("louder", systemImage: "speaker.plus.fill") }
        }.displayName("widget_up").description("widget_hint")
    }
}
