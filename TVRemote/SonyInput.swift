import CryptoKit
import SwiftUI

// A cable or a discrete remote key describes a port, not the current input.
struct SonyInput: Equatable {
    let port: Int
    let key: TVKey
    var uri: String { "extInput:hdmi?port=\(port)" }

    static let supported = [
        SonyInput(port: 1, key: .hdmi1), SonyInput(port: 2, key: .hdmi2),
        SonyInput(port: 3, key: .hdmi3), SonyInput(port: 4, key: .hdmi4)
    ]
}

// One instance for the lifetime of More on one authenticated BRAVIA.
// Only the optional Sony API uses local HTTP. Never forward credentials
// from Remote v2 or use the system's cookie or password stores.
@Observable @MainActor
final class SonyInputs {
    static let service = "TVRemote.sony.input"
    private let host: String
    private let id: String
    private let binding: Data
    private let clientID: String
    private let session: URLSession
    private var closed = false
    private var grant: Grant?
    private(set) var ports: [SonyInput] = []
    private(set) var current: SonyInput?
    private(set) var busy = false
    private(set) var notice: String?
    private(set) var needsPIN = false
    var linked: Bool { grant != nil }

    private struct Grant: Codable {
        let value: String
        let expires: Date?
        let binding: Data
        var valid: Bool { expires.map { $0 > Date() } ?? true }
    }

    init?(host: String, id: String, binding: Data) {
        guard Television.privateIPv4(host) else { return nil }
        self.host = host
        self.id = id
        let digest = SHA256.hash(data: binding)
        self.binding = Data(digest)
        self.clientID = "WhereMote:" + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForResource = 3
        session = URLSession(configuration: config)
    }

    func close() {
        closed = true
        session.invalidateAndCancel()
        needsPIN = false
        grant = nil
    }

    func load() async {
        if let reply = try? await request("avContent", "getCurrentExternalInputsStatus"),
           let list = reply.result.first as? [[String: Any]] {
            let names = Set(list.compactMap { $0["uri"] as? String })
            ports = SonyInput.supported.filter { names.contains($0.uri) }
        } else {
            // Older sets may return HTTP 500 for the port list while powered on.
            guard let reply = try? await request("system", "getRemoteControllerInfo"),
                  reply.result.count > 1, let keys = reply.result[1] as? [[String: Any]] else { return }
            let names = Set(keys.compactMap { ($0["name"] as? String)?.lowercased() })
            ports = SonyInput.supported.filter { names.contains("hdmi\($0.port)") }
        }
        guard !ports.isEmpty, !closed, !Task.isCancelled else { return }
        do {
            guard let saved = try LocalCredential.read(Grant.self, service: Self.service, id: id) else { return }
            guard saved.binding == binding, saved.valid else { unlink(); return }
            grant = saved
            await perform { self.current = try await self.readInput() }
        } catch { notice = String(localized: "verify_failed") }
    }

    func unlink() {
        guard !closed, !busy else { return }
        do {
            try clearGrant()
            notice = nil
        } catch { notice = String(localized: "unlock_clear") }
    }

    private func clearGrant() throws {
        try LocalCredential.remove(service: Self.service, id: id)
        grant = nil
        current = nil
    }

    func cancelPIN() { needsPIN = false }

    func register(pin: String? = nil) async {
        guard !linked, !ports.isEmpty, needsPIN == (pin != nil), pin.map(Self.validPIN) ?? true else { return }
        await perform {
            self.needsPIN = false
            // The PIN completes the same registration. Do not request wake access.
            let params: [Any] = [
                ["clientid": self.clientID, "nickname": "WhereMote", "level": "private"],
                [["function": "WOL", "value": "no"]]
            ]
            let reply = try await self.request("accessControl", "actRegister", params, pin: pin)
            if pin == nil {
                self.needsPIN = true
                return
            }
            let saved = try self.authorization(from: reply.http)
            try LocalCredential.write(saved, service: Self.service, id: self.id)
            self.grant = saved
            self.current = try await self.readInput()
        }
    }

    private func authorization(from http: HTTPURLResponse) throws -> Grant {
        guard let raw = http.value(forHTTPHeaderField: "Set-Cookie"),
              let url = http.url,
              let cookie = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": raw], for: url)
                .first(where: { $0.name == "auth" && $0.domain == host && !$0.isSecure }),
              !cookie.value.isEmpty, cookie.value.utf8.count <= 2048,
              cookie.value.utf8.allSatisfy({ (33...126).contains($0) && $0 != 59 && $0 != 44 }) else {
            throw RemoteError.pairingRejected
        }
        let saved = Grant(value: cookie.value, expires: cookie.expiresDate, binding: binding)
        guard saved.valid else { throw RemoteError.pairingRejected }
        return saved
    }

