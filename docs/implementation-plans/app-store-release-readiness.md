# App Store Release Readiness

Status: In progress. Phase 0, app-side moderation, the local public-web
implementation, the privacy manifest, and the App Icon task from Phase 5 are
complete. Production moderation operation, publication, store metadata, and
release validation remain pending.

Audit baseline: 2026-09-01.

Implementation progress:

- 2026-09-01: Phase 1 app-side moderation is implemented. Reports immediately hide events or block profiles locally, event and profile NIP-56 reports use protocol-correct targets, signed identities reconcile encrypted NIP-51 mute lists, and guest/public-only identities retain a key-scoped local fallback. Home, profiles, threads, search, Activity, follower lists, DMs, and share recipients apply the same active-key policy. The remaining Phase 1 release blockers are the developer-owned HTTPS intake, moderation operation, Community Standards, and public support contact.
- 2026-09-01: The Debug simulator build succeeds and all 41 unit tests pass, including eight Content Safety/NIP-51/NIP-56 tests. This does not replace the Phase 7 UI, accessibility, real-device, and soak requirements.
- 2026-09-01: Phase 5 partially started. The iOS 1024x1024 App Icon was rendered from the launch-curtain SwiftUI logo and connected to the asset catalog. Platform scope and any additional platform variants remain gated by Phase 0.
- 2026-09-01: The App Store product name is confirmed as `a social media`. The installed Home Screen display name remains `a`.
- 2026-09-01: The first-release sensitive-content policy is confirmed: use a conservative `18+` age-rating override, keep regular media in Ask First mode, and do not download or reveal NIP-36 content in the App Store build.
- 2026-09-01: The version 1.0 platform scope is confirmed as iPhone on iOS 26. iPad and native macOS distribution remain disabled until each experience is intentionally designed and validated.
- 2026-09-01: Phase 0 is complete. Moderation uses immediate local safety actions, interoperable NIP-56 publication, and developer-owned intake; identity removal keeps credential, local-data, and best-effort network deletion semantics distinct.
- 2026-09-02: First-use relay consent and identity selection are implemented. Recommended relays are a catalog only, no screen auto-persists them, and the device connects after the user explicitly selects `Connect`. The partially expanded native sheet follows Relay -> Interests -> Identity: the generated key can be rotated, an existing `npub`/`nsec` can be imported, and `Start Exploring` saves/selects the final identity before creating its key-scoped My Verse watcher. The sheet cannot be dismissed into an accidental pending-key guest session. Relay-derived interest suggestions reuse a bounded sample of posts already received behind the sheet and do not open another subscription. The Debug simulator build succeeds and all 43 unit tests pass after this change.
- 2026-09-02: The identity-security, privacy, disclosure, and pragmatic-ethics contract is documented in [`../product/security-privacy-and-ethical-principles.md`](../product/security-privacy-and-ethical-principles.md). It records the current Keychain baseline separately from the production guarantee, defines on-device identity management as non-custodial, and establishes the required public pages under `https://a.logicomnipresence.com`.
- 2026-09-04: The public-web and reporting boundary is defined in [`public-web-and-reporting.md`](public-web-and-reporting.md). Ordinary Nostr traffic remains direct, user blocks remain local/NIP-51, NIP-56 is separated from private Logic reporting, and the only planned dynamic web capability is the minimum operational report intake required for App Review.
- 2026-09-05: The Astro 7 public site, six canonical routes, bounded Pages
  Function, D1 schema, retention runbook, and report tests are implemented and
  validated locally. Public and in-app legal copy is protocol-neutral, and the
  app links to the canonical routes and privacy anchors. Production D1
  migration, Pages deployment, custom-domain activation, operational sign-off,
  and client report transport remain pending.

## 1. Objective

Prepare the first public App Store release of `a` as a native iOS Nostr client without weakening the current product architecture or misrepresenting the decentralized network model.

This plan covers:

