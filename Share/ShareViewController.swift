import SwiftUI
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let root = ShareView(context: extensionContext)
        let content = UIHostingController(rootView: root)
        addChild(content)
        view.addSubview(content.view)
        content.view.frame = view.bounds
        content.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.didMove(toParent: self)
    }
}

private struct ShareView: View {
    let context: NSExtensionContext?
    @State private var library = TVLibrary()
    @State private var selected = ""
    @State private var video: SharedVideo?
    @State private var message: String?
    @State private var sending: Task<Void, Never>?
    @State private var finished = false

    private var target: Television? { library.known.first { $0.id == selected } }

    var body: some View {
        NavigationStack {
            Form {
                if let video, !library.known.isEmpty {
                    Section("YouTube 影片") {
                        Text(verbatim: video.link).font(.footnote).foregroundStyle(.secondary)
                        Picker("播放裝置", selection: $selected) {
                            ForEach(library.known) { tv in Text(verbatim: library.name(tv)).tag(tv.id) }
                        }.disabled(sending != nil || finished)
                    }
                    if !finished {
                        Section {
                            Button("立即播放", systemImage: "play.fill") { send(video, queue: false) }
                            Button("加入待播清單", systemImage: "text.badge.plus") { send(video, queue: true) }
                        } footer: {
                            Text("立即播放會切換電視上的內容。加入待播清單需要電視正在播放 YouTube，並會連線到 YouTube。")
                        }.disabled(target == nil || sending != nil)
                    }
                }
                if sending != nil {
                    HStack { ProgressView(); Text("正在連線到電視…") }
                }
                if let message {
                    Label(message, systemImage: finished ? "checkmark.circle.fill" : "info.circle")
                }
            }
            .navigationTitle("送到電視").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(finished ? "完成" : "取消") {
                    sending?.cancel()
                    context?.completeRequest(returningItems: nil)
                }
            }
        }
        .tint(.teal)
        .task { await load() }
        .onDisappear { sending?.cancel() }
    }

    private func load() async {
        do {
            guard let items = context?.inputItems as? [NSExtensionItem], items.count == 1,
                  let attachments = items.first?.attachments, attachments.count == 1, let provider = attachments.first
            else { throw CommandError("請一次分享一部 YouTube 影片。") }
            let type = provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) ? UTType.url : .plainText
            let item = try await provider.loadItem(forTypeIdentifier: type.identifier)
            let input = (item as? URL)?.absoluteString ?? (item as? String) ?? ""
            guard let parsed = SharedVideo(input) else { throw CommandError("請分享 YouTube 影片連結。") }
            library = try TVLibrary.shared()
            guard let last = library.known.first else { throw CommandError("請先在「\(Brand.name)」連線到 Google TV。三星電視不支援分享點播。") }
            selected = last.id
            video = parsed
        } catch { message = error.localizedDescription }
    }

    private func send(_ video: SharedVideo, queue: Bool) {
        guard sending == nil, let target else { return }
        message = nil
        sending = Task {
            defer { sending = nil }
            do {
                message = try await video.deliver(to: target, queue: queue)
                finished = true
            } catch { message = error.localizedDescription }
        }
    }
}
