#if Socket && (os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Linux) || os(Android))
    import Byte
    import Cardinal
    import HTTP
    import HTTP_Client
    import IETF_RFC_9110
    import IETF_RFC_9112
    import Stream

    extension HTTP.Client.Network {
        enum Answer<Below: Stream.Reader & ~Copyable>: ~Copyable where Below.End == Void {
            case framed(Stream.Messages<Below, IETF.RFC.`9112`.Connection.Client.Decoder>)
            case tunnelled(Stream.Prefixed<Below>)
            case switched(Stream.Prefixed<Below>)

            init(_ below: consuming Below, answering method: IETF.RFC.`9110`.Method) {
                var decoder = IETF.RFC.`9112`.Connection.Client.Decoder()
                decoder.expect(method)
                let head = decoder.limits.startLine.add.saturating(decoder.limits.fieldSection)
                let piece = Cardinal(UInt(HTTP.Client.Network.chunk))
                self = .framed(Stream.Messages(below, decoder, limit: head.add.saturating(piece), piece: piece))
            }
        }
    }

    extension HTTP.Client.Network.Answer where Below: ~Copyable {
        mutating func head() async throws(HTTP.Client.Error) -> IETF.RFC.`9112`.Response.Head {
            switch consume self {
            case .framed(var messages):
                while true {
                    let event: IETF.RFC.`9112`.Connection.Client.Decoder.Event?
                    do throws(Stream.Messages<Below, IETF.RFC.`9112`.Connection.Client.Decoder>.Failure) {
                        event = try await messages.next()
                    } catch {
                        self = .framed(messages)
                        throw .unreachable
                    }
                    guard case .head(let head) = event else {
                        self = .framed(messages)
                        throw .unreachable
                    }
                    let status = head.line.status
                    if status.code == 101 {
                        self = .switched(messages.surrender())
                    } else if status.isInformational {
                        continue
                    } else if head.length == .tunnel {
                        self = .tunnelled(messages.surrender())
                    } else {
                        self = .framed(messages)
                    }
                    return head
                }

            case .tunnelled(let rest):
                self = .tunnelled(rest)
                throw .unreachable

            case .switched(let rest):
                self = .switched(rest)
                throw .unreachable
            }
        }

        mutating func next(
            trailers: inout IETF.RFC.`9110`.Message.Trailers
        ) async throws(HTTP.Client.Error) -> [Byte]? {
            switch consume self {
            case .framed(var messages):
                let event: IETF.RFC.`9112`.Connection.Client.Decoder.Event?
                do throws(Stream.Messages<Below, IETF.RFC.`9112`.Connection.Client.Decoder>.Failure) {
                    event = try await messages.next()
                } catch {
                    self = .framed(messages)
                    throw .interrupted
                }
                self = .framed(messages)
                switch event {
                case .body(let bytes): return bytes

                case .end(let fields):
                    trailers = fields
                    return nil

                case .head, .tunnel, nil: throw .interrupted
                }

            case .tunnelled(var rest):
                let buffer = UnsafeMutableBufferPointer<Byte>.allocate(capacity: HTTP.Client.Network.chunk)
                defer { unsafe buffer.deallocate() }
                var output = unsafe OutputSpan(buffer: buffer, initializedCount: 0)
                var ended = false
                var failed = false
                while output.isEmpty, !ended, !failed {
                    do throws(Below.Failure) {
                        ended = try await rest.read(into: &output) != nil
                    } catch {
                        failed = true
                    }
                }
                let count = unsafe output.finalize(for: buffer)
                self = .tunnelled(rest)
                guard !failed else { throw .interrupted }
                return count == 0 ? nil : unsafe Array(buffer[..<count])

            case .switched(let rest):
                self = .switched(rest)
                return nil
            }
        }

        consuming func close() async {
            switch consume self {
            case .framed(let messages): await messages.surrender().close()
            case .tunnelled(let rest): await rest.close()
            case .switched(let rest): await rest.close()
            }
        }
    }
#endif
