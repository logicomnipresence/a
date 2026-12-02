# Feed Visible Cards And Filter

Updated: 2026-09-10

## Goal

Keep Home smooth by treating visible feed cards as the only fully active cards, while preserving live Nostr behavior and native SwiftUI navigation.

## Diagnosis

Home already has bounded pagination and a lazy rendered list, but each visible event card still owns too much reactive work:

- per-card SwiftData queries for reactions, reposts, comments, thread replies, and profiles
- per-card verification tasks
- per-card media state and presentation state

That means the feed cost is not only "how many cards are mounted", but also "how many live data sources each mounted card owns".

The feed filter also resets to `Global` because it is currently local `@State` in `HomeView`, not persisted per active key.

## Phase 1

Implemented on 2026-08-28:

- Persist Home filter selection per active public key.
- Restore that filter when the active key changes or Home reappears.
- Introduce a lightweight Home-only event card path.
- Resolve author profile, reposter profile, like count, comment count, and repost/like state in batch for visible feed items.
- Keep `EventView` full-featured for thread and profile destinations.

## Architecture

```text
HomeFeedController
    -> visible FeedItem values
    -> HomeView
    -> FeedEventSupplementStore
    -> FeedEventView (lightweight)

Thread/Profile
    -> EventView (full)
```

The important boundary is:

- `Home` cards draw from immutable feed items plus aggregated supplements.
- `Thread` and `Profile` can remain richer and more reactive.

## Phase 2

Implemented on 2026-08-29:

- Track the leading visible event with native `scrollPosition` and stable Nostr event IDs.
- Preserve that event as the visual anchor when older items are appended and newer items are pruned.
- Move older-page demand from scroll geometry to a stable bottom visibility boundary.
- Keep geometry observation responsible only for toolbar direction and collapse state.
- Make deterministic avatar fallback updates idempotent so unrelated feed updates do not flash the placeholder.

The bottom boundary is edge-triggered: becoming visible requests one page and becoming hidden rearms it. The active scroll-position anchor introduced in this phase was removed in Phase 3 after runtime testing showed that it snapped variable-height cards.

## Phase 3

Implemented on 2026-08-29 after runtime scroll testing exposed anchor jumps:

- Remove the active `scrollPosition(..., anchor: .top)` binding from Home. It preserved an event ID but snapped that event to a different visual position when the data window changed.
- Stop pruning newer items while the user is reading older history. Appending below the viewport therefore cannot invalidate content above the reader.
- Prefetch at most 20 older values from cache or relay into a controller-owned buffer.
- Consume exactly one buffered event per bottom-boundary demand.
- Publish each append as one atomic `visibleItems` snapshot instead of append, sort, and prune mutations.
- Show one skeleton only while waiting for network. Buffered and cached values do not fake a loading state.
- Resolve reactive event supplements only for IDs SwiftUI reports as visible.
- Log viewport range, approximate offset, boundary transitions, demand, buffer preparation, single-item append, cursor, and exhaustion under the `HomeFeedController:` prefix.

The logical history may grow during a reading session, but only viewport cards receive reactive supplements and `LazyVStack` remains responsible for mounting. Home never removes items above the reader during ordinary pagination. Memory-pressure handling remains the explicit safety valve: it retains a small newest slice and requires a bounded latest rebase.

## Phase 4

Implemented on 2026-09-10 after aggressive-scroll testing exposed repeated demands and batched publication:

- Keep the footer skeleton as a visual continuation marker only. Its appearance does not initiate work.
- Start one demand token when a physical drag enters `tracking` or `interacting`.
- Evaluate the final distance to the bottom from `ScrollPhaseChangeContext` only when that interaction reaches `idle`.
- Allow at most one older-item demand for that completed physical interaction. Programmatic and layout-driven idle transitions cannot demand content.
- Pause older-item publication during tracking, interaction, deceleration, and programmatic animation. Relay responses may fill the bounded controller buffer, but they cannot mutate the rendered feed until it is idle.
- Publish exactly one older item with an in-place tail append. Incremental pagination never sorts the visible collection, inserts above its tail, or removes an existing item.
- Keep cache and relay fetches batched internally for efficiency while separating that transport batch size from the one-item presentation limit.
- Remove UUID task triggers, run-loop yields, pending-demand replay, and boundary rearming from pagination.
- Log every demand and publication with an interaction sequence plus `appended=1` and `removed=0` diagnostics.

The retained Home history is append-only during ordinary older pagination. `LazyVStack` controls view mounting, while the current supplement store retains lightweight values for the session history; narrowing that supplement working set requires separate profiling and must not reintroduce per-frame visibility mutations.

## Current Tradeoff

This first cut removes the hottest per-card SwiftData subscriptions from Home, but it does not yet fully unify all event presentation into a single shared resolver.

That is intentional. It reduces feed pressure now without risking thread/profile regressions.

## Next Steps

1. Extract a shared event header/footer presentation layer used by both `FeedEventView` and `EventView`.
2. Move profile verification refresh out of card lifecycle and into profile ingestion or a dedicated cache refresher.
3. Add targeted logging for visible-card count, supplement refresh count, and feed render churn.
4. Profile retained feed values, mounted rows, decoded media, and supplement caches before introducing any new history-retention limit.
