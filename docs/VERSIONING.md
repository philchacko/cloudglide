# Versions and release channels

Cloudglide uses [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html). This page covers how version numbers are chosen, where they appear and which builds reach installed copies through the in-app updater.

## Version numbers

| Change since the last stable release | Bump | Example |
| --- | --- | --- |
| Compatible fixes only | PATCH | 0.7.0 → 0.7.1 |
| A new capability, with or without fixes | MINOR, reset PATCH | 0.6.0 → 0.7.0 |
| An incompatible change to settings, data or supported systems | MAJOR, reset MINOR and PATCH | 0.9.2 → 1.0.0 |

While the major version is 0, the same rules apply. An urgent fix ships as a PATCH unless it also adds a capability.

A release candidate is a SemVer pre-release of the version it leads to: `0.7.0-rc.1`, `0.7.0-rc.2`, and so on. Precedence follows section 11 of the specification, so `0.6.0 < 0.7.0-rc.1 < 0.7.0-rc.2 < 0.7.0`, with numeric identifiers compared as numbers (`rc.10` follows `rc.9`). Build metadata (`+…`) is not used.

Each signed build gets a new `CFBundleVersion`, a positive integer that only increases across candidates and stable releases. If `0.7.0-rc.1` is build 7 and `0.7.0-rc.2` is build 8, the stable `0.7.0` is build 9 or later. `CFBundleShortVersionString` carries the SemVer string, and the Git tag is `v` followed by that string.

## Channels

| Channel | GitHub release | Who receives it |
| --- | --- | --- |
| Stable `vX.Y.Z` | Published, marked **Latest** | Every installed copy, through Check for Updates and automatic installation |
| Release candidate `vX.Y.Z-rc.N` | Published as a **pre-release** only, or not published at all | Only people who download it by hand |

Tags always start with `v`. Like 0.6.0, the updater also reads a tag without the prefix, so that all installed copies agree on which releases they accept.

The updater reads only `https://api.github.com/repos/zqkra/cloudglide/releases/latest`. GitHub never returns drafts or pre-releases from that endpoint. The updater also skips any release flagged as a draft or pre-release and any tag that is not a stable `vMAJOR.MINOR.PATCH`.

**Never mark a release candidate as Latest, and never publish an `-rc` tag as a regular release.** Copies running 0.6.0 parse only `X.Y.Z`: a candidate tag in the Latest release makes them report an error on every manual check until a stable release replaces it. The test suite keeps a verbatim copy of the 0.6.0 parser and checks every stable feed against it.

A copy running a candidate is offered the stable release once it is newer, for example `0.7.0-rc.2` is offered `0.7.0`. It is not offered later candidates; install those by hand.

## How the updater treats the feed

- A newer stable release with the expected disk image, checksum, signing team and bundle identifier is offered.
- An older or equal release, a draft, a pre-release, a tag that is not stable SemVer, or a running version that cannot be parsed means **no update**. The reason is logged under the `dev.cloudglide.desktop` subsystem, `updates` category, and a manual check reports that Cloudglide is up to date.
- Unknown metadata fields are ignored, and a field or asset of an unexpected shape is treated as absent. A well-formed digest with an unknown algorithm falls back to the `.sha256` checksum file. A malformed digest fails verification.
- A response that is not release metadata, a missing download, a network failure or a failed checksum or signature check shows a short message in a manual check. Automatic checks stay silent and try again later.

To view the log: `log show --last 1h --predicate 'subsystem == "dev.cloudglide.desktop" AND category == "updates"' --info`.

## Building a candidate

The version and build number default to the values committed in [build-app.sh](../scripts/build-app.sh). A candidate can be built from a clean checkout without editing the script:

```sh
CLOUDGLIDE_VERSION=0.7.0-rc.2 CLOUDGLIDE_BUILD_NUMBER=8 ./scripts/build-app.sh release
CLOUDGLIDE_NOTARY_PROFILE=<existing notary profile> ./scripts/build-dmg.sh 0.7.0-rc.2
./scripts/verify-release.sh 0.7.0-rc.2
```

Without a notary profile, `build-dmg.sh` produces a signed but un-notarized image, and `verify-release.sh` then fails at the stapled-ticket check. MAJOR, MINOR, PATCH and the build number are limited to nine digits so that every installed copy can read them.

`build-app.sh` records the build configuration in `Info.plist` as `CloudglideBuildConfiguration`. `build-dmg.sh` and `verify-release.sh` refuse a debug build, so a rehearsal build cannot be packaged by mistake.

The release itself still bumps the committed values in the release pull request.

## Rehearsing an update without publishing

Debug builds accept `CLOUDGLIDE_DEBUG_UPDATE_FEED=http://127.0.0.1:<port>/<path>/latest.json`. The feed and its assets are then fetched from this Mac. Every check after the download is unchanged: SHA-256, Developer ID team, bundle identifier, version, staged copy, atomic swap and relaunch. Release builds do not contain this override.

The rehearsal shows the real update prompt and relaunches the app, so run it on a test Mac or a separate macOS user account, never next to someone's working copy.

1. Build the target image and move it out of `dist/`. Do not notarize or publish it, and delete it afterwards:
   `CLOUDGLIDE_VERSION=0.7.0 CLOUDGLIDE_BUILD_NUMBER=99 ./scripts/build-app.sh release && env -u CLOUDGLIDE_NOTARY_PROFILE ./scripts/build-dmg.sh 0.7.0`
2. Copy GitHub's `releases/latest` response, change the tag and asset names to the target version, point `browser_download_url` at `http://127.0.0.1:<port>/<path>/v0.7.0/<asset>` and set each asset's `size` and `sha256:` digest. Serve the folder with `python3 -m http.server <port> --bind 127.0.0.1`.
3. Build the starting version as a debug build, for example `CLOUDGLIDE_VERSION=0.7.0-rc.2 CLOUDGLIDE_BUILD_NUMBER=98 ./scripts/build-app.sh debug`, and copy it to `~/Applications/Cloudglide.app`.
4. Run `open -n --env CLOUDGLIDE_DEBUG_UPDATE_FEED=… ~/Applications/Cloudglide.app` and accept the prompt. Afterwards `~/Applications/Cloudglide.app` should report the target version, and exactly one process should be running, started with `--after-restart`.
