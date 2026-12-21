import AVFoundation
import SwiftUI
import VisionKit

// Only accept a whole line of six printed hex digits. Don't try alternate
// readings of O/0 or I/1 against the TV's challenge.
enum PrintedPairingCode {
    static func single(in items: [String]) -> String? {
        var codes = Set<String>()
        for line in items.flatMap({ $0.split(whereSeparator: \.isNewline) }) {
            let digits = line.filter { !$0.isWhitespace }
            if digits.utf8.count == 6 && digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
                codes.insert(digits.uppercased())
            }
        }
        return codes.count == 1 ? codes.first : nil
    }
}

struct PairingScanner: View {
    let remote: Remote
    let session: UUID
    @Binding var scanning: Bool
    @Environment(\.scenePhase) private var phase
    @State private var granted = false
    @State private var unavailable = false

    static var supported: Bool { DataScannerViewController.isSupported }

    var body: some View {
        NavigationStack {
            Group {
                if unavailable {
                    ContentUnavailableView {
                        Label("camera_unavailable", systemImage: "camera.fill")
                    } description: {
                        Text("tv_code")
                    } actions: {
                        Button("manual_code") { scanning = false }.buttonStyle(.borderedProminent)
                        if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                            Link("settings", destination: URL(string: UIApplication.openSettingsURLString)!)
                        }
                    }
                } else if granted && phase == .active && remote.pairingID == session {
                    Camera { code in
                        guard scanning, phase == .active, remote.pairingID == session else { return }
                        remote.submit(code, scannedFor: session)
                    } failed: {
                        unavailable = true
                    }
                    .safeAreaInset(edge: .bottom) {
                        Text("tv_code").font(.headline).padding()
                            .background(.regularMaterial, in: Capsule()).padding()
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("scan_code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel") { scanning = false }
                }
            }
        }
        .task {
            guard Self.supported, await AVCaptureDevice.requestAccess(for: .video),
                  DataScannerViewController.isAvailable else {
                unavailable = true
                return
            }
            granted = true
        }
    }

    private struct Camera: UIViewControllerRepresentable {
        let accept: (String) -> Void
        let failed: () -> Void

        func makeCoordinator() -> Coordinator { Coordinator(self) }

        func makeUIViewController(context: Context) -> DataScannerViewController {
            let scanner = DataScannerViewController(
                recognizedDataTypes: [.text(languages: ["en-US"])], qualityLevel: .accurate,
                recognizesMultipleItems: true, isHighFrameRateTrackingEnabled: false,
                isPinchToZoomEnabled: true, isGuidanceEnabled: true, isHighlightingEnabled: true)
            let coordinator = context.coordinator
            scanner.delegate = coordinator
            do { try scanner.startScanning() }
            catch { Task { @MainActor in coordinator.stop(); failed() } }
            return scanner
        }

        func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

        static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
            coordinator.stop()
            scanner.delegate = nil
            scanner.stopScanning()
        }

        @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
            private let camera: Camera
            private var candidate: String?
            private var pending: Task<Void, Never>?

            init(_ camera: Camera) { self.camera = camera }

            func stop() {
                pending?.cancel()
                pending = nil
                candidate = nil
            }

            func dataScanner(_ scanner: DataScannerViewController,
                             becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
                stop()
                camera.failed()
            }

            func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                             allItems: [RecognizedItem]) { update(allItems) }

            func dataScanner(_ scanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem],
                             allItems: [RecognizedItem]) { update(allItems) }

            func dataScanner(_ scanner: DataScannerViewController, didRemove removedItems: [RecognizedItem],
                             allItems: [RecognizedItem]) { update(allItems) }

            private func update(_ items: [RecognizedItem]) {
                let next = PrintedPairingCode.single(in: items.compactMap {
                    if case .text(let text) = $0 { return text.transcript }
                    return nil
                })
                guard next != candidate else { return }
                stop()
                guard let next else { return }
                candidate = next
                pending = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                    self?.camera.accept(next)
                }
            }
        }
    }
}
