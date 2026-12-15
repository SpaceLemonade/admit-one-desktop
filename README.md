# Admit One

A cinema-style client for watching your [Jellyfin](https://jellyfin.org) library on **desktop**
(Linux, Windows, macOS) and **Android phones**, powered by [mpv](https://mpv.io) (`media_kit`)
for smooth, direct playback straight from the original file.

Admit One shares its design language, schedule math, and synced account preferences with
[Admit One TV](https://github.com/SpaceLemonade/admit-one-tv), so your devices can hand playback
back and forth with **Play on…** and stay in sync automatically.

> Admit One is an independent open-source project. It is not affiliated with or endorsed by the
> Jellyfin project; it connects directly to a Jellyfin server you already run.

---

## Features

### Home Theater UI
- **Marquee opening & featured showcase**: opens on an animated cinema marquee (respects system
  reduced-motion settings) before fading into Home.
- **Hero carousel & Tonight's Show strip**: rotating featured ClearLogo/backdrop banner above a
  quick-launch cinema strip (**Spin Roulette**, **Double Feature**, **Live Channels**, and
  **Collector's Stubs**).
- **Rich browsing**: Continue Watching, Next Up, My List (favorites), Recently Added rows per
  library, endless-scroll genre rows, poster grids for Movies/Shows/Collections (auto-grouped via
  TMDB collection metadata), instant Search across movies/shows/episodes/genres/people, and
  post-watch recommendations.
- **Desktop & phone native**: keyboard-first top bar on desktop (`Arrows`, `Enter`, `Esc`, `F`/`F11`,
  trackpad swipe gestures) and an adaptive one-column bottom-tab layout on Android with landscape
  playback and **Picture in Picture**.
- **Play on… & Chromecast**: hand active playback between desktop, phone, and TV devices, or cast
  directly to Chromecast devices on your network.
- **Instant startup**: library lists and artwork are cached locally on disk and refreshed quietly
  in the background.

### Explore & 1-Click Seerr / Jellyseerr Requests
- **Coming Attractions (`Explore`)**: browse Popular Movies, Popular TV Shows, Trending, genre
  shelves, Coming Soon, Recent Requests, and live search results without leaving the app.
- **1-click request modal with 1080p / 4K picker**: reads your Radarr servers and quality profiles
  from Seerr/Jellyseerr so you can request movies in **1080p** or **4K** in a single click, pick
  specific seasons for TV series, or jump straight to titles already in your library.
- **Media drive gauge**: displays live storage usage right in Explore and inside request dialogs.
- **Auto-connect & cross-device sync**: automatically derives and probes your Seerr/Jellyseerr
  endpoint from your Jellyfin server (`:5055` on LAN or `:8443` for HTTPS/Funnel) or lets you enter
  any custom URL, then stores the connection in your Jellyfin profile (`DisplayPreferences`) so all
  your devices share it. The Explore tab can also be toggled on or off in Settings.

### Roulette with Mood Presets & Double Feature
- **Slot-machine Spin**: filter by genre, maximum runtime (`Under 90 min`, `Under 2 h`,
  `Ends by 11 pm`), or one-tap **Mood Presets**:
  *Any mood*, *Quick watch*, *Unwatched*, *80s*, *90s*, *Top rated*, *Date night*, and *Late-night*.
- **Double Feature**: spins for two paired films (matched by same director, or shared genre &
  decade), explains why they pair, plays an optional bumper and *"Let's All Go to the Lobby"* (1957)
  intermission countdown, and lets you **Carry on** if you pause the evening mid-way.

### Simulated 24/7 Live Broadcast Channels
- **Live broadcast guide**: every genre becomes an always-on 24/7 channel with a deterministic daily
  schedule synced to wall-clock time across all your Admit One devices.
- **ON AIR & Up Next**: 16:9 broadcast cards display what is airing right now, live progress,
  remaining time, and what comes next — click to tune directly into the live timestamp or resume
  with **Carry on watching**.

### 14 Cinema Themes (+ Custom)
- **14 built-in themes**: **Ember**, **Velvet**, **Drive-In**, **Matinee**, **Noir**, **Arcade**,
  **Forest**, **Rental Night**, **Cyberpunk**, **Midnight Gold**, **VHS Sunset**, **Sci-Fi Ice**,
  **Crimson Cinema**, and **Emerald Lounge**.
- **Custom palette builder**: pick any dark main ground color and accent swatch; contrast shades are
  computed automatically. Your theme syncs with your Jellyfin account across desktop, phone, and TV.

### Collector's Ticket Stubs
- Every film you watch generates a commemorative vintage **Admit One** ticket stub (User menu →
  **Stubs**) with genre-tinted paper stock, mini poster, barcode, rubber ink stamps, watch date,
  runtime, and sequential serial number from your first watched film — topped with yearly trophy
  stats (films watched, hours, top genre, and longest streak).

---

## Quick-Start Setup

### 1. Plug-and-Play Jellyfin Sign-In
1. Launch **Admit One**. It automatically scans your local network (Jellyfin UDP discovery on port
   `7359`) and lists discovered servers.
2. Select your server — or type its address/hostname manually (for example
   `http://jellyfin.local:8096` or `https://media.example.org`; `https://` is tried first when no
   scheme is given).
3. Sign in with your Jellyfin username and password, or select **Use a code** to approve passwordless
   **Quick Connect** from an already signed-in device.

### 2. Optional Seerr / Jellyseerr Auto-Connect
1. Open the **Explore** tab (or **User menu → Settings → Integrations → Seerr / Jellyseerr**).
2. Admit One automatically derives the Seerr URL from your Jellyfin server (`http://jellyfin.local:5055`
   for LAN servers, or `:8443` for HTTPS) and probes `/api/v1/status` live. Adjust the URL if yours
   lives elsewhere.
3. Paste your Seerr / Jellyseerr API key (*Seerr → Settings → General → API Key*) and click
   **Test & Save**. The connection is validated immediately and synced to your Jellyfin profile.

---

## Installing

Prebuilt release packages for **Linux (`tar.gz`)**, **Windows (`zip`)**, **macOS (`zip`)**, and
**Android (`apk`)** are published on the [Releases](https://github.com/SpaceLemonade/admit-one-desktop/releases)
page alongside `SHA256SUMS.txt`.

### Build from Source

#### Prerequisites
- **Flutter SDK** `3.47+` (Dart `^3.13.5`)
- **Linux desktop**: `clang`, `cmake`, `ninja`, `pkg-config`, GTK 3, `libepoxy`, and `libmpv` dev
  headers (`mpv` at runtime; optional `yt-dlp` for online trailers):
  - Arch Linux: `sudo pacman -S mpv gtk3 libepoxy clang cmake ninja pkgconf`
  - Debian / Ubuntu: `sudo apt install libmpv-dev mpv libgtk-3-dev libepoxy-dev clang cmake ninja-build pkg-config liblzma-dev`
- **Android**: Android SDK (`ANDROID_HOME`) and Java 21 (pinned in `mise.toml`).

#### Clone & Test
```sh
git clone https://github.com/SpaceLemonade/admit-one-desktop.git
cd admit-one-desktop
flutter pub get
flutter test --no-pub
```

#### Build & Install on Linux Desktop
```sh
# Build release bundle and install for the current user (~/.local/share/admit-one + launcher icon)
tool/install.sh --build

# Or build manually (keep --no-tree-shake-icons so all Material icons render properly)
flutter build linux --release --no-tree-shake-icons
```
To uninstall a user install later: `tool/install.sh --remove`.

#### Build & Install on Android
Enable USB debugging on your phone, connect via USB, and run:
```sh
# Build split-ABI release APKs and install arm64-v8a over ADB
tool/install-phone.sh --build

# Or build a universal APK manually
flutter build apk --release --no-tree-shake-icons
```
> For public distribution builds, copy `android/key.properties.example` to `android/key.properties`
> and sign with a release keystore.

#### Build on Windows / macOS
Platform runner folders for Windows and macOS can be scaffolded on demand and built directly:
```sh
# Windows
flutter create --platforms=windows --org com.spacelemonade --project-name admit_one .
flutter build windows --release --no-tree-shake-icons

# macOS
flutter create --platforms=macos --org com.spacelemonade --project-name admit_one .
flutter build macos --release --no-tree-shake-icons
```

---

## Keyboard & Touch Controls

| Context | Input | Action |
|---|---|---|
| Global (Desktop) | `Arrows` / `Enter` / `Esc` | Navigate / open / go back |
| Global (Desktop) | `F` or `F11` | Toggle fullscreen |
| Trackpad | Two-finger swipe | Step between top-bar tabs or go back |
| Player (Desktop) | `Space` or `Enter` | Play / pause |
| Player (Desktop) | `←` / `→` | Seek −10s / +10s |
| Player (Desktop) | `↑` / `↓` | Seek +60s / −60s |
| Player (Desktop) | `A` / `S` / `V` / `C` / `T` / `P` | Audio, subtitles, quality, chapters, sleep timer, Play on… |
| Player (Desktop) | `[` / `]` / `N` / `I` / `Q` | Audio sync ±10 ms, next episode, playback stats, exit |
| Player (Phone) | Double-tap left / right | Seek −10s / +10s |

---

## Optional Jellyfin Server Extras

- **Intros / Bumpers**: create a Jellyfin library named `Intros` (hidden from Home) to play random
  pre-roll clips before films started from the beginning.
- **Curated Genres**: create a collections library named `Genres` to drive custom genre rows,
  Channels, and Roulette genre filters with your own artwork.
- **Intro & Credit Skip**: works automatically with Jellyfin media segment markers.
- **Quick Connect**: enable Quick Connect in the Jellyfin dashboard for code-based sign-in.

---

## Privacy, Security & License

- Admit One talks only to **your** Jellyfin server (plus your optional Seerr/Jellyseerr server, and
  YouTube only when streaming an online trailer). No telemetry, no analytics, no third-party
  tracking.
- Passwords are never stored locally; access tokens are kept in private per-user storage
  (`~/.config/admit-one/session.json` on Linux, private app storage on Android).
- See [SECURITY.md](SECURITY.md) for details and vulnerability reporting, and [CHANGELOG.md](CHANGELOG.md)
  for release notes.
- Licensed under the **GNU General Public License v3.0** ([LICENSE](LICENSE)).

### Third-Party Credits
- [Flutter](https://flutter.dev) (BSD License)
- [media_kit](https://github.com/media-kit/media-kit) (MIT), [mpv](https://mpv.io), and [FFmpeg](https://ffmpeg.org) (LGPL/GPL)
- [Bebas Neue](https://github.com/dharmatype/Bebas-Neue) and [Hanken Grotesk](https://github.com/marcologous/hanken-grotesk) fonts ([SIL OFL 1.1](assets/fonts/OFL.txt))
- Mozilla CA certificate bundle for Android HTTPS playback (`assets/certs`, MPL 2.0)
- *"Let's All Go to the Lobby"* (1957), public-domain intermission short
