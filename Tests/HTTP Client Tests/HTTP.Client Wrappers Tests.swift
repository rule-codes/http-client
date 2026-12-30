import Byte
import HTTP
import HTTP_Client
import IETF_RFC_3986
import IETF_RFC_6750
import IETF_RFC_7617
import IETF_RFC_9110
import Synchronization
import Testing

extension HTTP.Client {
    @Suite struct Wrappers {}
}

extension HTTP.Client.Wrappers {
    typealias Request = IETF.RFC.`9110`.Message.Request<[Byte]>

    typealias Response = IETF.RFC.`9110`.Message.Response<[Byte]>

    final class Seen: Sendable {
        // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
        let requests = Mutex<[Request]>([])

        var all: [Request] { requests.withLock { $0 } }

        var client: HTTP.Client {
            HTTP.Client.answered { request in
                self.requests.withLock { $0.append(request) }
                return Response(status: .ok, content: Self.bytes("ok"))
            }
        }

        static func bytes(_ text: String) -> [Byte] { Array(text.utf8).map { Byte(bitPattern: $0) } }
    }

    final class Told: Sendable {
        // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
        let presences = Mutex<[HTTP.Client.Body.Presence]>([])
    }

    static func upload(_ body: HTTP.Client.Body?) -> IETF.RFC.`9110`.Message.Request<HTTP.Client.Body> {
        IETF.RFC.`9110`.Message.Request(method: .put, target: IETF.RFC.`9110`.Target(unchecked: "/a"), content: body)
    }

    static func get(_ target: String, headers: IETF.RFC.`9110`.Message.Headers = []) -> Request {
        Request(method: .get, target: IETF.RFC.`9110`.Target(unchecked: target), headers: headers)
    }

    static func both(_ client: HTTP.Client, _ request: Request) async throws {
        _ = try await client.send(request)
        _ = try await client.stream(request)
    }
}

extension HTTP.Client.Wrappers {
    @Suite struct Unit {
        typealias Wrappers = HTTP.Client.Wrappers

        @Test(.timeLimit(.minutes(1))) func `a client built from a send function streams the whole response as one chunk`() async throws {
            let client = HTTP.Client.answered { _ in
                Wrappers.Response(status: 201, content: Wrappers.Seen.bytes("abc"))
            }
            let response = try await client.stream(Wrappers.get("/a"))
            var chunks: [[Byte]] = []
            if let body = response.content {
                for try await chunk in body { chunks.append(chunk) }
            }
            #expect(response.status.code == 201)
            #expect(chunks == [Wrappers.Seen.bytes("abc")])
        }

        @Test(.timeLimit(.minutes(1))) func `a client built from a streaming client sends by joining the chunks`() async throws {
            let client = HTTP.Client(
                streaming: .answered { _ in
                    IETF.RFC.`9110`.Message.Response(
                        status: .ok,
                        content: HTTP.Client.Body(chunks: ["ab", "", "c"].map(Wrappers.Seen.bytes))
                    )
                }
            )
            let response = try await client.send(Wrappers.get("/a"))
            #expect(response.content == Wrappers.Seen.bytes("abc"))
        }

        @Test(.timeLimit(.minutes(1))) func `a client pointed at an origin resolves an origin-form target against it, for send and for stream`() async throws {
            let seen = Wrappers.Seen()
            let client = seen.client.origin(try IETF.RFC.`3986`.URI("https://api.example.com"))
            try await Wrappers.both(client, Wrappers.get("/orders?limit=2"))
            #expect(seen.all.map(\.target.reference) == ["https://api.example.com/orders?limit=2", "https://api.example.com/orders?limit=2"])
        }

        @Test(.timeLimit(.minutes(1))) func `a client pointed at an origin refuses a target that is an address of its own`() async throws {
            let seen = Wrappers.Seen()
            let client = try seen.client.bearer(try IETF.RFC.`6750`.Bearer(token: "secret")).origin(try IETF.RFC.`3986`.URI("https://api.example.com"))
            let foreign = Wrappers.get("https://elsewhere.example.org/orders")
            await #expect(throws: HTTP.Client.Error.malformed) { _ = try await client.send(foreign) }
            await #expect(throws: HTTP.Client.Error.malformed) { _ = try await client.stream(foreign) }
            #expect(seen.all.isEmpty)
        }

