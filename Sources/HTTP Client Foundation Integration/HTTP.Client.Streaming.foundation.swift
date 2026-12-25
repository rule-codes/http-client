#if !canImport(Darwin) && canImport(FoundationNetworking)
    import Byte
    import Cardinal
    public import Foundation
    public import FoundationNetworking
    public import HTTP
    public import HTTP_Client
    import IETF_RFC_9110

    extension HTTP.Client.Streaming {
        public static func foundation(
            relativeTo base: URL? = nil,
            session: URLSession = .shared,
            timeout: Duration? = nil,
            redirects: HTTP.Client.Redirect.Follower = .client,
            adjusting adjust: @escaping @Sendable (inout URLRequest) -> Void = { _ in },
            failing failed: @escaping @Sendable (any Swift.Error) -> Void = { _ in }
        ) -> Self {
            Self(
                send: { request throws(HTTP.Client.Error) in
                    let sent = try URLRequest(request, relativeTo: base, timeout: timeout, adjusting: adjust)
                    return try await Self.answer(to: sent, over: session, redirects: redirects, failing: HTTP.Client.Failing(failed))
                },
                upload: { request throws(HTTP.Client.Error) in
                    guard request.trailers.isEmpty else { throw .malformed }
                    let empty: [Byte]? = nil
                    var sent = try URLRequest(request.holding(empty), relativeTo: base, timeout: timeout, adjusting: adjust)
                    let failing = HTTP.Client.Failing(failed)
                    if let body = request.content {
                        do throws(HTTP.Client.Error) {
                            var reader = body.makeAsyncIterator()
                            var content = Data()
                            while let piece = try await reader.next() {
                                content.append(contentsOf: piece.map(\.bitPattern))
                            }
                            guard await reader.trailers().isEmpty else { throw .malformed }
                            sent.httpBody = content
                        } catch {
                            failing(error)
                            throw error
                        }
                    }
                    return try await Self.answer(to: sent, over: session, redirects: redirects, failing: failing)
                }
            )
        }

        private static func answer(
            to request: URLRequest,
            over session: URLSession,
            redirects: HTTP.Client.Redirect.Follower,
            failing: HTTP.Client.Failing
        ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<HTTP.Client.Body> {
            var request = request
            for _ in 0...20 {
                let redirecting = HTTP.Client.Redirecting(redirects)
                let (results, result) = AsyncStream<(Data?, URLResponse?, (any Swift.Error)?)>.makeStream()
                let task = session.dataTask(with: request) { data, response, error in
                    result.yield((data, response, error))
                    result.finish()
                }
                if redirects == .client || request.httpBody != nil { task.delegate = redirecting }
                task.resume()
                let waiting = Task { () async -> (Data?, URLResponse?, (any Swift.Error)?)? in
                    var results = results.makeAsyncIterator()
                    return await results.next(isolation: #isolation)
                }
                let completed = await withTaskCancellationHandler {
                    await waiting.value
                } onCancel: {
                    failing(CancellationError())
                    task.cancel()
                }
                if let next = redirecting.next {
                    request = next
                    continue
                }
                if let error = completed?.2 { failing((error as? URLError) ?? error) }
                guard let completed, completed.2 == nil, let response = completed.1 else { throw .unreachable }
                let content: [Byte] = completed.0.map { $0.map(Byte.init(bitPattern:)) } ?? []
                let body = HTTP.Client.Body(iteration: .multiple, length: Cardinal(expected: response.expectedContentLength)) {
                    var rest = content.isEmpty ? nil : Optional(content)
                    return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                        if Task.isCancelled {
                            failing(CancellationError())
                            throw .interrupted
                        }
                        defer { rest = nil }
                        return rest
                    }
                }
                do throws(HTTP.Client.Error) {
                    return try IETF.RFC.`9110`.Message.Response(response, content: body)
                } catch {
                    failing(error)
                    throw error
                }
            }
            failing(URLError(.httpTooManyRedirects))
            throw .unreachable
        }
    }
#endif
