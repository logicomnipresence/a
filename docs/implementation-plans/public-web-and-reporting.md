# Public Web and Reporting

Status: Phase 1 is complete locally. Phase 2 is implemented and validated
locally; production migration, deployment, and operational sign-off remain
pending. Phase 3 has not started.

Last reviewed: 2026-09-05.

## Implementation Progress

- The Astro 7 static site and all six canonical routes are implemented in
  `web/`, with no client JavaScript, analytics, cookies, or external font
  requests.
- Public copy is protocol-neutral while retaining the operational boundaries
  needed to explain independent providers, on-device credentials, external
  services, private reports, and network-level reports.
- The in-app legal summaries use the same neutral language and link to the
  canonical routes, including the `/privacy#choices` and `/privacy#security`
  anchors.
- A bounded Pages Function, D1 schema, retention runbook, and report-domain
  tests are implemented. The local endpoint accepts the minimum report payload
  and returns an opaque receipt.
- The production D1 resource exists, but its migration has not been applied and
  neither the Pages project nor the custom domain has been deployed.

## Objective

Build `a.logicomnipresence.com` as the minimal canonical web surface for `a`
and add only the centralized capability that App Store Guideline 1.2 makes
operationally necessary.

`a` remains a Nostr client operated by the user. Logic Omnipresence does not
proxy feeds, posts, follows, reactions, messages, identities, relay
subscriptions, or ordinary Nostr traffic.

## Responsibility Boundary

Use the first sufficient owner in this order: Nostr protocol, selected relay,
user device, then Logic Omnipresence.

| Capability | Primary owner | Implementation boundary |
| --- | --- | --- |
| Posts, profiles, follows, reactions, DMs, and relay queries | Nostr and the user's selected relays | Direct device-to-relay traffic. No Logic proxy or mirror. |
| Relay availability, storage, retention, and acceptance policy | Selected relay | Explain relay behavior honestly; do not emulate relay ownership. |
| NIP-36 content-warning semantics | Nostr | Preserve the protocol signal without redefining it as prohibited content. |
| App Store sensitive-content presentation | `a` on the device | The App Store build does not download or reveal NIP-36 content. This is an `a` presentation decision. |
| User block and mute | NIP-51 where signing is available, with key-scoped local fallback | Apply immediately in every presentation surface. |
| User hide and media preferences | Device | Keep local and key-scoped where identity ownership matters. |
| Interoperable abuse report | NIP-56 | Keep separate from a private Logic report. Never publish it merely because the user submitted a private report to Logic. |
| App Review operational report | Logic Omnipresence | Minimal HTTPS intake and review queue, because relay publication alone does not give Logic a report it can review and resolve. |
| App-level refusal to present a reviewed event or pubkey | Logic Omnipresence presentation policy | A narrow, versioned safety-rules document. It filters `a` presentation only and does not alter relay ingestion or claim network deletion. |
| Privacy, Terms, Community Standards, and support information | Logic Omnipresence | Canonical static public documents, mirrored by concise in-app summaries. |
| Privacy manifest and App Privacy answers | `a` release process | Must describe the shipped binary and any report intake actually enabled in that release. |

## Report Flow

One user action must not silently collapse distinct consequences:

```text
Report in a
    |
    +-- hide locally immediately
    +-- submit a private operational report to Logic
    `-- optionally publish NIP-56 after an explicit, understandable choice