        @Test(.timeLimit(.minutes(1))) func `a client keeps an address at another origin it was told of, and no other`() async throws {
            let seen = Wrappers.Seen()
            let client = seen.client.origin(
                try IETF.RFC.`3986`.URI("https://api.example.com"),
                and: [try IETF.RFC.`3986`.URI("https://files.example.com")]
            )
            try await Wrappers.both(client, Wrappers.get("https://files.example.com/v1/files"))
            #expect(seen.all.map(\.target.reference) == ["https://files.example.com/v1/files", "https://files.example.com/v1/files"])
            for foreign in ["http://files.example.com/v1/files", "https://elsewhere.example.org/v1/files"] {
                await #expect(throws: HTTP.Client.Error.malformed) { _ = try await client.send(Wrappers.get(foreign)) }
            }
            #expect(seen.all.count == 2)
        }

        @Test(.timeLimit(.minutes(1))) func `an upload of a prepared client sends the content its preparation gave`() async throws {
            let seen = Wrappers.Seen()
            let client = seen.client.prepared { request throws(HTTP.Client.Error) in
                var request = request
                request.content = Wrappers.Seen.bytes("given")
                return request
            }
            _ = try await client.stream(uploading: Wrappers.upload(nil))
            #expect(seen.all.map(\.content) == [Wrappers.Seen.bytes("given")])
        }

        static func reference(_ target: String) throws -> Wrappers.Request {
            var request = Wrappers.get("/")
            request.target = .resource(try IETF.RFC.`3986`.URI(target))
            return request
        }

        @Test(
            .timeLimit(.minutes(1)),
            arguments: [
                ("https://api.example.com", "//stream-/tail?from=a%20b", "https://stream-api.example.com/tail?from=a%20b"),
                ("https://api.example.com:8443/v1", "//123./jobs", "https://123.api.example.com:8443/jobs"),
                ("http://localhost:4566", "//123./", "http://123.localhost:4566/"),
            ]
        )
        func `the beginning of a host goes before the origin's host, unless the client leaves it out`(origin: String, target: String, sent: String) async throws {
            let origin = try IETF.RFC.`3986`.URI(origin)
            let (seen, plain) = (Wrappers.Seen(), Wrappers.Seen())
            try await Wrappers.both(seen.client.origin(origin), Self.reference(target))
            #expect(seen.all.map(\.target.reference) == [sent, sent])
            try await Wrappers.both(plain.client.origin(origin, prefix: .omitted), Self.reference(target))
            let base = try #require(origin.base).value
            #expect(plain.all.map(\.target.reference).allSatisfy { $0 == base + target.dropFirst(2).drop { $0 != "/" } })
            #expect(plain.all.count == 2)
        }

        @Test(.timeLimit(.minutes(1)), arguments: [("http://127.0.0.1:80", "//stream-/a"), ("https://a.example", "//b@c-/a"), ("https://a.example", "//c-:80/a")])
        func `a beginning that makes no host with the origin is refused`(origin: String, target: String) async throws {
            let seen = Wrappers.Seen()
            let (client, request) = (seen.client.origin(try IETF.RFC.`3986`.URI(origin)), try Self.reference(target))
            await #expect(throws: HTTP.Client.Error.malformed) { _ = try await client.send(request) }
            #expect(seen.all.isEmpty)
        }

        @Test(
            .timeLimit(.minutes(1)),
            arguments: [
                ("https://api.eu-1.example.com", "https://123.other.eu-1.example.com/jobs?a=b"),
                ("https://API.eu-1.Example.com:8443/v1", "https://123.other.eu-1.example.com:8443/jobs?a=b"),
            ]
        )
        func `a host taken from the origin's host keeps what the two share, unless the client leaves it out`(origin: String, sent: String) async throws {
            let target = "//api.%7Bregion%7D.example.com@123.other.%7Bregion%7D.example.com/jobs?a=b"
            let origin = try IETF.RFC.`3986`.URI(origin)
            let (seen, plain) = (Wrappers.Seen(), Wrappers.Seen())
            try await Wrappers.both(seen.client.origin(origin), Self.reference(target))
            #expect(seen.all.map(\.target.reference) == [sent, sent])
            try await Wrappers.both(plain.client.origin(origin, prefix: .omitted), Self.reference(target))
            let base = try #require(origin.base).value
            #expect(plain.all.map(\.target.reference) == [base + "/jobs?a=b", base + "/jobs?a=b"])
        }

