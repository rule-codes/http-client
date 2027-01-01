#if !canImport(Darwin) && canImport(FoundationNetworking)
    import Byte
    import Foundation
    import FoundationNetworking
    import HTTP
    import HTTP_Client
    import HTTP_Client_Foundation_Integration
    import IETF_RFC_9110
    import Synchronization
    import Standard_Library_Extensions_Test_Support
    import Testing

    @Suite(.hang) struct `HTTP.Client.Streaming Tests` {
        final class Stub: URLProtocol {
            override static func canInit(with request: URLRequest) -> Bool { true }

            override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                guard let client, let url = request.url else { return }
                switch url.path {
                case "/plain":
                    client.urlProtocol(
                        self,
                        didReceive: URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil),
                        cacheStoragePolicy: .notAllowed
                    )
                    client.urlProtocolDidFinishLoading(self)

                case "/ok":
                    guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:]) else { return }
                    client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    client.urlProtocol(self, didLoad: Data("ok".utf8))
                    client.urlProtocolDidFinishLoading(self)

                default:
                    client.urlProtocol(self, didFailWithError: HTTP.Client.Error.interrupted)
                }
            }

            override func stopLoading() {}
        }

        final class Causes: Sendable {
            // SAFETY: a lock, because the report closure cannot await; each access appends or reads.
            let seen = Mutex<[any Swift.Error]>([])

            var all: [any Swift.Error] { seen.withLock { $0 } }
        }

        static func client(_ causes: Causes) -> HTTP.Client {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [Stub.self]
            return .foundation(
                relativeTo: URL(string: "http://stub.test"),
                session: URLSession(configuration: configuration),
                failing: { cause in causes.seen.withLock { $0.append(cause) } }
            )
        }

        static func get(_ path: String) -> IETF.RFC.`9110`.Message.Request<[Byte]> {
            IETF.RFC.`9110`.Message.Request(method: .get, target: IETF.RFC.`9110`.Target(unchecked: path))
        }

        @Test func `an answer that is not HTTP is malformed, and the cause is told`() async {
            let causes = Causes()
            await #expect(throws: HTTP.Client.Error.malformed) { _ = try await Self.client(causes).send(Self.get("/plain")) }
            #expect(causes.all.count == 1)
            #expect(causes.all.first as? HTTP.Client.Error == .malformed)
        }

        @Test func `a failure that is no URLError is told as it is`() async {
            let causes = Causes()
            await #expect(throws: HTTP.Client.Error.unreachable) { _ = try await Self.client(causes).send(Self.get("/fails")) }
            #expect(causes.all.count == 1)
            #expect(causes.all.first as? HTTP.Client.Error == .interrupted)
        }

        @Test func `a session that was invalidated cannot send`() async {
            await #expect(processExitsWith: .failure) {
                let session = URLSession(configuration: .ephemeral)
                session.invalidateAndCancel()
                do throws(HTTP.Client.Error) {
                    _ = try await HTTP.Client.foundation(session: session).send(Self.get("http://127.0.0.1:1/"))
                } catch {}
            }
        }

        @Test func `a body read in a cancelled task is interrupted, and the cancellation is told`() async throws {
            let causes = Causes()
            let body = try #require(try await Self.client(causes).stream(Self.get("/ok")).content)
            let reading = Task { () async -> HTTP.Client.Error? in
                unsafe withUnsafeCurrentTask { task in unsafe task?.cancel() }
                do throws(HTTP.Client.Error) {
                    var reader = body.makeAsyncIterator()
                    _ = try await reader.next()
                    return nil
                } catch {
                    return error
                }
            }
            #expect(await reading.value == .interrupted)
            #expect(causes.all.count == 1)
            #expect(causes.all.first is CancellationError)
        }

        @Test func `an upload with trailer fields is malformed, whether they stand before the body or after it`() async {
            let trailers: IETF.RFC.`9110`.Message.Trailers = [.init(name: .init(unchecked: "X-Sum"), value: .init(unchecked: "7"))]
            let target = IETF.RFC.`9110`.Target(unchecked: "/ok")
            let stated = IETF.RFC.`9110`.Message.Request(method: .put, target: target, content: HTTP.Client.Body(chunks: []), trailers: trailers)
            let late = IETF.RFC.`9110`.Message.Request(
                method: .put,
                target: target,
                content: HTTP.Client.Body { HTTP.Client.Reader(next: { nil }, trailers: { trailers }) }
            )
            for request in [stated, late] {
                await #expect(throws: HTTP.Client.Error.malformed) { _ = try await Self.client(Causes()).stream(uploading: request) }
            }
        }
    }
#endif
