#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import HTTP
    import HTTP_Client
    import IETF_RFC_9110
    import IETF_RFC_9112
    import Stream
    import TLS
    import Testing

    @testable import HTTP_Client_Network

    private typealias Answer = HTTP.Client.HTTP_Client_Network::Network.Answer

    @Suite struct `HTTP.Client.Network.Answer Tests` {
        @Test func `a body until close that ends without close_notify is interrupted`() async throws {
            var answer = Answer(Script(Self.untilClose, cut: true), answering: .get)
            _ = try await answer.head()
            let (bytes, failure) = await Self.body(&answer)
            #expect(bytes == Self.bytes("half a bo"))
            #expect(failure == .interrupted)
        }

        @Test func `a body until close that ends cleanly comes back whole`() async throws {
            var answer = Answer(Script(Self.untilClose, cut: false), answering: .get)
            _ = try await answer.head()
            let (bytes, failure) = await Self.body(&answer)
            #expect(bytes == Self.bytes("half a bo"))
            #expect(failure == nil)
        }

        @Test func `a 100 answer is skipped and the final answer comes back`() async throws {
            var answer = Answer(
                Script(["HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"], cut: false),
                answering: .post
            )
            let head = try await answer.head()
            #expect(head.line.status.code == 200)
            let (bytes, failure) = await Self.body(&answer)
            #expect(bytes == Self.bytes("ok"))
            #expect(failure == nil)
        }

        @Test func `a 101 answer comes back with an empty body`() async throws {
            var answer = Answer(
                Script(["HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\nframes"], cut: false),
                answering: .get
            )
            let head = try await answer.head()
            #expect(head.line.status.code == 101)
            let (bytes, failure) = await Self.body(&answer)
            #expect(bytes.isEmpty)
            #expect(failure == nil)
        }

        @Test func `after a 2xx answer to CONNECT the body is every byte until close`() async throws {
            var answer = Answer(
                Script(["HTTP/1.1 200 OK\r\n\r\nfirst ", "second"], cut: false),
                answering: .connect
            )
            _ = try await answer.head()
            let (bytes, failure) = await Self.body(&answer)
            #expect(bytes == Self.bytes("first second"))
            #expect(failure == nil)
        }

        @Test(arguments: [
            "", "HTTP/1.1 200 OK\r\nContent-", "not a status line\r\n\r\n",
            "HTTP/1.1 200 OK\r\nLong: " + Swift.String(repeating: "a", count: 80_000) + "\r\n\r\n",
        ])
        func `every failure before the head is unreachable`(_ received: Swift.String) async {
            var answer = Answer(Script([received], cut: false), answering: .get)
            await #expect(throws: HTTP.Client.Error.unreachable) { _ = try await answer.head() }
        }

        @Test func `a malformed chunk size is interrupted, never malformed`() async throws {
            var answer = Answer(
                Script(["HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n"], cut: false),
                answering: .get
            )
            _ = try await answer.head()
            let (bytes, failure) = await Self.body(&answer)
            #expect(bytes.isEmpty)
            #expect(failure == .interrupted)
        }

        @Test(arguments: [("HTTP/1.1 200 OK\r\n\r\n", IETF.RFC.`9110`.Method.connect), ("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\n", .get)])
        func `a connection that left HTTP has no second head and no body`(_ received: Swift.String, _ method: IETF.RFC.`9110`.Method) async throws {
            var answer = Answer(Script([received], cut: false), answering: method)
            _ = try await answer.head()
            await #expect(throws: HTTP.Client.Error.unreachable) { _ = try await answer.head() }
            let (bytes, failure) = await Self.body(&answer)
            #expect(bytes.isEmpty)
            #expect(failure == nil)
        }

        @Test func `a tunnel that breaks is interrupted`() async throws {
            var answer = Answer(Script(["HTTP/1.1 200 OK\r\n\r\n", "first"], cut: true), answering: .connect)
            _ = try await answer.head()
            let (bytes, failure) = await Self.body(&answer)
            #expect(bytes == Self.bytes("first"))
            #expect(failure == .interrupted)
        }

        @Test func `reading past the end of a whole body is interrupted`() async throws {
            var answer = Answer(Script(["HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"], cut: false), answering: .get)
            _ = try await answer.head()
            #expect(await Self.body(&answer) == (Self.bytes("ok"), nil))
            #expect(await Self.body(&answer) == ([], .interrupted))
        }

        static let untilClose = ["HTTP/1.1 200 OK\r\n\r\nhalf ", "a bo"]

        static func bytes(_ text: Swift.String) -> [Byte] {
            text.utf8.map { Byte(bitPattern: $0) }
        }

        fileprivate static func body(
            _ answer: inout Answer<Script>
        ) async -> (bytes: [Byte], failure: HTTP.Client.Error?) {
            var bytes: [Byte] = []
            do throws(HTTP.Client.Error) {
                var trailers = IETF.RFC.`9110`.Message.Trailers()
                while let chunk = try await answer.next(trailers: &trailers) { bytes.append(contentsOf: chunk) }
                return (bytes, nil)
            } catch {
                return (bytes, error)
            }
        }

        struct Script: Stream.Reader {
            var rest: ArraySlice<Byte>
            var pieces: ArraySlice<Swift.String>
            let cut: Bool

            init(_ pieces: [Swift.String], cut: Bool) {
                self.rest = []
                self.pieces = pieces[...]
                self.cut = cut
            }

            mutating func read(into output: inout OutputSpan<Byte>) async throws(TLS.Failure<Never>) -> Void? {
                if rest.isEmpty {
                    guard let piece = pieces.popFirst() else {
                        guard !cut else { throw .right(.cut) }
                        return ()
                    }
                    rest = `HTTP.Client.Network.Answer Tests`.bytes(piece)[...]
                }
                while !output.isFull, let byte = rest.popFirst() { output.append(byte) }
                return nil
            }

            consuming func close() async {}
        }
    }
#endif