        @Test(
            .timeLimit(.minutes(1)),
            arguments: ["https://elsewhere.eu-1.example.com", "https://api.eu-1.example.org", "https://api.example.com", "http://127.0.0.1:80"]
        )
        func `an origin that is not of the named form takes no host from it`(origin: String) async throws {
            let seen = Wrappers.Seen()
            let request = try Self.reference("//api.%7Bregion%7D.example.com@123.other.%7Bregion%7D.example.com/jobs")
            let client = seen.client.origin(try IETF.RFC.`3986`.URI(origin))
            await #expect(throws: HTTP.Client.Error.malformed) { _ = try await client.send(request) }
            #expect(seen.all.isEmpty)
        }

        @Test(.timeLimit(.minutes(1))) func `a host that asks for a label which the origin's form does not name is refused`() async throws {
            let seen = Wrappers.Seen()
            let request = try Self.reference("//api.%7Bregion%7D.example.com@123.%7Bzone%7D.example.com/jobs")
            let client = seen.client.origin(try IETF.RFC.`3986`.URI("https://api.eu-1.example.com"))
            await #expect(throws: HTTP.Client.Error.malformed) { _ = try await client.send(request) }
            #expect(seen.all.isEmpty)
        }

        @Test(
            .timeLimit(.minutes(1)),
            arguments: [
                (
                    "//api.%7Benvironment%7D@upload.%7Benvironment%7D/a", "https://api.shop.example",
                    "https://upload.shop.example/a"
                ),
                (
                    "//api.%7Benvironment%7D@upload.%7Benvironment%7D/a", "https://api.shop.example.sandbox.example:8443",
                    "https://upload.shop.example.sandbox.example:8443/a"
                ),
                (
                    "//api.%7Benvironment%7D.example.com@upload.%7Benvironment%7D.example.net/a", "https://API.eu.shop.Example.com",
                    "https://upload.eu.shop.example.net/a"
                ),
                (
                    "//api.%7Bzone%7D.at.%7Bregion%7D@%7Bregion%7D.%7Bzone%7D/a", "https://api.one.two.at.north",
                    "https://north.one.two/a"
                ),
                (
                    "//%7Bzone%7D.%7Bregion%7D.example@%7Bregion%7D.%7Bzone%7D.example/a", "https://one.two.example",
                    "https://two.one.example/a"
                ),
            ]
        )
        func `a variable takes one or more whole labels of the origin's host`(target: String, origin: String, sent: String) async throws {
            let seen = Wrappers.Seen()
            try await Wrappers.both(seen.client.origin(try IETF.RFC.`3986`.URI(origin)), Self.reference(target))
            #expect(seen.all.map(\.target.reference) == [sent, sent])
        }

        @Test(
            .timeLimit(.minutes(1)),
            arguments: [
                ("//api.%7Bzone%7D.%7Bregion%7D.example@%7Bregion%7D.%7Bzone%7D.example/a", "https://api.one.two.three.example"),
                ("//api.%7Bzone%7D.at.%7Bregion%7D@%7Bregion%7D.%7Bzone%7D/a", "https://api.one.at.two.at.three"),
                ("//api.%7Benvironment%7D@upload.%7Benvironment%7D/a", "https://api"),
                ("//api.%7Benvironment%7D@upload.%7Benvironment%7D/a", "https://api.shop..example"),
                ("//api.%7Benvironment%7D.example@upload.%7Benvironment%7D.example/a", "https://api.shop.other"),
            ]
        )
        func `a host that the variables read in no way, or in more than one, is refused`(target: String, origin: String) async throws {
            let seen = Wrappers.Seen()
            let (client, request) = (seen.client.origin(try IETF.RFC.`3986`.URI(origin)), try Self.reference(target))
            await #expect(throws: HTTP.Client.Error.malformed) { _ = try await client.send(request) }
            #expect(seen.all.isEmpty)
        }

