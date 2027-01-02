#if Interface
    public import Async_Sequence
    public import Byte
    public import Either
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

        public func stream(
            uploading request: HTTP.Message.Request<Async.Sequence.Witness<[Byte], HTTP.Router.Error>>
        ) async throws(Either<HTTP.Router.Error, HTTP.Client.Error>) -> HTTP.Message.Response<HTTP.Client.Body> {
            let content = request.content.map { HTTP.Client.Body(Async.Sequence.Witness($0) { _ in HTTP.Client.Error.malformed }) }
            do throws(HTTP.Client.Error) {
                return try await stream(uploading: request.holding(content))
            } catch {
                throw .right(error)
            }
        }
    }
#endif
