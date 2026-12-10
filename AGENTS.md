# Project Instructions

## Repository Location

- The canonical checkout is `/Users/a/dev/a`, with Git remote `logicomnipresence/a`.
- Set the working directory explicitly to `/Users/a/dev/a` for repository commands, even when a chat supplies a stale workspace path.
- Use this same path in handoffs, scripts, project configuration, and saved workspace references.

## SwiftUI Experience

- Follow current SwiftUI best practices and Apple's Human Interface Guidelines for every UI change.
- Prefer native SwiftUI navigation, presentation, controls, state flow, accessibility, and platform behavior.
- Make the app feel like a first-party Apple app: interactions must be predictable, responsive, stable, and visually consistent with iOS.
- Keep navigation and presentation state explicit, typed, and owned by the appropriate parent. Avoid competing sources of truth and unintended nested navigation stacks.
- Use the system control that matches the interaction. Do not imitate standard iOS behavior with custom gestures or styling when SwiftUI already provides the correct semantic control.
- Do not use delays, lifecycle timing tricks, UIKit bridging, or visual patches to conceal an architectural issue. When UIKit is genuinely required, isolate it and document why SwiftUI is insufficient.
- Preserve system back, dismissal, focus, scrolling, Dynamic Type, VoiceOver, compact and regular size classes, light and dark appearance, and safe-area behavior.
- Before considering a UI change complete, exercise its full interaction cycle: present, interact, select, cancel, tap outside, dismiss, navigate forward, and navigate back. Check for flicker, stale state, overlapping presentations, layout jumps, and console warnings.
- Build after SwiftUI changes and treat new deprecations, runtime presentation warnings, and navigation inconsistencies as defects to investigate rather than harmless noise.

## Architecture and Nostr Contracts

- Read `ARCHITECTURE.md` before changing event parsing, persistence, feeds, relays, threads, navigation, or shared presentation state. Follow the linked subsystem contract.
- Parse raw Nostr content below SwiftUI and pass typed domain values to views. Views must not independently decode tags, TLV, event kinds, relay completion, or replaceable-event ordering.
- Preserve event kind, tags, author, identifiers and thread references through network, cache, persistence, reconstruction and publication. Never substitute kind `1` or `1111` for an unsupported value.
- A relay connection limit controls concurrency, not total coverage. Do not truncate relay work with `prefix` unless every requested author is still provably covered.
- Timers are watchdogs, not successful completion. Do not advance pagination past a relay whose active query has not completed or explicitly failed.
- Replaceable events must be selected globally after the query completion condition. Kind `3` mutations always publish the complete newest contact list.
- Adding a direct event kind requires parser, feed role, persistence round-trip, thread semantics, renderer fallback, fixtures/previews, and tests as one coherent change. Merely adding the kind to a relay filter is incomplete.
- Preserve the thread contract: logical depth uses typed pushed navigation with one focused event per screen. Do not replace it with recursive or deeply indented reply cards that consume the post's readable width.
- Treat tests as executable contracts. Any change to a documented invariant must update both the contract and its regression tests in the same pull request.

Primary contracts:

- `docs/architecture/event-content.md`
- `docs/architecture/feed-relays.md`
- `docs/implementation-plans/threaded-comments.md`
