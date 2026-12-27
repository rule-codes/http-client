#if canImport(Darwin) || canImport(FoundationNetworking)
    public import Byte
    public import Foundation
    #if canImport(FoundationNetworking)
        public import FoundationNetworking
    #endif
    public import HTTP
    public import HTTP_Client
    public import IETF_RFC_9110

    extension URLRequest {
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
            if let content = request.content { hold(content) }
        }

        mutating func hold(_ content: [Byte]) {
            httpBody = Data([UInt8](bitPatterns: content))
        }
    }

    extension URLRequest {
        init(
            _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
            relativeTo base: URL?,
            timeout: Duration?,
            adjusting adjust: (inout URLRequest) -> Void
        ) throws(HTTP.Client.Error) {
            try self.init(request, relativeTo: base)
            if let timeout {
                timeoutInterval =
                    TimeInterval(timeout.components.seconds) + TimeInterval(timeout.components.attoseconds) / 1e18
            }
            adjust(&self)
        }
    }
#endif
