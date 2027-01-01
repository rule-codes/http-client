#if Sitemap
    import Byte
    import HTTP
    import HTTP_Client
    import IETF_RFC_3986
    import IETF_RFC_9110
    import Sitemap
    import Synchronization
    import Standard_Library_Extensions_Test_Support
    import Testing

    @testable import HTTP_Client_Sitemap

    enum `Sitemap.Fetch Tests` {}

    extension `Sitemap.Fetch Tests` {
        typealias Response = IETF.RFC.`9110`.Message.Response<[Byte]>

        static func bytes(_ text: String) -> [Byte] { text.utf8.map { Byte(bitPattern: $0) } }

        static func urlset(_ entries: String...) -> String {
            #"<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">"#
                + entries.map { "<url>\($0)</url>" }.joined() + "</urlset>"
        }

        static func index(_ addresses: String...) -> String {
            #"<?xml version="1.0" encoding="UTF-8"?><sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">"#
                + addresses.map { "<sitemap><loc>\($0)</loc></sitemap>" }.joined() + "</sitemapindex>"
        }

        final class Site: Sendable {
            let pages: [String: String]
            // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
            let requested = Mutex<[String]>([])

            init(_ pages: [String: String]) { self.pages = pages }

            var client: HTTP.Client {
                HTTP.Client.answered { request in
                    guard case .resource(let uri) = request.target else { return Response(status: 400) }
                    self.requested.withLock { $0.append(uri.value) }
                    guard let page = self.pages[uri.value] else { return Response(status: 404) }
                    return Response(status: 200, content: `Sitemap.Fetch Tests`.bytes(page))
                }
            }
        }

        static let origin = IETF.RFC.`3986`.URI(unchecked: "https://example.com")

        @Suite(.hang)
        struct Unit {
            @Test
            func `a Sitemap line of robots.txt names the sitemaps`() async throws {
                let site = Site([
                    "https://example.com/robots.txt": "User-agent: *\nSitemap: https://example.com/maps/a.xml\n",
                    "https://example.com/maps/a.xml": urlset(
                        "<loc>https://example.com/a</loc><lastmod>2026-11-02</lastmod>"
                    ),
                ])
                let urls = try await Sitemap.Fetch(client: site.client).urls(of: origin)
                #expect(urls.map(\.location.description) == ["https://example.com/a"])
                #expect(urls.first?.modified == (try Sitemap.Datetime("2026-11-02")))
                #expect(site.requested.withLock { $0 } == ["https://example.com/robots.txt", "https://example.com/maps/a.xml"])
            }

            @Test
            func `without a Sitemap line the sitemap is /sitemap.xml`() async throws {
                let site = Site([
                    "https://example.com/sitemap.xml": urlset("<loc>https://example.com/b</loc>")
                ])
                let urls = try await Sitemap.Fetch(client: site.client).urls(of: origin)
                #expect(urls.map(\.location.description) == ["https://example.com/b"])
                #expect(site.requested.withLock { $0 } == ["https://example.com/robots.txt", "https://example.com/sitemap.xml"])
            }

            @Test
            func `an index is followed to its two children`() async throws {
                let site = Site([
                    "https://example.com/sitemap.xml": index("https://example.com/1.xml", "https://example.com/2.xml"),
                    "https://example.com/1.xml": urlset("<loc>https://example.com/one</loc>"),
                    "https://example.com/2.xml": urlset("<loc>https://example.com/two</loc>"),
                ])
                let urls = try await Sitemap.Fetch(client: site.client).urls(of: origin)
                #expect(urls.map(\.location.description) == ["https://example.com/one", "https://example.com/two"])
            }

            @Test
            func `a response without content is an empty body`() async throws {
                let client = HTTP.Client.answered { _ in Response(status: 200) }
                await #expect(throws: Sitemap.Fetch.Error.self) {
                    _ = try await Sitemap.Fetch(client: client).urls(of: origin)
                }
            }

            @Test
            func `a page that is no sitemap, at the top or beneath an index, names its address`() async throws {
                let child = "https://example.com/1.xml"
                for (pages, address) in [
                    (["https://example.com/sitemap.xml": "<html></html>"], "https://example.com/sitemap.xml"),
                    (["https://example.com/sitemap.xml": index(child), child: "<html></html>"], child),
                ] {
                    let failure = await #expect(throws: Sitemap.Fetch.Error.self) {
                        _ = try await Sitemap.Fetch(client: Site(pages).client).urls(of: origin)
                    }
                    guard case .unreadable(let named, .parse) = failure else { return #expect(Bool(false), "\(String(describing: failure))") }
                    #expect(named.value == address)
                }
            }

            @Test
            func `a client that fails names the address and its error`() async throws {
                let client = HTTP.Client { _ throws(HTTP.Client.Error) in throw .interrupted }
                let address = try IETF.RFC.`3986`.URI("https://example.com/sitemap.xml")
                await #expect(throws: Sitemap.Fetch.Error.unreadable(address, .client(.interrupted))) {
                    _ = try await Sitemap.Fetch(client: client).urls(of: origin)
                }
            }

            @Test
            func `an origin that is no web address is refused, and nothing is asked for`() async {
                let site = Site([:])
                let relative = IETF.RFC.`3986`.URI(unchecked: "example.com")
                await #expect(throws: Sitemap.Fetch.Error.unreadable(relative, .address)) {
                    _ = try await Sitemap.Fetch(client: site.client).urls(of: relative)
                }
                #expect(site.requested.withLock { $0 }.isEmpty)
            }

            @Test
            func `a failing child names its address`() async throws {
                let site = Site([
                    "https://example.com/sitemap.xml": index("https://example.com/1.xml", "https://example.com/2.xml"),
                    "https://example.com/1.xml": urlset("<loc>https://example.com/one</loc>"),
                ])
                let missing = try IETF.RFC.`3986`.URI("https://example.com/2.xml")
                await #expect(throws: Sitemap.Fetch.Error.unreadable(missing, .status(404))) {
                    _ = try await Sitemap.Fetch(client: site.client).urls(of: origin)
                }
            }
        }
    }
#endif
