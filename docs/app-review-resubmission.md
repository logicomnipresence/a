# App Review Resubmission

## Current Status

### Release candidate handoff — October 20, 2026

Version **1.0, build 21** is still the selected distributable build in App Store
Connect. Xcode Cloud build **22** is the latest successful Continuous
Integration build, but it was not archived for distribution. A new tagged
Release containing the final interface, media, and app-icon updates is being
prepared as the recording candidate. It is expected to receive build **23**;
confirm the assigned number after App Store Connect finishes processing it.

Remaining: test and record the new TestFlight candidate, replace the build-14
demonstration where App Store Connect permits, and confirm the monitored support
mailbox and twice-daily moderation coverage. The final Update Review/resubmit
action requires the user's explicit approval at action time.

Recording sequence (use harmless test content/accounts):

1. Show TestFlight version 1.0 and the newly processed build number before
   opening the app.
2. Show a post/account report menu, choose Report to a, submit a test report,
   and show the actual receipt or error.
3. Hide a test post and show its immediate disappearance. Block a separate test
   author and show that author's content disappearing.
4. Open Settings > Blocked & Hidden and show both saved entries.
5. Open Settings > About & Legal, show global@logicomnipresence.com, and open
   Email Us. Cancel the email without sending it.
6. Show sensitive-content controls and the composer rejecting prohibited
   categories before publication. Do not upload prohibited material.

Record the newly processed TestFlight candidate; do not reuse the build-14 video
or present a local simulator build as the TestFlight candidate.

### Earlier implementation and deployment log

- [x] Shared publication checks for restricted signers, including DM retries,
  attachments, and shared posts; reports and appeals remain available.
- [x] Atomic event + verified-author sanctions and case-scoped lifting.
- [x] Native event/profile access and signed-evidence recovery for review.
- [x] Oldest-first pending queue, deadlines and overdue counts; manual review
  twice daily selected by the product owner (no automated alert or timed ban).
- [x] Pending duplicate reports are grouped by target and reason, with a shared
  decision and preserved individual evidence; later allegations stay reviewable.
- [x] Verification: 93 selected native tests, 20 backend tests, backend typecheck
  and production web build pass.
- [x] Production D1 backed up and `0003_grouped_reports.sql` applied on
  2026-10-19; column/indexes and foreign keys verified.
- [x] Backend and public web deployed from GitHub release `89f509d` on
  2026-10-19 (Pages deployment `f86a39b2-6cb2-47a7-a8e2-eac62184d744`).
  Verified live policy signature, ordinary-identity backoffice denial and
  updated community standards. Native sources are pushed; no App Store binary
  has been uploaded as part of this deployment.
- [ ] Complete the on-device interaction cycle and harmless test-identity
  report/sanction/appeal/unban cycle against the deployed service.
- [ ] Archive/upload the new build, select it in App Store Connect and resubmit.
- [x] Production D1 backed up and `0004_review_approval_and_official_inbox.sql`
  applied on 2026-10-19. Existing case/decision/team/appeal/audit/policy data
  verified unchanged against the backup; new schema and foreign keys checked.
- [x] Principal-approval and official-HTTP-inbox release `cfc55f0` deployed on
  2026-10-19 (Pages `5a69336e-3641-4b75-9829-68af1891a460`). Verified live signed
  policy, authenticated empty inbox/cursor, ordinary-identity admin denial and
  invalid-cursor rejection. No test reports, sanctions or roles were created.
- [x] Local approval/inbox validation: 97 selected native tests, 30 backend tests,
  Functions typecheck/bundle and web production build pass. Full visual
  moderation-cycle validation remains pending; simulator UI control timed out.

## Before Archiving

- Install the new build on a real iPhone and confirm Settings opens from the
  sidebar, including About & Legal and the visible contact email.
- In a post's menu, test Hide Post, Block Account and Report > Report to a.
  Confirm the private report appears in the owner's moderation queue and can
  be resolved. Use a harmless test post/account, never a real user's content
  merely for testing a sanction. Check distribution on a second test identity.
- In an event case, recover missing signed evidence and select Also restrict
  the author. Confirm both restrictions arrive; posts, replies, reposts,
  reactions, profile/follow updates and text/file/voice/shared-post DMs from
  that signer must fail, including retries. Reports and appeals must remain
  available. Lift the case and confirm sending resumes. Lifting an older case
  must not undo an account restriction imposed by a different, later case.
