import Foundation
import Testing

@testable import SashwirePOSIX

@Suite("File descriptor stream", .timeLimit(.minutes(1)))
struct FileDescriptorStreamTests {
    @Test("chunks yields what was written, then ends at end of file")
    func chunksEndAtEOF() async throws {
        let (readEnd, writeEnd) = try makePipe()
        let reader = FileDescriptorStream(fileDescriptor: readEnd, ownership: .owned)
        let writer = FileDescriptorStream(fileDescriptor: writeEnd, ownership: .owned)
        try await writer.write([Data("abc".utf8)])
        writer.close()

        var received = Data()
        for try await chunk in reader.chunks() {
            received.append(chunk)
        }

        #expect(received == Data("abc".utf8))
        reader.close()
    }

    @Test("chunks(maxLength:_:) makes each element as its read returns, before anyone takes it")
    func chunksMakeAsReadReturns() async throws {
        let (readEnd, writeEnd) = try makePipe()
        let reader = FileDescriptorStream(fileDescriptor: readEnd, ownership: .owned)
        let writer = FileDescriptorStream(fileDescriptor: writeEnd, ownership: .owned)
        let (made, madeFeed) = AsyncStream.makeStream(of: Void.self)
        try await writer.write([Data("ab".utf8)])

        let chunks = reader.chunks { (bytes: Data) -> Int in
            madeFeed.yield()
            return bytes.count
        }

        // `make` has run although nothing iterated the chunks yet.
        for await _ in made {
            break
        }
        var iterator = chunks.makeAsyncIterator()
        #expect(try await iterator.next() == 2)
        writer.close()
        reader.close()
    }

    @Test("chunks are at most maxLength bytes")
    func chunksRespectMaxLength() async throws {
        let (readEnd, writeEnd) = try makePipe()
        let reader = FileDescriptorStream(fileDescriptor: readEnd, ownership: .owned)
        let writer = FileDescriptorStream(fileDescriptor: writeEnd, ownership: .owned)
        try await writer.write([Data("0123456789".utf8)])
        writer.close()

        var chunks: [Data] = []
        for try await chunk in reader.chunks(maxLength: 4) {
            chunks.append(chunk)
        }

        #expect(chunks.allSatisfy { $0.count <= 4 })
        #expect(chunks.reduce(Data(), +) == Data("0123456789".utf8))
        reader.close()
    }

    @Test("chunks throws a read error instead of ending as if at end of file")
    func chunksThrowReadError() async throws {
        let (readEnd, writeEnd) = try makePipe()
        defer {
            close(readEnd)
            close(writeEnd)
        }
        let stream = FileDescriptorStream(fileDescriptor: writeEnd, ownership: .borrowed)

        await #expect(throws: SystemError(call: "read", code: EBADF)) {
            for try await _ in stream.chunks() {}
        }
    }

    @Test("chunks of a stream closed by its owner end without an error")
    func chunksAfterCloseEndCleanly() async throws {
        let (readEnd, writeEnd) = try makePipe()
        defer { close(writeEnd) }
        let stream = FileDescriptorStream(fileDescriptor: readEnd, ownership: .owned)

        stream.close()

        var count = 0
        for try await _ in stream.chunks() {
            count += 1
        }
        #expect(count == 0)
    }

    @Test("a read the kernel refuses throws its errno")
    func readErrorThrows() async throws {
        let (readEnd, writeEnd) = try makePipe()
        defer {
            close(readEnd)
            close(writeEnd)
        }
        let stream = FileDescriptorStream(fileDescriptor: writeEnd, ownership: .borrowed)

        await #expect(throws: SystemError(call: "read", code: EBADF)) {
            try await stream.read(upTo: 1)
        }
    }

    @Test("closing an owned descriptor closes it")
    func closeClosesOwnedDescriptor() throws {
        let (readEnd, writeEnd) = try makePipe()
        defer { close(readEnd) }

        FileDescriptorStream(fileDescriptor: writeEnd, ownership: .owned).close()

        #expect(becomesReadable(readEnd))
        var byte: UInt8 = 0
        #expect(read(readEnd, &byte, 1) == 0)
    }

    @Test("an owned descriptor is closed when its stream is released")
    func releaseClosesOwnedDescriptor() throws {
        let (readEnd, writeEnd) = try makePipe()
        defer { close(readEnd) }

        _ = FileDescriptorStream(fileDescriptor: writeEnd, ownership: .owned)

        #expect(becomesReadable(readEnd))
    }

    @Test("closing a borrowed descriptor leaves it open")
    func closeLeavesBorrowedDescriptor() async throws {
        let (readEnd, writeEnd) = try makePipe()
        defer {
            close(readEnd)
            close(writeEnd)
        }
        let stream = FileDescriptorStream(fileDescriptor: writeEnd, ownership: .borrowed)

        stream.close()

        #expect(!isReadable(readEnd))
        var byte: UInt8 = 7
        #expect(write(writeEnd, &byte, 1) == 1)
        await #expect(throws: SystemError(call: "write", code: EBADF)) {
            try await stream.write([Data([1])])
        }
    }

    // A pipe isn't a socket, so close() can't end the read: the descriptor
    // must stay open, and its number unused, until that read is done.
    @Test("an owned descriptor stays open until the read in flight at close ends")
    func closeWaitsForReadInFlight() async throws {
        let (readEnd, writeEnd) = try makePipe()
        defer { close(writeEnd) }
        let stream = FileDescriptorStream(fileDescriptor: readEnd, ownership: .owned)
        let pending = Task { try await stream.read(upTo: 16) }
        try await waitForPendingOperation(on: stream)

        stream.close()

        #expect(fcntl(readEnd, F_GETFD) != -1)
        var byte: UInt8 = 7
        #expect(write(writeEnd, &byte, 1) == 1)
        #expect(try await pending.value == Data([7]))

        // The read's release closed the read end: the pipe has no reader.
        try await waitForNoReader(on: writeEnd)
    }
}

// Misuse that traps, each checked in a child process.
@Suite("File descriptor stream misuse", .timeLimit(.minutes(1)))
struct FileDescriptorStreamMisuseTests {
    @Test("reading zero bytes is a programming error")
    func readZeroBytesTraps() async {
        await #expect(processExitsWith: .failure) {
            let stream = FileDescriptorStream(fileDescriptor: STDIN_FILENO, ownership: .borrowed)
            _ = try? await stream.read(upTo: 0)
        }
    }

    @Test("chunks of zero bytes are a programming error")
    func zeroLengthChunksTrap() async {
        await #expect(processExitsWith: .failure) {
            let stream = FileDescriptorStream(fileDescriptor: STDIN_FILENO, ownership: .borrowed)
            _ = stream.chunks(maxLength: 0)
        }
    }

    // Closing a descriptor that is already closed means two owners: a bug
    // that debug builds stop at.
    #if DEBUG
        @Test("closing a descriptor someone else closed is caught")
        func closingClosedDescriptorAsserts() async {
            await #expect(processExitsWith: .failure) {
                var descriptors: [Int32] = [-1, -1]
                guard pipe(&descriptors) == 0 else {
                    return
                }

                let stream = FileDescriptorStream(
                    fileDescriptor: descriptors[1],
                    ownership: .owned
                )
                Darwin.close(descriptors[1])
                stream.close()
            }
        }
    #endif
}
