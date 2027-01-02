// swift-tools-version: 6.4
import PackageDescription

let network: [Platform] = [.macOS, .iOS, .tvOS, .watchOS, .visionOS, .linux, .android]

let package = Package(
    name: "http-client",
    platforms: [
        .macOS(.v27),
        .iOS(.v27),
        .tvOS(.v27),
        .watchOS(.v27),
        .visionOS(.v27),
    ],
    products: [
        .library(name: "HTTP Client", targets: ["HTTP Client"]),
        .library(name: "HTTP Client Fetch", targets: ["HTTP Client Fetch"]),
        .library(name: "HTTP Client Foundation Integration", targets: ["HTTP Client Foundation Integration"]),
        .library(name: "HTTP Client Network", targets: ["HTTP Client Network"]),
        .library(name: "HTTP Client Public", targets: ["HTTP Client Public"]),
        .library(name: "HTTP Client Interface", targets: ["HTTP Client Interface"]),
        .library(name: "HTTP Client Server Sent Events", targets: ["HTTP Client Server Sent Events"]),
        .library(name: "HTTP Client Sitemap", targets: ["HTTP Client Sitemap"]),
        .library(name: "HTTP Client Throttle", targets: ["HTTP Client Throttle"]),
    ],
    traits: [
        .trait(name: "Interface", description: "HTTP Client Interface: a client is a transport of http-router, so an interface is built over it"),
        .trait(name: "ServerSentEvents", description: "HTTP Client Server Sent Events: a connection to an event stream that reconnects and resumes, over whatwg-html"),
        .trait(name: "Sitemap", description: "HTTP Client Sitemap: every address of a site's sitemaps, read over a client"),
        .trait(name: "Throttle", description: "HTTP Client Throttle: a client that keeps under a throttle and a client that retries a refused request, over throttle"),
        .trait(name: "Socket", description: "A network transport for macOS and Linux, over socket, RFC 9112 and tls"),
        .trait(name: "Public", description: "A client that fetches public pages only, over a DNS resolver and the RFC 6890 ranges"),
    ],
    dependencies: [
        .package(url: "https://github.com/rule-codes/async-sequence", branch: "main"),
        .package(url: "https://github.com/rule-codes/http", branch: "main"),
        .package(
            url: "https://github.com/rule-codes/http-router",
            branch: "main",
            traits: [
                .defaults,
                .trait(name: "Interface", condition: .when(traits: ["Interface"])),
                .trait(name: "Either", condition: .when(traits: ["Interface"])),
                .trait(name: "Form", condition: .when(traits: ["Interface"])),
                .trait(name: "JSON", condition: .when(traits: ["Interface"])),
            ]
        ),
        .package(url: "https://github.com/rule-codes/sitemap", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-9309", branch: "main"),
        .package(url: "https://github.com/rule-codes/throttle", branch: "main"),
        .package(
            url: "https://github.com/rule-codes/clock",
            branch: "main",
            traits: [
                .defaults,
                .trait(name: "Throttle", condition: .when(traits: ["Throttle"])),
            ]
        ),
        .package(url: "https://github.com/rule-codes/whatwg-html", branch: "main"),
        .package(url: "https://github.com/rule-codes/coder", branch: "main"),
        .package(url: "https://github.com/rule-codes/either", branch: "main"),
        .package(url: "https://github.com/rule-codes/form", branch: "main", traits: ["Macros"]),
        .package(url: "https://github.com/rule-codes/interface", branch: "main"),
        .package(url: "https://github.com/rule-codes/json", branch: "main", traits: ["Macros"]),
        .package(url: "https://github.com/rule-codes/parser", branch: "main"),
        .package(url: "https://github.com/rule-codes/serializer", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-9110", branch: "main"),
        .package(url: "https://github.com/rule-codes/iana-media-types", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-7617", branch: "main"),
        .package(url: "https://github.com/rule-codes/byte", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-1035", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-768", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-3986", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-6454", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-6750", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-6761", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-6890", branch: "main"),
        .package(url: "https://github.com/rule-codes/ip-address", branch: "main"),
        .package(
            url: "https://github.com/rule-codes/domain-name-system",
            branch: "main",
            traits: [
                .defaults,
                .trait(name: "ISO_9945", condition: .when(traits: ["Socket"])),
                .trait(name: "IETF_RFC_3986", condition: .when(traits: ["Socket", "Public"])),
            ]
        ),
        .package(
            url: "https://github.com/rule-codes/socket",
            branch: "main",
            traits: [
                .defaults,
                .trait(name: "Event", condition: .when(traits: ["Socket"])),
                .trait(name: "IPAddress", condition: .when(traits: ["Socket"])),
            ]
        ),
        .package(
            url: "https://github.com/rule-codes/ietf-rfc-9112",
            branch: "main",
            traits: [.defaults, .trait(name: "Coder", condition: .when(traits: ["Socket"]))]
        ),
        .package(url: "https://github.com/rule-codes/tls", branch: "main"),
        .package(url: "https://github.com/rule-codes/stream", branch: "main"),
        .package(url: "https://github.com/rule-codes/cardinal", branch: "main"),
        .package(url: "https://github.com/rule-codes/standard-library-extensions", branch: "main"),
    ],
    targets: [
        .target(
            name: "HTTP Client",
            dependencies: [
                .product(name: "HTTP", package: "http"),
                .product(name: "IETF RFC 6750", package: "ietf-rfc-6750"),
                .product(name: "IETF RFC 7617", package: "ietf-rfc-7617"),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "IETF RFC 3986", package: "ietf-rfc-3986"),
                .product(name: "IETF RFC 6454", package: "ietf-rfc-6454"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
            ]
        ),
        .target(
            name: "HTTP Client Fetch",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "HTTP", package: "http"),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
            ],
            swiftSettings: [.enableExperimentalFeature("Extern")]
        ),
        .target(
            name: "HTTP Client Foundation Integration",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "HTTP", package: "http"),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
            ]
        ),
        .target(
            name: "HTTP Client Network",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "IETF RFC 768", package: "ietf-rfc-768", condition: .when(platforms: network, traits: ["Socket"])),
                .product(name: "HTTP", package: "http", condition: .when(traits: ["Socket"])),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110", condition: .when(traits: ["Socket"])),
                .product(name: "Byte", package: "byte", condition: .when(traits: ["Socket"])),
                .product(name: "Cardinal", package: "cardinal", condition: .when(traits: ["Socket"])),
                .product(name: "Clock Concurrency", package: "clock", condition: .when(platforms: network, traits: ["Socket"])),
                .product(name: "Socket", package: "socket", condition: .when(platforms: network, traits: ["Socket"])),
                .product(name: "Socket Event", package: "socket", condition: .when(platforms: network, traits: ["Socket"])),
                .product(name: "Either", package: "either", condition: .when(platforms: network, traits: ["Socket"])),
                .product(
                    name: "Socket IP Address",
                    package: "socket",
                    condition: .when(platforms: network, traits: ["Socket"])
                ),
                .product(name: "TLS", package: "tls", condition: .when(platforms: network, traits: ["Socket"])),
                .product(name: "Stream", package: "stream", condition: .when(platforms: network, traits: ["Socket"])),
                .product(name: "TLS Security", package: "tls", condition: .when(platforms: [.macOS], traits: ["Socket"])),
                .product(
                    name: "IETF RFC 9112",
                    package: "ietf-rfc-9112",
                    condition: .when(platforms: network, traits: ["Socket"])
                ),
                .product(
                    name: "IETF RFC 3986",
                    package: "ietf-rfc-3986",
                    condition: .when(platforms: network, traits: ["Socket"])
                ),
                .product(
                    name: "IETF RFC 1035",
                    package: "ietf-rfc-1035",
                    condition: .when(platforms: network, traits: ["Socket"])
                ),
                .product(
                    name: "IP Address",
                    package: "ip-address",
                    condition: .when(platforms: network, traits: ["Socket"])
                ),
                .product(
                    name: "Domain Name System",
                    package: "domain-name-system",
                    condition: .when(platforms: network, traits: ["Socket"])
                ),
                .product(
                    name: "Domain Name System ISO 9945",
                    package: "domain-name-system",
                    condition: .when(platforms: network, traits: ["Socket"])
                ),
                .product(
                    name: "Domain Name System IETF RFC 3986",
                    package: "domain-name-system",
                    condition: .when(platforms: network, traits: ["Socket"])
                ),
            ]
        ),
        .target(
            name: "HTTP Client Public",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "HTTP", package: "http", condition: .when(traits: ["Public"])),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110", condition: .when(traits: ["Public"])),
                .product(name: "Byte", package: "byte", condition: .when(traits: ["Public"])),
                .product(name: "IETF RFC 1035", package: "ietf-rfc-1035", condition: .when(traits: ["Public"])),
                .product(name: "IETF RFC 3986", package: "ietf-rfc-3986", condition: .when(traits: ["Public"])),
                .product(name: "IETF RFC 6761", package: "ietf-rfc-6761", condition: .when(traits: ["Public"])),
                .product(name: "IETF RFC 6890", package: "ietf-rfc-6890", condition: .when(traits: ["Public"])),
                .product(name: "IP Address", package: "ip-address", condition: .when(traits: ["Public"])),
                .product(name: "Domain Name System", package: "domain-name-system", condition: .when(traits: ["Public"])),
                .product(name: "Domain Name System IETF RFC 3986", package: "domain-name-system", condition: .when(traits: ["Public"])),
                .product(name: "Either", package: "either", condition: .when(traits: ["Public"])),
            ]
        ),
        .target(
            name: "HTTP Client Interface",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "Async Sequence", package: "async-sequence", condition: .when(traits: ["Interface"])),
                .product(name: "Byte", package: "byte", condition: .when(traits: ["Interface"])),
                .product(name: "Either", package: "either", condition: .when(traits: ["Interface"])),
                .product(name: "HTTP", package: "http", condition: .when(traits: ["Interface"])),
                .product(name: "HTTP Router Interface", package: "http-router", condition: .when(traits: ["Interface"])),
                .product(name: "HTTP Router", package: "http-router", condition: .when(traits: ["Interface"])),
                .product(name: "IETF RFC 3986", package: "ietf-rfc-3986", condition: .when(traits: ["Interface"])),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110", condition: .when(traits: ["Interface"])),
            ]
        ),
        .target(
            name: "HTTP Client Server Sent Events",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "HTTP", package: "http", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "WHATWG HTML", package: "whatwg-html", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "WHATWG HTML Server Sent Events", package: "whatwg-html", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "Byte", package: "byte", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "Cardinal", package: "cardinal", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "Clock Concurrency", package: "clock", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "Throttle", package: "throttle", condition: .when(traits: ["ServerSentEvents"])),
            ]
        ),
        .target(
            name: "HTTP Client Sitemap",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "HTTP", package: "http", condition: .when(traits: ["Sitemap"])),
                .product(name: "IETF RFC 3986", package: "ietf-rfc-3986", condition: .when(traits: ["Sitemap"])),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110", condition: .when(traits: ["Sitemap"])),
                .product(name: "IETF RFC 9309", package: "ietf-rfc-9309", condition: .when(traits: ["Sitemap"])),
                .product(name: "Sitemap", package: "sitemap", condition: .when(traits: ["Sitemap"])),
                .product(name: "Byte", package: "byte", condition: .when(traits: ["Sitemap"])),
            ]
        ),
        .target(
            name: "HTTP Client Throttle",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "HTTP", package: "http", condition: .when(traits: ["Throttle"])),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110", condition: .when(traits: ["Throttle"])),
                .product(name: "Byte", package: "byte", condition: .when(traits: ["Throttle"])),
                .product(name: "Cardinal", package: "cardinal", condition: .when(traits: ["Throttle"])),
                .product(name: "Throttle", package: "throttle", condition: .when(traits: ["Throttle"])),
                .product(name: "Clock Concurrency", package: "clock", condition: .when(traits: ["Throttle"])),
                .product(name: "Clock Throttle", package: "clock", condition: .when(traits: ["Throttle"])),
            ]
        ),
        .testTarget(
            name: "HTTP Client Interface Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Interface"),
                .product(name: "Async Sequence", package: "async-sequence", condition: .when(traits: ["Interface"])),
                .product(name: "HTTP", package: "http"),
                .product(name: "HTTP Router", package: "http-router", condition: .when(traits: ["Interface"])),
                .product(name: "HTTP Router Interface", package: "http-router", condition: .when(traits: ["Interface"])),
                .product(name: "HTTP Router Form", package: "http-router", condition: .when(traits: ["Interface"])),
                .product(name: "HTTP Router JSON", package: "http-router", condition: .when(traits: ["Interface"])),
                .product(name: "HTTP Router Reply", package: "http-router", condition: .when(traits: ["Interface"])),
                .product(name: "WHATWG HTML", package: "whatwg-html", condition: .when(traits: ["Interface"])),
                .product(name: "WHATWG HTML Server Sent Events", package: "whatwg-html", condition: .when(traits: ["Interface"])),
                .product(name: "Byte", package: "byte"),
                .product(name: "Coder", package: "coder", condition: .when(traits: ["Interface"])),
                .product(name: "Either", package: "either", condition: .when(traits: ["Interface"])),
                .product(name: "Form", package: "form", condition: .when(traits: ["Interface"])),
                .product(name: "Form Macros", package: "form", condition: .when(traits: ["Interface"])),
                .product(name: "Interface", package: "interface", condition: .when(traits: ["Interface"])),
                .product(name: "IETF RFC 6750", package: "ietf-rfc-6750"),
                .product(name: "IETF RFC 3986", package: "ietf-rfc-3986"),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "JSON", package: "json", condition: .when(traits: ["Interface"])),
                .product(name: "JSON Macros", package: "json", condition: .when(traits: ["Interface"])),
                .product(name: "Parser", package: "parser", condition: .when(traits: ["Interface"])),
                .product(name: "Serializer", package: "serializer", condition: .when(traits: ["Interface"])),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions"),
            ]
        ),
        .testTarget(
            name: "HTTP Client Server Sent Events Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Server Sent Events"),
                .product(name: "HTTP", package: "http", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "WHATWG HTML", package: "whatwg-html", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "WHATWG HTML Server Sent Events", package: "whatwg-html", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "Byte", package: "byte", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "Cardinal", package: "cardinal", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "Clock Concurrency", package: "clock", condition: .when(traits: ["ServerSentEvents"])),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions", condition: .when(traits: ["ServerSentEvents"])),
            ]
        ),
        .testTarget(
            name: "HTTP Client Sitemap Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Sitemap"),
                .product(name: "HTTP", package: "http"),
                .product(name: "IETF RFC 3986", package: "ietf-rfc-3986"),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Sitemap", package: "sitemap", condition: .when(traits: ["Sitemap"])),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions"),
            ]
        ),
        .testTarget(
            name: "HTTP Client Throttle Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Throttle"),
                .product(name: "HTTP", package: "http"),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Throttle", package: "throttle", condition: .when(traits: ["Throttle"])),
                .product(name: "Clock Concurrency", package: "clock", condition: .when(traits: ["Throttle"])),
                .product(name: "Clock Throttle", package: "clock", condition: .when(traits: ["Throttle"])),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions"),
            ]
        ),
        .testTarget(
            name: "HTTP Client Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Fetch"),
                .product(name: "HTTP", package: "http"),
                .product(name: "IETF RFC 6750", package: "ietf-rfc-6750"),
                .product(name: "IETF RFC 7617", package: "ietf-rfc-7617"),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "IETF RFC 3986", package: "ietf-rfc-3986"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions"),
            ]
        ),
        .testTarget(
            name: "HTTP Client Foundation Integration Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Foundation Integration"),
                .product(name: "HTTP", package: "http"),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions"),
            ]
        ),
        .testTarget(
            name: "HTTP Client Public Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Public"),
                .product(name: "HTTP", package: "http"),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "IANA Media Types", package: "iana-media-types", condition: .when(traits: ["Public"])),
                .product(name: "Byte", package: "byte"),
                .product(name: "IETF RFC 1035", package: "ietf-rfc-1035", condition: .when(traits: ["Public"])),
                .product(name: "IETF RFC 3986", package: "ietf-rfc-3986"),
                .product(name: "IETF RFC 6761", package: "ietf-rfc-6761", condition: .when(traits: ["Public"])),
                .product(name: "IP Address", package: "ip-address", condition: .when(traits: ["Public"])),
                .product(name: "Domain Name System", package: "domain-name-system", condition: .when(traits: ["Public"])),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions"),
            ]
        ),
        .testTarget(
            name: "HTTP Client Network Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Foundation Integration"),
                .target(name: "HTTP Client Network"),
                .product(name: "HTTP", package: "http"),
                .product(name: "IETF RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Clock Concurrency", package: "clock", condition: .when(platforms: network, traits: ["Socket"])),
                .product(
                    name: "Socket",
                    package: "socket",
                    condition: .when(platforms: network, traits: ["Socket"])
                ),
                .product(
                    name: "Socket Event",
                    package: "socket",
                    condition: .when(platforms: network, traits: ["Socket"])
                ),
                .product(
                    name: "IP Address",
                    package: "ip-address",
                    condition: .when(platforms: network, traits: ["Socket"])
                ),
                .product(name: "IETF RFC 9112", package: "ietf-rfc-9112", condition: .when(platforms: network, traits: ["Socket"])),
                .product(name: "IETF RFC 3986", package: "ietf-rfc-3986", condition: .when(platforms: network, traits: ["Socket"])),
                .product(name: "Stream", package: "stream", condition: .when(platforms: network, traits: ["Socket"])),
                .product(name: "TLS", package: "tls", condition: .when(platforms: network, traits: ["Socket"])),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where ![.system, .binary, .plugin, .macro].contains(target.type) {
    target.swiftSettings =
        (target.swiftSettings ?? []) + [
            .strictMemorySafety(),
            .enableUpcomingFeature("ExistentialAny"),
            .enableUpcomingFeature("InternalImportsByDefault"),
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            .enableUpcomingFeature("InferIsolatedConformances"),
            .enableExperimentalFeature("Lifetimes"),
            .treatAllWarnings(as: .error),
        ]
}