- the complete first-use and returning-user journey;
- App Review requirements for user-generated content and social networking;
- sensitive-content behavior;
- privacy, local data, identity deletion, and disclosure;
- encryption export compliance;
- binary and asset readiness;
- App Store Connect metadata and reviewer access;
- release validation on supported devices and networks.

The release is ready only when both conditions are true:

1. The binary is technically uploadable and stable.
2. The product behavior and operating processes satisfy App Review.

A successful Xcode build is necessary, but is not evidence of App Review compliance.

## 2. Current Release Decision

The app is not ready to submit today.

The core product is viable and much of the user flow is already in good shape, but the current build still has submission blockers in four areas:

- production moderation operation and publication of the public legal surface;
- reconciliation of the shipped report flow, public Privacy Policy, privacy
  manifest, and App Store privacy answers;
- App Store metadata, export-compliance declarations, and final listing assets;
- signed archive, device, accessibility, UI, network, and soak validation.

The current Debug configuration builds successfully for the iOS simulator and all 41 unit tests pass. A fresh Release/device build, signed archive, and validation remain required in Phase 5. The passing Debug build and test suite remain the technical baseline for every implementation phase.

## 3. Product Principles

### 3.1 Decentralization must remain honest

The app must not claim that it can centrally delete, moderate, recall, or revoke data from the entire Nostr network.

The UI, privacy policy, deletion flow, and App Review notes must distinguish:

- data stored by this app on this device;
- events published to the user's selected relays;
- best-effort deletion requests;
- data a relay or another client may retain;
- credentials that cannot be recovered after deletion without a backup.

### 3.2 Safety is a product behavior

Age rating, warnings, metadata, and a Terms page do not replace moderation controls.

Safety must be enforced consistently anywhere network content is presented:

- Home;
- profile timelines;
- threads and replies;
- search;
- Activity;
- message previews and conversations where applicable;
- repost and shared-post previews.

### 3.3 No decorative settings

Every visible control must affect observable behavior in the submitted build. A setting that is planned but not implemented must be removed from the release surface.

### 3.4 Cache is not user data ownership

Clearing cache, removing a key, deleting a local conversation, and requesting network deletion are separate operations. The app must name them separately and apply the exact promised scope.

### 3.5 Review must use the real product

Do not add a hidden reviewer-only implementation. Review notes may explain Nostr and provide a disposable identity and deterministic test path, but App Review must exercise the same behavior users receive.

### 3.6 Pragmatic ethics must be observable

Privacy, security, safety, and decentralization claims must map to behavior that can be inspected and tested. Prefer data minimization, informed user choice, safe defaults, honest protocol limitations, and the smallest system the team can operate responsibly. Do not use aspirational policy language to cover an unfinished implementation.

The controlling internal policy is [`../product/security-privacy-and-ethical-principles.md`](../product/security-privacy-and-ethical-principles.md). Public legal documents will be derived from the implemented and verified release behavior, then reviewed by qualified counsel before publication.

## 4. Current-State Inventory

### 4.1 Already suitable as a foundation

- Guest users can explore the feed without signing in or saving a key after explicitly choosing a relay.
- Recommended relays are never silently restored after the user deletes them.
- First-use interests create a My Verse watcher owned by the pending identity rather than a global app preference.
- A key is required only when the user attempts to sign an event.
- Private and public-only identities are supported.
- Saved keys use Keychain, synchronization is disabled, and sensitive key views use device-owner authentication. The current UI gate is a baseline; production still requires per-secret Keychain access control.
- The active identity scopes conversations and user-specific state.
- Navigation is explicit across Home, profiles, threads, Activity, and DMs.
- Media defaults to Ask First and can remain undownloaded.
- NIP-36 warnings and NIP-56 reports exist.
- Users can delete saved keys and user-configured relays.
- The app has an offline network toggle.
- No advertising, analytics, or tracking SDK was found in the current target.
- Release builds and the current unit-test suite pass.

These are foundations, not waivers for the missing requirements below.

### 4.2 Submission blockers

- The private report endpoint and D1 schema are implemented locally but are not
  deployed, operated, or connected to the app.