    static func validPIN(_ pin: String) -> Bool {
        pin.utf8.count == 4 && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

    func select(_ input: SonyInput) async {
        guard linked, ports.contains(input) else { return }
        await perform {
            self.current = nil
            _ = try await self.request("avContent", "setPlayContent", [["uri": input.uri]], authorized: true)
            // Retry only the read. An accepted write can leave the old source active.
            for delay in [150, 350, 700] {
                try await Task.sleep(for: .milliseconds(delay))
                self.current = try await self.readInput()
                if self.current == input { return }
            }
            self.notice = String(localized: "change_unconfirmed")
        }
    }

    private func readInput() async throws -> SonyInput? {
        let reply = try await request("avContent", "getPlayingContentInfo", authorized: true)
        guard let info = reply.result.first as? [String: Any], let uri = info["uri"] as? String else { return nil }
        return ports.first { $0.uri == uri }
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !busy, !closed, !Task.isCancelled else { return }
        busy = true
        notice = nil
        defer { busy = false }
        do { try await operation() }
        catch is CancellationError {}
        catch let error as RemoteError { notice = error.localizedDescription }
        catch let error as CommandError { notice = error.localizedDescription }
        catch { notice = String(localized: "no_response") }
    }

    private func request(_ service: String, _ method: String, _ params: [Any] = [],
                         pin: String? = nil, authorized: Bool = false) async throws
        -> (result: [Any], http: HTTPURLResponse) {
        guard !closed, !Task.isCancelled, let url = URL(string: "http://\(host)/sony/\(service)") else {
            throw CancellationError()
        }
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        if let pin {
            request.setValue("Basic " + Data(":\(pin)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        } else if authorized {
            guard let grant, grant.valid else {
                try clearGrant()
                throw RemoteError.pairingRejected
            }
            request.setValue("auth=" + grant.value, forHTTPHeaderField: "Cookie")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "method": method, "id": 1, "params": params, "version": "1.0"
        ])
        let (data, http) = try await exchange(request)
        guard !closed, !Task.isCancelled else { throw CancellationError() }
        guard http.url == url else { throw RemoteError.invalidPacket }
        let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if http.statusCode == 200, body?["id"] as? Int != 1 { throw RemoteError.invalidPacket }
        let error = (body?["error"] as? [Any])?.first as? Int
        let code = http.statusCode == 200 ? error : http.statusCode
        if code == 401 || code == 403 {
            if code == 401, method == "actRegister", pin == nil { return ([], http) }
            if authorized { try clearGrant() }
            throw RemoteError.pairingRejected
        }
        if method == "actRegister", pin == nil { throw RemoteError.pairingRejected }
        // During a switch some sets temporarily have no reportable input.
        // Keep the authorization. A missing source is never confirmation.
        if method == "getPlayingContentInfo", code == 7 { return ([], http) }
        guard http.statusCode == 200, body?["error"] == nil,
              let result = body?["result"] as? [Any] else {
            throw CommandError(String(localized: "command_declined"))
        }
        return (result, http)
    }

    private func exchange(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let policy = LocalOnly()
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: policy)
            guard let http = response as? HTTPURLResponse else { throw RemoteError.invalidPacket }
            guard http.statusCode == 200 else { return (Data(), http) }
            guard http.expectedContentLength <= 65536 else { throw RemoteError.invalidPacket }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 65536 else { throw RemoteError.invalidPacket }
                data.append(byte)
            }
            return (data, http)
        } catch {
            if let refused = policy.challengeResponse { return (Data(), refused) }
            throw error
        }
    }

    // Default handling and rejectProtectionSpace both replayed POST on a Basic
    // challenge. Cancel at the first 401 and return that response to this call.
    private final class LocalOnly: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var rejected: HTTPURLResponse?
        var challengeResponse: HTTPURLResponse? { lock.withLock { rejected } }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            lock.withLock { rejected = challenge.failureResponse as? HTTPURLResponse }
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

struct SonyInputControls: View {
    let inputs: SonyInputs
    let sendKey: (TVKey) -> Void
    @State private var permission = false
    @State private var pin = ""
    @State private var showPIN = false

    // Preserve leading zeros and accept decimal digits from localized number pads.
    private var digits: String {
        guard pin.unicodeScalars.count == 4,
              pin.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains) else { return "" }
        return pin.compactMap(\.wholeNumberValue).map(String.init).joined()
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: "HDMI").font(.headline).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            ForEach(inputs.ports, id: \.port) { input in
                let selected = input == inputs.current
                Button {
                    if inputs.linked { Task { await inputs.select(input) } }
                    else { sendKey(input.key) }
                } label: {
                    Text(verbatim: String(input.port))
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .background(.tint.opacity(selected ? 0.3 : 0.1), in: Circle())
                        .overlay(alignment: .topTrailing) {
                            if selected { Image(systemName: "checkmark.circle.fill").font(.caption) }
                        }
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(verbatim: "HDMI \(input.port)"))
                .accessibilityIdentifier("hdmi-\(input.port)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .disabled(inputs.busy)
        Button {
            if inputs.linked { inputs.unlink() }
            else { permission = true }
        } label: {
            HStack {
                Label("Sony HDMI", systemImage: inputs.linked ? "link.circle.fill" : "link")
                Spacer()
                if inputs.busy { ProgressView() }
                else { Text(inputs.linked ? "disconnect" : "enable") }
            }
        }
        .disabled(inputs.busy)
        .accessibilityIdentifier("sony-direct")
        .alert("Sony HDMI", isPresented: $permission) {
            Button("enable") {
                Task {
                    await inputs.register()
                    showPIN = inputs.needsPIN
                }
            }
            Button("cancel", role: .cancel) {}
        } message: { Text("sony_permission") }
        .alert("sony_pin", isPresented: $showPIN) {
            SecureField("PIN", text: $pin).keyboardType(.numberPad).privacySensitive()
            Button("pair") {
                let code = digits
                pin = ""
                Task { await inputs.register(pin: code) }
            }.disabled(!SonyInputs.validPIN(digits))
            Button("cancel", role: .cancel) { pin = ""; inputs.cancelPIN() }
        }
    }
}
