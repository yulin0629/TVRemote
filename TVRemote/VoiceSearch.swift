import AVFAudio
import Observation
import UIKit

// A TV cannot open the microphone. Only a local tap starts a short-lived request.
@Observable @MainActor
final class VoiceSearch {
    enum State: Equatable {
        case idle, waiting, listening(Int), finishing(Int), processing(Int)

        var session: Int? {
            switch self {
            case .listening(let id), .finishing(let id), .processing(let id): id
            default: nil
            }
        }
    }
    private(set) var state = State.idle
    private(set) var notice: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var send: ((Data) -> Void)?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var buffer = Data()
    @ObservationIgnored private let microphone: VoiceInput
    // 1.28 seconds of mono 8 kHz PCM. Smaller frames failed on Chromecast.
    private static let chunk = 20480

    init(microphone: VoiceInput? = nil) {
        self.microphone = microphone ?? VoiceMicrophone()
    }

    func toggle(send: @escaping (Data) -> Void) {
        guard state == .idle else { finish(); return }
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            request(send: send)
        case .undetermined:
            // Granting permission is separate from starting a voice request.
            let token = generation
            Task { [weak self] in
                let allowed = await AVAudioApplication.requestRecordPermission()
                guard let self, self.generation == token else { return }
                self.notice = allowed ? String(localized: "mic_again") : Self.denied
            }
        default: notice = Self.denied
        }
    }

    private static let denied = String(format: String(localized: "mic_settings"), Brand.name)

    func request(send: @escaping (Data) -> Void) {
        guard state == .idle else { return }
        generation += 1
        self.send = send
        state = .waiting
        notice = nil
        deadline(5)
        send(Wire.bytes(10, Wire.number(1, 84) + Wire.number(2, 3)))
    }

    func receive(_ message: Message) throws {
        if let end = try message.child(32) {
            if state.session == (end.numbers[1] ?? 0) { stop() }
            return
        }
        // An empty payload from the matching session signals the end of speech.
        // Ending the channel immediately can cancel recognition on the TV.
        if let ack = try message.child(31), let id = state.session,
           (ack.numbers[1] ?? 0) == id, ack.fields[2]?.isEmpty != false,
           state != .processing(id) {
            if state == .listening(id) { microphone.stop() }
            buffer = Data()
            state = .processing(id)
            deadline(3)
            return
        }
        guard state == .waiting, let begin = try message.child(30) else { return }
        let id = begin.numbers[1] ?? 0
        guard (0...Int(Int32.max)).contains(id), UIApplication.shared.applicationState == .active else {
            stop()
            return
        }
        let token = generation
        state = .listening(id)
        send?(Wire.bytes(30, Wire.number(1, id)))
        do {
            try microphone.start { [weak self] samples in
                guard let self, self.generation == token, self.state == .listening(id) else { return }
                guard let samples else {
                    self.stop()
                    self.notice = String(localized: "mic_stopped")
                    return
                }
                self.append(samples, id: id)
            }
            deadline(10)
        } catch {
            stop()
            notice = String(localized: "mic_failed")
        }
    }

    private func deadline(_ seconds: Int) {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self else { return }
            let waiting = state == .waiting
            if case .listening = state { finish(); return }
            stop()
            if waiting { notice = String(localized: "assistant_failed") }
        }
    }

    private func append(_ samples: Data, id: Int) {
        guard state == .listening(id) else { return }
        buffer.append(samples)
        while buffer.count >= Self.chunk {
            send?(Wire.bytes(31, Wire.number(1, id) + Wire.bytes(2, buffer.prefix(Self.chunk))))
            buffer.removeFirst(Self.chunk)
        }
    }

    func finish() {
        guard case .listening(let id) = state else { stop(); return }
        microphone.stop()
        if !buffer.isEmpty { append(Data(count: Self.chunk - buffer.count), id: id) }
        state = .finishing(id)
        timer?.cancel()
        timer = Task { [weak self] in
            // Stop recording immediately. Only send silence while waiting for the TV.
            for _ in 0..<3 {
                do { try await Task.sleep(for: .milliseconds(1280)) } catch { return }
                guard let self, state == .finishing(id) else { return }
                send?(Wire.bytes(31, Wire.number(1, id) + Wire.bytes(2, Data(count: Self.chunk))))
            }
            do { try await Task.sleep(for: .milliseconds(1280)) } catch { return }
            guard let self, state == .finishing(id) else { return }
            stop()
            notice = String(localized: "voice_retry")
        }
    }

    func stop() {
        generation += 1
        timer?.cancel()
        timer = nil
        notice = nil
        if case .listening = state { microphone.stop() }
        if let id = state.session { send?(Wire.bytes(32, Wire.number(1, id))) }
        buffer = Data()
        send = nil
        state = .idle
    }
}

