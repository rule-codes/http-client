#if canImport(Darwin)
    import Foundation
    import HTTP
    import HTTP_Client

    extension HTTP.Client.Pump {
        final class Signal: NSObject, Sendable {
            let space: AsyncStream<Void>

            let free: AsyncStream<Void>.Continuation

            override init() {
                (space, free) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
                super.init()
            }
        }
    }

    extension HTTP.Client.Pump.Signal: StreamDelegate {
        func stream(_ aStream: Foundation.Stream, handle eventCode: Foundation.Stream.Event) {
            if eventCode.contains(.hasSpaceAvailable) { free.yield() }
            if eventCode.contains(.errorOccurred) || eventCode.contains(.endEncountered) { free.finish() }
        }
    }
#endif
