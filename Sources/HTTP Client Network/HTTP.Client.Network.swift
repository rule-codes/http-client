#if AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import AsyncHTTPClient
    import Byte
    import Cardinal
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

    extension HTTP.Client.Network {
        static func whole(
            _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
            over client: HTTPClient,
            limit: Cardinal,
            timeout: Duration,
            clock: some Clock<Duration>
        ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
            let limit = Int(clamping: limit)
            let outgoing = try outgoing(request)
            let deadline = NIODeadline.now() + .nanoseconds(nanoseconds(timeout))
            do {
                return try await withThrowingTaskGroup(of: IETF.RFC.`9110`.Message.Response<[Byte]>?.self) { group in
                    group.addTask {
                        let response = try await client.execute(outgoing, deadline: deadline)
                        var body: [Byte] = []
                        for try await chunk in response.body {
                            body.append(
                                contentsOf: chunk.readableBytesView.prefix(limit + 1 - body.count).map(
                                    Byte.init(bitPattern:)
                                )
                            )
                            if body.count > limit { break }
                        }
                        return IETF.RFC.`9110`.Message.Response(
                            status: .init(Int(response.status.code)),
                            headers: headers(response.headers),
                            content: body
                        )
                    }
                    group.addTask {
                        try await clock.sleep(for: timeout)
                        return nil
                    }
                    defer { group.cancelAll() }
                    guard case let response?? = try await group.next() else { throw HTTP.Client.Error.unreachable }
                    return response
                }
            } catch {
                throw .unreachable
            }
        }
    }
#elseif Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import Cardinal
    import HTTP
    import HTTP_Client
    import IETF_RFC_3986
    import IETF_RFC_9110
    import IETF_RFC_9112
    import IP_Address
    import TLS
    #if os(macOS)
        import TLS_Security
    #endif

    extension HTTP.Client {
        enum Network {}
    }

    extension HTTP.Client.Network {
        static let trust: TLS.Trust = {
            #if os(macOS)
                if let system = TLS.Trust.system() { return system }
            #endif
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

    extension HTTP.Client.Network {
        static func whole(
            _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
            at address: IP.Address?,
            limit: Cardinal,
            timeout: Duration,
            clock: some Clock<Duration>
        ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
            let limit = Int(clamping: limit)
            let endpoint = try Endpoint(request.target, at: address)
            let outgoing = try outgoing(request, to: endpoint)
            let method = request.method
            return try await within(timeout, clock: clock) { () async throws(HTTP.Client.Error) in
                let (connection, status, headers) = try await Connection.open(
                    endpoint,
                    sending: outgoing,
                    answering: method
                )
                var body: [Byte] = []
                do throws(HTTP.Client.Error) {
                    while body.count <= limit, let chunk = try await connection.next() {
                        body.append(contentsOf: chunk.prefix(limit + 1 - body.count))
                    }
                } catch {
                    throw .unreachable
                }
                await connection.close()
                return IETF.RFC.`9110`.Message.Response(status: status, headers: headers, content: body)
            }
        }
    }
#endif
