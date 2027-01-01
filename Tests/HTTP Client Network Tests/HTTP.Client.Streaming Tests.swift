#if Socket && canImport(Darwin)
    import Byte
    import HTTP
    import HTTP_Client
    import HTTP_Client_Foundation_Integration
    import HTTP_Client_Network
    import IETF_RFC_9110
    import Socket
    import Testing

    @Suite struct `HTTP.Client.Streaming Tests` {
        static var client: HTTP.Client { HTTP.Client(streaming: .foundation(timeout: .seconds(10))) }

        @Test func `a body larger than the stream's buffer is sent whole and in order`() async throws {
            let letters = ["a", "b", "c", "d", "e", "f", "g", "h"]
            let pieces = letters.map { Swift.String(repeating: $0, count: 32 * 1024) }
            let (records, record) = AsyncStream<Swift.String>.makeStream()
            try await HTTP.Client.Network.Upload.serve { connection in
                var received = ""
                await HTTP.Client.Network.Upload.read(&connection, into: &received, until: "\r\n0\r\n\r\n")
                record.yield(received)
                await connection.writer.send(HTTP.Client.Network.Upload.ok("ok"))
            } client: { port in
                let response = try await Self.client.stream(
                    uploading: HTTP.Client.Network.Upload.post(port: port, HTTP.Client.Body(chunks: pieces.map(HTTP.Client.Network.Upload.bytes)))
                )
                let (content, failure) = await HTTP.Client.Network.Integration.Local.read(response.content)
                #expect(HTTP.Client.Network.Integration.Local.text(content) == "ok")
                #expect(failure == nil)
                var requests = records.makeAsyncIterator()
                let received = try #require(await requests.next())
                let lines: [Swift.String] = received.split(separator: "\r\n" as Character).map { Swift.String($0) }
                let data: [Swift.String] = lines.filter { line in line.count > 8 && line.allSatisfy { letters.contains(Swift.String($0)) } }
                #expect(data.joined() == pieces.joined())
            }
        }

        @Test func `a producer that fails abandons the request with its error`() async throws {
            try await HTTP.Client.Network.Upload.serve { connection in
                var received = ""
                await HTTP.Client.Network.Upload.drain(&connection, into: &received)
            } client: { port in
                let body = HTTP.Client.Body {
                    var rest = ArraySlice([HTTP.Client.Network.Upload.bytes("part")])
                    return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                        guard let piece = rest.popFirst() else { throw .malformed }
                        return piece
                    }
                }
                await #expect(throws: HTTP.Client.Error.malformed) {
                    _ = try await Self.client.stream(uploading: HTTP.Client.Network.Upload.post(port: port, body))
                }
            }
        }

        @Test(.bug("https://github.com/rule-codes/Issues/issues/429"))
        func `an answer that is not read holds the server back`() async throws {
            let total = 64 * 1024 * 1024
            let sent = HTTP.Client.Network.Upload.Sent()
            try await HTTP.Client.Network.Upload.serve { connection in
                var received = ""
                await HTTP.Client.Network.Upload.read(&connection, into: &received, until: "\r\n\r\n")
                await connection.writer.send(Array("HTTP/1.1 200 OK\r\nContent-Length: \(total)\r\n\r\n".utf8))
                let block = Array(repeating: UInt8(ascii: "a"), count: 64 * 1024)
                for _ in 0..<(total / block.count) {
                    guard !Task.isCancelled else { return }
                    await connection.writer.send(block)
                    sent.add(block.count)
                }
            } client: { port in
                let response = try await Self.client.stream(HTTP.Client.Network.Integration.Local.get(port: port, path: "/"))
                var reader = try #require(response.content).makeAsyncIterator()
                #expect(try await reader.next() != nil)
                try await Task.sleep(for: .seconds(1))
                #expect(sent.count < total / 2)
            }
        }
    }
#endif
