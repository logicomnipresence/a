# Handoff: App Review and Moderation

## Objective

Canonical local repository: `/Users/a/dev/a` (GitHub `dfralan/a`). Set this
working directory explicitly when continuing from another chat.

Resubmit `a social media` version 1.0 after Apple's Guideline 1.2 rejection for
user-generated content safeguards. The implementation is complete and deployed;
the remaining work is the final build-21 demonstration and App Store resubmission.

## Current Release State

- App Store candidate: **version 1.0, build 21**.
- Xcode Cloud build 21 passed Archive, tests, internal TestFlight distribution,
  and is **Ready to Submit**.
- App Store Connect already has build 21 selected for version 1.0.
- Updated Guideline 1.2 review notes were saved in App Store Connect.
- Do **not** reuse the old demonstration recorded from build 14.
- Do **not** click the final `Update Review` / resubmit action without explicit
  user approval at action time.

## What Is Implemented

The app now covers every safeguard Apple explicitly requested:

1. Sensitive-content filtering using NIP-36 warnings and typed composer
   categories. General warnings are hidden by default; NSFW, unknown warnings,
   nudity, explicit sexual content, and graphic violence remain unavailable.
2. Public NIP-56 reports and private signed `Report to a` reports.
3. Immediate local `Hide Post` and `Block Account` actions.
4. Platform restrictions for violating events and public identities, distributed
   through a signed moderation policy and enforced across publication paths.
5. In-app contact and appeals through Settings plus
   `global@logicomnipresence.com`.
6. Manual review twice daily, no more than 12 hours apart, with required action
   within 24 hours. There is no automatic content classifier or automatic ban.

## Moderation Architecture

- Production runs in Cloudflare Pages project `a`, GitHub repo `dfralan/a`,
  branch `main`, root directory `web`.
- The backend is Hono over Pages Functions with D1 storage.
- Owner identity:
  `npub143z29wkju5cg5x8ns9c05hsdnfrqffddrcm3snqzsnjwdn50ph6sng5eyt`.
- Roles: moderator/admin can review and propose; only the principal owner can
  approve, enforce, and sign official notices.
- The owner's private key never reaches Cloudflare.
- Official notices use client-signed NIP-17 envelopes stored in an authenticated
  HTTP inbox. The app polls on foreground/identity activation and every five
  minutes while active. This is not a WebSocket relay.
- Duplicate pending reports are grouped by target and reason without resetting
  the original deadline. Resolving a group preserves each report and evidence.
- Sanctions are app-level; they do not delete content from independent Nostr
  relays.

## Production and Git State

- `cfc55f0` - principal approval and encrypted official HTTP inbox.
- `ee541fd` - source build number set to 20.
- Tag `release/1.0-build-20` triggered Xcode Cloud release build 21.
- `c7f2066` - public legal pages aligned with the deployed moderation workflow.
- `main` and `origin/main` were synchronized at `c7f2066`.
- Cloudflare Pages deployment `ef588070-091e-41fd-8a40-9d3cc0c3fca2` is live.
- Production legal pages were verified on the real domain:
  - https://a.logicomnipresence.com/privacy
  - https://a.logicomnipresence.com/report
  - https://a.logicomnipresence.com/community-standards
  - https://a.logicomnipresence.com/support
- Untracked local paths `.agents/`, `.atl/`, and `skills-lock.json` are unrelated;
  do not add or remove them unless explicitly requested.

## Verification Already Completed

- 97 selected native moderation/inbox tests passed before release.
- 30 backend tests passed.
- Pages Functions typecheck and bundle passed.
- Astro legal-site check passed with 0 errors, warnings, or hints.
- Astro production build generated all 12 pages.
- Production endpoints, signed policy, authenticated inbox behavior, and public
  legal copy were verified live.

## Remaining Steps

1. Install/test build 21 and record a short demonstration showing:
   - Report menu and `Report to a`.
   - `Hide Post` and `Block Account` removing content immediately.
   - Settings > Blocked & Hidden.
   - Settings > About & Legal with the contact email and email action.
   - Sensitive-content controls and prohibited composer categories.
2. Replace the old build-14 demonstration in App Store Connect with the new
   build-21 recording if the review interface permits it.
3. Confirm `global@logicomnipresence.com` is actively monitored and the manual
   twice-daily moderation rota is operational.
4. Perform the final App Store `Update Review` / resubmit action only after the
   user explicitly confirms it.

## Reviewer Reply

The prepared response is in `docs/app-review-resubmission.md`. Use build **21**
in its placeholder. Do not claim automatic scanning, relay-wide deletion, email
or push alerts, background polling, or an independent moderation Worker repo.

## Working Preferences

- Prefer native SwiftUI and explicit state ownership.
- No lifecycle delays, UIKit patches, manual navigation tricks, or visual
  workarounds masking architecture problems.
- Preserve unrelated local changes.
- Test the complete interaction cycle and treat warnings/navigation anomalies as
  defects.
- Be decisive and concise; verify production rather than assuming deployment.

## Primary References

- `docs/app-review-resubmission.md`
- `docs/moderation-operations.md`
- `docs/releasing.md`
- `web/src/pages/privacy.astro`
- `web/src/pages/report.astro`
- `web/src/pages/community-standards.astro`
- `a/Sources/Views/Settings/LegalView.swift`

