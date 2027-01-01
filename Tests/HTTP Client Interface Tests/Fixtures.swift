#if Interface
    import Async_Sequence
    import Byte
    import Coder
    import Either
    import Form
    import Form_Macros
    import HTTP
    import HTTP_Client
    import HTTP_Client_Interface
    import HTTP_Router
    import HTTP_Router_Form
    import HTTP_Router_Interface
    import HTTP_Router_JSON
    import HTTP_Router_Reply
    import IETF_RFC_3986
    import IETF_RFC_9110
    import Interface
    import JSON
    import JSON_Macros
    import Parser
    import Serializer
    import WHATWG_HTML
    import WHATWG_HTML_Server_Sent_Events

    extension HTTP.Field.Name {

        static let idempotencyKey: HTTP.Field.Name = {
            do throws(HTTP.Field.Name.Error) {
                return try HTTP.Field.Name("Idempotency-Key")
            } catch {
                fatalError("\(error)")
            }
        }()
    }

    func bytes(_ text: String) -> [Byte] {
        text.utf8.map(Byte.init(bitPattern:))
    }

    func text(_ bytes: [Byte]?) -> String {
        String(decoding: (bytes ?? []).map(\.bitPattern), as: UTF8.self)
    }

    enum Depot {

        typealias Events = Async.Sequence.Witness<WHATWG.HTML.Event.Stream.Event, Depot.Failure>

        struct ID: LosslessStringConvertible, ExpressibleByStringLiteral, Hashable, Sendable {
            let description: String

            init(stringLiteral value: String) {
                self.description = value
            }

            init(_ description: String) {
                self.description = description
            }
        }

        struct Key: LosslessStringConvertible, ExpressibleByStringLiteral, Hashable, Sendable {
            let description: String

            init(stringLiteral value: String) {
                self.description = value
            }

            init(_ description: String) {
                self.description = description
            }
        }

        @Coded(keys: .snake, nulls: .omitted)
        struct Parcel: Hashable, Sendable {
            var id: String
            var label: String
            var weight: Int
        }

        @Form(keys: .snake)
        struct Draft: Hashable, Sendable {
            var label: String
            var weight: Int
        }

        enum Failure: Swift.Error, Hashable, Sendable {
            case refused(Int, String)
            case offline
            case garbled(HTTP.Router.Error)
        }

        @Interface(inputConformances: ["Swift.Hashable", "Swift.Sendable"])
        struct Parcels: Parcels.Interface, Sendable {
            protocol Interface {
                func create(_ draft: Depot.Draft, key: Depot.Key?) async throws(Depot.Failure) -> Depot.Parcel
                func retrieve(id: Depot.ID, expand: [String]) async throws(Depot.Failure) -> Depot.Parcel
                func cancel(id: Depot.ID) async throws(Depot.Failure)
                func track(id: Depot.ID) async throws(Depot.Failure) -> Depot.Events
            }
        }

        @Interface(inputConformances: ["Swift.Hashable", "Swift.Sendable"])
        struct API: API.Interface, Sendable {
            protocol Interface {
                var parcels: Depot.Parcels { get }
                func ping() async throws(Depot.Failure)
            }
        }
    }

    extension Depot.Failure: HTTP.Failure {

        struct Refusal: Coding {

            typealias Input = HTTP.Router.Response

            typealias Output = Depot.Failure

            typealias Buffer = HTTP.Router.Response

            typealias Failure = HTTP.Router.Error

            typealias Body = Never

            func parse(_ input: inout HTTP.Router.Response) throws(HTTP.Router.Error) -> Depot.Failure {
                guard input.status.isClientError || input.status.isServerError else {
                    throw .mismatch
                }
                let message = text(input.content)
                input.content = nil
                return .refused(input.status.code, message)
            }

            func serialize(_ output: Depot.Failure, into buffer: inout HTTP.Router.Response) throws(HTTP.Router.Error) {
                guard case .refused(let code, let message) = output else {
                    throw .unprintable
                }
                buffer.status = HTTP.Status(code)
                buffer.content = bytes(message)
            }
        }

        static var refusal: Refusal { Refusal() }

        static func unreachable(_ error: any Swift.Error) -> Self { .offline }

        static func unreadable(_ error: HTTP.Router.Error) -> Self { .garbled(error) }
    }

    extension Depot.Parcels.Create: HTTP.Operation {
        static var route: HTTP.Route<Input> {
            .post
            HTTP.Segment("parcels")
            HTTP.Body.form(Depot.Draft.self)
            HTTP.Header.Field<HTTP.Router.Request, Depot.Key>.Optional(.idempotencyKey)
        }
    }

    extension Depot.Parcels.Retrieve: HTTP.Operation {
        static var route: HTTP.Route<Input> {
            .get
            HTTP.Segment("parcels")
            HTTP.Segment.Value<Depot.ID>()
            HTTP.Query.Form("expand", Form.Array(String.fields))
        }
    }

    extension Depot.Parcels.Cancel: HTTP.Acknowledged {
        static var route: HTTP.Route<Input> {
            .delete
            HTTP.Segment("parcels")
            HTTP.Segment.Value<Depot.ID>()
        }
    }

    extension Depot.Parcels.Track: HTTP.Streamed {
        static var route: HTTP.Route<Input> {
            .get
            HTTP.Segment("parcels")
            HTTP.Segment.Value<Depot.ID>()
            HTTP.Segment("events")
        }

        static func output<Chunks: AsyncSequence & Sendable>(
            reading response: HTTP.Message.Response<Chunks>
        ) throws(Depot.Failure) -> Depot.Events where Chunks.Element == [Byte] {
            guard response.status == .ok, let chunks = response.content else {
                throw .refused(response.status.code, "")
            }
            return Depot.Events {
                var iterator = Async.Sequence.Failing(base: chunks) { _ in Depot.Failure.offline }.makeAsyncIterator()
                var parser = WHATWG.HTML.Event.Stream.Parser()
                var pending: ArraySlice<WHATWG.HTML.Event.Stream.Event> = []
                return Depot.Events.Iterator { () async throws(Depot.Failure) in
                    while pending.isEmpty {
                        guard let chunk = try await iterator.next(isolation: #isolation) else { return nil }
                        pending = parser.parse(chunk.map(\.bitPattern))[...]
                    }
                    return pending.popFirst()
                }
            }
        }

        static func response(writing output: Depot.Events) async throws(HTTP.Router.Error) -> HTTP.Message.Response<Async.Sequence.Witness<[Byte], HTTP.Router.Error>> {
            .init(
                status: .ok,
                headers: [HTTP.Field(name: .contentType, value: .init(unchecked: "text/event-stream"))],
                content: .init(output.map(\.bytes)) { _ in .unprintable }
            )
        }
    }

    extension Depot.API.Ping: HTTP.Acknowledged {
        static var route: HTTP.Route<Input> {
            .get
            HTTP.Segment("ping")
        }
    }

    extension Depot.Parcels: HTTP.Interface {}

    extension Depot.API: HTTP.Interface {}

    extension Depot.API {

        static func holding(_ parcels: [Depot.Parcel]) -> Self {
            Self(
                ping: { _ in },
                parcels: Depot.Parcels(
                    create: { input throws(Depot.Failure) in
                        guard input.draft.weight > 0 else { throw .refused(422, "weight") }
                        return Depot.Parcel(
                            id: input.key?.description ?? "p\(parcels.count + 1)",
                            label: input.draft.label,
                            weight: input.draft.weight
                        )
                    },
                    retrieve: { input throws(Depot.Failure) in
                        guard var parcel = parcels.first(where: { $0.id == input.id.description }) else {
                            throw .refused(404, "no parcel \(input.id)")
                        }
                        if input.expand.contains("label") { parcel.label += " (expanded)" }
                        return parcel
                    },
                    cancel: { input throws(Depot.Failure) in
                        guard parcels.contains(where: { $0.id == input.id.description }) else {
                            throw .refused(404, "no parcel \(input.id)")
                        }
                    },
                    track: { input in
                        Depot.Events([
                            .init(type: "sorted", data: "\(input.id) at the depot", id: "1"),
                            .init(data: "\(input.id) on the van", id: "2"),
                        ])
                    }
                )
            )
        }
    }
#endif
