public import HTTP
public import HTTP_Client

extension HTTP.Client.Redirect {
    // UNFROZEN: a redirect may get another follower
    public enum Follower: Swift.Sendable, Swift.Hashable {
        case client

        case session
    }
}
