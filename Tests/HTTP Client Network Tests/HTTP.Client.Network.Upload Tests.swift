#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import HTTP
    import HTTP_Client
    import HTTP_Client_Network
    import IETF_RFC_9110
    import Socket
    import Socket_Event
    import Synchronization
    import Standard_Library_Extensions_Test_Support
    import Testing

    extension HTTP.Client.Network {
        @Suite(.hang) struct Upload {
            typealias Local = HTTP.Client.Network.Integration.Local

            static func bytes(_ text: Swift.String) -> [Byte] { text.utf8.map { Byte(bitPattern: $0) } }

            static func post(
                port: Int,
                headers: IETF.RFC.`9110`.Message.Headers = [],
                _ body: HTTP.Client.Body
            ) -> IETF.RFC.`9110`.Message.Request<HTTP.Client.Body> {
                IETF.RFC.`9110`.Message.Request(
                    method: .post,
                    target: IETF.RFC.`9110`.Target(unchecked: "http://127.0.0.1:\(port)/"),
                    headers: headers,
                    content: body
                )
            }

            static var client: HTTP.Client { HTTP.Client.network(limit: 1024, timeout: .seconds(10)) }

            static func serve(
                _ script: @escaping @Sendable (inout Socket.Connection) async -> Void,
                client body: (Int) async throws -> Void
            ) async throws {
                let listener = try await Socket.Listener(on: .ipv4(.loopback(port: 0)), io: .events(on: .shared()))
                let port = try Local.port(of: listener)
                let server = Task {
                    do throws(Socket.Failure) {
                        let accepted = try await listener.accept()
                        var connection = accepted.connection
                        await script(&connection)
                        await connection.close()
                    } catch {}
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

            static func read(
                _ connection: inout Socket.Connection,
                into received: inout Swift.String,
                until marker: Swift.String
            ) async {
                while !received.contains(marker) {
                    let octets = await connection.reader.octets()
                    guard !octets.isEmpty else { return }
                    received += Swift.String(decoding: octets, as: UTF8.self)
                }
            }

            static func drain(_ connection: inout Socket.Connection, into received: inout Swift.String) async {
                await read(&connection, into: &received, until: "\u{0}never")
            }

            static func ok(_ text: Swift.String) -> [UInt8] {
                Array("HTTP/1.1 200 OK\r\nContent-Length: \(text.utf8.count)\r\n\r\n\(text)".utf8)
            }

            @Test func `the answer arrives while the body is still being sent`() async throws {
                let (pieces, piece) = AsyncStream<[Byte]>.makeStream()
                try await Self.serve { connection in
                    var received = ""
                    await Self.read(&connection, into: &received, until: "3\r\none\r\n")
                    await connection.writer.send(Local.chunked([]))
                    await connection.writer.send(Local.chunk(Array("first".utf8)))
                    await Self.read(&connection, into: &received, until: "0\r\n\r\n")
                    let framed = received.contains("transfer-encoding: chunked") || received.contains("Transfer-Encoding: chunked")
                    let whole = framed && received.hasSuffix("3\r\none\r\n3\r\ntwo\r\n0\r\n\r\n")
                    await connection.writer.send(Local.chunk(Array((whole ? "whole" : "wrong").utf8)))
                    await connection.writer.send(Local.chunk([]))
                } client: { port in
                    piece.yield(Self.bytes("one"))
                    let response = try await Self.client.stream(uploading: Self.post(port: port, HTTP.Client.Body(pieces)))
                    var reader = try #require(response.content).makeAsyncIterator()
                    #expect(try await reader.next().map(Local.text) == "first")
                    piece.yield(Self.bytes("two"))
                    piece.finish()
                    #expect(try await reader.next().map(Local.text) == "whole")
                    #expect(try await reader.next() == nil)
                }
            }

            @Test func `trailer fields known only after the body follow its last chunk, and the answer's are read`() async throws {
                let (records, record) = AsyncStream<Swift.String>.makeStream()
                try await Self.serve { connection in
                    var received = ""
                    await Self.read(&connection, into: &received, until: "X-Sum: 7\r\n\r\n")
                    record.yield(received)
                    await connection.writer.send(
                        Array("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nok\r\n0\r\nX-Answered: yes\r\n\r\n".utf8)
                    )
                } client: { port in
                    let body = HTTP.Client.Body {
                        var rest = ArraySlice([Self.bytes("abc")])
                        return HTTP.Client.Reader(
                            next: { () async throws(HTTP.Client.Error) -> [Byte]? in rest.popFirst() },
                            trailers: { [.init(name: .init(unchecked: "X-Sum"), value: .init(unchecked: "7"))] }
                        )
                    }
                    let response = try await Self.client.stream(uploading: Self.post(port: port, body))
                    var reader = try #require(response.content).makeAsyncIterator()
                    #expect(try await reader.next().map(Local.text) == "ok")
                    #expect(try await reader.next() == nil)
                    #expect(await reader.trailers().map(\.description) == ["X-Answered: yes"])
                    var requests = records.makeAsyncIterator()
                    #expect(await requests.next()?.hasSuffix("3\r\nabc\r\n0\r\nX-Sum: 7\r\n\r\n") == true)
                }
            }

            @Test func `an empty piece does not end the body`() async throws {
                try await Self.serve { connection in
                    var received = ""
                    await Self.read(&connection, into: &received, until: "0\r\n\r\n")
                    await connection.writer.send(Self.ok(received.hasSuffix("\r\n\r\n3\r\none\r\n3\r\ntwo\r\n0\r\n\r\n") ? "whole" : "wrong"))
                } client: { port in
                    let body = HTTP.Client.Body(chunks: ["one", "", "two"].map(Self.bytes))
                    let response = try await Self.client.stream(uploading: Self.post(port: port, body))
                    #expect(Local.text(await Local.read(response.content).bytes) == "whole")
                }
            }

            @Test func `an upload without a body is sent as a request without one`() async throws {
                try await Self.serve { connection in
                    var received = ""
                    await Self.read(&connection, into: &received, until: "\r\n\r\n")
                    await connection.writer.send(Self.ok(received.lowercased().contains("transfer-encoding") ? "framed" : "none"))
                } client: { port in
                    var request = Self.post(port: port, HTTP.Client.Body(chunks: []))
                    request.content = nil
                    let response = try await Self.client.stream(uploading: request)
                    #expect(Local.text(await Local.read(response.content).bytes) == "none")
                }
            }

            @Test func `a body with a stated length is sent as it is`() async throws {
                try await Self.serve { connection in
                    var received = ""
                    await Self.read(&connection, into: &received, until: "onetwo")
                    let plain = received.hasSuffix("\r\n\r\nonetwo")
                    await connection.writer.send(Self.ok(plain ? "plain" : "framed"))
                } client: { port in
                    let response = try await Self.client.stream(
                        uploading: Self.post(
                            port: port,
                            headers: [.init(name: .contentLength, value: .init(unchecked: "6"))],
                            HTTP.Client.Body(chunks: [Self.bytes("one"), Self.bytes("two")])
                        )
                    )
                    let (content, failure) = await Local.read(response.content)
                    #expect(Local.text(content) == "plain")
                    #expect(failure == nil)
                }
            }

            @Test(arguments: ["2", "9"])
            func `a body that does not hold its stated length is malformed`(length: Swift.String) async throws {
                try await Self.serve { connection in
                    var received = ""
                    await Self.drain(&connection, into: &received)
                } client: { port in
                    let request = Self.post(
                        port: port,
                        headers: [.init(name: .contentLength, value: .init(unchecked: length))],
                        HTTP.Client.Body(chunks: [Self.bytes("three")])
                    )
                    await #expect(throws: HTTP.Client.Error.malformed) {
                        _ = try await Self.client.stream(uploading: request)
                    }
                }
            }

            @Test func `a producer that fails abandons the request with its error, and no last chunk is sent`() async throws {
                let (records, record) = AsyncStream<Swift.String>.makeStream()
                try await Self.serve { connection in
                    var received = ""
                    await Self.drain(&connection, into: &received)
                    record.yield(received)
                } client: { port in
                    let body = HTTP.Client.Body {
                        var rest = ArraySlice([Self.bytes("part")])
                        return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                            guard let piece = rest.popFirst() else { throw .interrupted }
                            return piece
                        }
                    }
                    await #expect(throws: HTTP.Client.Error.interrupted) {
                        _ = try await Self.client.stream(uploading: Self.post(port: port, body))
                    }
                    var requests = records.makeAsyncIterator()
                    let received = try #require(await requests.next())
                    #expect(received.hasSuffix("4\r\npart\r\n"))
                }
            }

            @Test func `cancelling the caller does not finish the body`() async throws {
                let (records, record) = AsyncStream<Swift.String>.makeStream()
                let (arrived, arrive) = AsyncStream<Void>.makeStream()
                let (pieces, piece) = AsyncStream<[Byte]>.makeStream()
                try await Self.serve { connection in
                    var received = ""
                    await Self.read(&connection, into: &received, until: "4\r\npart\r\n")
                    arrive.yield()
                    await Self.drain(&connection, into: &received)
                    record.yield(received)
                } client: { port in
                    piece.yield(Self.bytes("part"))
                    let sending = Task { () async -> HTTP.Client.Error? in
                        do throws(HTTP.Client.Error) {
                            _ = try await Self.client.stream(uploading: Self.post(port: port, HTTP.Client.Body(pieces)))
                            return nil
                        } catch {
                            return error
                        }
                    }
                    for await _ in arrived { break }
                    sending.cancel()
                    #expect(await sending.value == .unreachable)
                    var requests = records.makeAsyncIterator()
                    let received = try #require(await requests.next())
                    #expect(received.hasSuffix("4\r\npart\r\n"))
                }
            }

            @Test func `a server that refuses early gets its answer through although the body never ends`() async throws {
                try await Self.serve { connection in
                    var received = ""
                    await Self.read(&connection, into: &received, until: "\r\n\r\n")
                    await connection.writer.send(Array("HTTP/1.1 413 Content Too Large\r\nContent-Length: 2\r\n\r\nno".utf8))
                    await Self.drain(&connection, into: &received)
                } client: { port in
                    let endless = HTTP.Client.Body {
                        HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                            Array(repeating: Byte(bitPattern: 0x61), count: 16 * 1024)
                        }
                    }
                    let response = try await Self.client.stream(uploading: Self.post(port: port, endless))
                    #expect(response.status.code == 413)
                    let (content, failure) = await Local.read(response.content)
                    #expect(Local.text(content) == "no")
                    #expect(failure == nil)
                }
            }

            @Test func `a reader cancelled as the answer ends does not wait for the body being sent`() async throws {
                let (pieces, piece) = AsyncStream<[Byte]>.makeStream()
                defer { piece.finish() }
                try await Self.serve { connection in
                    var received = ""
                    await Self.read(&connection, into: &received, until: "\r\n\r\n")
                    await connection.writer.send(Self.ok("ok"))
                    await Self.drain(&connection, into: &received)
                } client: { port in
                    let response = try await Self.client.stream(uploading: Self.post(port: port, HTTP.Client.Body(pieces)))
                    let content = try #require(response.content)
                    let (first, read) = AsyncStream<Void>.makeStream()
                    let (held, hold) = AsyncStream<Void>.makeStream()
                    defer { hold.finish() }
                    let reading = Task { () async -> HTTP.Client.Error? in
                        do throws(HTTP.Client.Error) {
                            var reader = content.makeAsyncIterator()
                            _ = try await reader.next()
                            read.yield()
                            for await _ in held {}
                            _ = try await reader.next()
                            return nil
                        } catch {
                            return error
                        }
                    }
                    for await _ in first { break }
                    reading.cancel()
                    #expect(await reading.value == .interrupted)
                }
            }

            @Test(.bug("https://github.com/rule-codes/Issues/issues/429"))
            func `an answer that is not read holds the server back`() async throws {
                let total = 64 * 1024 * 1024
                let sent = Sent()
                try await Self.serve { connection in
                    var received = ""
                    await Self.read(&connection, into: &received, until: "\r\n\r\n")
                    await connection.writer.send(Array("HTTP/1.1 200 OK\r\nContent-Length: \(total)\r\n\r\n".utf8))
                    let block = Array(repeating: UInt8(ascii: "a"), count: 64 * 1024)
                    for _ in 0..<(total / block.count) {
                        guard !Task.isCancelled else { return }
                        await connection.writer.send(block)
                        sent.add(block.count)
                    }
                } client: { port in
                    let response = try await HTTP.Client.Streaming.network(timeout: .seconds(10))
                        .send(Local.get(port: port, path: "/"))
                    var reader = try #require(response.content).makeAsyncIterator()
                    #expect(try await reader.next() != nil)
                    try await Task.sleep(for: .seconds(1))
                    #expect(sent.count < total / 2)
                }
            }

            final class Sent: Sendable {
                // SAFETY: a lock, because the server task counts and the test reads; each access is one addition or read.
                let total = Mutex(0)

                func add(_ count: Int) { total.withLock { $0 += count } }

                var count: Int { total.withLock { $0 } }
            }
        }
    }
#endif
