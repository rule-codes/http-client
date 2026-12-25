#if !canImport(Darwin) && canImport(FoundationNetworking)
    import Foundation
    import FoundationNetworking
    import HTTP
    import HTTP_Client
    import Synchronization

    extension HTTP.Client {
        final class Redirecting: NSObject, Sendable {
            let redirects: HTTP.Client.Redirect.Follower
            // SAFETY: a lock, because delegate callbacks cannot await. It holds the one request to send next.
            private let approved = Mutex<URLRequest?>(nil)

            init(_ redirects: HTTP.Client.Redirect.Follower) {
                self.redirects = redirects
                super.init()
            }
        }
    }

    extension HTTP.Client.Redirecting {
        var next: URLRequest? { approved.withLock { $0 } }
    }

    extension HTTP.Client.Redirecting: URLSessionDataDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            guard redirects == .session else {
                completionHandler(nil)
                return
            }
            let decided: @Sendable (URLRequest?) -> Void = { request in
                guard let request, request.httpBody != nil, request.httpMethod != "GET", request.httpMethod != "HEAD" else {
                    completionHandler(request)
                    return
                }
                self.approved.withLock { $0 = request }
                completionHandler(nil)
            }
            guard let delegate = session.delegate as? any URLSessionTaskDelegate else {
                decided(request)
                return
            }
            delegate.urlSession(
                session,
                task: task,
                willPerformHTTPRedirection: response,
                newRequest: request,
                completionHandler: decided
            )
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            guard let delegate = session.delegate as? any URLSessionTaskDelegate else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            delegate.urlSession(session, task: task, didReceive: challenge, completionHandler: completionHandler)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            willCacheResponse proposedResponse: CachedURLResponse,
            completionHandler: @escaping @Sendable (CachedURLResponse?) -> Void
        ) {
            guard let delegate = session.delegate as? any URLSessionDataDelegate else {
                completionHandler(proposedResponse)
                return
            }
            delegate.urlSession(session, dataTask: dataTask, willCacheResponse: proposedResponse, completionHandler: completionHandler)
        }
    }
#endif
