import SashwireCore

// Whether a message went out.
enum Delivery {
    case sent
    case failed
}

extension Connection {
    // Sends `message`. Any failure means the peer is gone, whichever error
    // it was (`EPIPE`, `ENOTCONN`, `ECONNRESET`, a closed connection).
    func deliver(_ message: Message) async -> Delivery {
        do {
            try await send(message)
            return .sent
        } catch {
            return .failed
        }
    }
}
