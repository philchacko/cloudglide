import Foundation

/// GitHub's `releases/latest` response for the published v0.6.0 release, captured verbatim on
/// 2026-12-15 from https://api.github.com/repos/zqkra/cloudglide/releases/latest. It is the exact
/// metadata shape that installed copies decode, including fields the updater ignores.
enum ReleaseFeedFixtures {
    static let publishedV060 = #"""
{
  "url": "https://api.github.com/repos/zqkra/cloudglide/releases/483853429",
  "assets_url": "https://api.github.com/repos/zqkra/cloudglide/releases/483853429/assets",
  "upload_url": "https://uploads.github.com/repos/zqkra/cloudglide/releases/483853429/assets{?name,label}",
  "html_url": "https://github.com/zqkra/cloudglide/releases/tag/v0.6.0",
  "id": 483853429,
  "author": {
    "login": "zqkra",
    "id": 140873631,
    "node_id": "U_kgDOCGWPnw",
    "avatar_url": "https://avatars.githubusercontent.com/u/140873631?v=4",
    "gravatar_id": "",
    "url": "https://api.github.com/users/zqkra",
    "html_url": "https://github.com/zqkra",
    "followers_url": "https://api.github.com/users/zqkra/followers",
    "following_url": "https://api.github.com/users/zqkra/following{/other_user}",
    "gists_url": "https://api.github.com/users/zqkra/gists{/gist_id}",
    "starred_url": "https://api.github.com/users/zqkra/starred{/owner}{/repo}",
    "subscriptions_url": "https://api.github.com/users/zqkra/subscriptions",
    "organizations_url": "https://api.github.com/users/zqkra/orgs",
    "repos_url": "https://api.github.com/users/zqkra/repos",
    "events_url": "https://api.github.com/users/zqkra/events{/privacy}",
    "received_events_url": "https://api.github.com/users/zqkra/received_events",
    "type": "User",
    "user_view_type": "public",
    "site_admin": false
  },
  "node_id": "RE_kwDOWT_aYc4c1wR1",
  "tag_name": "v0.6.0",
  "target_commitish": "449a9de9c184c32b07014b0cd6daf6328ba4ea94",
  "name": "Cloudglide 0.6.0",
  "draft": false,
  "immutable": false,
  "prerelease": false,
  "created_at": "2026-12-15T20:39:15Z",
  "updated_at": "2026-12-15T20:44:42Z",
  "published_at": "2026-12-15T20:44:42Z",
  "assets": [
    {
      "url": "https://api.github.com/repos/zqkra/cloudglide/releases/assets/887066535",
      "id": 887066535,
      "node_id": "RA_kwDOWT_aYc4034-n",
      "name": "Cloudglide-0.6.0-macos-arm64.dmg",
      "label": "",
      "uploader": {
        "login": "zqkra",
        "id": 140873631,
        "node_id": "U_kgDOCGWPnw",
        "avatar_url": "https://avatars.githubusercontent.com/u/140873631?v=4",
        "gravatar_id": "",
        "url": "https://api.github.com/users/zqkra",
        "html_url": "https://github.com/zqkra",
        "followers_url": "https://api.github.com/users/zqkra/followers",
        "following_url": "https://api.github.com/users/zqkra/following{/other_user}",
        "gists_url": "https://api.github.com/users/zqkra/gists{/gist_id}",
        "starred_url": "https://api.github.com/users/zqkra/starred{/owner}{/repo}",
        "subscriptions_url": "https://api.github.com/users/zqkra/subscriptions",
        "organizations_url": "https://api.github.com/users/zqkra/orgs",
        "repos_url": "https://api.github.com/users/zqkra/repos",
        "events_url": "https://api.github.com/users/zqkra/events{/privacy}",
        "received_events_url": "https://api.github.com/users/zqkra/received_events",
        "type": "User",
        "user_view_type": "public",
        "site_admin": false
      },
      "content_type": "application/x-apple-diskimage",
      "state": "uploaded",
      "size": 8119470,
      "digest": "sha256:79db8d5446d0beba77d8f61ee2ac22ed81c69b5b190fbe02e7e85328440ed197",
      "download_count": 16,
      "created_at": "2026-12-15T20:44:38Z",
      "updated_at": "2026-12-15T20:44:39Z",
      "browser_download_url": "https://github.com/zqkra/cloudglide/releases/download/v0.6.0/Cloudglide-0.6.0-macos-arm64.dmg"
    },
    {
      "url": "https://api.github.com/repos/zqkra/cloudglide/releases/assets/887066538",
      "id": 887066538,
      "node_id": "RA_kwDOWT_aYc4034-q",
      "name": "Cloudglide-0.6.0-macos-arm64.dmg.sha256",
      "label": "",
      "uploader": {
        "login": "zqkra",
        "id": 140873631,
        "node_id": "U_kgDOCGWPnw",
        "avatar_url": "https://avatars.githubusercontent.com/u/140873631?v=4",
        "gravatar_id": "",
        "url": "https://api.github.com/users/zqkra",
        "html_url": "https://github.com/zqkra",
        "followers_url": "https://api.github.com/users/zqkra/followers",
        "following_url": "https://api.github.com/users/zqkra/following{/other_user}",
        "gists_url": "https://api.github.com/users/zqkra/gists{/gist_id}",
        "starred_url": "https://api.github.com/users/zqkra/starred{/owner}{/repo}",
        "subscriptions_url": "https://api.github.com/users/zqkra/subscriptions",
        "organizations_url": "https://api.github.com/users/zqkra/orgs",
        "repos_url": "https://api.github.com/users/zqkra/repos",
        "events_url": "https://api.github.com/users/zqkra/events{/privacy}",
        "received_events_url": "https://api.github.com/users/zqkra/received_events",
        "type": "User",
        "user_view_type": "public",
        "site_admin": false
      },
      "content_type": "application/octet-stream",
      "state": "uploaded",
      "size": 99,
      "digest": "sha256:82504f65a80e07dfd4ce03023f62e020b63dc4c12a5a3dbdef6a595dec851a02",
      "download_count": 6,
      "created_at": "2026-12-15T20:44:38Z",
      "updated_at": "2026-12-15T20:44:38Z",
      "browser_download_url": "https://github.com/zqkra/cloudglide/releases/download/v0.6.0/Cloudglide-0.6.0-macos-arm64.dmg.sha256"
    }
  ],
  "tarball_url": "https://api.github.com/repos/zqkra/cloudglide/tarball/v0.6.0",
  "zipball_url": "https://api.github.com/repos/zqkra/cloudglide/zipball/v0.6.0",
  "body": "For Apple Silicon Macs running macOS 14 or later.\n\n### Install\nOpen the disk image and choose **Install and Open**, or drag Cloudglide to **Applications**. If you have 0.4.0, quit Cloudglide and replace the old copy in Finder.\n\n### Connect your account\nIn **Settings → Agent**, choose Claude, ChatGPT or another signed-in tool under **Subscriptions**. To use OpenRouter, OpenCode Go, OpenAI, Anthropic or Gemini, scroll down to **API keys**. Cloudglide saves each key in macOS Keychain. Model access and charges depend on your account.\n\n### Dock and updates\nClick the Dock icon to bring back the island. You can hide the icon in **Settings → General**.\n\nCloudglide checks GitHub for stable releases at launch and every six hours. Choose **Check for Updates…** to check now. To install updates automatically, turn on **Install updates automatically** in **General**. Cloudglide waits for two minutes of inactivity with the editor closed and no session running.\n"
}
"""#

    /// The same response as it will look for a later stable release.
    static func stable(_ version: String, digest: String) -> Data {
        Data(publishedV060
            .replacingOccurrences(of: "79db8d5446d0beba77d8f61ee2ac22ed81c69b5b190fbe02e7e85328440ed197", with: digest)
            .replacingOccurrences(of: "0.6.0", with: version)
            .utf8)
    }
}
