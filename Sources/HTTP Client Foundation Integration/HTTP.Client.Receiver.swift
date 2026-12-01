#if canImport(Darwin)
    import Byte
    import Foundation
    import HTTP
    import HTTP_Client
    import RFC_9110

    extension HTTP.Client {
        /// The URLSession delegate of one streamed request. It hands over the status and headers
        /// once, as `answers`, and then each chunk of the body as URLSession delivers it, as `body`.
        /// It follows no redirect: the 3xx answer comes back as it is.
        final class Receiver: NSObject, Sendable {
            let answers: AsyncStream<Result<IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>, HTTP.Client.Error>>
            let answer: AsyncStream<Result<IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>, HTTP.Client.Error>>.Continuation
            let chunk: AsyncStream<Result<[Byte], HTTP.Client.Error>>.Continuation
            let body: HTTP.Client.Body

            override init() {
                let answered = AsyncStream<Result<IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>, HTTP.Client.Error>>.makeStream()
                self.answers = answered.stream
                self.answer = answered.continuation
                let chunked = AsyncStream<Result<[Byte], HTTP.Client.Error>>.makeStream()
                self.chunk = chunked.continuation
                let chunks = chunked.stream
                self.body = HTTP.Client.Body {
                    var iterator = chunks.makeAsyncIterator()
                    return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                        guard let next = await iterator.next(isolation: #isolation) else {
                            if Task.isCancelled { throw .interrupted }
                            return nil
                        }
                        return try next.get()
                    }
                }
                super.init()
            }
        }
    }

    extension HTTP.Client.Receiver: URLSessionDataDelegate {
        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
        ) {
            do throws(HTTP.Client.Error) {
                answer.yield(.success(try IETF.RFC.`9110`.Message.Response(response, content: body)))
                answer.finish()
                completionHandler(.allow)
            } catch {
                answer.yield(.failure(error))
                answer.finish()
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            chunk.yield(.success(data.map(Byte.init(bitPattern:))))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            // Ignored when the status and headers came already.
            answer.yield(.failure(.unreachable))
            answer.finish()
            if error != nil { chunk.yield(.failure(.interrupted)) }
            chunk.finish()
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
#endif
