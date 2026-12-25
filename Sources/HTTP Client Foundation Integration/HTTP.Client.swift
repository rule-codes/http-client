#if canImport(Darwin) || canImport(FoundationNetworking)
    public import Foundation
    #if canImport(FoundationNetworking)
        public import FoundationNetworking
    #endif
    public import HTTP
    public import HTTP_Client

    extension HTTP.Client {
        public static func foundation(
            relativeTo base: URL? = nil,
            session: URLSession = .shared,
            timeout: Duration? = nil,
            redirects: HTTP.Client.Redirect.Follower = .client,
            adjusting adjust: @escaping @Sendable (inout URLRequest) -> Void = { _ in },
            failing failed: @escaping @Sendable (any Swift.Error) -> Void = { _ in }
        ) -> Self {
            Self(
                streaming: .foundation(
                    relativeTo: base,
                    session: session,
                    timeout: timeout,
                    redirects: redirects,
                    adjusting: adjust,
                    failing: failed
                )
            )
        }
    }
#endif
