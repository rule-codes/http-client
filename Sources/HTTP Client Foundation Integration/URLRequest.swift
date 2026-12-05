#if canImport(Darwin)
    public import Byte
    public import Foundation
    public import HTTP
    public import HTTP_Client
    public import IETF_RFC_9110

    extension URLRequest {
        /// The URLSession request for `request`, its target resolved against `base`.
        ///
        /// The `Host` field is left out, because URLSession writes it from the URL. Throws
        /// `.malformed` when the target has no reference or does not resolve to a URL with a scheme.
        public init(_ request: IETF.RFC.`9110`.Message.Request<[Byte]>, relativeTo base: URL?) throws(HTTP.Client.Error) {
            guard
                let target = request.target.reference,
                let url = URL(string: target, relativeTo: base)?.absoluteURL,
                url.scheme != nil
            else { throw .malformed }
            self.init(url: url)
            httpMethod = request.method.rawValue
            for field in request.headers where field.name != .host {
                addValue(field.value.description, forHTTPHeaderField: field.name.description)
            }
            httpBody = request.content.map { Data($0.map(\.bitPattern)) }
        }
    }
#endif
