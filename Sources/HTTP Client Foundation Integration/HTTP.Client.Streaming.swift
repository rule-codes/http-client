#if canImport(Darwin)
    import Byte
    public import Foundation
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
                    let task = session.dataTask(with: sent)
                    let failing = HTTP.Client.Failing(failed)
                    return try await Self.answer(of: task, to: HTTP.Client.Receiver(for: task, redirects: redirects, failing: failing))
                },
                upload: { request throws(HTTP.Client.Error) in
                    guard request.trailers.isEmpty else { throw .malformed }
                    let empty: [Byte]? = nil
                    let sent = try URLRequest(request.holding(empty), relativeTo: base, timeout: timeout, adjusting: adjust)
                    let failing = HTTP.Client.Failing(failed)
                    guard let body = request.content else {
                        let task = session.dataTask(with: sent)
                        return try await Self.answer(of: task, to: HTTP.Client.Receiver(for: task, redirects: redirects, failing: failing))
                    }
                    let task = session.uploadTask(withStreamedRequest: sent)
                    return try await Self.answer(
                        of: task,
                        to: HTTP.Client.Receiver(for: task, uploading: body, redirects: redirects, failing: failing)
                    )
                }
            )
        }

        private static func answer(
            of task: URLSessionTask,
            to receiver: HTTP.Client.Receiver
        ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<HTTP.Client.Body> {
            task.delegate = receiver
            task.resume()
            let answer = await withTaskCancellationHandler {
                var answers = receiver.answers.makeAsyncIterator()
                return await answers.next(isolation: #isolation)
            } onCancel: {
                receiver.failing(CancellationError())
                task.cancel()
            }
            guard let answer else {
                task.cancel()
                throw .unreachable
            }
            return try answer.get()
        }
    }
#endif