        @Test(.timeLimit(.minutes(1))) func `a client with a bearer token sets Authorization, in place of one the request has`() async throws {
            let seen = Wrappers.Seen()
            let client = try seen.client.bearer(try IETF.RFC.`6750`.Bearer(token: "t0ken"))
            let theirs = IETF.RFC.`9110`.Field(name: .authorization, value: .init(unchecked: "Basic abc"))
            try await Wrappers.both(client, Wrappers.get("/a", headers: [theirs]))
            #expect(seen.all.map { $0.headers[.authorization].map(\.text) } == [["Bearer t0ken"], ["Bearer t0ken"]])
        }

        @Test(.timeLimit(.minutes(1))) func `a client given a token as text sends it as a bearer token, and refuses one that is none`() async throws {
            let seen = Wrappers.Seen()
            try await Wrappers.both(try seen.client.bearer(token: "t0ken"), Wrappers.get("/a"))
            #expect(seen.all.map { $0.headers[.authorization].map(\.text) } == [["Bearer t0ken"], ["Bearer t0ken"]])
            #expect(throws: IETF.RFC.`9110`.Field.Error.self) { _ = try seen.client.bearer(token: "a\r\nb") }
        }

        @Test(.timeLimit(.minutes(1))) func `a client with Basic credentials sets Authorization, in place of one the request has`() async throws {
            let seen = Wrappers.Seen()
            let client = try seen.client.basic(IETF.RFC.`7617`.Basic(userID: "api", password: "key-secret"))
            let theirs = IETF.RFC.`9110`.Field(name: .authorization, value: .init(unchecked: "Bearer abc"))
            try await Wrappers.both(client, Wrappers.get("/a", headers: [theirs]))
            #expect(seen.all.map { $0.headers[.authorization].map(\.text) } == [["Basic YXBpOmtleS1zZWNyZXQ="], ["Basic YXBpOmtleS1zZWNyZXQ="]])
        }

        @Test func `a bearer token that cannot be a field value is refused when the token is built`() {
            #expect(throws: IETF.RFC.`6750`.Bearer.Error.self) { _ = try IETF.RFC.`6750`.Bearer(token: "a\r\nb") }
        }

        @Test(.timeLimit(.minutes(1))) func `a client with a fixed header adds it, and keeps a header of that name that the request has`() async throws {
            let seen = Wrappers.Seen()
            let name = IETF.RFC.`9110`.Field.Name(unchecked: "X-Version")
            let client = seen.client.header(IETF.RFC.`9110`.Field(name: name, value: .init(unchecked: "2026-12")))
            try await Wrappers.both(client, Wrappers.get("/a"))
            let own = IETF.RFC.`9110`.Field(name: name, value: .init(unchecked: "mine"))
            try await Wrappers.both(client, Wrappers.get("/a", headers: [own]))
            #expect(seen.all.map { $0.headers[name].map(\.text) } == [["2026-12"], ["2026-12"], ["mine"], ["mine"]])
        }

        @Test(.timeLimit(.minutes(1))) func `a preparation is told whether a request has no body, one in memory or a streamed one`() async throws {
            let told = Wrappers.Told()
            let client = HTTP.Client.answered { _ in Wrappers.Response(status: .ok) }
                .prepared(knowing: { request, presence in
                    told.presences.withLock { $0.append(presence) }
                    return request
                })
            var whole = Wrappers.get("/a")
            whole.content = Wrappers.Seen.bytes("ab")
            _ = try await client.send(Wrappers.get("/a"))
            _ = try await client.send(whole)
            _ = try await client.stream(Wrappers.get("/a"))
            _ = try await client.stream(whole)
            _ = try await client.stream(uploading: Wrappers.upload(nil))
            _ = try await client.stream(uploading: Wrappers.upload(HTTP.Client.Body(chunks: [Wrappers.Seen.bytes("ab")])))
            _ = try await client.stream(uploading: Wrappers.upload(HTTP.Client.Body(length: 2) { HTTP.Client.Reader { nil } }))
            #expect(
                told.presences.withLock { $0 } == [
                    .absent, .whole, .absent, .whole, .absent, .streamed(length: nil), .streamed(length: 2),
                ]
            )
        }
    }
}