- Support, Privacy, Terms, Community Standards, and reporting pages exist
  locally but are not yet published or counsel-reviewed.
- The monitored support contact, accountable moderation role, response target,
  escalation path, and retention operation still require production sign-off.
- App Store privacy answers must be reconciled with the exact report flow before
  that transport ships.
- The listing identity is decided, but final metadata and storefront setup are
  incomplete.
- Encryption export compliance has not been determined.

### 4.3 Completeness and trust risks

- Notification sound and read-receipt toggles have no product behavior.
- `Notify Me About` is stored but does not govern Activity or foreground banners.
- File-provider settings remain visible while post media upload is unavailable.
- `Wipe Local Data` does not remove DMs or Verse watchers.
- `Delete All Keys` removes credentials but is not an identity/account deletion flow.
- Visible copy still mixes `a`, `Land`, and legacy `Wallet` terminology.
- The project currently advertises iPhone, iPad, and macOS build support with an iOS 26 minimum target.
- There is no UI-test target for the release-critical navigation and identity flows.
- Link preview image decoding emits a Swift 6 actor-isolation warning.
- Private Keychain items still use default `WhenUnlocked` accessibility, and the current identity index and selected-identity state can contain the full `nsec`.

## 5. Decisions Required Before Implementation

These decisions must be confirmed before their corresponding phase begins.

### 5.1 App Store product name

Confirmed:

- Keep the Home Screen display name and logo as `a`.
- Use `a social media` as the App Store listing name.
- Use one product name consistently in navigation titles, reports, support pages, screenshots, and review notes.

Do not use whitespace or invisible-character tricks to bypass App Store Connect validation.

### 5.2 Sensitive-content release policy

Confirmed first-release policy:

- Use an `18+` age-rating override in App Store Connect and answer every content questionnaire item accurately.
- Keep regular attachments in Ask First mode by default.
- Do not download NIP-36 sensitive content or attachments.
- Do not provide an in-app control that reveals explicitly sensitive content in the App Store build.
- Replace the sensitive event body and media with a neutral unavailable-content state.
- Keep reporting, blocking, and local hiding available from that state.
- Treat age rating as disclosure, not permission to distribute pornography.
- Do not expose a direct `Open Sensitive Attachment in Browser` action. Regular external links may keep their standard browser behavior, but Safari must not become an in-app reveal workaround.

Website-gated mature-content enablement is out of scope until there is a real website, age policy, and moderation operation. It must not be simulated with a local in-app preference.

### 5.3 Moderation operation

Confirmed minimum viable operation:

- immediate local hide after a report;
- key-scoped block/mute by public key, using NIP-51 where signing is available and a local fallback otherwise;
- NIP-56 publication for network interoperability;
- a small developer-owned HTTPS report endpoint and moderation queue with a documented response process;
- published support contact and community standards;
- a mechanism to distribute app-level safety rules without changing relay ingestion globally.

Relay-only reporting is not sufficient because it does not create a timely response obligation owned by the app developer.

The endpoint must receive only the minimum report data needed for review, must never receive private keys, and must expose delivery failure honestly without undoing the immediate local safety action. A real public support URL, monitored email address, and named operational owner are release inputs and may not be replaced with placeholders.

### 5.4 Identity deletion semantics

Confirmed terminology:

- `Remove Key from This Device`: removes one credential only.
- `Clear Cached Content`: removes disposable event/profile/media cache only.
- `Delete Local Identity Data`: removes the selected key's DMs, watchers, feed preference, pending posts, and other private local state.
- `Request Network Deletion`: publishes best-effort NIP-09 requests where technically possible and explains relay limitations.

A generated Nostr identity has account-like product behavior even though the developer does not host an account database. The first release therefore provides deletion from inside the app, clearly states which effects are local, and never claims that a best-effort NIP-09 request removes every relay or third-party copy.

### 5.5 Supported platforms

Confirmed first release:

