#if canImport(Darwin)
    import Byte
    public import Foundation
    public import HTTP
    public import HTTP_Client
    import IETF_RFC_9110

    extension HTTP.Client {
        /// A client over URLSession.
        ///
        /// A relative request target resolves against `base`. `timeout` is the longest silence
        /// before the answer is whole. No redirect is followed: the 3xx answer comes back as it is.
        public static func foundation(
            relativeTo base: URL? = nil,
            session: URLSession = .shared,
            timeout: Duration
        ) -> Self {
            let streaming = HTTP.Client.Streaming.foundation(relativeTo: base, session: session, timeout: timeout)
            return Self { request throws(HTTP.Client.Error) in
                let response = try await streaming.send(request)
                var content: [Byte] = []
                if let body = response.content {
                    do throws(HTTP.Client.Error) {
                        for try await chunk in body {
                            content.append(contentsOf: chunk)
                        }
                    } catch {
                        throw .unreachable
                    }
                }
                return IETF.RFC.`9110`.Message.Response(status: response.status, headers: response.headers, content: content)
            }
        }
    }
#endif
