#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import HTTP
    import HTTP_Client
    import Socket
    import Stream
    import TLS

    extension HTTP.Client.Network.Connection {
        struct Halves: ~Copyable {
            var answer: HTTP.Client.Network.Answer<Reader>
            var writer: Writer
        }
    }

    extension HTTP.Client.Network.Connection.Halves {
        consuming func shut() async {
            do throws(HTTP.Client.Network.Connection.Failure) { try await writer.finish() } catch {}
            await answer.close()
        }
    }
#endif
