import Byte
import HTTP
import HTTP_Client
import HTTP_Client_Fetch
import IETF_RFC_9110
import Testing

extension HTTP.Client {
    @Suite struct Local {}
}

extension HTTP.Client.Local {
    @Suite struct Unit {
        @Test(.timeLimit(.minutes(1))) func `an in-process client hands the request to the answer and returns its response`() async throws {
            let client = HTTP.Client.answered { request in
                IETF.RFC.`9110`.Message.Response(status: 200, content: request.content.map { Array($0.reversed()) })
            }
            let response = try await client.send(
                IETF.RFC.`9110`.Message.Request(
                    method: .post,
                    target: IETF.RFC.`9110`.Target(unchecked: "/echo"),
                    content: Array("abc".utf8).map { Byte(bitPattern: $0) }
                )
            )
            #expect(response.status.code == 200)
            #expect(response.content.map { String(decoding: $0.map { $0.bitPattern }, as: UTF8.self) } == "cba")
        }
    }
}

extension HTTP.Client.Frame {
    @Suite struct Request {}
    @Suite struct Response {}
}

extension HTTP.Client.Frame.Request {
    @Suite struct Unit {
        @Test func `a request frame is the method, the target, one line per field, a blank line, then the body`() throws {
            let request = IETF.RFC.`9110`.Message.Request<[Byte]>(
                method: .post,
                target: IETF.RFC.`9110`.Target(unchecked: "/law"),
                headers: IETF.RFC.`9110`.Message.Headers([try IETF.RFC.`9110`.Field(name: "Content-Type", value: "text/plain")]),
                content: Array("x=1".utf8).map { Byte(bitPattern: $0) }
            )
            let frame = String(decoding: HTTP.Client.Frame.request(request), as: UTF8.self)
            #expect(frame.hasPrefix("POST\n/law\n"))
            #expect(frame.hasSuffix(": text/plain\n\nx=1"))
        }

        @Test func `a request frame carries the octets of a field value that is not UTF-8`() throws {
            let value = try IETF.RFC.`9110`.Field.Value([0xE9, 0xFF].map { Byte(bitPattern: $0) })
            let request = IETF.RFC.`9110`.Message.Request<[Byte]>(
                method: .get,
                target: IETF.RFC.`9110`.Target(unchecked: "/a"),
                headers: IETF.RFC.`9110`.Message.Headers([IETF.RFC.`9110`.Field(name: try .init("X-Octets"), value: value)])
            )

            #expect(HTTP.Client.Frame.request(request).contains([0x3A, 0x20, 0xE9, 0xFF, 0x0A]))
        }
    }
}

extension HTTP.Client.Frame.Response {
    @Suite struct Unit {
        @Test func `a response frame is the status, one line per field, a blank line, then the body`() throws {
            let frame = Array("201\ncontent-type: text/plain\n\nhello\nworld".utf8)
            let response = try HTTP.Client.Frame.response(frame)
            #expect(response.status.code == 201)
            #expect(response.headers.count == 1)
            #expect(response.content.map { String(decoding: $0.map { $0.bitPattern }, as: UTF8.self) } == "hello\nworld")
        }

        @Test func `a response frame without a blank line or a status is malformed`() {
            #expect(throws: HTTP.Client.Error.malformed) { try HTTP.Client.Frame.response(Array("200\n".utf8)) }
            #expect(throws: HTTP.Client.Error.malformed) { try HTTP.Client.Frame.response(Array("ok\n\n".utf8)) }
        }

        @Test func `a response written as a frame reads back as the same status, fields and body`() throws {
            let response = IETF.RFC.`9110`.Message.Response<[Byte]>(
                status: 404,
                headers: IETF.RFC.`9110`.Message.Headers([try IETF.RFC.`9110`.Field(name: "X-WP-Total", value: "12")]),
                content: Array("none\nhere".utf8).map { Byte(bitPattern: $0) }
            )
            let read = try HTTP.Client.Frame.response(HTTP.Client.Frame.response(response))
            #expect(read.status.code == 404)
            #expect(read.headers.map(\.value.description) == ["12"])
            #expect(read.content == response.content)
        }

        @Test func `a field value that is not UTF-8 keeps its octets through a response frame`() throws {
            let value = try IETF.RFC.`9110`.Field.Value([0x61, 0xE9, 0xFF].map { Byte(bitPattern: $0) })
            let response = IETF.RFC.`9110`.Message.Response<[Byte]>(
                status: 200,
                headers: IETF.RFC.`9110`.Message.Headers([IETF.RFC.`9110`.Field(name: try .init("X-Octets"), value: value)])
            )
            let frame = HTTP.Client.Frame.response(response)

            #expect(frame.contains([0x3A, 0x20, 0x61, 0xE9, 0xFF, 0x0A]))
            #expect(try HTTP.Client.Frame.response(frame).headers.map(\.value) == [value])
        }

        @Test func `a response frame with no body has no content`() throws {
            #expect(try HTTP.Client.Frame.response(Array("204\n\n".utf8)).content == nil)
        }
    }
}

extension HTTP.Client.Frame.Request {
    @Suite struct Fallback {
        @Test func `a request whose target has no reference and no body is written with a slash and ends at the blank line`() {
            let request = IETF.RFC.`9110`.Message.Request<[Byte]>(method: .options, target: .asterisk)

            #expect(String(decoding: HTTP.Client.Frame.request(request), as: UTF8.self) == "OPTIONS\n/\n\n")
        }
    }
}

extension HTTP.Client.Frame.Response {
    @Suite struct Bare {
        @Test func `a response without a body is written as its status and a blank line`() {
            let response = IETF.RFC.`9110`.Message.Response<[Byte]>(status: 204)

            #expect(String(decoding: HTTP.Client.Frame.response(response), as: UTF8.self) == "204\n\n")
        }
    }
}

extension HTTP.Client {
    @Suite struct Bodies {
        @Test(.timeLimit(.minutes(1))) func `a body of chunks, and a body wrapping it, give the chunks in order`() async throws {
            let chunks = ["ab", "c"].map { $0.utf8.map { Byte(bitPattern: $0) } }
            var given: [[Byte]] = []
            for try await chunk in HTTP.Client.Body(HTTP.Client.Body(chunks: chunks)) {
                given.append(chunk)
            }

            #expect(given == chunks)
        }
    }
}