- Distribute version 1.0 for iPhone only.
- Keep iOS 26 as the intentional minimum deployment target.
- Do not distribute the iPhone/iPad binary on Apple silicon Macs in version 1.0.
- Do not include iPad or native macOS support until each platform has intentional layouts, interaction QA, screenshots, accessibility validation, and its own release decision.

This is a distribution decision, not a build-system cleanup task.

### 5.6 Legal and policy verification

Confirmed operating rule:

- Treat Apple guidelines as minimum distribution requirements, not as a substitute for applicable law.
- Maintain accurate Privacy Policy, Terms, Community Standards, support contact, age-rating answers, App Privacy answers, encryption declarations, and reviewer notes.
- Review the final data-flow and moderation operation against the laws of every launch country before selecting those storefronts.
- Restrict the initial storefront list if a jurisdiction cannot be supported confidently.
- Obtain qualified legal review before production submission for privacy, consumer, child-safety, content-moderation, encryption/export, and third-party-content obligations.

Engineering and documentation can make compliance auditable, but the plan must not claim a universal legal guarantee without jurisdiction-specific legal review.

### 5.7 On-device identity security

Confirmed product position:

- `a` provides on-device identity management and is a non-custodial Nostr client.
- Logic Omnipresence does not receive, store, recover, or remotely control private keys.
- Signing keys remain in the iOS Keychain and require native owner authentication for secret operations.
- Public-only `npub` identities remain read-only and contain no signing secret.
- The app does not claim that Nostr secp256k1 keys are stored inside the Secure Enclave.
- The user is responsible for an exported backup; Logic Omnipresence cannot reset a lost key.

The production storage contract, threat model, approved wording, and disclosure map are defined in [`../product/security-privacy-and-ethical-principles.md`](../product/security-privacy-and-ethical-principles.md).

## 6. Target Architecture

### 6.1 Moderation flow

```text
Relay event
    |
    v
Existing protocol normalization
    |
    v
ContentSafetyPolicy
    |-- allowed
    |-- warning
    |-- hidden by local rule
    `-- blocked author/content
    |
    v
Shared event presentation
    |
    `-- Home / Profile / Thread / Search / Activity / Share preview
```

Outgoing content uses a separate publication check:

```text
Composer draft
    |
    v
PublicationSafetyPolicy
    |-- publish
    |-- require content warning
    `-- reject with actionable explanation
```

Reporting must fan out without coupling UI to transport details:

```text
Report action
    |
    +-- hide event locally immediately
    +-- persist the local safety state
    +-- submit a private developer moderation report
    `-- optionally publish NIP-56 after explicit user choice
```

Keep these services small. Do not introduce a generic policy engine or a new global routing layer when a typed safety result and repositories are sufficient.

The responsibility classification, minimal report payload, public-site routes,
and non-custodial infrastructure boundary are specified in
[`public-web-and-reporting.md`](public-web-and-reporting.md).

### 6.2 Blocking and mute ownership

Use one semantic repository for the UI:

```swift
protocol MuteRepository {
  func snapshot(for ownerPublicKey: String?) async -> MuteSnapshot
  func mute(_ target: MuteTarget, for ownerPublicKey: String?) async throws
  func unmute(_ target: MuteTarget, for ownerPublicKey: String?) async throws
}
```

Expected behavior:

- Signed identities publish interoperable NIP-51 mute-list updates where appropriate.
- Public-only and guest modes can keep a local mute list.
- Local effect is immediate and optimistic.
- Relay failure does not re-expose content during the current session.
- Switching active keys switches the signed mute scope.
- Blocking must not disconnect relays or suppress unrelated consumers globally.

### 6.3 Privacy inventory

Create a reviewed data-flow matrix before filling App Store Connect:

| Data | Source | Local storage | Network recipient | Retention/deletion | Linked to identity |
| --- | --- | --- | --- | --- | --- |
| Public key and profile | User/Nostr | Keychain/SwiftData | Selected relays | Relay-defined | Yes |
| Posts, reactions, follows | User/Nostr | SwiftData cache | Selected relays | Relay-defined | Yes |
| Direct messages | NIP-17 | Decrypted local cache | Recipient inbox relays | Relay/local policy | Yes |
| Media and avatars | External URLs | Image caches | Media host | Host/cache policy | Potentially |
| Link previews | Post URLs | Memory/disk cache | Linked website | Website/cache policy | Potentially |
| NIP-05 verification | Profile/domain | Cached verification | User-specified domain | Cache policy | Yes |
| Diagnostics | App | Local console | None unless reported | Local policy | Potentially |

