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
