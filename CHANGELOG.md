# Changelog

See the [release policy](docs/RELEASING.md) for the criteria for publishing a stable build.

## Unreleased

### Fixed

- Let the previous app finish cleanup after a restart or update to prevent a second copy from staying open. [#2](https://github.com/zqkra/cloudglide/pull/2)

## [0.6.0](https://github.com/zqkra/cloudglide/releases/tag/v0.6.0) · 2026-12-15

### Added

- Install Cloudglide from the disk image and bring the island back from the Dock. The Dock icon can be hidden in General.
- Check GitHub for updates manually or enable automatic installation while the Mac is idle.
- Connect OpenRouter, OpenCode Go, Anthropic and Gemini with API keys. Agent settings group subscriptions above API connections.

### Known issue

- The old process can remain open after a restart or update. If two copies appear, quit Cloudglide, close any unresponsive Cloudglide process in Activity Monitor and reopen the copy in Applications.

## [0.4.0](https://github.com/zqkra/cloudglide/releases/tag/v0.4.0) · 2026-12-15

- Added guided setup, a choice of local speech models and native commands for search, zoom and tab navigation.

## [0.3.0](https://github.com/zqkra/cloudglide/releases/tag/v0.3.0) · 2026-12-15

- Added incremental desktop actions and annotations, subscription CLI detection and English and Spanish voice controls.
