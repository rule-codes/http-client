import Byte
import Cardinal
import HTTP
import HTTP_Client
import IETF_RFC_3986
import IETF_RFC_9110
import Synchronization
import Testing

@Suite struct `HTTP.Client.Redirect Tests` {
    final class Log: Swift.Sendable {
        // SAFETY: a lock, because the client writes from the sending task and the test reads after it. Each access is one short append or read.
        let entries = Mutex<[IETF.RFC.`9110`.Message.Request<[Byte]>]>([])

        var requests: [IETF.RFC.`9110`.Message.Request<[Byte]>] { entries.withLock { $0 } }

        func keep(_ request: IETF.RFC.`9110`.Message.Request<[Byte]>) {
            entries.withLock { $0.append(request) }
        }
    }

    static func client(_ log: Log, _ routes: [String: (status: Int, location: String?)]) -> HTTP.Client {
        HTTP.Client.answered { request in
            log.keep(request)
            guard let route = routes[request.target.reference ?? ""] else {
                return IETF.RFC.`9110`.Message.Response(status: .ok, content: bytes("arrived"))
            }
            var headers: IETF.RFC.`9110`.Message.Headers = []
            if let location = route.location {
                headers.append(IETF.RFC.`9110`.Field(name: .location, value: .init(unchecked: location)))
            }
            return IETF.RFC.`9110`.Message.Response(status: .init(route.status), headers: headers, content: bytes("moved"))
        }
    }

    static func bytes(_ text: String) -> [Byte] { Array(text.utf8).map { Byte(bitPattern: $0) } }

    static func request(
        _ method: IETF.RFC.`9110`.Method,
        _ address: String,
        headers: IETF.RFC.`9110`.Message.Headers = [],
        content: [Byte]? = nil
    ) throws(IETF.RFC.`3986`.Error) -> IETF.RFC.`9110`.Message.Request<[Byte]> {
        IETF.RFC.`9110`.Message.Request(
            method: method,
            target: .resource(try IETF.RFC.`3986`.URI(address)),
            headers: headers,
            content: content
        )
    }

    static func names(_ request: IETF.RFC.`9110`.Message.Request<[Byte]>) -> [String] {
        request.headers.map { "\($0.name)".lowercased() }.sorted()
    }

    static let carried: IETF.RFC.`9110`.Message.Headers = [
        IETF.RFC.`9110`.Field(name: .authorization, value: .init(unchecked: "Bearer secret")),
        IETF.RFC.`9110`.Field(name: .init(unchecked: "Cookie"), value: .init(unchecked: "session=1")),
        IETF.RFC.`9110`.Field(name: .init(unchecked: "Proxy-Authorization"), value: .init(unchecked: "Basic x")),
        IETF.RFC.`9110`.Field(name: .contentType, value: .init(unchecked: "text/plain")),
        IETF.RFC.`9110`.Field(name: .accept, value: .init(unchecked: "*/*")),
    ]

    @Test(arguments: [
        (301, "GET", "GET"), (301, "HEAD", "HEAD"), (301, "POST", "GET"),
        (302, "GET", "GET"), (302, "HEAD", "HEAD"), (302, "POST", "GET"),
        (303, "GET", "GET"), (303, "HEAD", "HEAD"), (303, "POST", "GET"),
        (307, "GET", "GET"), (307, "HEAD", "HEAD"), (307, "POST", "POST"),
        (308, "GET", "GET"), (308, "HEAD", "HEAD"), (308, "POST", "POST"),
    ])
    func `each status keeps or changes the method and the body as RFC 9110 section 15.4 says`(
        status: Int,
        method: String,
        expected: String
    ) async throws {
        let log = Log()
        let client = Self.client(log, ["http://example.com/a": (status, "/b")])
        let content = method == "POST" ? Self.bytes("x=1") : nil
        let sent: IETF.RFC.`9110`.Method = method == "GET" ? .get : method == "HEAD" ? .head : .post
        let answer = try await client.send(
            Self.request(sent, "http://example.com/a", headers: Self.carried, content: content),
            following: HTTP.Client.Redirect(limit: 1)
        )
        let followed = try #require(log.requests.last)
        #expect(answer.response.content == Self.bytes("arrived"))
        #expect(followed.method.rawValue == expected)
        #expect(followed.content == (expected == "POST" ? content : nil))
        let kept = ["accept", "authorization", "cookie", "proxy-authorization"]
        #expect(Self.names(followed) == (expected == method ? (kept + ["content-type"]).sorted() : kept))
    }

