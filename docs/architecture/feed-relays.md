# Feed, Relay and Replaceable-Event Contract

## Relay completion

- Each relay owns its completion state and cursor for a subscription.
- A page is complete only after the query's explicit completion condition,
  normally EOSE for every participating relay or a documented relay failure.
- A timeout is a watchdog or failure policy. It is never proof that a successful
  query is complete.
- A late callback from the active query cannot be silently discarded after its
  cursor range has been skipped.
- Empty completed pages are successful `upToDate` results, not failures.

## Pagination

- Advancing a cursor must not create gaps across relays with different latency.
- Deduplication is by stable event identity and does not change cursor coverage.
- Cached rows may be shown immediately, but cache display and network completion
  are separate states.
- Refreshing or inserting events must preserve the visible reading position.
  Hard-coded offsets, delayed corrections and repeated layout settling are not
  accepted substitutes for an explicit anchor.

## Outbox coverage

- Connection limits limit concurrent work, not the total relay universe.
- Every requested author must remain covered by an advertised relay or an
  explicit fallback.
- A bounded worker queue may process relay groups in waves. `prefix(limit)` on
  the complete relay plan is forbidden unless a proven coverage algorithm has
  already selected a set that covers every author.

## Replaceable events

- Contact lists, relay lists and other replaceable events are selected using
  the global NIP-01 ordering across the completed query, not first response.
- Equal timestamps require a deterministic event-id tie break.
- Kind `3` is the complete contact list. Follow and unfollow mutations must
  start from the complete newest list; they must never publish a cache or UI
  prefix as the replacement event.
- Persisting a display subset must not destroy the complete protocol value.

## Contact profile metadata

- Following and follower screens are keyed by the complete persisted public-key
  lists. A bounded `RUserProfile` relationship is a presentation cache, not the
  source of membership.
- Missing kind `0` metadata is hydrated for the visible page and the next one
  (prefetched so names are ready when rows scroll in), in serial bounded
  batches. Increasing the visible page may schedule more batches, but
  a batch or connection limit must never become a total identity limit.
- Rows keep public-key identity while metadata arrives so names and avatars can
  update without dropping contacts or changing navigation targets.
- A followers count is a lower bound until a scan completes
  (`followedByRefreshedAt` is set). The UI shows it as "N+" and a running scan
  never lowers or zeroes a stored count. Partial follower writes are throttled
  and the completed scan reconciles the final list.

## Required regression scenarios

- A slow relay responds after a fast relay without losing intermediate events.
- More relay URLs than the concurrency limit still cover every author.
- A slower relay with the newest replaceable event wins.
- A completed empty refresh becomes `upToDate` and leaves visible posts stable.
- Kind, tags and thread identity survive network -> persistence -> reconstruction.
- More contacts than one metadata batch still remain reachable and hydrate in
  subsequent visible pages without truncation.
