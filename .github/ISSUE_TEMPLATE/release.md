---
name: Release checklist
about: Record the evidence and decision for one Cloudglide release
title: "Release vX.Y.Z"
---

See the [release policy](https://github.com/zqkra/cloudglide/blob/main/docs/RELEASING.md). Use UTC. Keep secrets, private screenshots and personal data out of this issue.

## Candidate

| Field | Record |
| --- | --- |
| Owner and release PR | |
| Version, build number and commit SHA | |
| Previous stable release and publication time | |
| Normal or urgent, and earliest eligible time | |
| Final DMG SHA-256 and test start time | |
| First and last smoke test results and times | |
| Tested macOS versions and hardware | |
| Known issues and recovery version | |

## Why ship now?

List each independent outcome with its PR and a reproducible check. Add rows as needed.

| User-visible improvement | PR | Evidence |
| --- | --- | --- |
| | | |
| | | |
| | | |

- [ ] Confirm 72 hours since the last stable release, 3 verified improvements and 24 hours of final DMG testing. The two time windows may overlap. For an urgent fix, link the approved exception with impact, affected versions and before/after evidence.

## Before publication

- [ ] Confirm the candidate SHA passed Apple Silicon CI, the full release test suite and the relaunch probe. Record results and links.
- [ ] Install the final DMG on a clean Mac or VM. Eject it and launch from Applications. Check Dock visibility, settings, permission denial, retry and restart.
- [ ] Upgrade from the previous stable build in an isolated environment. Check settings and memory preservation, one running copy, one island and working shortcuts. Test manual checks and idle installation. Confirm an active session prevents automatic replacement.
- [ ] Test a reversible task by voice and text. Verify the cursor target, actual result and a screen annotation. Interrupt mid-action and confirm no late input or held keys.
- [ ] Verify changed providers with authorized test accounts. Check connection, a real visual decision, cancellation and disconnect. Distinguish live checks from fixtures. Mark unchanged integrations as out of scope.
- [ ] Check sensitive-screen handling and confirm removed keys cannot be used. Inspect release files and diagnostics for secrets.
- [ ] Confirm Developer ID, Apple acceptance, stapled ticket and Gatekeeper with `scripts/verify-release.sh`. Check that the draft matches the tested commit, DMG and SHA-256 file.
- [ ] Record final test end time, outstanding limitations and a recovery plan. Resolve every blocker.
- [ ] Record the maintainer's decision, name, timestamp and approved digest. Leave the release in draft if any required evidence is missing.

## After publication

- [ ] Confirm the tag resolves to the approved commit and GitHub reports the intended stable release as Latest.
- [ ] Download both assets without authentication. Compare the digest with the approved value and rerun the verifier on the downloaded files.
- [ ] Confirm the previous version sees the update, the installed version receives no repeat prompt and a real upgrade leaves one working process.
- [ ] Link the public release, record the result and close this issue. If any check fails, follow the recovery procedure immediately.
