#if canImport(Darwin)
    import Byte
    import Cardinal
    import Foundation
    import HTTP
    import HTTP_Client
    import IETF_RFC_9110
    import Synchronization

    extension HTTP.Client {
        final class Receiver: NSObject, Sendable {
            let answers: AsyncStream<Result<IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>, HTTP.Client.Error>>
            let answer: AsyncStream<Result<IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>, HTTP.Client.Error>>.Continuation
            let buffer: HTTP.Client.Buffer
            let upload: HTTP.Client.Body?
            let redirects: HTTP.Client.Redirect.Follower
            let failing: HTTP.Client.Failing
            // SAFETY: a lock, because delegate callbacks cannot await. It holds the one task that writes the body.
            let writing = Mutex<(started: Bool, task: Task<Void, Never>?)>((false, nil))

            init(
                for task: URLSessionTask,
                uploading upload: HTTP.Client.Body? = nil,
                redirects: HTTP.Client.Redirect.Follower,
                failing: HTTP.Client.Failing
            ) {
                let answered = AsyncStream<Result<IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>, HTTP.Client.Error>>.makeStream()
                self.answers = answered.stream
                self.answer = answered.continuation
                self.buffer = HTTP.Client.Buffer(
                    pause: { task.suspend() },
                    resume: { task.resume() },
                    stop: {
                        failing.silence()
                        task.cancel()
                    },
                    cancelled: { failing(CancellationError()) }
                )
                self.upload = upload
                self.redirects = redirects
                self.failing = failing
                super.init()
            }
        }
    }

    extension HTTP.Client.Receiver {
        func body(length: Cardinal?) -> HTTP.Client.Body {
            let lease = HTTP.Client.Lease(buffer)
            return HTTP.Client.Body(length: length) {
                HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in
                    try await lease.buffer.next()
                }
            }
        }

        func abandon(_ failure: HTTP.Client.Error, because cause: any Swift.Error) {
            failing(cause)
            answer.yield(.failure(failure))
            answer.finish()
            buffer.end(failure)
            buffer.stop()
        }
    }

    extension HTTP.Client.Receiver: URLSessionDataDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            needNewBodyStream completionHandler: @escaping @Sendable (InputStream?) -> Void
        ) {
            let (first, previous) = writing.withLock { writing in
                defer { writing.started = true }
                return (!writing.started, writing.task)
            }
            guard let upload else {
                completionHandler(nil)
                return
            }
            guard first || upload.iteration == .multiple else {
                abandon(.interrupted, because: HTTP.Client.Body.Error.consumed)
                completionHandler(nil)
                return
            }
            previous?.cancel()
            var input: InputStream?
            var output: OutputStream?
            // SAFETY: the two pointers are to the locals above and do not outlive the call.
            unsafe Foundation.Stream.getBoundStreams(withBufferSize: 64 * 1024, inputStream: &input, outputStream: &output)
            guard let input, let output else {
                completionHandler(nil)
                return
            }
            let pump = HTTP.Client.Pump()
            // SAFETY: the stream holds its delegate unowned; the task below holds the pump and clears it first.
            unsafe output.delegate = pump
            CFWriteStreamSetDispatchQueue(output as CFWriteStream, DispatchQueue(label: "codes.rule.http-client.upload"))
            output.open()
            // SAFETY: after `open`, only this task touches the stream.
            nonisolated(unsafe) let sink = output
            let written = Task {
                do throws(HTTP.Client.Error) {
                    try await unsafe pump.write(upload, into: sink)
                } catch {
                    if !Task.isCancelled { self.abandon(error, because: error) }
                }
                unsafe sink.delegate = nil
                unsafe sink.close()
                withExtendedLifetime(pump) {}
            }
            writing.withLock { $0.task = written }
            completionHandler(input)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
        ) {
            do throws(HTTP.Client.Error) {
                let length = Cardinal(expected: response.expectedContentLength)
                answer.yield(.success(try IETF.RFC.`9110`.Message.Response(response, content: body(length: length))))
                answer.finish()
                completionHandler(.allow)
            } catch {
                failing(error)
                answer.yield(.failure(error))
                answer.finish()
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            buffer.append(data.map(Byte.init(bitPattern:)))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Swift.Error)?) {
            if let error { failing((error as? URLError) ?? error) }
            answer.yield(.failure(.unreachable))
            answer.finish()
            buffer.end(error == nil ? nil : .interrupted)
            writing.withLock { $0.task }?.cancel()
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            guard
                redirects == .session,
                let delegate = session.delegate as? any URLSessionTaskDelegate,
                delegate.urlSession?(
                    session,
                    task: task,
                    willPerformHTTPRedirection: response,
                    newRequest: request,
                    completionHandler: completionHandler
                ) != nil
            else {
                completionHandler(redirects == .session ? request : nil)
                return
            }
        }
    }
#endif
