import Byte
import HTTP
import HTTP_Client
import IETF_RFC_9110
import Testing

extension HTTP.Client.Streaming {
    @Suite struct Unit {
        static func bytes(_ text: String) -> [Byte] { Array(text.utf8).map { Byte(bitPattern: $0) } }

        static let request = IETF.RFC.`9110`.Message.Request<[Byte]>(
            method: .get,
            target: IETF.RFC.`9110`.Target(unchecked: "/events")
        )

        /// Reads `body` to its end or its failure, and tells `each` about every chunk.
        static func read(
            _ body: HTTP.Client.Body?,
            each: () -> Void = {}
        ) async -> (chunks: [[Byte]], failure: HTTP.Client.Error?) {
            var chunks: [[Byte]] = []
            guard let body else { return (chunks, nil) }
            do throws(HTTP.Client.Error) {
                for try await chunk in body {
                    chunks.append(chunk)
                    each()
                }
                return (chunks, nil)
            } catch {
                return (chunks, error)
            }
        }

        @Test func `a streamed answer read through the in-process client: status, headers, then the chunks in order and whole`()
            async throws
        {
            let events = ["data: one\n\n", "data: two\n\n", "", "data: three\n\n"].map(Self.bytes)
            let client = HTTP.Client.Streaming.answered { request in
                IETF.RFC.`9110`.Message.Response(
                    status: request.method == .get ? .ok : .notFound,
                    headers: [IETF.RFC.`9110`.Field(name: .contentType, value: .init(unchecked: "text/event-stream"))],
                    content: HTTP.Client.Body(chunks: events)
                )
            }
            let response = try await client.send(Self.request)
            #expect(response.status == .ok)
            #expect(response.headers[.contentType].first?.description == "text/event-stream")
            let (chunks, failure) = await Self.read(response.content)
            #expect(chunks == events)
            #expect(failure == nil)
        }

        @Test func `a body made from a server's async sequence gives that sequence's chunks`() async throws {
            let (stream, continuation) = AsyncStream<[Byte]>.makeStream()
            let client = HTTP.Client.Streaming.answered { _ in
                IETF.RFC.`9110`.Message.Response(status: .ok, content: HTTP.Client.Body(stream))
            }
            let response = try await client.send(Self.request)
            // The answer is there before the server has written any of its body.
            #expect(response.status == .ok)
            continuation.yield(Self.bytes("a"))
            continuation.yield(Self.bytes("b"))
            continuation.finish()
            let (chunks, failure) = await Self.read(response.content)
            #expect(chunks == [Self.bytes("a"), Self.bytes("b")])
            #expect(failure == nil)
        }

        @Test func `a failure in the middle of the body reaches the reader as HTTP.Client.Error, after the chunks before it`()
            async throws
        {
            let client = HTTP.Client.Streaming.answered { _ in
                IETF.RFC.`9110`.Message.Response(
                    status: .ok,
                    content: HTTP.Client.Body {
                        var rest = [Self.bytes("one"), Self.bytes("two")][...]
                        return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                            guard let chunk = rest.popFirst() else { throw .interrupted }
                            return chunk
                        }
                    }
                )
            }
            let response = try await client.send(Self.request)
            #expect(response.status == .ok)
            let (chunks, failure) = await Self.read(response.content)
            #expect(chunks == [Self.bytes("one"), Self.bytes("two")])
            #expect(failure == .interrupted)
        }

        @Test(.timeLimit(.minutes(1)))
        func `cancelling the reading task ends the body that the answer is producing`() async {
            let (arrived, first) = AsyncStream<Void>.makeStream()
            let (ended, end) = AsyncStream<Void>.makeStream()
            let client = HTTP.Client.Streaming.answered { _ in
                IETF.RFC.`9110`.Message.Response(
                    status: .ok,
                    content: HTTP.Client.Body {
                        var sent = false
                        return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                            guard sent else {
                                sent = true
                                return Self.bytes("first")
                            }
                            // The producer waits for a chunk that never comes; only cancellation ends the wait.
                            do {
                                try await Task.sleep(for: .seconds(3600))
                            } catch {
                                end.yield()
                                throw .interrupted
                            }
                            return nil
                        }
                    }
                )
            }
            let reader = Task { () async -> (chunks: [[Byte]], failure: HTTP.Client.Error?) in
                do throws(HTTP.Client.Error) {
                    return await Self.read(try await client.send(Self.request).content) { first.yield() }
                } catch {
                    return ([], error)
                }
            }
            for await _ in arrived { break }
            reader.cancel()
            let (chunks, failure) = await reader.value
            #expect(chunks == [Self.bytes("first")])
            #expect(failure == .interrupted)
            for await _ in ended { break }
        }
    }
}