    @Test func `a relative and an absolute location are followed, and the addresses are part of the result`() async throws {
        let log = Log()
        let client = Self.client(
            log,
            [
                "http://example.com/a/b": (302, "c"),
                "http://example.com/a/c": (302, "http://example.com/d#part"),
            ]
        )
        let answer = try await client.send(
            Self.request(.get, "http://example.com/a/b#start"),
            following: HTTP.Client.Redirect(limit: 2)
        )
        #expect(
            answer.addresses.map(\.value) == ["http://example.com/a/b", "http://example.com/a/c", "http://example.com/d"]
        )
    }

    @Test func `a redirect status with no location is the answer`() async throws {
        let client = Self.client(Log(), ["http://example.com/a": (302, nil)])
        let answer = try await client.send(
            Self.request(.get, "http://example.com/a"),
            following: HTTP.Client.Redirect(limit: 1)
        )
        #expect(answer.response.status == .found)
        #expect(answer.addresses.count == 1)
    }

    @Test func `a status that is not a redirect is the answer, whatever its location`() async throws {
        let client = Self.client(Log(), ["http://example.com/a": (300, "/b")])
        let answer = try await client.send(
            Self.request(.get, "http://example.com/a"),
            following: HTTP.Client.Redirect(limit: 1)
        )
        #expect(answer.response.status.code == 300)
    }

    @Test func `a location that cannot be read is refused`() async {
        let client = Self.client(Log(), ["http://example.com/a": (302, "http://[bad")])
        await #expect(throws: HTTP.Client.Redirect.Error.location) {
            try await client.send(Self.request(.get, "http://example.com/a"), following: HTTP.Client.Redirect(limit: 1))
        }
    }

    @Test func `a request with no absolute address is refused before it is sent`() async {
        let log = Log()
        let client = Self.client(log, [:])
        await #expect(throws: HTTP.Client.Redirect.Error.relative) {
            try await client.send(
                IETF.RFC.`9110`.Message.Request(method: .get, target: IETF.RFC.`9110`.Target(unchecked: "/a")),
                following: HTTP.Client.Redirect(limit: 1)
            )
        }
        #expect(log.requests.isEmpty)
    }

    @Test func `a circle is refused`() async {
        let log = Log()
        let client = Self.client(
            log,
            ["http://example.com/a": (307, "/b"), "http://example.com/b": (307, "/a")]
        )
        await #expect(throws: HTTP.Client.Redirect.Error.circle) {
            try await client.send(Self.request(.get, "http://example.com/a"), following: HTTP.Client.Redirect(limit: 9))
        }
        #expect(log.requests.count == 2)
    }

    @Test func `as many redirects as the limit are followed and one more is refused`() async throws {
        let routes: [String: (status: Int, location: String?)] = [
            "http://example.com/2": (302, "/1"), "http://example.com/1": (302, "/0"),
        ]
        let answer = try await Self.client(Log(), routes).send(
            Self.request(.get, "http://example.com/2"),
            following: HTTP.Client.Redirect(limit: 2)
        )
        #expect(answer.addresses.count == 3)
        for limit: Cardinal in [0, 1] {
            await #expect(throws: HTTP.Client.Redirect.Error.limit) {
                try await Self.client(Log(), routes).send(
                    Self.request(.get, "http://example.com/2"),
                    following: HTTP.Client.Redirect(limit: limit)
                )
            }
        }
    }

    @Test(arguments: ["http://other.example.com/", "http://example.com:8080/", "https://example.com/"])
    func `a change of host, port or scheme is refused unless said, and then the credentials are gone`(to: String) async throws {
        let log = Log()
        let routes: [String: (status: Int, location: String?)] = [
            "http://example.com/a": (307, to)
        ]
        let address = try IETF.RFC.`3986`.URI(to)
        var headers = Self.carried
        headers.append(IETF.RFC.`9110`.Field(name: .host, value: .init(unchecked: "example.com")))
        await #expect(throws: HTTP.Client.Redirect.Error.origin(address)) {
            try await Self.client(log, routes).send(
                Self.request(.get, "http://example.com/a", headers: headers),
                following: HTTP.Client.Redirect(limit: 1)
            )
        }
        #expect(log.requests.count == 1)
        _ = try await Self.client(log, routes).send(
            Self.request(.get, "http://example.com/a", headers: headers),
            following: HTTP.Client.Redirect(limit: 1, crossOrigin: true)
        )
        let followed = try #require(log.requests.last)
        #expect(Self.names(followed) == ["accept", "content-type"])
    }

    @Test func `a default port written out is the same origin, and the credentials stay`() async throws {
        let log = Log()
        let client = Self.client(log, ["http://example.com/a": (302, "http://EXAMPLE.com:80/b")])
        _ = try await client.send(
            Self.request(.get, "http://example.com/a", headers: Self.carried),
            following: HTTP.Client.Redirect(limit: 1)
        )
        #expect(Self.names(try #require(log.requests.last)).contains("authorization"))
    }

    @Test func `from https to http is refused unless said, also when another origin may be followed`() async throws {
        let routes: [String: (status: Int, location: String?)] = ["https://example.com/a": (302, "http://example.com/a")]
        await #expect(throws: HTTP.Client.Redirect.Error.insecure(try IETF.RFC.`3986`.URI("http://example.com/a"))) {
            try await Self.client(Log(), routes).send(
                Self.request(.get, "https://example.com/a"),
                following: HTTP.Client.Redirect(limit: 1, crossOrigin: true)
            )
        }
        let answer = try await Self.client(Log(), routes).send(
            Self.request(.get, "https://example.com/a"),
            following: HTTP.Client.Redirect(limit: 1, crossOrigin: true, insecure: true)
        )
        #expect(answer.response.content == Self.bytes("arrived"))
    }

    @Test func `the caller has its word on each step, and a step it does not admit is the answer`() async throws {
        let log = Log()
        let client = Self.client(
            log,
            ["http://example.com/a": (303, "/b"), "http://example.com/b": (302, "/c")]
        )
        // SAFETY: a lock, because the policy asks from the sending task and the test reads after it. Each access is one append or read.
        let steps = Mutex<[String]>([])
        let answer = try await client.send(
            Self.request(.post, "http://example.com/a", content: Self.bytes("x")),
            following: HTTP.Client.Redirect(limit: 4) { step in
                steps.withLock {
                    $0.append("\(step.status.code) \(step.method.rawValue) \(step.from.value) \(step.to.value)")
                }
                return step.to.value != "http://example.com/c"
            }
        )
        #expect(
            steps.withLock { $0 } == [
                "303 GET http://example.com/a http://example.com/b",
                "302 GET http://example.com/b http://example.com/c",
            ]
        )
        #expect(answer.response.status == .found)
        #expect(answer.addresses.count == 2)
        #expect(log.requests.count == 2)
    }

    @Test func `a failure of the client is told as its own`() async {
        let client = HTTP.Client { _ throws(HTTP.Client.Error) in throw .unreachable }
        await #expect(throws: HTTP.Client.Redirect.Error.client(.unreachable)) {
            try await client.send(Self.request(.get, "http://example.com/a"), following: HTTP.Client.Redirect(limit: 1))
        }
    }

    @Test func `a streamed request whose redirect is refused throws the refusal`() async {
        let client = HTTP.Client(
            streaming: HTTP.Client.Streaming.answered { _ in
                IETF.RFC.`9110`.Message.Response(
                    status: .found,
                    headers: [IETF.RFC.`9110`.Field(name: .location, value: .init(unchecked: "http://[bad"))],
                    content: HTTP.Client.Body(chunks: [])
                )
            }
        )
        await #expect(throws: HTTP.Client.Redirect.Error.location) {
            try await client.stream(Self.request(.get, "http://example.com/a"), following: HTTP.Client.Redirect(limit: 1))
        }
    }

    @Test func `a streaming answer's body is handed over unread, and a body on the way is never read`() async throws {
        // SAFETY: a lock, because a body is made from a sendable closure and the test reads after it. Each access is one append or read.
        let reads = Mutex<[String]>([])
        let client = HTTP.Client(
            streaming: HTTP.Client.Streaming.answered { request in
                let address = request.target.reference ?? ""
                let body = HTTP.Client.Body {
                    reads.withLock { $0.append(address) }
                    var rest: [[Byte]] = [Self.bytes(address)]
                    return HTTP.Client.Reader { () async throws(HTTP.Client.Error) -> [Byte]? in rest.popLast() }
                }
                guard address == "http://example.com/a" else {
                    return IETF.RFC.`9110`.Message.Response(status: .ok, content: body)
                }
                return IETF.RFC.`9110`.Message.Response(
                    status: .found,
                    headers: [IETF.RFC.`9110`.Field(name: .location, value: .init(unchecked: "/b"))],
                    content: body
                )
            }
        )
        let answer = try await client.stream(
            Self.request(.get, "http://example.com/a"),
            following: HTTP.Client.Redirect(limit: 1)
        )
        #expect(reads.withLock { $0 }.isEmpty)
        var whole: [Byte] = []
        for try await chunk in try #require(answer.response.content) { whole.append(contentsOf: chunk) }
        #expect(whole == Self.bytes("http://example.com/b"))
        #expect(reads.withLock { $0 } == ["http://example.com/b"])
    }

    @Test func `an address without a host shares no origin, so the credentials stay behind`() async throws {
        let log = Log()
        let client = Self.client(log, ["http://example.com/a": (302, "urn:isbn:0")])
        let answer = try await client.send(
            Self.request(.get, "http://example.com/a", headers: Self.carried),
            following: HTTP.Client.Redirect(limit: 1, crossOrigin: true)
        )
        #expect(answer.addresses.map(\.value) == ["http://example.com/a", "urn:isbn:0"])
        #expect(Self.names(try #require(log.requests.last)) == ["accept", "content-type"])
    }

    @Test func `a client that fails while it streams gives its error`() async throws {
        let client = HTTP.Client { _ throws(HTTP.Client.Error) in throw .interrupted }
        await #expect(throws: HTTP.Client.Redirect.Error.client(.interrupted)) {
            _ = try await client.stream(Self.request(.get, "http://example.com/a"), following: HTTP.Client.Redirect(limit: 1))
        }
    }
}
