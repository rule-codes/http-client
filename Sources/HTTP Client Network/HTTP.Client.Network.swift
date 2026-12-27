#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import Cardinal
    import Clock_Concurrency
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
            return trust { try TLS.Trust.platform() }
        }()

        static func trust<Failure: Swift.Error>(from read: () throws(Failure) -> TLS.Trust?) -> TLS.Trust {
            do throws(Failure) {
                if let trust = try read() { return trust }
            } catch {}
            return TLS.Trust(anchors: [])
        }

        static func outgoing(
            _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
            to endpoint: Endpoint
        ) throws(HTTP.Client.Error) -> [Byte] {
            var headers = request.headers
            let content = request.content ?? []
            guard request.trailers.isEmpty else {
                guard headers[.contentLength].isEmpty else { throw .malformed }
                if headers[.transferEncoding].isEmpty { headers.append(chunked) }
                var bytes = try head(request.method, headers, to: endpoint)
                bytes.append(contentsOf: try Upload.chunk(content))
                bytes.append(contentsOf: try Upload.last(request.trailers))
                return bytes
            }
            if request.content != nil, headers[.contentLength].isEmpty, headers[.transferEncoding].isEmpty {
                headers.append(IETF.RFC.`9110`.Field(name: .contentLength, value: .init(unchecked: "\(content.count)")))
            }
            var bytes = try head(request.method, headers, to: endpoint)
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
                try head(request.method, headers, to: endpoint),
                Upload(body: body, trailers: request.trailers, length: length)
            )
        }

        private static var chunked: IETF.RFC.`9110`.Field {
            IETF.RFC.`9110`.Field(name: .transferEncoding, value: .init(unchecked: "chunked"))
        }

        private static func head(
            _ method: IETF.RFC.`9110`.Method,
            _ fields: IETF.RFC.`9110`.Message.Headers,
            to endpoint: Endpoint
        ) throws(HTTP.Client.Error) -> [Byte] {
            var headers = fields
            if headers[.host].isEmpty {
                headers.append(IETF.RFC.`9110`.Field(name: .host, value: .init(unchecked: endpoint.authority)))
            }
            var bytes: [Byte] = []
            do throws(IETF.RFC.`9112`.Request.Head.Error) {
                let head = try IETF.RFC.`9112`.Request.Head(
                    line: IETF.RFC.`9112`.Request.Line(method: method, target: .origin(path: endpoint.path, query: endpoint.query)),
                    framing: headers
                )
                try IETF.RFC.`9112`.Request.Head.coder.serialize(head, into: &bytes)
            } catch {
                throw .malformed
            }
            return bytes
        }

        private static func deadline<Timer: Clock.`Protocol`<Duration>>(
            after timeout: Duration,
            on clock: Timer
        ) -> Clock.Deadline<Timer.Instant> {
            timeout < HTTP.Client.century ? .at(clock.now.advanced(by: max(timeout, .zero))) : .never
        }

        static func within<Value: Sendable>(
            _ timeout: Duration,
            clock: some Clock.`Protocol`<Duration>,
            after sent: AsyncStream<Void>? = nil,
            _ operation: @escaping @Sendable () async throws(HTTP.Client.Error) -> Value
        ) async throws(HTTP.Client.Error) -> Value {
            do throws(Clock.Interruption<HTTP.Client.Error>) {
                guard let sent else { return try await clock.within(deadline(after: timeout, on: clock), operation) }
                return try await clock.within(
                    deadline: {
                        for await _ in sent { return .at(clock.now) }
                        return deadline(after: timeout, on: clock)
                    },
                    work: operation
                )
            } catch {
                switch error {
                case .expired: throw .unreachable
                case .failed(let error): throw error
                }
            }
        }
    }

    extension HTTP.Client.Network {
        static func whole(
            _ request: IETF.RFC.`9110`.Message.Request<[Byte]>,
            at address: IP.Address?,
            limit: Cardinal,
            timeout: Duration,
            clock: some Clock.`Protocol`<Duration>,
            trusting trust: TLS.Trust = trust
        ) async throws(HTTP.Client.Error) -> IETF.RFC.`9110`.Message.Response<[Byte]> {
            let most = Int(clamping: limit.add.saturating(.one))
            let endpoint = try Endpoint(request.target, at: address)
            let outgoing = try outgoing(request, to: endpoint)
            let method = request.method
            return try await within(timeout, clock: clock) { () async throws(HTTP.Client.Error) in
                let connection = try await Connection.open(endpoint, sending: outgoing, answering: method, trusting: trust)
                let (status, headers) = try await connection.answered()
                var body: [Byte] = []
                do throws(HTTP.Client.Error) {
                    while body.count < most, let chunk = try await connection.next() {
                        body.append(contentsOf: chunk.prefix(most - body.count))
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
