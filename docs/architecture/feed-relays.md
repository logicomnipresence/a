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

## Relay connections

- Every relay socket is opened with `URLRequest.nostrRelayWebSocket`, which
  turns off permessage-deflate: the long-lived feed connection, one-shot
  queries, publishing and messages. URLSession's compression fails on the
  second compressed frame from common relays (strfry), so a socket that kept it
  delivered one live event and then failed and reconnected in a loop: the
  new-posts counter showed one post and the feed stopped receiving any.
- A live event that was already ingested this session (from another relay or
  an earlier page) is never counted as a new post again; it is already cached
  or shown.
- The new-posts counter promises posts that are already cached. Tapping it
  merges those cached posts with the latest relay page, so they show even when
  the relays answer slowly or not at all. A refresh that returns nothing while
  posts were promised keeps the counter and reports the failure.
- A relay's retry budget refills only after its connection has carried traffic
  (a received frame or an answered ping). A socket that opens and then fails on
  the first frame does not refill it, so a relay that cannot be used runs out
  of retries instead of cycling connect, open and fail forever.
- Asking the relays to connect (`bootstrapConfiguredRelays`) never cancels a
  retry that is already scheduled; the scheduled attempt is the next connection.
  While a relay waits out its backoff it is not a participant of new requests.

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
- The keys stored on this device (Keys list and sidebar) read the cache only, so
  their kind `0` is refreshed explicitly: at launch, on returning to the app,
  when the network comes back, when a key is added, on opening Keys and on
  pull to refresh. Each key is asked on its own NIP-65 write relays first, then
  on the active and indexer relays, one key at a time and stored as it arrives.
  A refresh respects the network toggle and a ten-minute interval per key; a
  cancelled refresh leaves the keys it did not reach due.
- Every metadata batch asks the indexer relays (`purplepag.es`,
  `user.kindpag.es`) and fills the rest of its bounded relay list with active
  relays. A device with many active relays must never push the indexers out.
- A row that shows a person without being a full event card (thread ancestors,
  reply-summary avatars) only reads the cache, so its screen asks for every
  displayed key without displayable metadata in one batch
  (`ProfileMetadataHydrator.requestMissingProfiles`). The request runs on the
  hydrator's own task, so a list that changes while it is out never cancels it.
  Keys the shared relays do not answer are asked again on their own NIP-65
  write relays, a bounded number per batch. The ten-minute interval per key
  still applies, so a key with no published profile is not asked in a loop.
- A profile name is free text. `String.isValidName()` only rejects empty, blank
  and invisible-only names, so "Leo Wandersleb" or "Jack 🌱" are shown as
  written. `String.isValidUsername()` is the stricter rule for the handle typed
  in the profile editor and is never used to judge a published name.
- A followers count is a lower bound until a scan completes
  (`followedByRefreshedAt` is set). The UI shows it as "N+" and a running scan
  never lowers or zeroes a stored count. Partial follower writes are throttled
  and the completed scan reconciles the final list.

## Required regression scenarios

- A relay that opens its socket and fails before delivering a frame exhausts
  its retries; opening alone never refills the budget.
- A slow relay responds after a fast relay without losing intermediate events.
- More relay URLs than the concurrency limit still cover every author.
- A slower relay with the newest replaceable event wins.
- A completed empty refresh becomes `upToDate` and leaves visible posts stable.
- Kind, tags and thread identity survive network -> persistence -> reconstruction.
- More contacts than one metadata batch still remain reachable and hydrate in
  subsequent visible pages without truncation.
