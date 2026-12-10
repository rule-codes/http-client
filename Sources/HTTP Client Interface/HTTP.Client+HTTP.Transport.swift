#if Interface
    public import HTTP
    public import HTTP_Client
    public import HTTP_Router_Interface

    extension HTTP.Client: HTTP.Transport {
        public typealias Failure = HTTP.Client.Error

        public typealias Chunks = HTTP.Client.Body
    }
#endif
