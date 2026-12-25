#if ServerSentEvents
    import Byte
    import HTTP
    import HTTP_Client
    import WHATWG_HTML
    import WHATWG_HTML_Server_Sent_Events

    extension WHATWG.HTML.Event.Source.Connection {
        actor Reading {
            private let reader: HTTP.Client.Reader

            init(_ body: HTTP.Client.Body) {
                self.reader = body.makeAsyncIterator()
            }
        }
    }

    extension WHATWG.HTML.Event.Source.Connection.Reading {
        func next() async throws(HTTP.Client.Error) -> [Byte]? {
            var reader = reader
            return try await reader.next()
        }
    }
#endif
