#if Public
    public import HTTP
    public import HTTP_Client
    public import IETF_RFC_6761
    public import IP_Address

    extension HTTP.Client.Public {
        // UNFROZEN: a list of refusal kinds that will grow
        public enum Error: Swift.Error, Sendable, Equatable {
            case malformed
            case scheme
            case userinfo
            case unresolved
            case unsupportedAddressMechanism(versionFlag: Swift.String)
            case restricted(IP.Address)
            case reserved(IETF.RFC.`6761`.Name)
            case redirects
            case media
            case client(HTTP.Client.Error)
        }
    }
#endif
