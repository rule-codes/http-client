import Byte
import HTTP
import HTTP_Client
import IETF_RFC_9110
import Standard_Library_Extensions_Test_Support
import Synchronization
import Testing

extension HTTP.Client {
    @Suite(.hang) struct `Counter Tests` {
        @Test
        func `the counter counts every call and each Not Found and Not Modified, and starts again from zero at each tally`() async throws {
            let counter = HTTP.Client.Counter()
            // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
            let answers = Mutex<[IETF.RFC.`9110`.Status]>([.ok, .notFound, .notModified, .notFound, .notFound])
            let client = counter.counting(
                .answered { _ in
                    let status = answers.withLock { $0.removeFirst() }
                    return .init(status: status, headers: [], content: [])
                }
            )
            for _ in 0..<5 {
                _ = try await client.send(.init(method: .get, target: IETF.RFC.`9110`.Target(unchecked: "/repos/stack/a")))
            }
            let first = counter.tally()
            #expect(first.sent == 5 && first.absent == 3 && first.unchanged == 1)
            let later = counter.tally()
            #expect(later.sent == 0 && later.absent == 0 && later.unchanged == 0)
        }
    }
}
