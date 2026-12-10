#if canImport(Darwin)
    import Byte
    public import Foundation
    public import HTTP
    public import HTTP_Client
    import IETF_RFC_9110

    extension HTTP.Client {
        public static func foundation(
            relativeTo base: URL? = nil,
            session: URLSession = .shared,
            timeout: Duration
        ) -> Self {
            let streaming = HTTP.Client.Streaming.foundation(relativeTo: base, session: session, timeout: timeout)
            return Self(
                send: { request throws(HTTP.Client.Error) in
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
                },
                streaming: streaming
            )
        }
    }
#endif
