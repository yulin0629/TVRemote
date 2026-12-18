import Foundation

/// One v2 handshake per TLS connection. Only a reply to our proof can authorize saving a pin.
struct PairingHandshake {
    enum Action: Equatable { case send(Data), askForCode, accepted }
    private enum Phase { case request, options, configuration, waiting, proof, complete }
    private var phase = Phase.request

    mutating func receive(_ message: Message) throws -> Action {
        guard message.numbers[2] == 200 else { throw RemoteError.pairingRejected }
        guard message.numbers[1] == 2 else { throw RemoteError.invalidPacket }
        switch phase {
        case .request where message.fields[11] != nil:
            phase = .options
            return .send(Pairing.options)
        case .options where message.fields[20] != nil:
            phase = .configuration
            return .send(Pairing.configuration)
        case .configuration where message.fields[31] != nil:
            phase = .waiting
            return .askForCode
        case .proof where message.fields[41] != nil:
            phase = .complete
            return .accepted
        default:
            throw RemoteError.invalidPacket
        }
    }

    mutating func submittedProof() throws {
        guard phase == .waiting else { throw RemoteError.invalidPacket }
        phase = .proof
    }
}
