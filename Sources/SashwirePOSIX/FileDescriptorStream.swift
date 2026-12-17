import Foundation
import Synchronization

/// Whether a stream closes its descriptor.
public enum DescriptorOwnership: Sendable {
    /// The stream shuts it down and closes it when closed or released.
    case owned

    /// Someone else closes it; the stream never shuts it down or closes it.
    case borrowed
}

/// Reads and writes a file descriptor without blocking Swift concurrency.
///
/// Reads and writes run on separate serial queues, so a read waiting for
/// input never holds up a write. `close()` shuts an owned socket down at
/// once, which ends a pending read, and closes the descriptor only when no
/// read or write is still using it. Every read or write that starts after
/// `close()` throws `EBADF` without touching the descriptor, so its number
/// can be reused safely.
///
/// The descriptor must be in blocking mode, borrowed standard input and
/// output included: on a non-blocking one, a read or write that would wait
/// throws `EAGAIN` instead.
public final class FileDescriptorStream: Sendable {
    // Whether the stream is closed, and how many users hold the descriptor
    // open: reads, writes and `close()` itself.
    private struct State {
        var closed = false
        var holds = 0
    }

    let fileDescriptor: Int32
    private let ownership: DescriptorOwnership
    private let readQueue = DispatchQueue(label: "org.vinnyt.sashwire.descriptor.read")
    private let writeQueue = DispatchQueue(label: "org.vinnyt.sashwire.descriptor.write")
    private let hangUpQueue = DispatchQueue(label: "org.vinnyt.sashwire.descriptor.hangup")
    private let state = Mutex(State())

    /// A stream over `fileDescriptor`, which it closes if `ownership` is
    /// `.owned`.
    public init(fileDescriptor: Int32, ownership: DescriptorOwnership) {
        self.fileDescriptor = fileDescriptor
        self.ownership = ownership
    }

    deinit {
        close()
    }

    // How many reads, writes and closes are using the descriptor now.
    var operationsInFlight: Int {
        state.withLock { $0.holds }
    }

    /// Up to `count` bytes (`count` > 0) as soon as any are available, or
    /// empty at end of file or once a pending read is ended by `close()`.
    public func read(upTo count: Int) async throws(SystemError) -> Data {
        try await read(upTo: count) { $0 }
    }

    /// Writes every byte of `segments`, in order. Concurrent writes never
    /// interleave: each call's segments go out together.
    public func write(_ segments: [Data]) async throws(SystemError) {
        try await perform("write", on: writeQueue) { [fileDescriptor] () throws(SystemError) in
            for segment in segments {
                try Self.writeAll(segment, to: fileDescriptor)
            }
        }
    }

    /// Returns once the other end of a socket has stopped sending, as when
    /// it closed, or once the stream is closed, without reading: bytes that
    /// arrive meanwhile stay unread and don't end the wait. `close()` ends
    /// it only for an owned socket, which it shuts down. Throws
    /// `SystemError` when the wait can't be set up, and `EBADF` after
    /// `close()`.
    public func waitForEndOfInput() async throws(SystemError) {
        try await perform("kevent", on: hangUpQueue) { [fileDescriptor] () throws(SystemError) in
            try Self.waitForEndOfInput(on: fileDescriptor)
        }
    }

    /// The bytes read, in chunks of at most `maxLength` (> 0). Ends at end
    /// of file or once the stream is closed; throws the `SystemError` of a
    /// read that fails.
    ///
    /// Stopping iteration early doesn't end a read already waiting for
    /// input: it stays pending until input arrives, end of file or
    /// `close()`. Call `close()` when done with the stream.
    public func chunks(maxLength: Int = 4096) -> AsyncThrowingStream<Data, any Error> {
        chunks(maxLength: maxLength) { $0 }
    }

    /// `chunks(maxLength:)`, each chunk turned into an element by `make`.
    /// `make` runs on the read queue as `read` returns, before the chunk
    /// is yielded, so it can note the moment the bytes arrived: the
    /// consumer may take them much later. It also runs for the empty read
    /// that ends the stream.
    public func chunks<Element: Sendable>(
        maxLength: Int = 4096,
        _ make: @escaping @Sendable (Data) -> Element
    ) -> AsyncThrowingStream<Element, any Error> {
        precondition(maxLength > 0, "chunks need a maxLength above zero")
        return AsyncThrowingStream { continuation in
            let reading = Task {
                continuation.finish(throwing: await yieldChunks(maxLength, make, to: continuation))
            }
            continuation.onTermination = { _ in reading.cancel() }
        }
    }

    /// Ends the stream. Later reads and writes throw `EBADF`. An owned
    /// descriptor is shut down now, which ends a pending socket read, and
    /// closed once no read or write is using it. Closing twice does nothing.
    public func close() {
        let closing = state.withLock { state in
            guard !state.closed else {
                return false
            }

            state.closed = true
            state.holds += 1
            return true
        }
        guard closing else {
            return
        }

        // Fails with ENOTSOCK for pipes and files, which need no shutdown.
        if ownership == .owned {
            _ = shutdown(fileDescriptor, SHUT_RDWR)
        }
        release()
    }

    // `work`'s result, run now on the calling thread with the descriptor
    // held open; `call` failing with EBADF, without running it, once the
    // stream is closed, so `work` never reaches a reused descriptor number.
    func withDescriptor<Value>(
        _ call: StaticString,
        _ work: (Int32) throws(SystemError) -> Value
    ) throws(SystemError) -> Value {
        try holding(call) { () throws(SystemError) in try work(fileDescriptor) }.get()
    }

