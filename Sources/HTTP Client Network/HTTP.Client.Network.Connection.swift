#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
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
            private var halves: Halves?

            private var closed = false

            private init() {}
        }
    }

    extension HTTP.Client.Network.Connection {
        typealias Reader = Either<Socket.Reader, TLS.Reader<Socket.Reader>>

        typealias Writer = Either<Socket.Writer, TLS.Writer<Socket.Writer>>

        typealias Failure = Either<Socket.Failure, TLS.Failure<Socket.Failure>>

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
            guard !closed else { return nil }
            guard var halves = halves.take() else { throw .interrupted }
            var bytes: [Byte]?
            var failed = false
            do throws(HTTP.Client.Error) {
                bytes = try await halves.answer.next()
            } catch {
                failed = true
            }
            if let orphan = restore(halves) {
                await orphan.shut()
                throw .interrupted
            }
            guard !failed else {
                await close()
                throw .interrupted
            }
            if bytes == nil { await close() }
            return bytes
        }

        func close() async {
            closed = true
            guard let halves = halves.take() else { return }
            await halves.shut()
        }

        private func restore(_ taken: consuming Halves) -> Halves? {
            guard !closed, halves == nil else { return taken }
            halves = consume taken
            return nil
        }
    }

    extension HTTP.Client.Network.Connection {
        private func start(
            _ endpoint: HTTP.Client.Network.Endpoint,
            sending request: [Byte],
            answering method: IETF.RFC.`9110`.Method
        ) async throws(HTTP.Client.Error) -> (IETF.RFC.`9110`.Status, IETF.RFC.`9110`.Message.Headers) {
            try await connect(endpoint, answering: method)
            do throws(HTTP.Client.Error) {
                try await transmit(request)
            } catch {
                throw .unreachable
            }
            let head = try await head()
            return (head.line.status, head.headers)
        }

        private func connect(
            _ endpoint: HTTP.Client.Network.Endpoint,
            answering method: IETF.RFC.`9110`.Method
        ) async throws(HTTP.Client.Error) {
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
                halves = Halves(
                    answer: HTTP.Client.Network.Answer(.left(socket.reader), answering: method),
                    writer: .left(socket.writer)
                )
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
            halves = Halves(
                answer: HTTP.Client.Network.Answer(.right(secure.reader), answering: method),
                writer: .right(secure.writer)
            )
        }

        private func head() async throws(HTTP.Client.Error) -> IETF.RFC.`9112`.Response.Head {
            guard var halves = halves.take() else { throw .unreachable }
            var head: IETF.RFC.`9112`.Response.Head?
            do throws(HTTP.Client.Error) {
                head = try await halves.answer.head()
            } catch {
                head = nil
            }
            if let orphan = restore(halves) {
                await orphan.shut()
                throw .unreachable
            }
            guard let head else { throw .unreachable }
            return head
        }

        private func transmit(_ bytes: [Byte]) async throws(HTTP.Client.Error) {
            guard var halves = halves.take() else { throw .unreachable }
            var failed = false
            do throws(Failure) {
                try await halves.writer.write(bytes.span)
            } catch {
                failed = true
            }
            if let orphan = restore(halves) {
                await orphan.shut()
                throw .unreachable
            }
            guard !failed else { throw .unreachable }
        }
    }
#endif
