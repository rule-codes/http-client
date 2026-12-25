#if canImport(Darwin)
    import HTTP
    import HTTP_Client

    extension HTTP.Client {
        final class Lease: Sendable {
            let buffer: HTTP.Client.Buffer

            init(_ buffer: HTTP.Client.Buffer) {
                self.buffer = buffer
            }

            deinit {
                buffer.stop()
            }
        }
    }
#endif
