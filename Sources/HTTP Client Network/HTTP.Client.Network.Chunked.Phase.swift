#if Socket && !AsyncHTTPClient && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import HTTP
    import HTTP_Client

    extension HTTP.Client.Network.Chunked {
        enum Phase: Sendable {
            case size
            case data(Int)
            case end
            case trailer
            case finished
        }
    }
#endif
