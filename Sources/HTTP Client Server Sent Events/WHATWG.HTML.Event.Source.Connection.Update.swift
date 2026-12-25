#if ServerSentEvents
    public import IETF_RFC_9110
    public import WHATWG_HTML
    public import WHATWG_HTML_Server_Sent_Events

    extension WHATWG.HTML.Event.Source.Connection {
        // UNFROZEN: a connection may tell more
        public enum Update: Hashable, Sendable {
            case opened(IETF.RFC.`9110`.Message.Headers)

            case event(WHATWG.HTML.Event.Stream.Event)

            case comment(String)

            case reconnecting(after: Duration, because: Interruption)
        }
    }

    extension WHATWG.HTML.Event.Source.Connection.Update {
        init(_ part: WHATWG.HTML.Event.Stream.Part) {
            switch part {
            case .event(let event): self = .event(event)
            case .comment(let text): self = .comment(text)
            }
        }
    }
#endif
