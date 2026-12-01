#if Public
    public import HTTP
    public import HTTP_Client
    public import IP_Address

    extension HTTP.Client.Public {
        public enum Error: Swift.Error, Sendable, Equatable {
            /// The address is not an absolute URI with a host, its host is not a domain name,
            /// or a redirect has no `Location` that resolves against the address.
            case malformed
            /// The address's scheme is neither `http` nor `https`.
            case scheme
            /// The address holds user information.
            case userinfo
            /// The resolver failed or found no address for the host.
            case unresolved
            /// The host has an address that is not globally reachable.
            case restricted(IP.Address)
            /// The fetch would follow more redirects than the policy allows.
            case redirects
            /// The final response has no `Content-Type`, or one the policy does not admit.
            case media
            /// The client failed.
            case client(HTTP.Client.Error)
        }
    }
#endif
