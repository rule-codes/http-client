# http-client

Use this package to send an RFC 9110 request and get its response without committing to how it travels.

Class: composition.

Licence: AGPL 3.0 only, or the [commercial licence](https://rule.codes/licence), from €2,000 a year.

## Install

- `.package(url: "https://github.com/rule-codes/http-client", branch: "main")`
- `.product(name: "HTTP Client", package: "http-client")`
- `.product(name: "HTTP Client Fetch", package: "http-client")`
- `.product(name: "HTTP Client Foundation Integration", package: "http-client")`
- `.product(name: "HTTP Client Network", package: "http-client")`, which needs `traits: ["Socket"]` on the `.package` line
- `.product(name: "HTTP Client Public", package: "http-client")`, which needs `traits: ["Public"]` on the `.package` line
- `.product(name: "HTTP Client Interface", package: "http-client")`, which needs `traits: ["Interface"]` on the `.package` line
- `.product(name: "HTTP Client Server Sent Events", package: "http-client")`, which needs `traits: ["ServerSentEvents"]` on the `.package` line
- `.product(name: "HTTP Client Sitemap", package: "http-client")`, which needs `traits: ["Sitemap"]` on the `.package` line
- `.product(name: "HTTP Client Throttle", package: "http-client")`, which needs `traits: ["Throttle"]` on the `.package` line

## Products

- `HTTP Client` (library)
- `HTTP Client Fetch` (library)
- `HTTP Client Foundation Integration` (library)
- `HTTP Client Network` (library)
- `HTTP Client Public` (library)
- `HTTP Client Interface` (library)
- `HTTP Client Server Sent Events` (library)
- `HTTP Client Sitemap` (library)
- `HTTP Client Throttle` (library)

`client.origin(_:)` sends every request to one address. An operation that belongs to another host beside it (`HTTP.Target.Prefix` of `http-router`) goes there by itself: with the origin `https://logs.eu-west-1.amazonaws.com` and the prefix `stream-`, to `https://stream-logs.eu-west-1.amazonaws.com`. What is applied before `origin`, as a signer, sees that host. `origin(_:prefix: .omitted)` leaves the prefix out, for a local stand-in that has one host.

An address that an earlier reply gave, on a host nobody knows before, is sent through `client.reaching(address)`; an interface over the client does so by itself for a call whose address is an argument (`HTTP.Target.Address` of `http-router`). Where the address has the origin the client was given with `origin` (scheme, host and port), or one of those in `and:`, it is the client itself. Anywhere else it is the client with nothing added: no key, no header, no signature, and no origin that would refuse the host. So a key goes only where the caller said it goes, whatever the order in which `origin`, `bearer` and the rest were applied, and also through `counting`, `limited` and `retrying`. A program that writes a client around another to add a key, as one that renews a token when a reply refuses it, does so in `client.authorized(wrapping:)`, which keeps to the same rule. A client that is written around another with its own `init` alone sends to such an address through the client within, which refuses a host that is not its own.

An operation whose host is no beginning before the client's (`HTTP.Target.Host`) names both: the form of the client's host and its own. What the two names in braces share, such as the region, is read from the client's host, so `https://s3.eu-west-1.amazonaws.com` gives `….s3-object-lambda.eu-west-1.amazonaws.com`. A client whose host is not of that form refuses the call, and nothing is sent; `.omitted` sends it to the client's own host.

## Traits

- `Interface`
- `ServerSentEvents`
- `Sitemap`
- `Throttle`
- `Socket`
- `Public`

## Platforms

- macOS 27
- iOS 27
- tvOS 27
- watchOS 27
- visionOS 27

## Interface

### HTTP_Client

- `HTTP.Client` (struct)
- `HTTP.Client.Body` (struct)
- `HTTP.Client.Body.AsyncIterator` (typealias)
- `HTTP.Client.Body.Element` (typealias)
- `HTTP.Client.Body.Failure` (typealias)
- `HTTP.Client.Counter` (class)
- `HTTP.Client.Error` (enum)
- `HTTP.Client.Prefix` (enum)
- `HTTP.Client.Reader` (struct)
- `HTTP.Client.Reader.Element` (typealias)
- `HTTP.Client.Reader.Failure` (typealias)
- `HTTP.Client.Streaming` (struct)

### HTTP_Client_Fetch

- `HTTP.Client.Fetch` (enum)

### HTTP_Client_Interface

- `HTTP.Client.Chunks` (typealias)
- `HTTP.Client.Failure` (typealias)

### HTTP_Client_Public

- `HTTP.Client.Public` (struct)
- `HTTP.Client.Public.Error` (enum)

### HTTP_Client_Server_Sent_Events

- `WHATWG.HTML.Event.Source.Connection` (struct)
- `WHATWG.HTML.Event.Source.Connection.AsyncIterator` (typealias)
- `WHATWG.HTML.Event.Source.Connection.Element` (typealias)
- `WHATWG.HTML.Event.Source.Connection.Error` (enum)
- `WHATWG.HTML.Event.Source.Connection.Failure` (typealias)
- `WHATWG.HTML.Event.Source.Connection.Interruption` (enum)
- `WHATWG.HTML.Event.Source.Connection.Iterator` (struct)
- `WHATWG.HTML.Event.Source.Connection.Iterator.Element` (typealias)
- `WHATWG.HTML.Event.Source.Connection.Iterator.Failure` (typealias)
- `WHATWG.HTML.Event.Source.Connection.Pause` (struct)
- `WHATWG.HTML.Event.Source.Connection.Update` (enum)

### HTTP_Client_Sitemap

- `Sitemap.Fetch` (struct)
- `Sitemap.Fetch.Error` (enum)
- `Sitemap.Fetch.Error.Reason` (enum)

### HTTP_Client_Throttle

- `HTTP.Client.Whole` (struct)

## Left out

On Linux, over FoundationNetworking, an exchange of `HTTP Client Foundation Integration` is whole: a request body is read in full before it is sent, and the answer arrives only once it has ended, so an answer that never ends (an event stream) does not arrive and memory holds all of it.
