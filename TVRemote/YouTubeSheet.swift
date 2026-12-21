import SwiftUI

struct YouTubeSheet: View {
    let lounge: YouTubeLounge
    let remote: Remote
    let press: (TVKey) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var titles: [String: String] = [:]
    @FocusState private var editing: Bool
    @Environment(\.colorScheme) private var scheme

    private var tint: Color { scheme == .dark ? .mint : Color(red: 0.06, green: 0.45, blue: 0.43) }

    var body: some View {
        NavigationStack {
            Group {
                switch lounge.phase {
                case .connecting:
                    ProgressView("opening_youtube")
                case .kids:
                    kidsControls
                case .failed:
                    if let notice = lounge.notice {
                        unavailable(notice, String(localized: "still_available"))
                    } else {
                        unavailable(String(localized: "youtube_offline"), String(localized: "youtube_network"))
                    }
                case .ready:
                    if let video = lounge.video {
                        List {
                            Section {
                                Label(titles[video] ?? String(localized: "current_video"), systemImage: "play.rectangle.fill")
                                    .font(.headline).lineLimit(2)
                                    .labelStyle(TitleAndIconLabelStyle())
                                    .task(id: video) { await title(for: video) }
                                if let speed = lounge.speed { speeds(speed) }
                                if let quality = lounge.quality {
                                    LabeledContent("quality", value: quality == 0 ? String(localized: "auto") : "\(quality)p")
                                }
                            }
                            if lounge.captions != nil || lounge.autoplay != nil {
                                Section {
                                    subtitleControl
                                    if let enabled = lounge.autoplay {
                                        Toggle("autoplay", isOn: Binding(get: { enabled },
                                            set: { lounge.change(.auto($0)) }))
                                            .accessibilityIdentifier("youtube-autoplay")
                                    }
                                }
                            }
                            queue(video)
                        }
                        .disabled(lounge.busy)
                        .scrollDismissesKeyboard(.immediately)
                        .safeAreaInset(edge: .bottom) {
                            if let notice = lounge.notice {
                                Text(notice).font(.callout).padding().frame(maxWidth: .infinity)
                                    .background(.regularMaterial)
                            }
                        }
                    } else {
                        unavailable(String(localized: "nothing_playing"), String(localized: "choose_video"))
                    }
                }
            }
            .navigationTitle(lounge.phase == .kids ? "YouTube Kids" : String(localized: "youtube_settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if lounge.busy { ProgressView().accessibilityLabel("waiting_tv") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("done") { dismiss() }.accessibilityIdentifier("youtube-done")
                }
            }
        }
        .presentationDetents(lounge.phase == .kids ? [.height(392), .large] : [.large])
        .tint(tint)
        .onAppear { lounge.startIfNeeded() }
        .onChange(of: lounge.queue) { _, queue in
            if let id = YouTubeLounge.videoID(url), queue?.contains(id) == true { url = "" }
        }
    }

    private var kidsControls: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("kids")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 12) {
                    Button { press(.play) } label: {
                        Label("play", systemImage: "play.fill").frame(maxWidth: .infinity, minHeight: 36)
                    }.accessibilityIdentifier("kids-play")
                    Button { press(.pause) } label: {
                        Label("pause", systemImage: "pause.fill").frame(maxWidth: .infinity, minHeight: 36)
                    }.accessibilityIdentifier("kids-pause")
                }
                .font(.headline).buttonStyle(.bordered).buttonBorderShape(.capsule)
                if remote.control.features.contains(.volume) {
                    VolumePanel(remote: remote, control: remote.control, accent: tint, press: press,
                                classic: true, adjustment: .constant(nil))
                        .frame(height: 56)
                        .environment(\.layoutDirection, .leftToRight)
                        .buttonStyle(.plain)
                }
                Button("detect_mode") { lounge.start() }
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .disabled(!remote.online || remote.youtube !== lounge)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func unavailable(_ title: String, _ detail: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "play.rectangle")
        } description: {
            Text(detail)
        } actions: {
            Button("reconnect") { lounge.start() }
        }
    }

    private func speeds(_ selected: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("speed", value: selected.formatted() + "×")
            HStack(spacing: 3) {
                ForEach([0.75, 1, 1.25, 1.5, 2], id: \.self) { rate in
                    Button { lounge.change(.rate(rate)) } label: {
                        Text(rate.formatted() + "×")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.72)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(selected == rate ? (scheme == .dark ? Color.black : .white) : .primary)
                            .background(selected == rate ? tint : Color.secondary.opacity(0.09),
                                        in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected == rate ? .isSelected : [])
                    .accessibilityIdentifier("rate-\(rate)")
                }
            }
        }.padding(.vertical, 4)
    }

    @ViewBuilder private var subtitleControl: some View {
        if let language = lounge.captions {
            if let last = lounge.lastLanguage {
                let name = Locale.current.localizedString(forIdentifier: last) ?? last
                Toggle(isOn: Binding(get: { !language.isEmpty },
                                     set: { lounge.change(.subtitles($0 ? last : "")) })) {
                    Text("captions")
                    Text(name)
                }
                .accessibilityIdentifier("youtube-captions")
            } else {
                LabeledContent("captions") { Text("choose_captions").font(.footnote) }
            }
        }
    }

    private func queue(_ video: String) -> some View {
        let id = YouTubeLounge.videoID(url)
        let items = (lounge.queue ?? []).filter { $0 != video }
        let canAdd = id.map { $0 != video && !items.contains($0) } ?? false
        func add() {
            guard canAdd, let id else { return }
            editing = false
            lounge.change(.add(id))
        }
        return Section {
            HStack {
                TextField("youtube_link", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().focused($editing)
                    .submitLabel(.send).onSubmit(add)
                    .accessibilityIdentifier("queue-link")
                Button(action: add) {
                    Image(systemName: "plus.circle.fill").font(.title2).frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("add_queue").accessibilityIdentifier("queue-add")
                .disabled(!canAdd)
            }
            if !url.isEmpty && id == nil {
                Text("link_error").font(.footnote)
            } else if let id, id == video || items.contains(id) {
                Text("duplicate_video").font(.footnote)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack {
                    Text(titles[item] ?? String(format: String(localized: "video_number"), String(index + 1))).lineLimit(2)
                        .task(id: item) { await title(for: item) }
                    Spacer()
                    if items.filter({ $0 == item }).count == 1 {
                        Button(role: .destructive) { lounge.change(.remove(item)) } label: {
                            Image(systemName: "minus.circle").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(String(format: String(localized: "remove_video"), titles[item] ?? String(localized: "video")))
                        .accessibilityIdentifier("queue-remove-\(index)")
                    }
                }
            }
        } header: {
            Text("queue")
        } footer: {
            Text("youtube_data")
        }
    }

    private func title(for id: String) async {
        guard titles[id] == nil, YouTubeLounge.validID(id),
              let url = URL(string: "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D" + id)
        else { return }
        struct Info: Decodable { let title: String }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, !Task.isCancelled,
              let info = try? JSONDecoder().decode(Info.self, from: data) else { return }
        titles[id] = info.title
    }
}
