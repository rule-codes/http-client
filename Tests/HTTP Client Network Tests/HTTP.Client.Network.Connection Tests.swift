#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import Clock_Concurrency
    import HTTP
    import HTTP_Client
    import IETF_RFC_9110
    import Socket
    import Testing

    @testable import HTTP_Client_Network

    private typealias Network = HTTP.Client.HTTP_Client_Network::Network

    private struct Ending: Clock.`Protocol` {
        struct Instant: InstantProtocol {
            let offset: Swift.Duration

            func advanced(by duration: Swift.Duration) -> Self { Self(offset: offset + duration) }

            func duration(to other: Self) -> Swift.Duration { other.offset - offset }

            static func < (lhs: Self, rhs: Self) -> Bool { lhs.offset < rhs.offset }
        }

        let now = Instant(offset: Swift.Duration(attoseconds: .max) - .seconds(1))
        let minimumResolution = Swift.Duration.zero

        func sleep(until deadline: Instant, tolerance: Swift.Duration?) async throws { throw CancellationError() }
    }

    @Suite(.timeLimit(.minutes(1))) struct `HTTP.Client.Network.Connection Tests` {
        typealias Local = HTTP.Client.HTTP_Client_Network_Tests::Network.Integration.Local

        typealias Upload = HTTP.Client.HTTP_Client_Network_Tests::Network.Upload

        private static func open(_ port: Int) async throws(HTTP.Client.Error) -> Network.Connection {
            let request = Local.get(port: port, path: "/")
            let endpoint = try Network.Endpoint(request.target)
            return try await Network.Connection.open(endpoint, sending: Network.outgoing(request, to: endpoint), answering: .get)
        }

        private static func read(_ connection: Network.Connection) async -> (bytes: [Byte]?, failure: HTTP.Client.Error?) {
            do throws(HTTP.Client.Error) { return (try await connection.next(), nil) } catch { return (nil, error) }
        }

        private static func failing(once gate: AsyncStream<Void>) -> Network.Upload {
            let body = HTTP.Client.Body {
                HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                    await Task { for await _ in gate { break } }.value
                    throw .malformed
                }
            }
            return Network.Upload(body: body, trailers: [], length: nil)
        }

        private static func wait(_ timeout: Duration) async throws(HTTP.Client.Error) -> Int {
            try await Network.within(timeout, clock: Ending()) { () async throws(HTTP.Client.Error) in 1 }
        }

        @Test func `a timeout may end at the last instant of its clock, and no later`() async throws {
            #expect(try await Self.wait(.seconds(1)) == 1)
            await #expect(processExitsWith: .failure) { _ = try await Self.wait(.seconds(1) + Swift.Duration(attoseconds: 1)) }
        }

        @Test func `after the end of its body a connection gives nothing more and sends nothing more`() async throws {
            try await Upload.serve { connection in
                var received = ""
                await Upload.read(&connection, into: &received, until: "\r\n\r\n")
                await connection.writer.send(Upload.ok("ok"))
                await Upload.drain(&connection, into: &received)
            } client: { port in
                let connection = try await Self.open(port)
                _ = try await connection.answered()
                #expect(try await connection.next() == Upload.bytes("ok"))
                #expect(try await connection.next() == nil)
                #expect(try await connection.next() == nil)
                #expect(await !connection.sent(Upload.bytes("more"), within: .seconds(10), clock: ContinuousClock()))
                await #expect(throws: HTTP.Client.Error.unreachable) { _ = try await connection.answered() }
            }
        }

        @Test func `of two readers one is interrupted at once, and closing interrupts the other`() async throws {
            try await Upload.serve { connection in
                var received = ""
                await Upload.read(&connection, into: &received, until: "\r\n\r\n")
                await connection.writer.send(Local.chunked([]))
                await Upload.drain(&connection, into: &received)
            } client: { port in
                let connection = try await Self.open(port)
                _ = try await connection.answered()
                await withTaskGroup(of: HTTP.Client.Error?.self) { group in
                    for _ in 0..<2 { group.addTask { await Self.read(connection).failure } }
                    #expect(await group.next() == .some(.interrupted))
                    await connection.close()
                    #expect(await group.next() == .some(.interrupted))
                }
            }
        }

        @Test func `a body that fails after the answer ended fails its last read, and every read after it`() async throws {
            let (gate, open) = AsyncStream<Void>.makeStream()
            try await Upload.serve { connection in
                var received = ""
                await Upload.read(&connection, into: &received, until: "\r\n\r\n")
                await connection.writer.send(Array("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n0\r\nX-Sum: 7\r\n\r\n".utf8))
                await Upload.drain(&connection, into: &received)
            } client: { port in
                let connection = try await Self.open(port)
                _ = await connection.send(Self.failing(once: gate), timeout: .seconds(10), clock: ContinuousClock())
                _ = try await connection.answered()
                let last = Task { await Self.read(connection).failure }
                while await connection.trailers.isEmpty {}
                open.yield()
                #expect(await last.value == .malformed)
                #expect(await Self.read(connection).failure == .malformed)
            }
        }

        @Test func `a body that fails after the connection closed leaves no failure`() async throws {
            let (gate, open) = AsyncStream<Void>.makeStream()
            try await Upload.serve { connection in
                var received = ""
                await Upload.drain(&connection, into: &received)
            } client: { port in
                let connection = try await Self.open(port)
                let ended = await connection.send(Self.failing(once: gate), timeout: .seconds(10), clock: ContinuousClock())
                await connection.close()
                open.yield()
                var abandoned = 0
                for await _ in ended { abandoned += 1 }
                #expect(abandoned == 1)
                #expect(await connection.failure == nil)
            }
        }

        @Test(arguments: ["not a status line\r\n\r\n", "HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nshort"])
        func `a connection whose answer breaks is closed`(answer: Swift.String) async throws {
            try await Upload.serve { connection in
                var received = ""
                await Upload.read(&connection, into: &received, until: "\r\n\r\n")
                await connection.writer.send(Array(answer.utf8))
            } client: { port in
                let connection = try await Self.open(port)
                await #expect(throws: HTTP.Client.Error.self) {
                    _ = try await connection.answered()
                    while try await connection.next() != nil {}
                }
                #expect(try await connection.next() == nil)
                #expect(await !connection.sent(Upload.bytes("more"), within: .seconds(10), clock: ContinuousClock()))
            }
        }

        @Test func `closing a connection cancels the body being sent and tells the server`() async throws {
            let (records, record) = AsyncStream<Swift.String>.makeStream()
            let (pieces, piece) = AsyncStream<[Byte]>.makeStream()
            defer { piece.finish() }
            try await Upload.serve { connection in
                var received = ""
                await Upload.drain(&connection, into: &received)
                record.yield(received)
            } client: { port in
                let connection = try await Self.open(port)
                let upload = Network.Upload(body: HTTP.Client.Body(pieces), trailers: [], length: nil)
                let ended = await connection.send(upload, timeout: .seconds(10), clock: ContinuousClock())
                await connection.close()
                for await _ in ended {}
                var requests = records.makeAsyncIterator()
                #expect(await requests.next()?.hasSuffix("\r\n\r\n") == true)
                await connection.close()
            }
        }

        @Test func `a body that fails tells the server by closing`() async throws {
            let (records, record) = AsyncStream<Swift.String>.makeStream()
            try await Upload.serve { connection in
                var received = ""
                await Upload.drain(&connection, into: &received)
                record.yield(received)
            } client: { port in
                let connection = try await Self.open(port)
                let body = HTTP.Client.Body { HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in throw .malformed } }
                _ = await connection.send(Network.Upload(body: body, trailers: [], length: nil), timeout: .seconds(10), clock: ContinuousClock())
                var requests = records.makeAsyncIterator()
                #expect(await requests.next()?.hasSuffix("\r\n\r\n") == true)
                #expect(await connection.failure == .malformed)
            }
        }

        @Test(arguments: [false, true])
        func `a body that the server does not take is left off when the connection closes or its time is up`(closing: Bool) async throws {
            let (gate, leave) = AsyncStream<Void>.makeStream()
            try await Upload.serve { connection in
                var received = ""
                await Upload.read(&connection, into: &received, until: "\r\n\r\n")
                for await _ in gate { break }
            } client: { port in
                let connection = try await Self.open(port)
                let (_, ask) = AsyncStream<Duration>.makeStream()
                let (due, expire) = AsyncStream<Void>.makeStream()
                let clock = Local.Deadline(asked: ask, due: due)
                let body = HTTP.Client.Body(chunks: [[Byte](repeating: Byte(bitPattern: 0x61), count: 64 * 1024 * 1024)])
                let ended = await connection.send(Network.Upload(body: body, trailers: [], length: nil), timeout: .seconds(10), clock: clock)
                while await connection.sent([], within: .seconds(10), clock: ContinuousClock()) {}
                if closing { await connection.close() } else { expire.yield() }
                for await _ in ended { #expect(Bool(false), "the body did not fail") }
                #expect(await connection.failure == nil)
                leave.yield()
            }
        }
    }
#endif
