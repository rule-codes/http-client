#if Socket && !AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import HTTP
    import HTTP_Client
    import IETF_RFC_768
    import IETF_RFC_3986
    import IETF_RFC_9110
    import IETF_RFC_9112
    import IP_Address
    import Socket
    import Socket_Event
    import Socket_IP_Address
    import TLS

    extension HTTP.Client.Network {
        actor Connection {
            private var stream: Stream.Duplex<Reader, Writer>?

            private var buffered: [Byte] = []

            private var framing: Framing = .done

            private var closed = false

            private init() {}
        }
    }

    extension HTTP.Client.Network.Connection {
        typealias Reader = Either<Socket.Reader, TLS.Reader<Socket.Reader>>

        typealias Writer = Either<Socket.Writer, TLS.Writer<Socket.Writer>>

        typealias Failure = Either<Socket.Failure, TLS.Failure<Socket.Failure>>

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
            closed = true
            framing = .done
            buffered = []
            guard let connection = stream.take() else { return }
            await Self.shut(connection)
        }

        private func restore(
            _ connection: consuming Stream.Duplex<Reader, Writer>
        ) -> Stream.Duplex<Reader, Writer>? {
            guard !closed, stream == nil else { return connection }
            stream = consume connection
            return nil
        }

        private static func shut(_ connection: consuming Stream.Duplex<Reader, Writer>) async {
            do throws(Failure) { try await connection.writer.finish() } catch {}
            await connection.reader.close()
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
            let addresses = try await endpoint.addresses().map { Socket.Address($0, port: IETF.RFC.`768`.Port(endpoint.port.value)) }
            let io: IO<Socket.Capabilities>
            do throws(Socket.Failure) { io = .events(on: try .shared()) } catch { throw .unreachable }
            let socket: Socket.Connection
            do throws(Socket.Unreachable) {
                socket = try await Socket.connect(toFirstOf: addresses, io: io)
            } catch {
                throw .unreachable
            }
            guard endpoint.secure else {
                stream = Stream.Duplex(reader: .left(socket.reader), writer: .left(socket.writer))
                return
            }
            let reference = try endpoint.reference()
            let client = TLS.Client(verification: .trusted(HTTP.Client.Network.trust))
            let connection: TLS.Connection<Socket.Reader, Socket.Writer>
            do throws(TLS.Failure<Socket.Failure>) {
                connection = try await client.connect(socket, to: reference)
            } catch {
                throw .unreachable
            }
            let secure = connection.stream
            stream = Stream.Duplex(reader: .right(secure.reader), writer: .right(secure.writer))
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
            guard var connection = stream.take() else { return [] }
            let buffer = UnsafeMutableBufferPointer<Byte>.allocate(capacity: Self.chunk)
            defer { unsafe buffer.deallocate() }
            var output = unsafe OutputSpan(buffer: buffer, initializedCount: 0)
            var failed = false
            do throws(Failure) {
                _ = try await connection.reader.read(into: &output)
            } catch {
                failed = true
            }
            let count = unsafe output.finalize(for: buffer)
            if let orphan = restore(connection) {
                await Self.shut(orphan)
                throw .interrupted
            }
            guard !failed else { throw .interrupted }
            return unsafe Array(buffer[..<count])
        }

        private func transmit(_ bytes: [Byte]) async throws(HTTP.Client.Error) {
            guard var connection = stream.take() else { throw .unreachable }
            var failed = false
            do throws(Failure) {
                try await connection.writer.write(bytes.span)
            } catch {
                failed = true
            }
            if let orphan = restore(connection) {
                await Self.shut(orphan)
                throw .unreachable
            }
            guard !failed else { throw .unreachable }
        }
    }
#endif
