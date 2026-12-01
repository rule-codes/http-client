// swift-tools-version: 6.4
import PackageDescription

// AsyncHTTPClient builds on these platforms only; swift-nio-extras does not compile on Windows.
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
    ],
    traits: [
        .trait(name: "AsyncHTTPClient", description: "A network transport for macOS and Linux, over AsyncHTTPClient"),
        .trait(name: "Public", description: "A client that fetches public pages only, over a DNS resolver and the RFC 6890 ranges"),
    ],
    dependencies: [
        .package(url: "https://github.com/rule-codes/http-router", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-9110", branch: "main"),
        .package(url: "https://github.com/rule-codes/byte", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-1035", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-3986", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-6890", branch: "main"),
        .package(url: "https://github.com/rule-codes/ip-address", branch: "main"),
        .package(url: "https://github.com/rule-codes/domain-name-system", branch: "main"),
        .package(url: "https://github.com/rule-codes/cardinal", branch: "main"),
        .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.37.1"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.80.0"),
    ],
    targets: [
        .target(
            name: "HTTP Client",
            dependencies: [
                .product(name: "HTTP", package: "http-router"),
                .product(name: "RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
            ]
        ),
        .target(
            name: "HTTP Client Fetch",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "HTTP", package: "http-router"),
                .product(name: "RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
            ],
            swiftSettings: [.enableExperimentalFeature("Extern")]
        ),
        .target(
            name: "HTTP Client Foundation Integration",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "HTTP", package: "http-router"),
                .product(name: "RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
            ]
        ),
        .target(
            name: "HTTP Client Network",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "HTTP", package: "http-router"),
                .product(name: "RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(
                    name: "AsyncHTTPClient",
                    package: "async-http-client",
                    condition: .when(platforms: network, traits: ["AsyncHTTPClient"])
                ),
                .product(
                    name: "NIOCore",
                    package: "swift-nio",
                    condition: .when(platforms: network, traits: ["AsyncHTTPClient"])
                ),
                .product(
                    name: "NIOHTTP1",
                    package: "swift-nio",
                    condition: .when(platforms: network, traits: ["AsyncHTTPClient"])
                ),
            ]
        ),
        .target(
            name: "HTTP Client Public",
            dependencies: [
                .target(name: "HTTP Client"),
                .product(name: "HTTP", package: "http-router"),
                .product(name: "RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
                .product(name: "RFC 1035", package: "ietf-rfc-1035"),
                .product(name: "RFC 3986", package: "ietf-rfc-3986"),
                .product(name: "RFC 6890", package: "ietf-rfc-6890"),
                .product(name: "IP Address", package: "ip-address"),
                .product(name: "Domain Name System", package: "domain-name-system"),
            ]
        ),
        .testTarget(
            name: "HTTP Client Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Fetch"),
                .product(name: "HTTP", package: "http-router"),
                .product(name: "RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
            ]
        ),
        .testTarget(
            name: "HTTP Client Foundation Integration Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Foundation Integration"),
                .product(name: "HTTP", package: "http-router"),
                .product(name: "RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
            ]
        ),
        .testTarget(
            name: "HTTP Client Public Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Public"),
                .product(name: "HTTP", package: "http-router"),
                .product(name: "RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
                .product(name: "RFC 1035", package: "ietf-rfc-1035"),
                .product(name: "RFC 3986", package: "ietf-rfc-3986"),
                .product(name: "RFC 6890", package: "ietf-rfc-6890"),
                .product(name: "IP Address", package: "ip-address"),
                .product(name: "Domain Name System", package: "domain-name-system"),
            ]
        ),
        .testTarget(
            name: "HTTP Client Network Tests",
            dependencies: [
                .target(name: "HTTP Client"),
                .target(name: "HTTP Client Network"),
                .product(name: "HTTP", package: "http-router"),
                .product(name: "RFC 9110", package: "ietf-rfc-9110"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(
                    name: "NIOCore",
                    package: "swift-nio",
                    condition: .when(platforms: network, traits: ["AsyncHTTPClient"])
                ),
                .product(
                    name: "NIOPosix",
                    package: "swift-nio",
                    condition: .when(platforms: network, traits: ["AsyncHTTPClient"])
                ),
                .product(
                    name: "NIOHTTP1",
                    package: "swift-nio",
                    condition: .when(platforms: network, traits: ["AsyncHTTPClient"])
                ),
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
