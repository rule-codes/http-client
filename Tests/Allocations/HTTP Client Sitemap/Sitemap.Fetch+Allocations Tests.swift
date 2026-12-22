#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Byte
    import HTTP
    import HTTP_Client
    import IETF_RFC_3986
    import IETF_RFC_9110
    import Sitemap
    import HTTP_Client_Sitemap
    import Testing

    extension Allocations {
        static let origin = IETF.RFC.`3986`.URI(unchecked: "https://example.com")
        static let urlset = "<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\"><url><loc>https://example.com/</loc></url></urlset>"
        static let content = urlset.utf8.map { Byte(bitPattern: $0) }
        static let serving = Sitemap.Fetch(
            client: .answered { request in
                guard case .resource(let uri) = request.target, uri.value.hasSuffix(".xml") else {
                    return IETF.RFC.`9110`.Message.Response(status: 404)
                }
                return IETF.RFC.`9110`.Message.Response(status: 200, content: Self.content)
            }
        )

        // CEILING: Reading the one sitemap of a site: 1,071 of these are `Sitemap.URLSet.init(parsing:)` for the same bytes.
        // The other 13 make the two addresses that are asked, at 3 each, and read the two answers.
        @Test(.timeLimit(.minutes(1)))
        func `Sitemap.Fetch.urls(of:) reads the one sitemap of a site`() async {
            Self.record("Sitemap.Fetch.urls(of:)", expected: 1084) {
                do throws(Sitemap.Fetch.Error) {
                    Benchmark.consume(try await Self.serving.urls(of: Self.origin))
                } catch {}
            }
        }
    }
#endif