- Confirm general content warnings are hidden by default. Turning off that setting reveals only supported general warnings; NSFW and unknown warnings remain unavailable and are not downloaded. Confirm declared nudity/explicit sexual content and graphic violence cannot be posted.
- Confirm an assigned person will actually review reports and take appropriate
  action within 24 hours of receipt. A reporting endpoint alone is not enough.
- Launch operating choice: manually review reports, appeals and the support
  mailbox twice daily, at most 12 hours apart, with backup coverage. This is a
  human commitment, not an automated alert or ban. Deploy the updated backend
  before validating the native combined-sanction and evidence-recovery flows.
- Confirm global@logicomnipresence.com is monitored and receives email.
- With a test moderator, submit a review and confirm it cannot impose a
  restriction. With the principal, return it with feedback, then approve a new
  proposal. Verify the preview, official encrypted DM, sender copy, failed
  delivery retry and identity-isolated caching. Do not share the principal key.
- On a sanctioned test identity, reopen the app and verify the in-app notice
  shows the correct post/account scope and reason. Appeal must open the form
  directly; submit a test appeal and confirm it appears in the moderation queue.
  Dismissal must not remove the restriction from Settings > Safety & Appeals.
  Switch keypairs and confirm the previous identity's notice is not shown.
- Camera QR: scan a profile's nostr:npub QR with the updated app installed,
  including with other Nostr clients removed. Test app closed and already open,
  then Back. iOS chooses the handler if multiple apps claim the nostr scheme;
  this implementation does not provide exclusive universal links.
- Composer: with many active relays, confirm the summary starts collapsed,
  the text area is usable, disclosure expands/collapses, relay selection and
  Select All/Deselect All work, and cancelling/reopening resets disclosure.
- Review the App Privacy answers against the actual signed safety reports,
  reporter public identity, evidence, context and appeal data now processed.
- The moderation service is currently deployed as Pages Functions in project
  a. Extraction to an independent Worker/repository is still pending; do not
  describe that migration as already completed in review notes.

## Upload the Replacement Build

1. In the app target's General settings, keep the version being reviewed
   (1.0, unless App Store Connect says otherwise) and set Build to a number
   higher than every build already uploaded. The rejected build was 10;
   check App Store Connect instead of assuming 11 is still available.
2. Select the distribution team and a generic physical iOS device destination.
3. Choose Product > Archive. In Organizer, choose Distribute App > App Store
   Connect > Upload. Resolve validation/signing/export-compliance prompts
   accurately. Never change encryption declarations just to bypass a prompt.
4. Wait for processing in App Store Connect. Confirm the processed version and
   build match the archive you just uploaded.
5. Open the rejected app version and replace its selected build with the newly
   processed build. Keep support/privacy URLs current and update review notes.
6. Reply in App Review with the concrete changes and discovery paths below.
   Attach a short recording/screenshots of the actual user-facing safeguards.
   Do not share the owner or a production moderator's private key.
7. On the submission with unresolved issues, edit the rejected app item and
   choose Resubmit to App Review after all rejected items have been addressed.
   Replying to a message alone does not submit a new binary for review.

## Suggested Review Reply

Use this only after completing the checks above. Replace the build placeholder
and confirm the 24-hour operating commitment is true before sending.

> Hello App Review,
>
> We have uploaded version 1.0, build [BUILD], addressing Guideline 1.2.
>
> General content warnings are hidden by default and can be managed in Settings. NSFW content and unrecognized warnings are unavailable and are not downloaded. Declared nudity, explicit sexual content, and graphic violence are blocked in the composer before upload.
> Users can report a post or account from its menu. Report to a delivers the
> report directly to our safety team and confirms receipt or displays a
> submission error. Public Nostr reporting is also available and is identified
> separately from private reporting.
>
> Users can immediately remove a post using Hide Post and block its author
> using Block Account. Personal blocked/hidden items are available in Settings
> > Blocked & Hidden. Platform restrictions are distributed to clients
> through a verified moderation policy, and restricted authors can appeal.
>
> Our moderation team reviews reports at least twice daily and takes appropriate action within 24 hours, including
> restricting violating content and offending accounts from this app.
>
> Our contact address, global@logicomnipresence.com, is visible directly in
> Settings > About & Legal, together with Email Us, which opens the device's
> default mail app. Contact Safety Support is also available in Settings.
>
> The user-facing reporting, hiding, blocking and contact features do not
> require moderator access. Please see the attached recording demonstrating
> their exact locations and behavior.
>
> Thank you.

## Apple References

- https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/manage-a-submission-with-unresolved-issues
- https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/reply-to-app-review-messages
- https://developer.apple.com/help/app-store-connect/manage-builds/choose-a-build-to-submit
