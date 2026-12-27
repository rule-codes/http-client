#if ServerSentEvents
    public import Cardinal
    import Throttle
    public import WHATWG_HTML
    public import WHATWG_HTML_Server_Sent_Events

    extension WHATWG.HTML.Event.Source.Connection {
        // UNFROZEN: a pause may state more rules
        public struct Pause: Hashable, Sendable {
            public let ceiling: Duration

            public let jitter: Double

            public let reset: Duration

            public init(ceiling: Duration = .seconds(30), jitter: Double = 0.5, reset: Duration = .zero) {
                self.ceiling = ceiling
                self.jitter = jitter
                self.reset = reset
            }
        }
    }

    extension WHATWG.HTML.Event.Source.Connection.Pause {
        public func delay(
            from reconnectionTime: Duration,
            after strikes: Cardinal,
            using random: inout some RandomNumberGenerator
        ) -> Duration {
            let grown = grown(from: reconnectionTime, after: strikes)
            guard jitter > 0 else { return grown }
            let nanoseconds = grown.attoseconds / 1_000_000_000
            let added = min(Int128(Double(nanoseconds) * Double.random(in: 0...min(jitter, 1), using: &random)), nanoseconds)
            let sum = grown.attoseconds.addingReportingOverflow(added &* 1_000_000_000)
            return sum.overflow ? grown : Duration(attoseconds: sum.partialValue)
        }

        func grown(from reconnectionTime: Duration, after strikes: Cardinal) -> Duration {
            guard strikes > .one else { return max(reconnectionTime, .zero) }
            let first = max(reconnectionTime, .milliseconds(1))
            do throws(Throttle.Error) {
                return try Throttle.Backoff(first: first, ceiling: max(ceiling, first)).delay(after: strikes)
            } catch {
                return reconnectionTime
            }
        }
    }
#endif
