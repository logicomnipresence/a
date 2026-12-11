# Architecture

`a` is an iOS Nostr client. Protocol correctness belongs below SwiftUI: views
render typed application state and never decide which relay event wins, whether
a subscription is complete, or what a raw Nostr tag means.

## Data flow

```text
Relays
  -> signature / protocol validation
  -> relay completion and replaceable-event selection
  -> typed domain models
  -> SwiftData persistence
  -> screen controllers
  -> SwiftUI views
```

Each layer may make its own presentation decisions, but it must preserve the
identity, kind, tags and ordering guarantees established by lower layers.

## State ownership

| State | Owner | Consumers |
| --- | --- | --- |
| Relay subscriptions, EOSE and cursors | `NostrData` and relay query helpers | Feed/profile/thread loaders |
| Published relay lists and contact lists | Published-list policies | Feed scope, follow UI, outbox planning |
| Event kind, tags and thread references | Read/write domain models | Persistence and rendering |
| Feed loading and refresh state | `HomeFeedController` | `HomeView` and feed collection view |
| Navigation and presentation | The nearest parent coordinator/presenter | SwiftUI descendants |
| What happens when an action needs to sign without a private key | `KeyManager.requestSigningKey` (read-only identity: passing message; no identity: key sheet) | Every action that signs |
| Parsed event embeds | `EventContentParser` | Event renderers |
| Search video notes, cursors and session like counts | `VideoFeedController` per source, kept by `VideoFeedStore` | Search grid and reel |
| Typed people search: ranking, relay (NIP-50) and NIP-05 lookups | `ProfileSearchController` (`.search` and `.completion` options) | Search, the share sheet, composer @mentions, watcher people |
| Hashtag completion while typing `#` | `HashtagCompletion` (hashtags of cached notes, then Welcome's starter topics) | Composer, watcher filters |

Views must not own a competing copy of these values or infer missing protocol
state from timing, visible rows or cached UI state.

## Contracts

- [Event content and kinds](docs/architecture/event-content.md)
- [Feeds, relays and replaceable events](docs/architecture/feed-relays.md)
- [Thread navigation and protocols](docs/implementation-plans/threaded-comments.md)
- [Search video grid and reels](docs/implementation-plans/search-video-grid.md)
- [Release process](docs/releasing.md)
- [Moderation operations](docs/moderation-operations.md)

Architectural decisions that need historical rationale belong in
`docs/architecture/decisions/`. Tests remain the executable form of every
important invariant.