This matrix drives:

- the privacy policy;
- App Privacy nutrition-label answers;
- deletion behavior;
- support responses;
- reviewer notes.

Do not declare `Data Not Collected` merely because the developer has no central database. App Store answers must consider the app's third-party partners and actual off-device transmission.

### 6.4 Identity security boundary

```text
Public identity state                       Protected identity state
---------------------                       ------------------------
identity ID / npub                          nsec bytes
display metadata             lookup         Keychain item
active identity ID         ----------->      ThisDeviceOnly
read-only capability                       system owner authentication
        |                                           |
        `----------------> signing/decryption <-----'
```

Views and feature controllers receive public identity state. A dedicated security component owns secret lookup and performs bounded signing, decryption, reveal, and export operations after system authentication. The raw private key must not be the app-wide selected-identity value or live in observable view state.

This boundary cannot be replaced by putting Face ID only in front of Key Manager navigation.

## 7. Implementation Phases

### Phase 0: Confirm release policy

Tasks:

- Confirm the App Store listing name.
- Confirm sensitive-content release behavior.
- Record the confirmed iPhone-only, iOS 26 platform scope.
- Choose the developer moderation/report intake mechanism.
- Approve identity-deletion terminology and network limitations.

Exit criteria:

- Every decision in Section 5 has an explicit recorded answer.
- No implementation phase depends on an unresolved product interpretation.

Status: Complete.

### Phase 1: Moderation and abuse controls

Status: In progress. All app-side tasks below are implemented and covered by the current build/tests. Developer-owned intake and the operating requirements remain open.

Tasks:

- Add block/mute actions to profiles, event menus, and conversations where applicable.
- Implement one key-scoped mute repository with local fallback.
- Apply mute results to every user-visible content surface.
- Make report actions hide the reported event locally immediately.
- Keep NIP-56 available as an interoperable network action that is distinct
  from, and not automatically triggered by, a private report to Logic.
- Add developer-owned report intake and failure feedback.
- Publish accessible Community Standards and support contact.
- Add a Settings entry for Safety and Blocked Accounts.
- Ensure users can undo local blocks/mutes.

Tests:

- Mute and unmute are scoped to the active key.
- Guest and public-only identities receive a stable local fallback.
- A blocked author disappears from Home, profile-derived lists, search, threads, Activity, and previews.
- Reporting works when one, all, or no relays accept NIP-56.
- Developer report failure does not undo local hiding.
- Switching keys never leaks another identity's mute list.

Exit criteria:

- App Review Guideline 1.2 controls are demonstrable end to end.
- There is a documented owner and response process for incoming reports.

Remaining release inputs:

- production HTTPS report-intake URL and its documented minimal payload;
- monitored support address and public support URL;
- published Community Standards URL;
- named moderation owner, response target, escalation path, retention policy, and abuse/runbook testing.

### Phase 2: Sensitive-content enforcement

Tasks:

- Separate attachment download policy from visual blur policy.
- Prevent automatic download of explicitly sensitive attachments.
- Apply the confirmed App Store reveal policy.
- Remove or constrain settings that can expose sensitive content in-app.
- Preserve NIP-36 publishing and warning metadata.
- Add deterministic local filtering for content the app refuses to publish or display.
- Curate default relays and document why each is suitable for first launch.
- Ensure untagged objectionable content can be reported, hidden, and blocked immediately.

Tests:

- Sensitive media is not requested from the network before policy permits it.
- Relaunching cannot reset safety controls to a less restrictive value.
- Reposts, quoted posts, comments, profiles, and shared previews cannot bypass hiding.
- Text-only sensitive events receive the intended warning or suppression.
- NIP-36 placeholders do not expose a direct attachment URL or external-browser reveal action.
- Age rating changes do not alter runtime safety behavior.

Exit criteria:

- The submitted build cannot expose explicitly sensitive media through an unsupported in-app toggle.
- Safety behavior is shared rather than duplicated per event-card variant.

### Phase 3: Privacy, local data, and identity deletion

Tasks:

- Write a public privacy policy from the reviewed data-flow matrix.
- Add Privacy Policy, Terms, Community Standards, and Support entries inside Settings.
- Add the required App Store Connect URLs.
- Add the app's `PrivacyInfo.xcprivacy` with approved reasons for every app-level Required Reason API.
- Generate and inspect Xcode's merged privacy report for third-party packages.
- Rename and correct local cleanup operations according to their exact scope.
- Ensure key-scoped deletion includes DMs, watchers, pending posts, preferences, and related private state.
- Preserve keys and relays only when the action explicitly promises to preserve them.
- Implement the approved identity/network-deletion flow with authentication and irreversible-key warnings.
- Document the limits of NIP-09 and relay retention in both UI and policy.
- Publish the six canonical routes from [`public-web-and-reporting.md`](public-web-and-reporting.md). Privacy Choices and Security live as linked sections of `/privacy`; Community Standards lives at `/community-standards`.
- Add short contextual `Learn More` links in onboarding, relay selection, Key Manager, key deletion, local-data deletion, reporting, and Settings.
- Keep public security claims constrained to guarantees verified in the selected release archive.

Tests:

- Clear Cache cannot invalidate a model currently rendered by SwiftUI.
- Delete Local Identity Data removes all state owned by that identity and no other identity.
- Removing the final key returns to the intended Welcome flow.
- Public-only identity deletion never attempts signing.
- Failed NIP-09 publication is reported honestly and local deletion remains deterministic.
- Relaunch and reinstall behavior matches documented Keychain retention expectations.
- Every public policy URL is reachable over HTTPS and contains no placeholder ownership or contact information.

Exit criteria:

- The privacy policy, App Privacy answers, manifest, and runtime deletion behavior agree.
- No UI action promises broader deletion than the implementation performs.

### Phase 4: Submitted-feature completeness

Tasks:

- Implement notification preference behavior or remove the controls.
- Implement read receipts using an approved Nostr behavior or remove the toggle.
- Describe Activity and foreground banners accurately; do not claim remote push notifications.
- Remove File Provider configuration while media upload is unavailable, or restore a complete tested upload flow before exposing it.
- Standardize visible product naming and English copy.
- Replace `Wallet` terminology with `Key` or `Identity` unless financial-wallet behavior is intentionally shipped.
- Remove unreachable legacy Wallet UI and assets from the submitted target if they have no product owner.
- Fix the Swift 6 link-preview actor-isolation warning.
- Review every Settings row for persistence, side effects, reset behavior, and accessibility.
- Keep the first-use Relay -> Interests -> Identity sheet as the only recommended-relay activation path.
- Preserve relay deletion: an empty relay list must remain empty until the user explicitly adds or chooses one.

Tests:

- Every visible toggle survives relaunch and changes observable behavior.
- Every visible NavigationLink reaches a complete destination and can return natively.
- Every destructive action has accurate confirmation copy.
- No submitted screen displays stale product names.
- Dismissing onboarding before `Connect` leaves the app disconnected and presents a recoverable no-relay state.
- Selecting interests creates one normalized, enabled watcher for the pending identity and selects My Verse without leaking it to another key.

Exit criteria:

- There are no known decorative, dead, or misleading controls in the review build.

### Phase 5: Binary and platform readiness

Tasks:

- Produce the final 1024x1024 App Icon and required appearance variants.
- Confirm launch-screen and icon contrast in light, dark, and tinted appearances.
- Set the final display name and bundle metadata.
- Restrict `SUPPORTED_PLATFORMS` to the approved release targets.
- Confirm device families and orientations.
- Confirm the minimum OS deployment target.
- Determine encryption export classification for NIP-17/NIP-44, secp256k1, CryptoKit, and linked crypto packages.
- Complete App Store Connect encryption declarations if required.
- Add `ITSAppUsesNonExemptEncryption` only after the determination; do not guess.
- Create a signed Release archive and run Xcode Validate App.
- Inspect the archived app for its icon, privacy manifests, entitlements, and supported-platform metadata.
- Replace the current key index with public identity records and protected secret items using `WhenPasscodeSetThisDeviceOnly` plus `SecAccessControl` owner presence.
- Remove `nsec` values from observable app state, Keychain account identifiers, selected-identity persistence, logs, and diagnostics.
- Route signing and DM decryption through the bounded identity-security component.

Tests:

- Clean Release build from a fresh Derived Data directory.
- Signed archive validation succeeds without distribution warnings.
- Installed build displays the correct icon and name.
- Face ID purpose text appears only when relevant and fallback behavior works.
- Keychain security tests prove that protected secrets fail closed without owner authentication, do not synchronize, and do not migrate to another device.
- Network and persistence inspection finds no private key outside the protected identity boundary.
- No unused protected-resource entitlement or permission prompt is present.

Exit criteria:

- The exact archive selected for TestFlight is technically submittable.

### Phase 6: App Store Connect package

Tasks:

- Create the listing using the approved 2-30 character name.
- Complete subtitle, description, keywords, category, copyright, SKU, pricing, and availability.
- Supply Privacy Policy and Support URLs.
- Complete App Privacy labels from the data-flow matrix.
- Complete Content Rights accurately for third-party Nostr content.
- Complete DSA/trader-status and regional availability requirements.
- Complete the age-rating questionnaire for UGC, social media, messaging/chat, mature themes, and unrestricted web access where applicable.
- Provide required iPhone and, if supported, iPad screenshots.
- Keep screenshots suitable for a general App Store audience even if the resulting age rating is high.
- Prepare App Review notes explaining keys, public-only mode, relays, NIP-17 DMs, sensitive-content controls, and deletion limits.
- Provide a disposable signing identity, known profiles, deterministic test content, and stable relay instructions.

Exit criteria:

- No required App Store Connect field is incomplete.
- Metadata describes only behavior present in the selected archive.
- A reviewer unfamiliar with Nostr can test every core workflow without contacting the developer first.

### Phase 7: Release QA and TestFlight

Tasks:

- Add UI tests for the release-critical journeys.
- Run unit, repository, protocol, and UI suites against the Release candidate.
- Run real-device memory and energy profiling.
- Run a long Home scrolling/live-ingestion soak.
- Test cold launch, background/foreground, memory warning, and process termination recovery.
- Test relay refusal, partial relay success, no relays, network loss, and reconnection.
- Test IPv6-only DNS64/NAT64 networking.
- Exercise the full interaction cycle for every sheet and navigation destination.
- Test Dynamic Type, VoiceOver, Reduce Motion, light/dark mode, and supported size classes.
- Run internal TestFlight, then a bounded external beta before App Review.
- Record every accepted residual risk in release notes rather than silently ignoring it.

Required UI journeys:

1. First launch -> choose relay -> choose or skip interests -> rotate generated key or import an existing key -> Start Exploring -> saved/read-only identity feed.
2. Generate key -> authenticate -> reveal/copy -> switch key -> delete final key.
3. Global/My Verse/Crew persistence and pagination.
4. Feed -> profile -> thread/reply depth -> back to preserved feed position.
5. Follow, like, comment, repost, share, and report.
6. Profile -> message -> optimistic send -> relay success/failure -> conversation persistence by active key.
7. Activity filters, pagination, profile navigation, and key switching.
8. Block/mute/report -> relaunch -> undo.
9. Privacy/support/deletion flow.
10. No-relay and offline empty states.

Exit criteria:

- No reproducible crash, freeze, navigation reset, or model invalidation remains.
- No new runtime presentation or scroll-geometry warning is accepted as harmless.
- Memory reaches a stable bounded profile during the agreed soak duration.
- The TestFlight build and final archive are the same release candidate.

### Phase 8: Submission and launch

Tasks:

- Select the validated build in App Store Connect.
- Attach any required encryption documentation.
- Reconfirm App Privacy answers and age rating against the final archive.
- Submit for review with detailed notes.
- Monitor reviewer messages and respond with protocol-specific evidence rather than generic explanations.
- Use manual release for version 1.0.
- Verify the public product page, privacy links, support link, screenshots, and age rating before release.
- Monitor reports, relay reliability, crashes, and memory after launch.

Exit criteria:

- App Review accepts the build.
- Support and moderation operations are live before manual release.
- Version 1.0 is released only after the production listing is checked end to end.

## 8. Definition of Done

The first App Store release is ready when all of the following are true:

- Home, profile, thread, Activity, search, and DMs use stable native navigation.
- Guest access works without mandatory identity creation.
- Block/mute/report behavior is immediate, key-scoped, persistent, and consistent across surfaces.
- Developer-owned report intake and published support contact are operational.
- Sensitive-content behavior matches the approved App Store release policy.
- Privacy Policy, Terms, Community Standards, and Support are reachable in-app.
- App Privacy answers match actual relay, media, verification, and cache behavior.
- The app privacy manifest declares all app-level Required Reason APIs.
- Cache clearing, credential removal, local identity deletion, and network deletion are distinct and accurate.
- Encryption export compliance is determined and reflected in the archive/App Store Connect.
- The archive contains the final App Icon and only the intended platforms.
- The App Store listing name satisfies Apple's length rules while preserving the `a` brand.
- All visible controls are functional and no stale `Land`/`Wallet` copy remains.
- Clean Release build, unit tests, UI tests, archive validation, IPv6 testing, accessibility testing, and memory soak pass.
- Review notes provide deterministic access to every core signed workflow.
- No known App Review blocker is being deferred as a post-launch fix.
- Identity storage and public security claims satisfy the documented production security contract.
- `a.logicomnipresence.com` hosts the live Privacy, Privacy Choices, Security, Community Standards, Terms, and Support pages linked by the app and App Store metadata.

## 9. Explicitly Out of Scope for Version 1.0

Unless a later product decision promotes them into scope:

- remote APNs push infrastructure;
- media or audio upload;
- website-enabled mature-content access;
- native macOS distribution;
- subscriptions, paid relays, or in-app purchases;
- centralized social accounts or password recovery;
- claiming guaranteed deletion from all Nostr relays;
- a generalized moderation-rules engine beyond the controls needed for the first release.

Out-of-scope features must not leave visible controls, entitlements, metadata claims, or incomplete destinations in the submitted build.

## 10. Reference Sources

- [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
- [Manage App Privacy](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy)
- [Required Reason APIs](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api)
- [Offering Account Deletion](https://developer.apple.com/support/offering-account-deletion-in-your-app)
- [Export Compliance](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance)
- [Age Rating Values](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions)
- [App Information](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information)
- [Platform Version Information](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information)
- [App Icon Configuration](https://developer.apple.com/documentation/xcode/configuring-your-app-icon)
- [IPv6-Only Networks](https://developer.apple.com/support/ipv6/)
- [Storing Keys in the Keychain](https://developer.apple.com/documentation/security/storing-keys-in-the-keychain)
- [Restricting Keychain Item Accessibility](https://developer.apple.com/documentation/security/restricting-keychain-item-accessibility)
- [Accessing Keychain Items with Face ID or Touch ID](https://developer.apple.com/documentation/localauthentication/accessing-keychain-items-with-face-id-or-touch-id)
- [Protecting Keys with the Secure Enclave](https://developer.apple.com/documentation/security/protecting-keys-with-the-secure-enclave)
- [NIP-49 Private Key Encryption](https://github.com/nostr-protocol/nips/blob/master/49.md)
- [NIP-46 Nostr Remote Signing](https://github.com/nostr-protocol/nips/blob/master/46.md)