```

Local hiding must succeed even when the network or Logic intake is unavailable.
The UI must report each outcome honestly. A private report must not be copied to
Nostr by default.

The Logic payload contains only what review requires:

- report receipt ID;
- target type (`event` or `pubkey`);
- target event ID and/or public key;
- selected reason;
- optional user-written context;
- creation time and review status.

Do not add a reporter account, reporter public key, device identifier, analytics
identifier, social graph, relay history, decrypted DM, private key, or a stored
IP address. Infrastructure-provider network processing must still be disclosed
accurately in the Privacy Policy.

## Web Architecture

The site lives in `web/` and uses:

- Astro 7;
- TypeScript;
- Tailwind CSS;
- static output by default;
- Cloudflare Pages;
- English canonical copy;
- no analytics, cookies, consent banner, or client JavaScript in the initial
  static site.

The only permitted dynamic surface is the report intake. If implemented, it is
an isolated Cloudflare Pages Function using the Workers runtime with one D1
binding. The rest of the site must build and operate without that Function.

Do not add accounts, sessions, a CMS, a shared design-system package, a content
API, a relay proxy, or a moderation dashboard for the first release.

## Canonical Routes

- `/`
- `/privacy`
- `/terms`
- `/community-standards`
- `/support`
- `/report`

Security and privacy-choice disclosures are sections of `/privacy`, linked as
`/privacy#security` and `/privacy#choices`. Do not create additional first-
release pages for them.

Machine-readable safety rules, if enabled, live outside the navigation as a
versioned static resource. They are not a public social API.

## Visual Direction

Inherit the proven grammar of `logicomnipresence.com`: solid background,
typography, space, and structure. `a` keeps its own identity while remaining
visibly a Logic Omnipresence product.

Use only these page primitives:

- `Base`;
- `Header`;
- `Footer`;
- `LegalLayout`;
- `Prose`.

The homepage contains the `a` identity, one short product statement, minimal
navigation, the App Store link only when real, and intentional whitespace.
Legal pages use a narrow readable measure, semantic headings, an effective or
last-updated date, and clear operator/contact information. No cards, gradients,
glass, stock imagery, feature grids, decorative motion, or funnel copy.

## Implementation Phases

### Phase 1: Static canonical site

Status: Complete locally.

- Scaffold Astro and Tailwind in `web/`.
- Implement the five shared primitives.
- Build the six canonical routes with no client JavaScript.
- Add metadata, canonical URLs, semantic landmarks, visible focus states, and
  accessible contrast.
- Keep the App Store link absent until the listing URL exists.

Exit criterion: the static site builds with JavaScript disabled and every public
document is internally linked.

### Phase 2: Operational report intake

Status: Implementation and local validation complete. Production operation is
pending.

- Confirm the monitored support contact, moderation owner, response target,
  escalation path, and retention period.
- Verify whether the interrupted D1 creation command left a remote resource
  before creating anything else.
- Add one narrowly scoped Worker endpoint and one D1 table only after those
  operating inputs are real.
- Validate input shape and size, return an opaque receipt, rate-limit at the
  edge, and retain no application-level IP or device identifier.
- Add the endpoint data flow to `/privacy` and App Store privacy answers before
  enabling the app client.

Exit criterion: a report can be submitted, reviewed, resolved, retained, and
deleted according to a documented process owned by a real person.

### Phase 3: Client integration

Status: Not started.

- Keep immediate local hide as the first result.
- Submit the private Logic report independently.
- Offer NIP-56 as a separate explicit network action.
- Fetch only the minimal versioned app-level safety rules needed to enforce
  reviewed decisions in `a`.
- Preserve normal app behavior when the Logic service is unavailable.

Exit criterion: report transport failures never affect feeds, posting, DMs,
identities, relay selection, or the user's local safety action.

## Required Inputs Before Publication

These values must be real and verified; they must not be invented or shipped as
placeholders:

- the monitored public support address;
- the responsible operator wording;
- the named moderation owner or accountable role;
- the response target and escalation path;
- the report retention period;
- the production App Store URL, when available;
- counsel-approved canonical policy copy for the selected launch storefronts.

## Definition of Done

- Ordinary Nostr traffic remains direct between device and selected relays.
- No feature other than private report intake depends on Logic infrastructure.
- NIP-56 and private operational reports are distinct user-understandable
  actions.
- NIP-36 protocol semantics remain distinct from App Store presentation policy.
- The six canonical HTTPS routes are reachable and contain no placeholder data.
- The site has no analytics, cookies, hydration, or decorative client behavior.
- Report data is minimal, bounded, disclosed, operable, and deletable.
- User blocks and app-level safety refusals remain separate states.
- The shipped privacy manifest, App Privacy answers, app copy, and public Privacy
  Policy describe the same implementation.
