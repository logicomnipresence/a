# Release process

This project uses Apple's standard App Store release model:

- Xcode owns app version metadata and signing configuration.
- Xcode Cloud assigns a monotonically increasing integer build number.
- TestFlight receives the release candidate before App Review.
- App Store Connect promotes the same tested build to production.
- The App Store, not the app itself, installs customer updates.

Do not commit signing certificates, provisioning profiles, App Store Connect API
keys, issuer IDs, or private keys to this repository.

## Product identity

Confirm these values before the first App Store upload. The bundle identifier
cannot be changed for the existing App Store record after a build is uploaded.

- Product name: `a`
- Bundle identifier: `a.logicomnipresence.com`
- Apple Developer team: `PWL88685ZN`
- Minimum iOS version: iOS 26.0

## Version policy

`MARKETING_VERSION` is the customer-facing release version. Use two or three
numeric components, such as `1.0`, `1.0.1`, or `1.1.0`.

`CURRENT_PROJECT_VERSION` is the source baseline for local builds. It is an
integer. Xcode Cloud replaces it with the workflow's automatically increasing
build number when distributing a build. App Store Connect uniquely identifies a
build by bundle identifier, marketing version, and build number.

Change the public version with Apple's versioning tool:

```sh
./scripts/set-version.sh 1.0.1
```

For a manual local build that also needs an explicit build number:

```sh
./scripts/set-version.sh 1.0.1 42
```

Commit a version change separately from unrelated implementation changes.

## Local preflight

The metadata-only check is fast:

```sh
./scripts/release-preflight.sh
```

Before creating a release tag, run tests and compile a Release archive:

```sh
./scripts/release-preflight.sh --test --archive
```

The preflight intentionally requires a clean Git worktree. `--allow-dirty` is
available only for development while preparing the release tooling; never use it
as evidence that a commit is ready to ship.

The local archive disables signing and validates compilation only. Xcode Cloud's
Archive action performs the authoritative signed distribution build.

## Xcode Cloud setup

Apple requires the initial Xcode Cloud workflow to be created from Xcode. Open
`a.xcodeproj`, select the shared `a` scheme, then choose **Product > Xcode
Cloud > Create Workflow** and connect the GitHub repository.

Create two workflows:

### Continuous Integration

- Start condition: every change to `main` and pull requests targeting `main`.
- Actions: Build, Analyze, and Test on the current iPhone simulator runtime.
- Distribution: none.
- Auto-cancel superseded builds: enabled.

### Release

- Start condition: Git tags beginning with `release/`.
- Actions: Build, Test, and Archive using Release configuration.
- Distribution post-action: TestFlight internal testing.
- Make the archived build available for App Review.
- Do not rebuild when promoting from TestFlight to App Review.

Xcode Cloud manages build numbers automatically. Leave its next build number at
`1` for the first iOS release unless App Store Connect already contains builds
for this bundle identifier.

## Cutting a release

1. Ensure the intended release commit is on `main` and CI is green.
2. Set and commit the marketing version.
3. Run the full local preflight.
4. Create an annotated tag matching the version and push it:

   ```sh
   git tag -a release/1.0 -m "Release 1.0"
   git push origin release/1.0
   ```

5. Wait for the Xcode Cloud Release workflow and App Store Connect processing.
   Confirm within a few minutes that a `release/X.Y` build appears in App Store
   Connect → Xcode Cloud → Builds (filter: Release). If none appears, see
   [When a tag does not start a release build](#when-a-tag-does-not-start-a-release-build).
6. Test the distributed build through TestFlight.
7. Select that same build for App Review.
8. Choose manual release, automatic release after approval, or phased release in
   App Store Connect according to the rollout decision.

If a released version is defective, ship a new version. App Store Connect does
not support rolling customers back to a previous binary.

## When a tag does not start a release build

Xcode Cloud can miss a tag event while branch and pull request events keep
arriving, so Continuous Integration still runs but Release never starts. This
happened with `release/1.2`: the pushed tag produced no build, and Xcode Cloud
only knew the old `release/1.0*` tags.

1. Check what Xcode Cloud knows: App Store Connect → Xcode Cloud → Builds →
   Start Build → Release → Tags, with the Mine filter off. Close the dialog
   without starting a build. If the new tag is missing, the tag event did not
   arrive; the workflow itself is not the problem.
2. Push the same tag again, on the same commit, so GitHub sends the event again:

   ```sh
   git push origin :refs/tags/release/X.Y
   git push origin release/X.Y
   ```

   This is safe only while no build has used that tag. Never move a release tag
   to another commit; if a build already ran from it, cut a new version instead.
3. Confirm that a `release/X.Y` build starts in Xcode Cloud → Builds.
4. If it still does not start, check that the Xcode Cloud GitHub app keeps
   access to this repository and its push events (GitHub → Settings →
   Applications) before starting a build by hand. A manual build is the last
   resort: it only offers tags that Xcode Cloud already knows.

## First-release App Store Connect checklist

These items live outside the repository and must be completed before submission:

- Active Apple Developer Program membership and current agreements.
- An App Store Connect app record matching `a.logicomnipresence.com`.
- App name, subtitle, description, keywords, category, support URL, privacy URL,
  screenshots, and review notes.
- App Privacy answers aligned with the public privacy policy and actual network,
  logging, diagnostics, media, and report behavior.
- The intended 18+ age-rating questionnaire answers and user-generated-content
  safety controls.
- Export-compliance classification for the app's NIP-17/NIP-44 and other
  cryptographic functionality. Do not declare encryption exempt without a
  documented classification.
- TestFlight internal testing, followed by external testing if appropriate.
- A production release choice: manual, automatic after approval, or phased.

## Customer updates

iPhone and iPad apps installed from the App Store update automatically when the
customer leaves **Settings > Apps > App Store > App Updates** enabled. The app
cannot force an update or request a private per-app auto-update permission.
