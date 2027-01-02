# Athena for Reddit

<p align="center">
  <img src="assets/icon/athena_icon.png" width="128" height="128" alt="Athena Pixel-Art Icon" />
</p>

An open-source Flutter Android Reddit client featuring **Spoof Client OAuth**, a built-in **uBlock Shield In-App Browser**, **48 Boost Morphe Tweaks**, native archive & removal scanning, and a crisp 2D pixel-art owl mascot.

## How to Sign In (RedReader Spoof Client Setup)

Because Reddit restricted self-serve third-party OAuth app registration, Athena uses the same **Spoof Client** approach popularized by patched Boost for Reddit—except **no APK patching or Morphe Manager is needed**, since it is built straight into Athena's login screen.

### 1. Get your personal OAuth Client ID via RedReader
1. Install **RedReader** from the Google Play Store or F-Droid.
2. Open RedReader and **sign in** to your Reddit account.
3. Check the email address linked to your Reddit account for an automated message titled:
   > **"You've authorized a new app in your Reddit account"**
4. Open that email and copy the **22-character App ID** (OAuth Client ID).
5. *(Optional)* You can uninstall RedReader afterward—just **do not** revoke/deauthorize the app in your Reddit account settings.

### 2. Enter your credentials in Athena
1. Open **Athena** (or go to **Settings → Reddit Connection (Spoof Client)**).
2. Paste your **OAuth Client ID** into the **OAuth Client ID** field.
3. Leave the **Redirect URI** and **User-Agent** on their prefilled RedReader defaults (make sure there are no trailing spaces or slashes):
   - **Redirect URI:** `redreader://rr_oauth_redir`
   - **User-Agent:** `org.quantumbadger.redreader/1.25.1`
4. Tap **Sign In with Reddit (Spoof Client)** and approve access.
5. Athena intercepts the `redreader://rr_oauth_redir` callback locally and stores your refreshable OAuth token on-device.

> **Important:** Do not mix a RedReader App ID with a Boost redirect URI (or vice versa)—the Client ID, Redirect URI, and User-Agent must match the same client profile to avoid login errors.

## Highlights
- **Spoof Client OAuth (Default)**: Connect directly with your own Reddit OAuth Client ID, Redirect URI, and User-Agent (pre-configured with RedReader defaults).
- **Morphe Tweaks (48/48)**: All 48 Boost for Reddit Morphe patches ported into **Settings → Morphe Tweaks** — including `/r/all`, `/s/` link resolution, Redgifs, Giphy MP4, DASH audio downloads, readable flair contrast, high refresh rate, and opt-in archive recovery.
- **In-App Browser + uBlock Shield**: Default in-app browser with EasyList/EasyPrivacy/Annoyances filter support, cosmetic ad hiding, URL tracking parameter stripping, per-site power toggle, and sanitized Reader Mode.
- **5-Tab Navigation & Feeds**: Classic `Posts · Inbox · Account · Search · Settings` shell with grouped Feeds, Favorites, Multireddits, Trending Today, A–Z alphabet scrubber, 2-step Sort & Time Range picker, 2-stage swipe gestures, **Hide Username** privacy mode, inline swipeable galleries, and single-decoder HLS/MP4 video previews.
- **Search & Profiles**: Infinite pagination on User Profiles and Search (Posts & Subreddits), Google-style live subreddit autocomplete with fuzzy typo suggestions, 3-column **Media** grid with **Hide Dupes** visual deduplication, **Links** & handle extractor, built-in **Removed & Hidden** scanner (Reddit `/api/info` + Arctic Shift/PullPush), **Wayback Machine** snapshot extractor, and optional custom OpenAPI/JSON endpoints.
- **Security Hardened**: HTTPS-only `network_security_config`, `allowBackup="false"`, strict HTTP(S) WebView/deep-link scheme guards, and `Random.secure()` OAuth state.

## Building from Source
```bash
flutter pub get
flutter test
flutter build apk --release
```
