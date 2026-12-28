#if ServerSentEvents
    import Byte
    import Cardinal
    import Clock_Concurrency
    import HTTP
    import HTTP_Client
    import IETF_RFC_9110
    public import WHATWG_HTML
    public import WHATWG_HTML_Server_Sent_Events

    extension WHATWG.HTML.Event.Source.Connection {
        // UNFROZEN: the state of a connection; it changes with the implementation
        public struct Iterator {
            let connection: WHATWG.HTML.Event.Source.Connection

            public private(set) var source: WHATWG.HTML.Event.Source

            var random: any RandomNumberGenerator & Sendable

            var reading: Reading?

            var pending: ArraySlice<WHATWG.HTML.Event.Stream.Part>

            var strikes: Cardinal

            var opened: Clock.`Any`<Duration>.Instant?

            var resumption: Clock.`Any`<Duration>.Instant?

            init(_ connection: WHATWG.HTML.Event.Source.Connection) {
                self.connection = connection
                self.source = connection.source
                self.random = connection.random
                self.reading = nil
                self.pending = []
                self.strikes = .zero
                self.opened = nil
                self.resumption = nil
            }
        }
    }

    extension WHATWG.HTML.Event.Source.Connection.Iterator: AsyncIteratorProtocol {
        public typealias Element = WHATWG.HTML.Event.Source.Connection.Update

        public typealias Failure = WHATWG.HTML.Event.Source.Connection.Error

        public mutating func next() async throws(Failure) -> Element? {
            while true {
                if let part = pending.popFirst() { return Element(part) }
                guard source.state != .closed else { return nil }
                guard let reading else { return try await open() }
                let chunk: [Byte]??
                do throws(HTTP.Client.Error) {
                    chunk = try await connection.heard { () async throws(HTTP.Client.Error) in try await reading.next() }
                } catch {
                    return try reconnect(because: .failed(error))
                }
                switch chunk {
                case .some(.some(let bytes)): pending = ArraySlice(source.receive(bytes.lazy.map(\.bitPattern)))
                case .some(.none): return try reconnect(because: .ended)
                case .none: return try reconnect(because: .silent)
                }
            }
        }
    }

    extension WHATWG.HTML.Event.Source.Connection.Iterator {
        private mutating func open() async throws(Failure) -> Element? {
            try await rest()
            let connection = connection
            var prepared = connection.request
            source.prepare(&prepared.headers)
            let request = prepared
            let response: IETF.RFC.`9110`.Message.Response<HTTP.Client.Body>?
            do throws(HTTP.Client.Redirect.Error) {
                response = try await connection.heard { () async throws(HTTP.Client.Redirect.Error) in
                    try await connection.answer(to: request)
                }
            } catch {
                switch error {
                case .client(let failure) where failure == .unreachable || failure == .interrupted:
                    return try reconnect(because: .failed(failure))

                case .client, .relative, .location, .insecure, .origin, .circle, .limit:
                    throw close(.failed(error))
                }
            }
            guard let response else { return try reconnect(because: .silent) }
            do throws(WHATWG.HTML.Event.Source.Refusal) {
                try source.open(response.status, response.headers)
            } catch {
                guard error != .status(.noContent) else { return nil }
                throw .refused(error)
            }
            reading = WHATWG.HTML.Event.Source.Connection.Reading(response.content ?? HTTP.Client.Body(chunks: []))
            opened = connection.clock.now
            return .opened(response.headers)
        }

        private mutating func rest() async throws(Failure) {
            guard let resumption else { return }
            do {
                try await connection.clock.sleep(until: resumption, tolerance: nil)
            } catch {
                throw close(.cancelled)
            }
            self.resumption = nil
        }

        private mutating func reconnect(
            because interruption: WHATWG.HTML.Event.Source.Connection.Interruption
        ) throws(Failure) -> Element {
            guard !Task.isCancelled else { throw close(.cancelled) }
            let now = connection.clock.now
            if let opened, opened.duration(to: now) >= connection.pause.reset { strikes = .zero }
            strikes = strikes.add.saturating(.one)
            opened = nil
            reading = nil
            source.reestablish()
            let delay = connection.pause.delay(from: source.reconnectionTime, after: strikes, using: &random)
            resumption = now.advanced(by: min(delay, HTTP.Client.century))
            return .reconnecting(after: delay, because: interruption)
        }

        private mutating func close(_ error: Failure) -> Failure {
            source.close()
            reading = nil
            return error
        }
    }

    extension WHATWG.HTML.Event.Source.Connection.Iterator: Swift.Sendable {}
#endif
