#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import Cardinal
    import Clock_Concurrency
    import HTTP
    import HTTP_Client
    import HTTP_Client_Network
    import IP_Address
    import IETF_RFC_3986
    import IETF_RFC_9110
    import Socket
    import Socket_Event
    import Standard_Library_Extensions_Test_Support
    import Testing

    extension HTTP.Client {
        @Suite struct Network {}
    }

    extension HTTP.Client.Network {
        @Suite(.hang) struct Integration {
            @Test func `an address of an unknown version is an unsupported mechanism`() async throws {
                let address = try IETF.RFC.`3986`.URI("http://[v1.fe80::a+en1]/")
                await #expect(throws: HTTP.Client.Error.unsupportedAddressMechanism(versionFlag: "1")) {
                    try await HTTP.Client.network(limit: 1024, timeout: .seconds(10))
                        .send(IETF.RFC.`9110`.Message.Request(method: .get, target: .resource(address)))
                }
            }

            @Test func `a redirect is not followed: the 3xx answer comes back as it is`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.network(limit: 1024, timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/redirect"))
                    #expect(response.status.code == 302)
                    #expect(
                        response.headers.contains { "\($0.name)".lowercased() == "location" && "\($0.value)" == "/target" }
                    )
                    #expect(response.content.map(Local.text) == "moved")
                }
            }

            @Test func `a request pinned to an address reaches it, with its made-up host name in the Host header`() async throws {
                let (records, record) = AsyncStream<[UInt8]>.makeStream()
                try await Local.serve(
                    { port in
                        let response = try await HTTP.Client.network(
                            at: .v4(IETF.RFC.`791`.IPv4.Address(rawValue: 0x7F00_0001)),
                            limit: 1024,
                            timeout: .seconds(10)
                        )
                        .send(
                            IETF.RFC.`9110`.Message.Request(
                                method: .get,
                                target: IETF.RFC.`9110`.Target(unchecked: "http://pinned.invalid:\(port)/redirect")
                            )
                        )
                        #expect(response.status.code == 302)
                        var head = ""
                        for await bytes in records {
                            head = Swift.String(decoding: bytes, as: UTF8.self).lowercased()
                            break
                        }
                        #expect(head.contains("\r\nhost: pinned.invalid:\(port)\r\n"))
                    },
                    received: { record.yield($0) }
                )
            }

            @Test func `a request body reaches the server`() async throws {
                let (records, record) = AsyncStream<[UInt8]>.makeStream()
                try await Local.serve(
                    { port in
                        _ = try await HTTP.Client.network(limit: 1024, timeout: .seconds(10))
                            .send(
                                IETF.RFC.`9110`.Message.Request(
                                    method: .post,
                                    target: IETF.RFC.`9110`.Target(unchecked: "http://127.0.0.1:\(port)/redirect"),
                                    content: "sent-body".utf8.map { Byte(bitPattern: $0) }
                                )
                            )
                        var received = ""
                        for await bytes in records {
                            received = Swift.String(decoding: bytes, as: UTF8.self)
                            break
                        }
                        #expect(received.hasSuffix("sent-body"))
                    },
                    received: { record.yield($0) }
                )
            }

            @Test func `a body longer than the limit is cut to limit + 1 bytes`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.network(limit: 100, timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/large"))
                    #expect(response.status.code == 200)
                    #expect(response.content?.count == 101)
                    #expect(response.content.map(Local.text) == Swift.String(repeating: "a", count: 101))
                }
            }

            @Test func `a body of exactly the limit comes back whole`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.network(limit: Cardinal(UInt(Local.large)), timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/large"))
                    #expect(response.status.code == 200)
                    #expect(response.content?.count == Local.large)
                }
            }

            @Test func `a streamed answer: status and headers, then the chunks in order and whole`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/stream"))
                    #expect(response.status.code == 200)
                    #expect(
                        response.headers.contains {
                            "\($0.name)".lowercased() == "content-type" && "\($0.value)" == "text/event-stream"
                        }
                    )
                    let (bytes, failure) = await Local.read(response.content)
                    #expect(Local.text(bytes) == "data: one\n\ndata: two\n\ndata: three\n\n")
                    #expect(failure == nil)
                }
            }

            @Test func `a long streamed body arrives whole, in more than one chunk`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/counted"))
                    var chunks = 0
                    let (bytes, failure) = await Local.read(response.content) { chunks += 1 }
                    #expect(failure == nil)
                    #expect(chunks > 1)
                    #expect(bytes.count == Local.large)
                    #expect(bytes.enumerated().allSatisfy { $0.element.bitPattern == UInt8($0.offset % 251) })
                }
            }

            @Test
            func `the answer comes before the body ends, and cancelling the reading task closes the connection`()
                async throws
            {
                let (arrived, first) = AsyncStream<Void>.makeStream()
                let (closed, close) = AsyncStream<Void>.makeStream()
                try await Local.serve(
                    { port in
                        let reader = Task { () async -> (bytes: [Byte], failure: HTTP.Client.Error?) in
                            do throws(HTTP.Client.Error) {
                                let response = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                                    .send(Local.get(port: port, path: "/endless"))
                                return await Local.read(response.content) { first.yield() }
                            } catch {
                                return ([], error)
                            }
                        }
                        for await _ in arrived { break }
                        reader.cancel()
                        let (bytes, failure) = await reader.value
                        #expect(Local.text(bytes) == "first")
                        #expect(failure == .interrupted)
                        for await _ in closed { break }
                    },
                    closed: { close.yield() }
                )
            }

            @Test func `a connection that closes in the middle of the body fails the reader with interrupted`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/broken"))
                    #expect(response.status.code == 200)
                    let (bytes, failure) = await Local.read(response.content)
                    #expect("0123456789".hasPrefix(Local.text(bytes)))
                    #expect(failure == .interrupted)
                }
            }

            @Test(arguments: ["http:///x", "http://127.0.0.1:65536/"])
            func `a URI with an empty host or an unheld port is refused`(address: Swift.String) async {
                await #expect(throws: HTTP.Client.Error.malformed) {
                    _ = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                        .send(.init(method: .get, target: IETF.RFC.`9110`.Target(unchecked: address)))
                }
            }

            @Test func `a streaming request to a port nobody listens on is unreachable`() async throws {
                let port = try await Local.unused()
                await #expect(throws: HTTP.Client.Error.unreachable) {
                    _ = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/stream"))
                }
            }

            @Test func `an https request starts a TLS handshake, and a server that does not complete it leaves it unreachable`()
                async throws
            {
                let (records, record) = AsyncStream<[UInt8]>.makeStream()
                try await Local.serve(
                    { port in
                        await #expect(throws: HTTP.Client.Error.unreachable) {
                            _ = try await HTTP.Client.network(limit: 1024, timeout: .seconds(10))
                                .send(Local.get(port: port, path: "/", scheme: "https"))
                        }
                        var first: [UInt8]?
                        for await bytes in records {
                            first = bytes
                            break
                        }
                        #expect(first?.first == 22)
                    },
                    received: { record.yield($0) }
                )
            }

            @Test func `a server that never answers leaves the whole answer unreachable once the deadline passes`()
                async throws
            {
                try await Local.stall(timeout: .seconds(10)) { request, clock throws(HTTP.Client.Error) in
                    _ = try await HTTP.Client.network(limit: 1024, timeout: .seconds(10), clock: clock).send(request)
                }
            }

            @Test func `a server that never answers leaves a streamed answer unreachable once the deadline passes`()
                async throws
            {
                try await Local.stall(timeout: .seconds(10)) { request, clock throws(HTTP.Client.Error) in
                    _ = try await HTTP.Client.Streaming.network(timeout: .seconds(10), clock: clock).send(request)
                }
            }

            @Test func `an answer that breaks off is unreachable where the whole answer is asked for`() async throws {
                try await Local.serve { port in
                    await #expect(throws: HTTP.Client.Error.unreachable) {
                        _ = try await HTTP.Client.network(limit: 1024, timeout: .seconds(10)).send(Local.get(port: port, path: "/broken"))
                    }
                }
            }

            @Test func `a secure address whose host is no domain name is malformed`() async throws {
                try await Local.serve { port in
                    let address = IETF.RFC.`9110`.Target(unchecked: "https://a_b.example:\(port)/")
                    await #expect(throws: HTTP.Client.Error.malformed) {
                        _ = try await HTTP.Client.network(at: .v4(.loopback), limit: 1024, timeout: .seconds(10)).send(.init(method: .get, target: address))
                    }
                }
            }

            @Test func `the largest limit and the longest timeout hold for a whole answer`() async throws {
                try await Local.serve { port in
                    let response = try await HTTP.Client.network(limit: Cardinal(UInt.max), timeout: .seconds(Int64.max))
                        .send(Local.get(port: port, path: "/redirect"))
                    #expect(response.content.map(Local.text) == "moved")
                }
            }

            enum Local {
                static let large = 64 * 1024

                static func text(_ bytes: [Byte]) -> Swift.String {
                    Swift.String(decoding: bytes.map(\.bitPattern), as: UTF8.self)
                }

                static func get(
                    port: Int,
                    path: Swift.String,
                    scheme: Swift.String = "http"
                ) -> IETF.RFC.`9110`.Message.Request<[Byte]> {
                    IETF.RFC.`9110`.Message.Request(
                        method: .get,
                        target: IETF.RFC.`9110`.Target(unchecked: "\(scheme)://127.0.0.1:\(port)\(path)")
                    )
                }

                static func read(
                    _ body: HTTP.Client.Body?,
                    each: () -> Void = {}
                ) async -> (bytes: [Byte], failure: HTTP.Client.Error?) {
                    var bytes: [Byte] = []
                    guard let body else { return (bytes, nil) }
                    do throws(HTTP.Client.Error) {
                        for try await chunk in body {
                            bytes.append(contentsOf: chunk)
                            each()
                        }
                        return (bytes, nil)
                    } catch {
                        return (bytes, error)
                    }
                }

                static func port(of listener: borrowing Socket.Listener) throws(Socket.Failure) -> Int {
                    guard case .ipv4(let address) = try listener.address else { throw .right(.notConnected) }
                    return Int(address.port.rawValue)
                }

                static func unused() async throws(Socket.Failure) -> Int {
                    let listener = try await Socket.Listener(on: .ipv4(.loopback(port: 0)), io: .events(on: .shared()))
                    let port = try port(of: listener)
                    await listener.close()
                    return port
                }

                struct Deadline: Clock.`Protocol` {
                    let asked: AsyncStream<Duration>.Continuation
                    let due: AsyncStream<Void>
                    let now = Clock.Test().now
                    let minimumResolution = Duration.zero

                    func sleep(until deadline: Clock.Test.Instant, tolerance: Duration?) async throws {
                        asked.yield(now.duration(to: deadline))
                        for await _ in due { return }
                        throw CancellationError()
                    }
                }

                static func stall(
                    timeout: Duration,
                    send: @escaping @Sendable (IETF.RFC.`9110`.Message.Request<[Byte]>, Deadline) async throws(HTTP.Client.Error) -> Void
                ) async throws {
                    let (records, record) = AsyncStream<[UInt8]>.makeStream()
                    let (closed, close) = AsyncStream<Void>.makeStream()
                    let (asked, ask) = AsyncStream<Duration>.makeStream()
                    let (due, expire) = AsyncStream<Void>.makeStream()
                    let clock = Deadline(asked: ask, due: due)
                    try await serve(
                        { port in
                            let request = get(port: port, path: "/silent")
                            let sending = Task { () async -> HTTP.Client.Error? in
                                do throws(HTTP.Client.Error) {
                                    try await send(request, clock)
                                    return nil
                                } catch {
                                    return error
                                }
                            }
                            defer { sending.cancel() }
                            var waits = asked.makeAsyncIterator()
                            #expect(try #require(await waits.next()) == timeout)
                            var requests = records.makeAsyncIterator()
                            _ = try #require(await requests.next())
                            expire.yield()
                            #expect(await sending.value == .unreachable)
                            for await _ in closed { break }
                        },
                        closed: { close.yield() },
                        received: { record.yield($0) }
                    )
                }

                static func serve(
                    _ body: (Int) async throws -> Void,
                    closed: @escaping @Sendable () -> Void = {},
                    received: @escaping @Sendable ([UInt8]) -> Void = { _ in }
                ) async throws {
                    let listener = try await Socket.Listener(on: .ipv4(.loopback(port: 0)), io: .events(on: .shared()))
                    let port = try port(of: listener)
                    let server = Task {
                        while true {
                            let connection: Socket.Connection
                            do throws(Socket.Failure) {
                                let accepted = try await listener.accept()
                                connection = accepted.connection
                            } catch {
                                return
                            }
                            await answer(connection, received: received)
                            closed()
                        }
                    }
                    do throws(any Swift.Error) {
                        try await body(port)
                    } catch {
                        server.cancel()
                        await server.value
                        throw error
                    }
                    server.cancel()
                    await server.value
                }

                static func complete(_ request: [UInt8]) -> Bool {
                    guard let end = request.firstRange(of: Array("\r\n\r\n".utf8)) else { return false }
                    let head = Swift.String(decoding: request[..<end.lowerBound], as: UTF8.self).lowercased()
                    let declared = head.split(separator: "\r\n").first { $0.hasPrefix("content-length:") }
                    let length = declared.flatMap { Swift.Int($0.dropFirst("content-length:".count).drop { $0 == " " }) } ?? 0
                    return request.count - end.upperBound >= length
                }

                static func answer(_ connection: consuming Socket.Connection, received: ([UInt8]) -> Void) async {
                    var connection = connection
                    var request: [UInt8] = []
                    while !complete(request) {
                        let bytes = await connection.reader.octets()
                        guard !bytes.isEmpty else { break }
                        request += bytes
                        if request.first == 22 { break }
                    }
                    received(request)
                    guard request.first != 22 else {
                        await connection.close()
                        return
                    }
                    let path = Swift.String(decoding: request.split(separator: UInt8(ascii: " ")).dropFirst().first ?? [], as: UTF8.self)
                    switch path {
                    case "/redirect":
                        await connection.writer.send(Array("HTTP/1.1 302 Found\r\nLocation: /target\r\nContent-Length: 5\r\n\r\nmoved".utf8))

                    case "/large":
                        await connection.writer.send(Array("HTTP/1.1 200 OK\r\nContent-Length: \(Local.large)\r\n\r\n".utf8))
                        for _ in 0..<(Local.large / 1024) {
                            await connection.writer.send(Array(repeating: UInt8(ascii: "a"), count: 1024))
                        }

                    case "/stream":
                        await connection.writer.send(chunked(["Content-Type: text/event-stream"]))
                        for event in ["data: one\n\n", "data: two\n\n", "data: three\n\n"] {
                            await connection.writer.send(chunk(Array(event.utf8)))
                        }
                        await connection.writer.send(chunk([]))

                    case "/counted":
                        await connection.writer.send(chunked([]))
                        for start in stride(from: 0, to: Local.large, by: 1000) {
                            await connection.writer.send(chunk((start..<min(start + 1000, Local.large)).map { UInt8($0 % 251) }))
                        }
                        await connection.writer.send(chunk([]))

                    case "/endless":
                        await connection.writer.send(chunked([]))
                        await connection.writer.send(chunk(Array("first".utf8)))

                    case "/silent":
                        break

                    case "/broken":
                        await connection.writer.send(Array("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n0123456789".utf8))
                        await connection.close()
                        return

                    default:
                        await connection.writer.send(Array("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n".utf8))
                    }
                    while !(await connection.reader.octets()).isEmpty {}
                    await connection.close()
                }

                static func chunked(_ fields: [Swift.String]) -> [UInt8] {
                    Array(("HTTP/1.1 200 OK\r\n" + (fields + ["Transfer-Encoding: chunked"]).map { $0 + "\r\n" }.joined() + "\r\n").utf8)
                }

                static func chunk(_ bytes: [UInt8]) -> [UInt8] {
                    Array("\(Swift.String(bytes.count, radix: 16))\r\n".utf8) + bytes + Array("\r\n".utf8)
                }
            }
        }
    }
#endif

#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    extension Socket.Reader {
        mutating func octets() async -> [UInt8] {
            let buffer = UnsafeMutableBufferPointer<Byte>.allocate(capacity: 64 * 1024)
            defer { unsafe buffer.deallocate() }
            var output = unsafe OutputSpan(buffer: buffer, initializedCount: 0)
            do throws(Socket.Failure) { _ = try await read(into: &output) } catch {}
            let count = unsafe output.finalize(for: buffer)
            return unsafe buffer[..<count].map(\.bitPattern)
        }
    }

    extension Socket.Writer {
        mutating func send(_ octets: [UInt8]) async {
            let bytes = octets.map(Byte.init(bitPattern:))
            do throws(Socket.Failure) { try await write(bytes.span) } catch {}
        }
    }
#endif
