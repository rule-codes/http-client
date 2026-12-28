#if Sitemap
    public import IETF_RFC_3986
    public import Sitemap

    extension Sitemap.Fetch {
        public enum Error: Swift.Error, Sendable, Equatable {
            case unreadable(IETF.RFC.`3986`.URI, Reason)
        }
    }

    extension Sitemap.Fetch.Error: Swift.Hashable {}
#endif
