# Releasing Cloudglide

Merge small, reviewed changes into `main` as they become ready. Collect their user-facing effects in [Unreleased](../CHANGELOG.md#unreleased). A merge does not publish an update.

## When to ship

Aim for a release every 3 days when enough improvements are ready. Review the queue as changes land. If a candidate needs more time, publish as soon as it meets all three conditions. There is no need to wait for another cycle.

| Condition | Minimum for a normal stable release |
| --- | --- |
| Time | 3 full days (72 hours) since the last stable release on GitHub, including any hotfix |
| Value | 3 distinct, verified improvements for users, including at least 1 new capability, fix for a broken workflow, or measured reliability or performance improvement |
| Stability | Observe the final signed and stapled DMG for at least 24 hours. Run the smoke tests at the start and end of that window. All required checks must pass with zero unresolved blockers. |

Count outcomes once. A fix for duplicate processes after restart counts as one improvement even if it touches four modules and ships with several tests. A change to voice cancellation, a fix for onboarding permissions and a verified improvement to update reliability could count as three. Each needs a separate way to demonstrate the result.

Documentation, refactoring, CI, test additions, dependency bumps and cosmetic tweaks alone do not count. Group related polish under the feature it improves. Do not split work to hit the threshold. If a review ends with two improvements, carry both forward. There is no publication deadline.

The 24 hours of testing can run within the 72 hours between releases. Use the later of the two deadlines in UTC. For example, after a Monday release at 12:00 UTC, a candidate tested from Wednesday at 12:00 UTC can ship on Thursday at 12:00 UTC if all checks pass.

### Urgent fixes

An urgent patch can ship for **one confirmed, high-impact failure in a public build** when waiting would expose users to harm or block a core workflow without a reasonable workaround. Examples include data loss, credential exposure, continued desktop input after Stop, or a widespread launch failure.

Record the affected versions, evidence, impact, workaround, reason to ship early and maintainer approval. Keep sensitive details private. Start from the affected stable tag and include only the fix and its regression coverage. Bring the fix back to `main` and remove any duplicate queue entry. Keep unrelated work in Unreleased.

Only the 72-hour interval, three-improvement threshold and 24-hour observation period may be waived. The regression must be reproducible before the fix and pass afterward. All remaining checks still apply. The next normal interval starts at publication of the patch.

## What blocks publication

- A failed or missing required check, unresolved high-impact regression, or missing evidence for a claimed fix.
- A reproducible crash, hang, data loss or duplicate process in the installation, upgrade, launch or restart paths.
- A privacy or control failure, including an action after interruption, a wrong-target click, unintended sharing or use of a removed key.
- An inconsistent tag, version, signature, ticket, checksum or update feed.

Record lesser known issues and workarounds in the release notes. For a changed integration, test with an authorized account before claiming live compatibility. If access is unavailable, defer the change or keep it disabled. A simulated response alone cannot establish account access.

## Prepare a candidate

1. [Open a release issue](https://github.com/zqkra/cloudglide/issues/new?template=release.md) from the [checklist](../.github/ISSUE_TEMPLATE/release.md). Assign an owner. Link the previous release, the proposed changes and evidence. Anyone can propose a release. A maintainer must approve publication for the exact candidate.
2. Use `vMAJOR.MINOR.PATCH` for the tag. Increment PATCH for compatible fixes, MINOR for new capabilities and MAJOR for incompatible changes. Reset lower components to zero. Keep internal candidates in drafts. Only a stable release should become GitHub's latest release. [Versions and release channels](VERSIONING.md) covers build numbers, release candidates and how the updater reads the feed.
3. Prepare one release PR. Update `CFBundleShortVersionString` and increase `CFBundleVersion` in [build-app.sh](../scripts/build-app.sh). Match the default version in [build-dmg.sh](../scripts/build-dmg.sh) and the build examples in the [README](../README.md). Move only included entries to the dated section in the changelog. Leave a fresh Unreleased section.
4. After review and CI, record the exact commit and build from a clean checkout. If the candidate changes, repeat the affected checks. Any new DMG needs a new digest, approval and observation period.

## Build and verify on Apple Silicon

Use a release Mac with an authorized Developer ID Application identity. This example uses an existing notary profile. Never put account credentials in issues, build logs or the repository.

```sh
set -eu
test -z "$(git status --porcelain)"
git rev-parse HEAD
./scripts/build-app.sh release
.build/release/cloudglide-tests
version=$(plutil -extract CFBundleShortVersionString raw dist/Cloudglide.app/Contents/Info.plist)
: "${CLOUDGLIDE_NOTARY_PROFILE:?Select an existing authorized notary profile}"
export CLOUDGLIDE_NOTARY_PROFILE
./scripts/build-dmg.sh "$version"
./scripts/verify-release.sh "$version"
```

If using an approved one-time credential instead, build without the profile, submit the DMG with Apple's secure prompt, wait for acceptance, staple the ticket, regenerate the SHA-256 file in `dist/` and run the same verifier. Revoke temporary access afterward. A signed app alone does not meet the distribution checks.

## Publish and recover

Upload `Cloudglide-X.Y.Z-macos-arm64.dmg` and `Cloudglide-X.Y.Z-macos-arm64.dmg.sha256` to a GitHub draft targeting the recorded commit. Before publishing, compare both uploaded digests against the local files. Follow the [checklist](../.github/ISSUE_TEMPLATE/release.md) through the public download test. Keep the tag and published assets immutable.

For the public check, download both files into an empty `dist/` directory in a separate clean checkout of the tag. Run `./scripts/verify-release.sh X.Y.Z` there. This avoids accidentally checking the local build twice.

If verification fails after publication, stop recommending the broken build, restore the last known good release as Latest and check the public feed. Post affected versions and recovery steps. Cloudglide ignores older versions, so users who already updated need a higher fixed version or documented manual recovery. Never replace a published binary silently.
