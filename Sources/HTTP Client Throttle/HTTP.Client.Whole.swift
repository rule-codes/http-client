#if Throttle
    public import HTTP
    public import HTTP_Client

    extension HTTP.Client {
        @frozen public struct Whole: Hashable {
            public init() {}
        }
    }
#endif
