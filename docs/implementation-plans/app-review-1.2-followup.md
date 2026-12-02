# Guideline 1.2 Follow-up

Submission: 9f80592f-c72c-4725-9f0f-5b2643162838, version 1.0 (10).

## Implemented Controls

- Post menu -> Hide Post removes an individual post immediately for the active
  identity. It does not require a signing key or an available relay.
- Post menu -> Block Account hides the author's content for the active identity.
- Post menu -> Report -> reason hides the event immediately and publishes a
  NIP-56 kind 1984 report when signing and relay publication are available.
- Report -> Email Safety Support opens an email addressed to
  global@logicomnipresence.com with the public event ID and author key. The user
  must send the email. It is separate from public Nostr reporting.
- Settings -> Safety -> Contact Safety Support provides direct operator contact.
  About & Legal -> Support also displays a selectable contact address.
- NIP-36 content warnings and case-insensitive Nostr `t` tags identifying `nsfw`
  prevent sensitive content presentation and attachment downloading. Cached posts
  use the same policy. This does not classify untagged objectionable material.

## Reference and Limits

Damus publishes kind 1984 reports and separately filters muted users and tagged
content. Source reference: damus-io/damus commit
4a94f666d7e159e380e10b4dbbb2967d1688709e, ReportView.swift,
ContentFilters.swift, and HomeModel.swift. This is implementation evidence, not
evidence of which controls Apple relied on in any particular Damus review.

## Before Responding to App Review

- Validate the new binary on a device, including Hide, Block, Report, contact,
  and persistence after reopening the app.
- Publish the corrected reporting page. Its previous copy incorrectly described
  automatic private report submission and receipts in the native report flow.
- Confirm that the operator monitors the published mailbox and can act within
  Apple's requested 24 hours. An email link does not establish that operation.
- Verify and document how operator decisions remove violating content and
  exclude offenders across the app. User-local mute lists do not establish this.
- Do not describe HTTPS report intake, automatic bans, content classification,
  or network-wide deletion as implemented by these changes.

The code changes address concrete control and interoperability gaps. They do not
establish completion of the operational removal requirement or guarantee approval.
