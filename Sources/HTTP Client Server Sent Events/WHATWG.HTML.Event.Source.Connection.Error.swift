#if ServerSentEvents
    public import HTTP
    public import HTTP_Client
    public import WHATWG_HTML
    public import WHATWG_HTML_Server_Sent_Events

    extension WHATWG.HTML.Event.Source.Connection {
        // UNFROZEN: a list of failure kinds that will grow
        public enum Error: Swift.Error, Equatable, Sendable {
            case refused(WHATWG.HTML.Event.Source.Refusal)

            case failed(HTTP.Client.Redirect.Error)

            case cancelled
        }
    }

    extension WHATWG.HTML.Event.Source.Connection.Error: Swift.Hashable {}
#endif
