#if canImport(Darwin)
    public import Foundation
    public import HTTP
    public import HTTP_Client
    public import IETF_RFC_9110

    extension IETF.RFC.`9110`.Message.Response {
        /// The status and header fields of `response`, with `content`.
        ///
        /// Throws `.malformed` when `response` is not an HTTP response.
        public init(_ response: URLResponse, content: Content) throws(HTTP.Client.Error) {
            guard let response = response as? HTTPURLResponse else { throw .malformed }
            var headers = IETF.RFC.`9110`.Message.Headers()
            for (name, value) in response.allHeaderFields {
                guard let name = name as? String, let value = value as? String else { continue }
                headers.append(IETF.RFC.`9110`.Field(name: .init(unchecked: name), value: .init(unchecked: value)))
            }
            self.init(status: .init(response.statusCode), headers: headers, content: content)
        }
    }
#endif
