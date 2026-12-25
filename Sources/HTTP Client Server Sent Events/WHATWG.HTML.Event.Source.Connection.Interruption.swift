#if ServerSentEvents
    public import HTTP
    public import HTTP_Client
    public import WHATWG_HTML
    public import WHATWG_HTML_Server_Sent_Events

    extension WHATWG.HTML.Event.Source.Connection {
        // UNFROZEN: a list of causes that will grow
        public enum Interruption: Hashable, Sendable {
            case ended

            case silent

            case failed(HTTP.Client.Error)
        }
    }
#endif
