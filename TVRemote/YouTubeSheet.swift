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
                    ProgressView("正在連線到 YouTube…")
                case .kids:
                    kidsControls
                case .failed:
                    if let notice = lounge.notice {
                        unavailable(notice, "目前仍可使用電視遙控按鍵。回到 YouTube 播放畫面後，可再試一次。")
                    } else {
                        unavailable("無法連線到 YouTube", "請確認電視已開啟 YouTube，且手機能連上網際網路。")
                    }
                case .ready:
                    if let video = lounge.video {
                        List {
                            Section {
                                Label(titles[video] ?? "目前影片", systemImage: "play.rectangle.fill")
                                    .font(.headline).lineLimit(2)
                                    .labelStyle(TitleAndIconLabelStyle())
                                    .task(id: video) { await title(for: video) }
                                if let speed = lounge.speed { speeds(speed) }
                                if let quality = lounge.quality {
                                    LabeledContent("目前畫質", value: quality == 0 ? "自動" : "\(quality)p")
                                }
                            }
                            if lounge.captions != nil || lounge.autoplay != nil {
                                Section {
                                    subtitleControl
                                    if let enabled = lounge.autoplay {
                                        Toggle("自動播放下一部", isOn: Binding(get: { enabled },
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
                        unavailable("目前沒有播放中的影片", "請在電視選一部 YouTube 影片，這裡會自動顯示設定。")
                    }
                }
            }
            .navigationTitle(lounge.phase == .kids ? "YouTube Kids" : "YouTube 設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if lounge.busy { ProgressView().accessibilityLabel("等待電視確認") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("youtube-done")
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
                Text("兒童模式下，TVRemote 只能使用電視按鍵，無法設定倍速、字幕或待播清單。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 12) {
                    Button { press(.play) } label: {
                        Label("播放", systemImage: "play.fill").frame(maxWidth: .infinity, minHeight: 36)
                    }.accessibilityIdentifier("kids-play")
                    Button { press(.pause) } label: {
                        Label("暫停", systemImage: "pause.fill").frame(maxWidth: .infinity, minHeight: 36)
                    }.accessibilityIdentifier("kids-pause")
                }
                .font(.headline).buttonStyle(.bordered).buttonBorderShape(.capsule)
                if remote.control.features.contains(.volume) {
                    VolumePanel(remote: remote, control: remote.control, accent: tint, press: press)
                        .buttonStyle(.plain)
                }
                Button("重新偵測 YouTube 模式") { lounge.start() }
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
            Button("重新連線") { lounge.start() }
        }
    }

    private func speeds(_ selected: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("播放速度", value: selected.formatted() + "×")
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
                let name = Locale(identifier: "zh_TW").localizedString(forIdentifier: last) ?? last
                Toggle(isOn: Binding(get: { !language.isEmpty },
                                     set: { lounge.change(.subtitles($0 ? last : "")) })) {
                    Text("字幕")
                    Text(name)
                }
                .accessibilityIdentifier("youtube-captions")
            } else {
                LabeledContent("字幕") { Text("請先在電視選一次字幕語言").font(.footnote) }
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
                TextField("貼上 YouTube 影片連結", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().focused($editing)
                    .submitLabel(.send).onSubmit(add)
                    .accessibilityIdentifier("queue-link")
                Button(action: add) {
                    Image(systemName: "plus.circle.fill").font(.title2).frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("加入待播清單").accessibilityIdentifier("queue-add")
                .disabled(!canAdd)
            }
            if !url.isEmpty && id == nil {
                Text("請使用 YouTube 或 youtu.be 的影片連結。").font(.footnote)
            } else if let id, id == video || items.contains(id) {
                Text("這部影片正在播放或已在清單中。").font(.footnote)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack {
                    Text(titles[item] ?? "影片 \(index + 1)").lineLimit(2)
                        .task(id: item) { await title(for: item) }
                    Spacer()
                    if items.filter({ $0 == item }).count == 1 {
                        Button(role: .destructive) { lounge.change(.remove(item)) } label: {
                            Image(systemName: "minus.circle").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("從待播清單移除 \(titles[item] ?? "影片")")
                        .accessibilityIdentifier("queue-remove-\(index)")
                    }
                }
            }
        } header: {
            Text("待播清單")
        } footer: {
            Text("設定和影片標題會直接向 YouTube 查詢。加入影片會改變電視上的播放佇列。")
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
