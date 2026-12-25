#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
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
        static let chunk = 16 * 1024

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
            var headers = request.headers
            let content = request.content ?? []
            guard request.trailers.isEmpty else {
                guard headers[.contentLength].isEmpty else { throw .malformed }
                if headers[.transferEncoding].isEmpty { headers.append(chunked) }
                var bytes = try head(request.method, request.target, headers, to: endpoint)
                bytes.append(contentsOf: try Upload.chunk(content))
                bytes.append(contentsOf: try Upload.last(request.trailers))
                return bytes
            }
            if request.content != nil, headers[.contentLength].isEmpty, headers[.transferEncoding].isEmpty {
                headers.append(IETF.RFC.`9110`.Field(name: .contentLength, value: .init(unchecked: "\(content.count)")))
            }
            var bytes = try head(request.method, request.target, headers, to: endpoint)
            bytes.append(contentsOf: content)
            return bytes
        }

        static func outgoing(
            uploading request: IETF.RFC.`9110`.Message.Request<HTTP.Client.Body>,
            _ body: HTTP.Client.Body,
            to endpoint: Endpoint
        ) throws(HTTP.Client.Error) -> (head: [Byte], upload: Upload) {
            var headers = request.headers
            var length: Int?
            if let field = headers[.contentLength].first {
                guard let declared = Int(field.description), declared >= 0, headers[.transferEncoding].isEmpty, request.trailers.isEmpty
                else { throw .malformed }
                length = declared
            } else if headers[.transferEncoding].isEmpty {
                headers.append(chunked)
            }
            return (
                try head(request.method, request.target, headers, to: endpoint),
                Upload(body: body, trailers: request.trailers, length: length)
            )
        }

        private static var chunked: IETF.RFC.`9110`.Field {
            IETF.RFC.`9110`.Field(name: .transferEncoding, value: .init(unchecked: "chunked"))
        }

        private static func head(
            _ method: IETF.RFC.`9110`.Method,
            _ target: IETF.RFC.`9110`.Target,
            _ fields: IETF.RFC.`9110`.Message.Headers,
            to endpoint: Endpoint
        ) throws(HTTP.Client.Error) -> [Byte] {
            guard case .resource(let address) = target else { throw .malformed }
            let path: IETF.RFC.`3986`.URI.Path
            if !address.path.isEmpty {
                path = address.path
            } else {
                do throws(IETF.RFC.`3986`.URI.Path.Error) {
                    path = try IETF.RFC.`3986`.URI.Path("/")
                } catch {
                    throw .malformed
                }
            }
            var headers = fields
            if headers[.host].isEmpty {
                headers.append(IETF.RFC.`9110`.Field(name: .host, value: .init(unchecked: endpoint.authority)))
            }
            var bytes: [Byte] = []
            do throws(IETF.RFC.`9112`.Request.Head.Error) {
                let head = try IETF.RFC.`9112`.Request.Head(
                    line: IETF.RFC.`9112`.Request.Line(method: method, target: .origin(path: path, query: address.query)),
                    framing: headers
                )
                try IETF.RFC.`9112`.Request.Head.coder.serialize(head, into: &bytes)
            } catch {
                throw .malformed
            }
            return bytes
        }

        static func within<Value: Sendable>(
            _ timeout: Duration,
            clock: some Clock<Duration>,
            after sent: AsyncStream<Bool>? = nil,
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
                    if let sent {
                        for await abandoned in sent where abandoned { return nil }
                    }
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
                let connection = try await Connection.open(endpoint, sending: outgoing, answering: method)
                let (status, headers) = try await connection.answered()
                var body: [Byte] = []
                do throws(HTTP.Client.Error) {
                    while body.count <= limit, let chunk = try await connection.next() {
                        body.append(contentsOf: chunk.prefix(limit + 1 - body.count))
                    }
                } catch {
                    throw .unreachable
                }
                let trailers = await connection.trailers
                await connection.close()
                return IETF.RFC.`9110`.Message.Response(status: status, headers: headers, content: body, trailers: trailers)
            }
        }
    }
#endif
