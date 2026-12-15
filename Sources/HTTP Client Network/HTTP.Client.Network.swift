#if AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import AsyncHTTPClient
    import Byte
    import HTTP
    import HTTP_Client
    import IETF_RFC_3986
    import IP_Address
    import NIOCore
    import NIOHTTP1
    import IETF_RFC_9110

    extension HTTP.Client {
        enum Network {}
    }

    extension HTTP.Client.Network {
        static let streaming = HTTPClient(
            eventLoopGroupProvider: .singleton,
            configuration: HTTPClient.Configuration(
                redirectConfiguration: .disallow,
                timeout: .init(connect: .seconds(5))
            )
        )

        static func configuration(
            pinning target: IETF.RFC.`9110`.Target,
            to address: IP.Address
        ) -> HTTPClient.Configuration {
            var configuration = HTTPClient.Configuration(
                redirectConfiguration: .disallow,
                timeout: .init(connect: .seconds(5))
            )
            guard case .resource(let reference) = target, let name = reference.host?.registeredNameValue else {
                return configuration
            }
            let numeric: String
            switch address {
            case .v4(let v4): numeric = "\(v4)"
            case .v6(let v6): numeric = "\(v6)"
            }
            configuration.dnsOverride[name] = numeric
            configuration.dnsOverride[name.lowercased()] = numeric
            return configuration
        }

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
#elseif Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import HTTP
    import HTTP_Client
    import IETF_RFC_3986
    import IETF_RFC_9110
    import IETF_RFC_9112
    import IO
    import Socket
    import Socket_Event
    import TLS

    extension HTTP.Client {
        enum Network {}
    }

    extension HTTP.Client.Network {
        static let io: IO<Socket.Capabilities>? = {
            do {
                return try IO<Socket.Capabilities>.events()
            } catch {
                return nil
            }
        }()

        static let trust: TLS.Trust = {
            do {
                return try TLS.Trust.platform() ?? TLS.Trust(anchors: [])
            } catch {
                return TLS.Trust(anchors: [])
            }
        }()

        static func outgoing(
            _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
            to endpoint: Endpoint
        ) throws(HTTP.Client.Error) -> [Byte] {
            guard case .resource(let address) = request.target else { throw .malformed }
            let path: IETF.RFC.`3986`.URI.Path
            if let given = address.path, !given.isEmpty {
                path = given
            } else {
                do throws(IETF.RFC.`3986`.URI.Path.Error) {
                    path = try IETF.RFC.`3986`.URI.Path("/")
                } catch {
                    throw .malformed
                }
            }
            var headers = request.headers
            if headers[.host].isEmpty {
                headers.append(IETF.RFC.`9110`.Field(name: .host, value: .init(unchecked: endpoint.authority)))
            }
            if let content = request.content, headers[.contentLength].isEmpty, headers[.transferEncoding].isEmpty {
                headers.append(IETF.RFC.`9110`.Field(name: .contentLength, value: .init(unchecked: "\(content.count)")))
            }
            var bytes: [Byte] = []
            do throws(IETF.RFC.`9112`.Request.Head.Error) {
                let head = try IETF.RFC.`9112`.Request.Head(
                    line: IETF.RFC.`9112`.Request.Line(method: request.method, target: .origin(path: path, query: address.query)),
                    framing: headers
                )
                try IETF.RFC.`9112`.Request.Head.coder.serialize(head, into: &bytes)
            } catch {
                throw .malformed
            }
            bytes.append(contentsOf: request.content ?? [])
            return bytes
        }

        static func within<Value: Sendable>(
            _ timeout: Duration,
            clock: some Clock<Duration>,
            _ operation: @escaping @Sendable () async throws(HTTP.Client.Error) -> Value
        ) async throws(HTTP.Client.Error) -> Value {
            let outcome = await withTaskGroup(of: Result<Value, HTTP.Client.Error>?.self) { group in
                group.addTask {
                    do throws(HTTP.Client.Error) {
                        return .success(try await operation())
                    } catch {
                        return .failure(error)
                    }
                }
                group.addTask {
                    do {
                        try await clock.sleep(for: timeout)
                    } catch {
                        return nil
                    }
                    return nil
                }
                defer { group.cancelAll() }
                guard let first = await group.next() else { return Result<Value, HTTP.Client.Error>?.none }
                return first
            }
            guard let outcome else { throw .unreachable }
            return try outcome.get()
        }
    }
#endif
