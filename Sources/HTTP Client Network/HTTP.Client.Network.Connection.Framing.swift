#if Socket && !AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import HTTP
    import HTTP_Client

    extension HTTP.Client.Network.Connection {
        enum Framing: Sendable {
            case length(Int)
            case chunked(HTTP.Client.Network.Chunked)
            case untilClose
            case done
        }
    }
#endif
