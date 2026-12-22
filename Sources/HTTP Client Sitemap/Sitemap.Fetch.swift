#if Sitemap
    import Byte
    public import HTTP
    public import HTTP_Client
    public import IETF_RFC_3986
    import IETF_RFC_9110
    import IETF_RFC_9309
    public import Sitemap

    extension Sitemap {
        public struct Fetch: Sendable {
            public let client: HTTP.Client

            public init(client: HTTP.Client) {
                self.client = client
            }
        }
    }

    extension Sitemap.Fetch {
        public func urls(of origin: IETF.RFC.`3986`.URI) async throws(Error) -> [Sitemap.URL] {
            var urls: [Sitemap.URL] = []
            for address in await addresses(of: origin) {
                let location = address
                guard location.isHTTP else { throw .unreadable(location, .address) }
                let bytes = try await read(location)
                do throws(Sitemap.Parse.Error) {
                    urls += try Sitemap.URLSet(parsing: bytes).urls
                    continue
                } catch .unexpected(_, in: nil) {
                } catch {
                    throw .unreadable(location, .parse(error))
                }
                let index: Sitemap.Index
                do throws(Sitemap.Parse.Error) {
                    index = try Sitemap.Index(parsing: bytes)
                } catch {
                    throw .unreadable(location, .parse(error))
                }
                for entry in index.entries {
                    let child = entry.location.uri
                    let childBytes = try await read(child)
                    do throws(Sitemap.Parse.Error) {
                        urls += try Sitemap.URLSet(parsing: childBytes).urls
                    } catch {
                        throw .unreadable(child, .parse(error))
                    }
                }
            }
            return urls
        }

        func addresses(of origin: IETF.RFC.`3986`.URI) async -> [IETF.RFC.`3986`.URI] {
            do throws(Error) {
                let robots = try await read(resolve("/robots.txt", in: origin))
                var seen: [IETF.RFC.`3986`.URI] = []
                for uri in IETF.RFC.`9309`.File(parsing: robots).sitemaps where !seen.contains(uri) {
                    seen.append(uri)
                }
                if !seen.isEmpty { return seen }
            } catch {
            }
            do throws(Error) {
                return [try resolve("/sitemap.xml", in: origin)]
            } catch {
                return [origin]
            }
        }

        func resolve(_ address: String, in origin: IETF.RFC.`3986`.URI) throws(Error) -> IETF.RFC.`3986`.URI {
            do throws(IETF.RFC.`3986`.Error) {
                return try origin.resolve(address)
            } catch {
                throw .unreadable(origin, .address)
            }
        }

        func read(_ address: IETF.RFC.`3986`.URI) async throws(Error) -> [UInt8] {
            let response: IETF.RFC.`9110`.Message.Response<[Byte]>
            do throws(HTTP.Client.Error) {
                response = try await client.send(
                    IETF.RFC.`9110`.Message.Request(method: .get, target: .resource(address))
                )
            } catch {
                throw .unreadable(address, .client(error))
            }
            guard response.status.isSuccessful else { throw .unreadable(address, .status(response.status.code)) }
            return (response.content ?? []).map(\.bitPattern)
        }
    }

#endif
