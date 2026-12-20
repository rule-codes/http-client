#if arch(wasm32)
    public import Byte
    public import HTTP
    public import HTTP_Client
    public import IETF_RFC_9110

    extension HTTP.Client {
        public static var fetch: Self {
            Self { request throws(HTTP.Client.Error) in
                let frame = HTTP.Client.Frame.request(request)
                let bytes = await withUnsafeContinuation { (continuation: UnsafeContinuation<[UInt8]?, Never>) in
                    let id = HTTP.Client.Fetch.Pending.add(continuation)
                    frame.withUnsafeBytes { buffer in
                        unsafe _send(id, buffer.baseAddress, Int32(buffer.count))
                    }
                }
                guard let bytes else { throw .unreachable }
                return try HTTP.Client.Frame.response(bytes)
            }
        }
    }

    @_extern(wasm, module: "http_client_fetch", name: "send")
    private func _send(_ id: Int32, _ pointer: UnsafeRawPointer?, _ count: Int32)
#endif
