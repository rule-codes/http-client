#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import Clock_Concurrency
    import HTTP
    import HTTP_Client
    import IETF_RFC_9110
    import IETF_RFC_9112

    extension HTTP.Client.Network {
        struct Upload: Sendable {
            let body: HTTP.Client.Body

            let trailers: IETF.RFC.`9110`.Message.Trailers

            let length: Int?
        }
    }

    extension HTTP.Client.Network.Upload {
        static func chunk(_ piece: [Byte]) throws(HTTP.Client.Error) -> [Byte] {
            try serialized { bytes throws(IETF.RFC.`9112`.Transfer.Coding.Chunked.Error) in
                try IETF.RFC.`9112`.Transfer.Coding.Chunked.coder.serialize(chunk: piece, into: &bytes)
            }
        }

        static func last(_ trailers: IETF.RFC.`9110`.Message.Trailers) throws(HTTP.Client.Error) -> [Byte] {
            let framing: [IETF.RFC.`9110`.Field.Name] = [.contentLength, .transferEncoding, .host, .init(unchecked: "Trailer")]
            guard !trailers.contains(where: { framing.contains($0.name) }) else { throw .malformed }
            return try serialized { bytes throws(IETF.RFC.`9112`.Transfer.Coding.Chunked.Error) in
                try IETF.RFC.`9112`.Transfer.Coding.Chunked.coder.serialize(last: trailers, into: &bytes)
            }
        }

        private static func serialized(
            _ write: (inout [Byte]) throws(IETF.RFC.`9112`.Transfer.Coding.Chunked.Error) -> Void
        ) throws(HTTP.Client.Error) -> [Byte] {
            var bytes: [Byte] = []
            do throws(IETF.RFC.`9112`.Transfer.Coding.Chunked.Error) { try write(&bytes) } catch { throw .malformed }
            return bytes
        }

        @concurrent func run(
            over connection: HTTP.Client.Network.Connection,
            timeout: Duration,
            clock: some Clock.`Protocol`<Duration>
        ) async throws(HTTP.Client.Error) {
            var reader = body.makeAsyncIterator()
            var remaining = length
            while let piece = try await reader.next() {
                guard !Task.isCancelled else { return }
                guard !piece.isEmpty else { continue }
                if let left = remaining {
                    guard piece.count <= left else { throw .malformed }
                    remaining = left - piece.count
                }
                let bytes = length == nil ? try Self.chunk(piece) : piece
                guard await connection.sent(bytes, within: timeout, clock: clock) else { return }
            }
            guard !Task.isCancelled else { return }
            let appended = await reader.trailers()
            let all = IETF.RFC.`9110`.Message.Trailers(Array(trailers) + Array(appended))
            if let remaining {
                guard remaining == 0, all.isEmpty else { throw .malformed }
                return
            }
            _ = await connection.sent(try Self.last(all), within: timeout, clock: clock)
        }
    }
#endif
