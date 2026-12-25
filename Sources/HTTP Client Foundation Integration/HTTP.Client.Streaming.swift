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
            timeout: Duration
        ) -> Self {
            Self(
                send: { request throws(HTTP.Client.Error) in
                    var sent = try URLRequest(request, relativeTo: base)
                    sent.timeoutInterval = Self.seconds(timeout)
                    let task = session.dataTask(with: sent)
                    return try await Self.answer(of: task, to: HTTP.Client.Receiver(for: task))
                },
                upload: { request throws(HTTP.Client.Error) in
                    guard request.trailers.isEmpty else { throw .malformed }
                    let empty: [Byte]? = nil
                    var sent = try URLRequest(request.holding(empty), relativeTo: base)
                    sent.timeoutInterval = Self.seconds(timeout)
                    guard let body = request.content else {
                        let task = session.dataTask(with: sent)
                        return try await Self.answer(of: task, to: HTTP.Client.Receiver(for: task))
                    }
                    let task = session.uploadTask(withStreamedRequest: sent)
                    return try await Self.answer(of: task, to: HTTP.Client.Receiver(for: task, uploading: body))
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
                task.cancel()
            }
            guard let answer else {
                task.cancel()
                throw .unreachable
            }
            return try answer.get()
        }

        static func seconds(_ duration: Duration) -> TimeInterval {
            TimeInterval(duration.components.seconds) + TimeInterval(duration.components.attoseconds) / 1e18
        }
    }
#endif
