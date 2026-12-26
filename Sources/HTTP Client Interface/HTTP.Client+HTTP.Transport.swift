#if Interface
    public import HTTP
    public import HTTP_Client
    public import HTTP_Router
    import IETF_RFC_3986
    public import IETF_RFC_9110
    public import HTTP_Router_Interface

    extension HTTP.Client: HTTP.Transport {
        public typealias Failure = HTTP.Client.Error

        public typealias Chunks = HTTP.Client.Body

        public func addressed(_ request: HTTP.Router.Request) -> Self {
            guard case .resource(let address) = request.target else { return self }
            return reaching(address)
        }
    }
#endif