    // Runs `work` on `queue` while holding the descriptor open, or throws
    // `call` failing with EBADF once the stream is closed. The closed check
    // happens on the queue, so work queued behind a pending call sees a
    // `close()` that came while it waited.
    private func perform<Value: Sendable>(
        _ call: StaticString,
        on queue: DispatchQueue,
        _ work: @escaping @Sendable () throws(SystemError) -> Value
    ) async throws(SystemError) -> Value {
        let result = await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.holding(call, work))
            }
        }
        return try result.get()
    }

    // `work`'s result, run with a hold on the descriptor; EBADF, without
    // running it, once the stream is closed.
    private func holding<Value>(
        _ call: StaticString,
        _ work: () throws(SystemError) -> Value
    ) -> Result<Value, SystemError> {
        guard acquire() else {
            return .failure(SystemCall.failure(call, code: EBADF))
        }

        defer { release() }
        return Result { () throws(SystemError) in try work() }
    }

    // Takes a hold on the descriptor, unless the stream is closed.
    private func acquire() -> Bool {
        state.withLock { state in
            guard !state.closed else {
                return false
            }

            state.holds += 1
            return true
        }
    }

    // Drops a hold; the last one after `close()` closes an owned descriptor.
    private func release() {
        let last = state.withLock { state in
            state.holds -= 1
            return state.closed && state.holds == 0
        }
        guard last, ownership == .owned else {
            return
        }

        // EBADF means another owner already closed the descriptor: a bug.
        // Any other failure still releases it, so there is nothing to do.
        do throws(SystemError) {
            _ = try SystemCall.check(Darwin.close(fileDescriptor), "close")
        } catch {
            assert(error.code != EBADF, "closed a descriptor that another owner closed")
        }
    }

    // Whether `close()` has been called.
    private var isClosed: Bool {
        state.withLock { $0.closed }
    }

    // One read of up to `count` bytes (`count` > 0), as `make` turns it:
    // `make` runs on the read queue right after `Darwin.read` returns, not
    // once the awaiting task resumes.
    private func read<Element: Sendable>(
        upTo count: Int,
        _ make: @escaping @Sendable (Data) -> Element
    ) async throws(SystemError) -> Element {
        // Zero would read nothing and look like end of file.
        precondition(count > 0, "a read needs a count above zero")
        return try await perform("read", on: readQueue) { [fileDescriptor] () throws(SystemError) in
            var buffer = Data(count: count)
            let received = try SystemCall.retrying("read") {
                buffer.withUnsafeMutableBytes { bytes in
                    Darwin.read(fileDescriptor, bytes.baseAddress, bytes.count)
                }
            }
            buffer.count = received
            return make(buffer)
        }
    }

    // Yields chunks, each as `make` turns it, to `continuation` until end
    // of file, the consumer stops or a read fails. Returns the failure, or
    // nil for a clean end, which includes a read refused because the owner
    // closed the stream.
    private func yieldChunks<Element: Sendable>(
        _ maxLength: Int,
        _ make: @escaping @Sendable (Data) -> Element,
        to continuation: AsyncThrowingStream<Element, any Error>.Continuation
    ) async -> SystemError? {
        while true {
            // The bytes ride along so an empty read can end the stream.
            let chunk: (isEmpty: Bool, element: Element)
            do throws(SystemError) {
                chunk = try await read(upTo: maxLength) { (isEmpty: $0.isEmpty, element: make($0)) }
            } catch {
                return isClosed ? nil : error
            }

            guard !chunk.isEmpty, case .enqueued = continuation.yield(chunk.element) else {
                return nil
            }
        }
    }

    // Blocks until a kqueue read filter on `fileDescriptor` reports end of
    // file. With EV_CLEAR the filter reports each arrival of bytes once, so
    // bytes left unread don't wake the wait over and over. kevent64, since
    // Swift can't call kevent: its struct of the same name hides it.
    private static func waitForEndOfInput(on fileDescriptor: Int32) throws(SystemError) {
        let queue = try SystemCall.check(kqueue(), "kqueue")
        defer { _ = Darwin.close(queue) }

        var change = kevent64_s(
            ident: UInt64(fileDescriptor), filter: Int16(EVFILT_READ),
            flags: UInt16(EV_ADD | EV_CLEAR), fflags: 0, data: 0, udata: 0, ext: (0, 0))
        _ = try SystemCall.retrying("kevent") {
            Int(kevent64(queue, &change, 1, nil, 0, 0, nil))
        }

        var event = kevent64_s()
        repeat {
            _ = try SystemCall.retrying("kevent") {
                Int(kevent64(queue, nil, 0, &event, 1, 0, nil))
            }
        } while event.flags & UInt16(EV_EOF) == 0
    }

    // Writes all of `segment`, continuing after partial writes.
    private static func writeAll(_ segment: Data, to fileDescriptor: Int32) throws(SystemError) {
        var offset = 0
        while offset < segment.count {
            offset += try SystemCall.retrying("write") {
                segment.withUnsafeBytes { bytes in
                    Darwin.write(
                        fileDescriptor,
                        bytes.baseAddress?.advanced(by: offset),
                        bytes.count - offset
                    )
                }
            }
        }
    }
}
