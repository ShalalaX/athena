# Athena for Reddit

<p align="center">
  <img src="assets/icon/athena_icon.png" width="128" height="128" alt="Athena Pixel-Art Icon" />
</p>

An open-source Flutter Android Reddit client featuring **Spoof Client OAuth**, a built-in **uBlock Shield In-App Browser**, **48 Boost Morphe Tweaks**, native archive & removal scanning, and a crisp 2D pixel-art owl mascot.

## Highlights
- **Spoof Client OAuth (Default)**: Connect directly with your own Reddit OAuth Client ID, Redirect URI, and User-Agent (pre-configured with RedReader defaults: `redreader://rr_oauth_redir` and `org.quantumbadger.redreader/1.25.1`).
- **Morphe Tweaks (48/48)**: All 48 Boost for Reddit Morphe patches ported into **Settings → Morphe Tweaks** — including `/r/all`, `/s/` link resolution, Redgifs, Giphy MP4, DASH audio downloads, readable flair contrast, high refresh rate, and opt-in archive recovery.
- **In-App Browser + uBlock Shield**: Default in-app browser with EasyList/EasyPrivacy/Annoyances filter support, cosmetic ad hiding, URL tracking parameter stripping, per-site power toggle, and sanitized Reader Mode.
- **Subreddits & Feeds**: Grouped Feeds, Favorites, Multireddits, Trending Today, deterministic A–Z alphabet scrubber, Jump Bar, 2-step Sort & Time Range picker (`Hour / Day / Week / Month / Year / All`), 2-stage swipe gestures, inline swipeable galleries, and single-decoder HLS/MP4 video previews.
- **Rich User Profiles**: Collapsible headers, clickable/viewable avatars & subreddit icons, 3-column **Media** grid, **Links** & handle extractor, built-in **Removed & Hidden** scanner (Reddit `/api/info` + Arctic Shift/PullPush), **Wayback Machine** snapshot extractor, and optional user-configured OpenAPI/Custom JSON endpoint support.
- **Security Hardened**: HTTPS-only `network_security_config`, `allowBackup="false"`, strict HTTP(S) WebView/deep-link scheme guards, and `Random.secure()` OAuth state.

## Building from Source
```bash
flutter pub get
flutter test
flutter build apk --release
```
