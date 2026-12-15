#if Socket && !AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import HTTP
    import HTTP_Client
    import IETF_RFC_9110
    import IETF_RFC_9112
    import IP_Address
    import Socket
    import Socket_IP_Address
    import Span
    import TLS

    extension HTTP.Client.Network {
        actor Connection {
            private var plain: Socket.TCP.Connection?

            private var secure: TLS.Connection?

            private var buffered: [Byte] = []

            private var framing: Framing = .done

            private init() {}
        }
    }

    extension HTTP.Client.Network.Connection {
        static let chunk = 16 * 1024

        static func open(
            _ endpoint: HTTP.Client.Network.Endpoint,
            sending request: [Byte],
            answering method: IETF.RFC.`9110`.Method
        ) async throws(HTTP.Client.Error) -> (
            connection: HTTP.Client.Network.Connection,
            status: IETF.RFC.`9110`.Status,
            headers: IETF.RFC.`9110`.Message.Headers
        ) {
            let connection = HTTP.Client.Network.Connection()
            do throws(HTTP.Client.Error) {
                let (status, headers) = try await connection.start(endpoint, sending: request, answering: method)
                return (connection, status, headers)
            } catch {
                await connection.close()
                throw error
            }
        }

        func next() async throws(HTTP.Client.Error) -> [Byte]? {
            do throws(HTTP.Client.Error) {
                guard let bytes = try await advance() else {
                    await close()
                    return nil
                }
                return bytes
            } catch {
                await close()
                throw .interrupted
            }
        }

        func close() async {
            framing = .done
            buffered = []
            if let connection = secure.take() {
                await connection.close()
            }
            if let connection = plain.take() {
                await connection.close()
            }
        }
    }

    extension HTTP.Client.Network.Connection {
        private func start(
            _ endpoint: HTTP.Client.Network.Endpoint,
            sending request: [Byte],
            answering method: IETF.RFC.`9110`.Method
        ) async throws(HTTP.Client.Error) -> (IETF.RFC.`9110`.Status, IETF.RFC.`9110`.Message.Headers) {
            try await connect(endpoint)
            do throws(HTTP.Client.Error) {
                try await transmit(request)
            } catch {
                throw .unreachable
            }
            let head = try await head(answering: method)
            switch head.length {
            case .none: framing = .done
            case .length(let count): framing = .length(Int(clamping: count))
            case .chunked: framing = .chunked(HTTP.Client.Network.Chunked())
            case .untilClose, .tunnel: framing = .untilClose
            }
            return (head.line.status, head.headers)
        }

        private func connect(_ endpoint: HTTP.Client.Network.Endpoint) async throws(HTTP.Client.Error) {
            guard let io = HTTP.Client.Network.io else { throw .unreachable }
            var socket: Socket.TCP.Connection?
            for address in try await endpoint.addresses() {
                do throws(Socket.Error) {
                    socket = try await Socket.TCP.Connection.connect(to: address, port: endpoint.port, io: io)
                    break
                } catch {
                    continue
                }
            }
            guard let socket = socket.take() else { throw .unreachable }
            guard endpoint.secure else {
                plain = consume socket
                return
            }
            let reference: IETF.RFC.`9525`.Reference
            do throws(HTTP.Client.Error) {
                reference = try endpoint.reference()
            } catch {
                await socket.close()
                throw error
            }
            let client = TLS.Client(verification: .trusted(HTTP.Client.Network.trust))
            do throws(TLS.Error) {
                secure = try await client.connect(socket, to: reference)
            } catch {
                throw .unreachable
            }
        }

        private func head(
            answering method: IETF.RFC.`9110`.Method
        ) async throws(HTTP.Client.Error) -> IETF.RFC.`9112`.Response.Head {
            var coder = IETF.RFC.`9112`.Message.Coder()
            while true {
                let parsed: IETF.RFC.`9112`.Response.Head?
                do throws(IETF.RFC.`9112`.Message.Coder.Error) {
                    parsed = try coder.response(answering: method)
                } catch {
                    throw .unreachable
                }
                if let parsed {
                    let code = parsed.line.status.code
                    guard code < 100 || code > 199 || code == 101 else { continue }
                    buffered = coder.take()
                    return parsed
                }
                let bytes: [Byte]
                do throws(HTTP.Client.Error) {
                    bytes = try await receive()
                } catch {
                    throw .unreachable
                }
                guard !bytes.isEmpty else { throw .unreachable }
                do throws(IETF.RFC.`9112`.Message.Coder.Error) {
                    try coder.append(bytes, accumulating: .head)
                } catch {
                    throw .unreachable
                }
            }
        }

        private func advance() async throws(HTTP.Client.Error) -> [Byte]? {
            while true {
                switch framing {
                case .done:
                    return nil

                case .length(let remaining):
                    guard remaining > 0 else {
                        framing = .done
                        return nil
                    }
                    let bytes = try await available()
                    guard !bytes.isEmpty else { throw .interrupted }
                    let taken = Array(bytes.prefix(remaining))
                    framing = .length(remaining - taken.count)
                    return taken

                case .untilClose:
                    let bytes = try await available()
                    guard !bytes.isEmpty else {
                        framing = .done
                        return nil
                    }
                    return bytes

                case .chunked(var decoder):
                    let data = try decoder.decode(&buffered)
                    framing = decoder.finished ? .done : .chunked(decoder)
                    if !data.isEmpty { return data }
                    if decoder.finished { return nil }
                    let bytes = try await receive()
                    guard !bytes.isEmpty else { throw .interrupted }
                    buffered.append(contentsOf: bytes)
                }
            }
        }

        private func available() async throws(HTTP.Client.Error) -> [Byte] {
            guard buffered.isEmpty else {
                defer { buffered = [] }
                return buffered
            }
            return try await receive()
        }
    }

    extension HTTP.Client.Network.Connection {
        private func receive() async throws(HTTP.Client.Error) -> [Byte] {
            if var connection = secure.take() {
                do throws(TLS.Error) {
                    let bytes = try await connection.read()
                    secure = consume connection
                    return bytes ?? []
                } catch {
                    secure = consume connection
                    guard case .closed = error else { throw .interrupted }
                    return []
                }
            }
            guard let connection = plain.take() else { return [] }
            let buffer = UnsafeMutableBufferPointer<Byte>.allocate(capacity: Self.chunk)
            defer { unsafe buffer.deallocate() }
            var output = unsafe Span<Byte>.Output(buffer: buffer, initializedCount: 0)
            let count: Int
            do throws(Socket.Error) {
                count = Int(bitPattern: try await connection.read(into: &output))
            } catch {
                plain = consume connection
                throw .interrupted
            }
            _ = consume output
            plain = consume connection
            return unsafe Array(buffer[..<count])
        }

        private func transmit(_ bytes: [Byte]) async throws(HTTP.Client.Error) {
            if var connection = secure.take() {
                do throws(TLS.Error) {
                    try await connection.write(bytes)
                    secure = consume connection
                } catch {
                    secure = consume connection
                    throw .unreachable
                }
                return
            }
            guard let connection = plain.take() else { throw .unreachable }
            var offset = 0
            do throws(Socket.Error) {
                while offset < bytes.count {
                    let rest = Array(bytes[offset...])
                    offset += Int(bitPattern: try await connection.write(from: rest.span))
                }
            } catch {
                plain = consume connection
                throw .unreachable
            }
            plain = consume connection
        }
    }
#endif
