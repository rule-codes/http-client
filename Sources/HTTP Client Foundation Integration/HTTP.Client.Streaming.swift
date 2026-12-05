#if canImport(Darwin)
    import Byte
    public import Foundation
    public import HTTP
    public import HTTP_Client
    import IETF_RFC_9110

    extension HTTP.Client.Streaming {
        /// A streaming client over URLSession.
        ///
        /// A relative request target resolves against `base`. `timeout` is the longest silence:
        /// before the status and headers, and between two chunks of the body. No redirect is
        /// followed. The body comes in the chunks URLSession delivers.
        public static func foundation(
            relativeTo base: URL? = nil,
            session: URLSession = .shared,
            timeout: Duration
        ) -> Self {
            Self { request throws(HTTP.Client.Error) in
                var sent = try URLRequest(request, relativeTo: base)
                sent.timeoutInterval = Self.seconds(timeout)
                let receiver = HTTP.Client.Receiver()
                let task = session.dataTask(with: sent)
                task.delegate = receiver
                receiver.chunk.onTermination = { _ in task.cancel() }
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
        }

        static func seconds(_ duration: Duration) -> TimeInterval {
            TimeInterval(duration.components.seconds) + TimeInterval(duration.components.attoseconds) / 1e18
        }
    }
#endif
