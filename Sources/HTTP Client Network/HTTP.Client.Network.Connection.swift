#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import Clock_Concurrency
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
            private var answer: HTTP.Client.Network.Answer<Reader>?

            private var writer: Writer?

            private var closed = false

            private var upload: Task<Void, Never>?

            private var refused = false

            private(set) var failure: HTTP.Client.Error?

            private(set) var trailers = IETF.RFC.`9110`.Message.Trailers()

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
        ) async throws(HTTP.Client.Error) -> HTTP.Client.Network.Connection {
            let connection = HTTP.Client.Network.Connection()
            do throws(HTTP.Client.Error) {
                try await connection.connect(endpoint, answering: method)
                try await connection.transmit(request)
            } catch {
                await connection.close()
                if case .unsupportedAddressMechanism = error { throw error }
                if error == .malformed { throw error }
                throw .unreachable
            }
            return connection
        }

        func answered() async throws(HTTP.Client.Error) -> (IETF.RFC.`9110`.Status, IETF.RFC.`9110`.Message.Headers) {
            do throws(HTTP.Client.Error) {
                let head = try await head()
                let status = head.line.status
                refused = status.code >= 400
                return (status, head.headers)
            } catch {
                await close()
                throw error
            }
        }

        func send(
            _ body: HTTP.Client.Network.Upload,
            timeout: Duration,
            clock: some Clock.`Protocol`<Duration>
        ) -> AsyncStream<Bool> {
            let (ended, end) = AsyncStream<Bool>.makeStream()
            upload = Task {
                do throws(HTTP.Client.Error) {
                    try await body.run(over: self, timeout: timeout, clock: clock)
                    end.yield(false)
                } catch {
                    await abandon(error)
                    end.yield(true)
                }
                end.finish()
            }
            return ended
        }

        func sent(_ bytes: [Byte], within timeout: Duration, clock: some Clock.`Protocol`<Duration>) async -> Bool {
            do throws(HTTP.Client.Error) {
                try await HTTP.Client.Network.within(timeout, clock: clock) { () async throws(HTTP.Client.Error) in
                    try await self.transmit(bytes)
                }
                return true
            } catch {
                return false
            }
        }

        func next() async throws(HTTP.Client.Error) -> [Byte]? {
            if let failure { throw failure }
            guard !closed else { return nil }
            guard var answer = answer.take() else { throw .interrupted }
            var bytes: [Byte]?
            var failed = false
            var fields = IETF.RFC.`9110`.Message.Trailers()
            do throws(HTTP.Client.Error) {
                bytes = try await answer.next(trailers: &fields)
            } catch {
                failed = true
            }
            if let orphan = restore(answer) {
                await orphan.close()
                throw failure ?? .interrupted
            }
            guard !failed else {
                await close()
                throw failure ?? .interrupted
            }
            if bytes == nil {
                trailers = fields
                await settle()
                await close()
                if let failure { throw failure }
                if Task.isCancelled { throw .interrupted }
            }
            return bytes
        }

        func close() async {
            closed = true
            upload?.cancel()
            await shut()
        }

        private func abandon(_ error: HTTP.Client.Error) async {
            guard !closed else { return }
            failure = error
            closed = true
            await shut()
        }

        private func settle() async {
            guard let upload else { return }
            if refused { upload.cancel() }
            await withTaskCancellationHandler {
                await upload.value
            } onCancel: {
                upload.cancel()
            }
        }

        private func shut() async {
            if let writer = writer.take() {
                do throws(Failure) { try await writer.finish() } catch {}
            }
            if let answer = answer.take() {
                await answer.close()
            }
        }

        private func restore(
            _ taken: consuming HTTP.Client.Network.Answer<Reader>
        ) -> HTTP.Client.Network.Answer<Reader>? {
            guard !closed, answer == nil else { return taken }
            answer = consume taken
            return nil
        }

        private func restore(writer taken: consuming Writer) -> Writer? {
            guard !closed, writer == nil else { return taken }
            writer = consume taken
            return nil
        }
    }

    extension HTTP.Client.Network.Connection {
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
                answer = HTTP.Client.Network.Answer(.left(socket.reader), answering: method)
                writer = .left(socket.writer)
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
            answer = HTTP.Client.Network.Answer(.right(secure.reader), answering: method)
            writer = .right(secure.writer)
        }

        private func head() async throws(HTTP.Client.Error) -> IETF.RFC.`9112`.Response.Head {
            guard var answer = answer.take() else { throw .unreachable }
            var head: IETF.RFC.`9112`.Response.Head?
            do throws(HTTP.Client.Error) {
                head = try await answer.head()
            } catch {
                head = nil
            }
            if let orphan = restore(answer) {
                await orphan.close()
                throw .unreachable
            }
            guard let head else { throw .unreachable }
            return head
        }

        private func transmit(_ bytes: [Byte]) async throws(HTTP.Client.Error) {
            guard var writer = writer.take() else { throw .unreachable }
            var failed = false
            do throws(Failure) {
                try await writer.write(bytes.span)
            } catch {
                failed = true
            }
            if let orphan = restore(writer: writer) {
                do throws(Failure) { try await orphan.finish() } catch {}
                throw .unreachable
            }
            guard !failed else { throw .unreachable }
        }
    }
#endif
