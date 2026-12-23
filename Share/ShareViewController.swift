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
    @State private var discovery = Discovery()
    @State private var chosen = false
    @State private var following = false

    private var target: Television? { library.known.first { $0.id == selected } }

    var body: some View {
        NavigationStack {
            Form {
                if let video, !library.known.isEmpty {
                    Section("youtube_video") {
                        Text(verbatim: video.link).font(.footnote).foregroundStyle(.secondary)
                        Picker("play_on", selection: Binding(get: { selected }, set: { selected = $0; chosen = true })) {
                            ForEach(library.known) { tv in Text(verbatim: library.name(tv)).tag(tv.id) }
                        }.disabled(sending != nil || finished)
                    }
                    if !finished {
                        Section {
                            Button("play_now", systemImage: "play.fill") { send(video, queue: false) }
                            Button("add_queue", systemImage: "text.badge.plus") { send(video, queue: true) }
                        } footer: {
                            Text("play_hint")
                        }.disabled(target == nil || sending != nil)
                    }
                }
                if sending != nil {
                    HStack { ProgressView(); Text("connecting_tv") }
                }
                if let message {
                    Label(message, systemImage: finished ? "checkmark.circle.fill" : "info.circle")
                }
            }
            .navigationTitle("send_tv").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(finished ? String(localized: "done") : String(localized: "cancel")) {
                    sending?.cancel()
                    context?.completeRequest(returningItems: nil)
                }
            }
        }
        .tint(.teal)
        .task { await load() }
        .onDisappear { sending?.cancel(); discovery.stop() }
        .onChange(of: discovery.devices) { followNetwork() }
    }

    private func load() async {
        do {
            guard let items = context?.inputItems as? [NSExtensionItem], items.count == 1,
                  let attachments = items.first?.attachments, attachments.count == 1, let provider = attachments.first
            else { throw CommandError(String(localized: "share_single")) }
            let type = provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) ? UTType.url : .plainText
            let item = try await provider.loadItem(forTypeIdentifier: type.identifier)
            let input = (item as? URL)?.absoluteString ?? (item as? String) ?? ""
            guard let parsed = SharedVideo(input) else { throw CommandError(String(localized: "share_link")) }
            library = try TVLibrary.shared()
            guard let last = library.known.first else { throw CommandError(String(format: String(localized: "share_google"), Brand.name)) }
            selected = last.id
            video = parsed
            discovery.start()
            // Give the last TV the same head start as in the app before choosing another one.
            try? await Task.sleep(for: .milliseconds(1200))
            following = true
            followNetwork()
            // Then settle, so the target never changes just before a tap.
            try? await Task.sleep(for: .seconds(3))
            following = false
        } catch { message = error.localizedDescription }
    }

    private func followNetwork() {
        // Judge from the last TV each time, so the sheet returns if that one answers late.
        guard following, !chosen, let last = library.known.first else { return }
        selected = library.shareTarget(for: last, nearby: discovery.devices).id
    }

    private func send(_ video: SharedVideo, queue: Bool) {
        guard sending == nil, let target else { return }
        message = nil
        chosen = true
        let endpoint = library.endpoint(for: target, nearby: discovery.devices)
        sending = Task {
            defer { sending = nil }
            do {
                message = try await video.deliver(to: endpoint, queue: queue)
                finished = true
            } catch { message = error.localizedDescription }
        }
    }
}
