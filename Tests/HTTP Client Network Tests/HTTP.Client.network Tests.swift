#if (AsyncHTTPClient || Socket) && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import Cardinal
    import HTTP
    import HTTP_Client
    import HTTP_Client_Network
    import IO
    import IP_Address
    import IETF_RFC_9110
    import Kernel
    import Socket_Event
    import Span
    import Testing

    extension HTTP.Client {
        @Suite struct Network {}
    }

    extension HTTP.Client.Network {
        @Suite(.timeLimit(.minutes(1))) struct Integration {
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

            @Test(.timeLimit(.minutes(1)))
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

                static let quiet: Void = {
                    do throws(Kernel.Signal.Error) {
                        unsafe _ = try Kernel.Signal.Action.set(signal: .pipe, unsafe .init(handler: .ignore))
                    } catch {
                        Issue.record(error)
                    }
                }()

                static func unused() async throws -> Int {
                    let listener = try await Socket.TCP.Listener.bound(
                        to: Kernel.Socket.Address.IPv4.loopback(port: 0),
                        io: IO<Socket.Capabilities>.events()
                    )
                    return Int(try await listener.port())
                }

                static func serve(
                    _ body: (Int) async throws -> Void,
                    closed: @escaping @Sendable () -> Void = {},
                    received: @escaping @Sendable ([UInt8]) -> Void = { _ in }
                ) async throws {
                    Local.quiet
                    let listener = try await Socket.TCP.Listener.bound(
                        to: Kernel.Socket.Address.IPv4.loopback(port: 0),
                        io: IO<Socket.Capabilities>.events()
                    )
                    let port = Int(try await listener.port())
                    let server = Task {
                        while true {
                            let connection: Socket.TCP.Connection
                            do throws(Socket.Error) {
                                connection = try await listener.accept()
                            } catch {
                                return
                            }
                            await answer(connection, received: received)
                            closed()
                        }
                    }
                    // swift-linter:disable:next do throws for typed catch
                    // REASON: `body` throws untyped errors.
                    do {
                        try await body(port)
                    } catch {
                        server.cancel()
                        await server.value
                        throw error
                    }
                    server.cancel()
                    await server.value
                }

                static func answer(_ connection: consuming Socket.TCP.Connection, received: ([UInt8]) -> Void) async {
                    var request: [UInt8] = []
                    while request.suffix(4) != Array("\r\n\r\n".utf8)[...] {
                        let bytes = await connection.bytes()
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
                        await connection.send(Array("HTTP/1.1 302 Found\r\nLocation: /target\r\nContent-Length: 5\r\n\r\nmoved".utf8))

                    case "/large":
                        await connection.send(Array("HTTP/1.1 200 OK\r\nContent-Length: \(Local.large)\r\n\r\n".utf8))
                        for _ in 0..<(Local.large / 1024) {
                            await connection.send(Array(repeating: UInt8(ascii: "a"), count: 1024))
                        }

                    case "/stream":
                        await connection.send(chunked(["Content-Type: text/event-stream"]))
                        for event in ["data: one\n\n", "data: two\n\n", "data: three\n\n"] {
                            await connection.send(chunk(Array(event.utf8)))
                        }
                        await connection.send(chunk([]))

                    case "/counted":
                        await connection.send(chunked([]))
                        for start in stride(from: 0, to: Local.large, by: 1000) {
                            await connection.send(chunk((start..<min(start + 1000, Local.large)).map { UInt8($0 % 251) }))
                        }
                        await connection.send(chunk([]))

                    case "/endless":
                        await connection.send(chunked([]))
                        await connection.send(chunk(Array("first".utf8)))

                    case "/broken":
                        await connection.send(Array("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n0123456789".utf8))
                        await connection.close()
                        return

                    default:
                        await connection.send(Array("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n".utf8))
                    }
                    while !(await connection.bytes()).isEmpty {}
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

#if (AsyncHTTPClient || Socket) && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    extension Socket.TCP.Connection {
        borrowing func bytes() async -> [UInt8] {
            let buffer = UnsafeMutableBufferPointer<Byte>.allocate(capacity: 64 * 1024)
            defer { unsafe buffer.deallocate() }
            var output = unsafe Span<Byte>.Output(buffer: buffer, initializedCount: 0)
            let count: Int
            do throws(Socket.Error) {
                count = Int(bitPattern: try await read(into: &output))
            } catch {
                count = 0
            }
            _ = consume output
            return unsafe buffer[..<count].map(\.bitPattern)
        }

        borrowing func send(_ octets: [UInt8]) async {
            let bytes = octets.map(Byte.init(bitPattern:))
            var offset = 0
            while offset < bytes.count {
                let rest = Array(bytes[offset...])
                do throws(Socket.Error) {
                    offset += Int(bitPattern: try await write(from: rest.span))
                } catch {
                    return
                }
            }
        }
    }
#endif
