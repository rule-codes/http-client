#if AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import AsyncHTTPClient
    import Byte
    import HTTP
    import HTTP_Client
    import NIOCore
    import NIOHTTP1
    import IETF_RFC_9110

    extension HTTP.Client {
        enum Network {}
    }

    extension HTTP.Client.Network {
        static let client = HTTPClient(
            eventLoopGroupProvider: .singleton,
            configuration: HTTPClient.Configuration(
                redirectConfiguration: .disallow,
                timeout: .init(connect: .seconds(5), read: .seconds(10))
            )
        )

        /// The pool for streamed answers: a connection has 5 seconds, and a read has no limit,
        /// because a streamed body may be silent for any time between two chunks.
        static let streaming = HTTPClient(
            eventLoopGroupProvider: .singleton,
            configuration: HTTPClient.Configuration(
                redirectConfiguration: .disallow,
                timeout: .init(connect: .seconds(5))
            )
        )

        static func outgoing(
            _ request: IETF.RFC.`9110`.Message.Request<[Byte]>
        ) throws(HTTP.Client.Error) -> HTTPClientRequest {
            guard let address = request.target.reference else { throw .malformed }
            var sent = HTTPClientRequest(url: address)
            sent.method = HTTPMethod(rawValue: request.method.description)
            for field in request.headers {
                sent.headers.add(name: field.name.description, value: field.value.description)
            }
            if let content = request.content { sent.body = .bytes(ByteBuffer(bytes: content.map(\.bitPattern))) }
            return sent
        }

        static func headers(_ received: HTTPHeaders) -> IETF.RFC.`9110`.Message.Headers {
            var headers = IETF.RFC.`9110`.Message.Headers()
            for (name, value) in received {
                headers.append(IETF.RFC.`9110`.Field(name: .init(unchecked: name), value: .init(unchecked: value)))
            }
            return headers
        }

        static func nanoseconds(_ duration: Duration) -> Int64 {
            duration.components.seconds * 1_000_000_000 + duration.components.attoseconds / 1_000_000_000
        }
    }
#endif