@MainActor
protocol VoiceInput: AnyObject {
    func start(_ deliver: @escaping @MainActor @Sendable (Data?) -> Void) throws
    func stop()
}

@MainActor
private final class VoiceMicrophone: VoiceInput {
    private var engine: AVAudioEngine?
    private var interruption: NSObjectProtocol?

    func start(_ deliver: @escaping @MainActor @Sendable (Data?) -> Void) throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.record, mode: .measurement)
        try audio.setActive(true)
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let pcm = VoicePCM(format) else { throw RemoteError.unsupported }
        self.engine = engine
        interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: audio, queue: .main
        ) { _ in Task { @MainActor in deliver(nil) } }
        node.installTap(onBus: 0, bufferSize: 2048, format: format, block: pcm.tap(deliver))
        try engine.start()
    }

    func stop() {
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        interruption = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// Confined to one serial input tap. Only copied PCM bytes cross to the main actor.
final class VoicePCM {
    private let converter: AVAudioConverter
    init?(_ input: AVAudioFormat) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 8000,
                                         channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: format) else { return nil }
        self.converter = converter
    }

    func tap(_ deliver: @escaping @MainActor @Sendable (Data?) -> Void) -> AVAudioNodeTapBlock {
        { input, _ in
            let data = self.convert(input)
            Task { @MainActor in deliver(data) }
        }
    }

    func convert(_ input: AVAudioPCMBuffer) -> Data? {
        let count = ceil(Double(input.frameLength) * 8000 / input.format.sampleRate) + 64
        guard let result = AVAudioPCMBuffer(pcmFormat: converter.outputFormat,
                                            frameCapacity: AVAudioFrameCount(count)) else { return nil }
        // The converter can request less than one input tap (e.g. 4096 of 4800 frames).
        // Serve every request from the next unread frame, including the tail.
        guard let part = AVAudioPCMBuffer(pcmFormat: input.format, frameCapacity: input.frameLength) else {
            return nil
        }
        let bytesPerFrame = Int(input.format.streamDescription.pointee.mBytesPerFrame)
        var offset: AVAudioFrameCount = 0
        let status = converter.convert(to: result, error: nil) { requested, flag in
            let length = min(requested, input.frameLength - offset)
            guard length > 0 else { flag.pointee = .noDataNow; return nil }
            part.frameLength = length
            let source = UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
            let target = UnsafeMutableAudioBufferListPointer(part.mutableAudioBufferList)
            for i in source.indices {
                guard let from = source[i].mData, let to = target[i].mData else {
                    flag.pointee = .noDataNow
                    return nil
                }
                to.copyMemory(from: from.advanced(by: Int(offset) * bytesPerFrame),
                              byteCount: Int(length) * bytesPerFrame)
            }
            offset += length
            flag.pointee = .haveData
            return part
        }
        guard status != .error, offset == input.frameLength, let samples = result.int16ChannelData else { return nil }
        return Data(bytes: samples[0], count: Int(result.frameLength) * 2)
    }
}
