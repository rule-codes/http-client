#if Sitemap
    public import HTTP
    public import HTTP_Client
    public import Sitemap

    extension Sitemap.Fetch.Error {
        public enum Reason: Sendable, Equatable {
            case client(HTTP.Client.Error)
            case status(Int)
            case parse(Sitemap.Parse.Error)
            case address
        }
    }

    extension Sitemap.Fetch.Error.Reason: Swift.Hashable {}
#endif
