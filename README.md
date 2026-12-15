# 🎟️ Admit One

**Turn your Jellyfin server into your own private cinema.**

![Admit One — Cinema Home in Emerald Lounge](docs/screenshots/emerald-home.jpg)

Most media apps feel like spreadsheets with movie posters. **Admit One** is built for movie night: an animated theater marquee when you walk in, a slot-machine **Spin Roulette** when you can't decide what to watch, simulated **24/7 Live Genre Channels** you can flip through mid-movie, **Double Features** with a classic 1957 *"Let's All Go to the Lobby"* intermission, **1-click 1080p/4K requests** via Seerr/Jellyseerr, and vintage **Collector's Ticket Stubs** for every film you finish.

Built from scratch in **Flutter** and powered by **[mpv](https://mpv.io)** for crisp, direct-play streaming on **Linux, Windows, macOS, and Android** — synced seamlessly with [**Admit One TV**](https://github.com/SpaceLemonade/admit-one-tv) on your living room screen.

> **100% free & open source (GPL-3.0).** Admit One is an independent client that connects directly to the [Jellyfin](https://jellyfin.org) server you already host — no accounts, no cloud middlemen, no telemetry.

---

## 📸 Screenshots *(Emerald Lounge)*

| **Explore & Media Drive Gauge** | **Spin Roulette & Mood Presets** |
| :---: | :---: |
| ![Explore with Seerr discovery and live media drive gauge](docs/screenshots/emerald-explore.jpg) | ![Spin Roulette with Mood Presets and ClearLogo hero card](docs/screenshots/emerald-roulette.jpg) |
| **24/7 Live Genre Channels** | **4K HDR10 Detail & Stream Quality Badge** |
| ![24/7 Live Genre Channels guide](docs/screenshots/emerald-channels.jpg) | ![Movie detail page with 4K HDR10 HEVC stream quality badge](docs/screenshots/emerald-detail.jpg) |
| **Collector's Ticket Stubs Wall** | **Cinema Home & Continue Watching** |
| ![Collector's Ticket Stubs Wall with stats badges](docs/screenshots/emerald-stubs.jpg) | ![Admit One Home screen](docs/screenshots/emerald-home.jpg) |

### 🎨 Theme Showcase

Switch between **14 built-in cinema themes** (or craft your own custom palette), synced automatically across your devices:

| **Emerald Lounge** | **Ember** |
| :---: | :---: |
| ![Emerald Lounge theme](docs/screenshots/theme-emerald.jpg) | ![Ember theme](docs/screenshots/theme-ember.jpg) |
| **Sci-Fi Ice** | **Noir** |
| ![Sci-Fi Ice theme](docs/screenshots/theme-scifi.jpg) | ![Noir theme](docs/screenshots/theme-noir.jpg) |

---

## ✨ What Makes Movie Night Better

### 🎬 Home Theater Experience
- **Animated Marquee & Hero Showcase**: lights up with a cinema marquee intro, rotating ClearLogo backdrops, and a quick-launch **Cinema Hub** (*Spin Roulette*, *Double Feature*, *Genre Channels*, *Ticket Stubs*).
- **Live Stream Quality Badge**: frosted-glass quality pills on detail pages and the player OSD (`4K HDR10 · HEVC · Direct Play` with a green dot, or amber when transcoding) so you always know what's playing.
- **Live Audio Sync & mpv Playback**: smooth hardware-accelerated playback with live `-1000 ms` to `+1000 ms` audio delay adjustment, subtitle styling, intro/credits skip, and **Play on…** / Chromecast handoff.
- **Desktop & Phone Native**: keyboard-first navigation on desktop (`Arrows`, `Enter`, `Esc`, `F`/`F11`) and a clean mobile layout on Android with landscape playback and **Picture in Picture**.

### 🎰 Spin Roulette & Double Feature
- **Beat decision fatigue**: filter by genre, runtime (*Under 90 min*, *Under 2 h*, *Ends by 11 pm*), or one-tap **Mood Presets** (*Quick watch*, *Unwatched*, *80s*, *90s*, *Top rated*, *Date night*, *Late-night*) and spin the poster reel.
- **Double Feature night**: pairs two complementary films by director or genre/decade, tells you why they belong together, and rolls a classic lobby intermission between reels.

### 📺 Simulated 24/7 Live Broadcast Channels
- Every genre in your library becomes an always-on cable channel synced to wall-clock time across all your devices — see what's **ON AIR** with time remaining and **Up Next**, and jump straight into the middle of a movie with zero server transcoding overhead.

### 🔍 Explore & 1-Click Seerr / Jellyseerr Requests
- Browse Popular Movies, Popular TV Shows, Trending, genre shelves, Coming Soon, and Recent Requests right inside Admit One — complete with a live **Media Drive Storage Gauge** so you always see how much space is left before requesting.
- Click any title to request in **1080p** or **4K** (auto-detected from your Seerr/Radarr profiles) or pick specific TV seasons.

### 🎨 14 Cinema Themes (+ Custom Palette)
- Switch instantly between **Ember**, **Velvet**, **Drive-In**, **Matinee**, **Noir**, **Arcade**, **Forest**, **Rental Night**, **Cyberpunk**, **Midnight Gold**, **VHS Sunset**, **Sci-Fi Ice**, **Crimson Cinema**, and **Emerald Lounge** — or craft your own custom palette, synced automatically across your devices.

### 🎫 Collector's Ticket Stubs
- Every movie you finish prints a vintage **Admit One** ticket stub with genre-tinted paper, mini poster, barcode, watch date, and sequential serial number — plus yearly stats for movies watched, hours, top genre, and longest streak.

---

## 🚀 Link Your Jellyfin in 60 Seconds

### 1. Connect to Jellyfin
1. Launch **Admit One** — it automatically scans your local network (Jellyfin UDP discovery on port `7359`) and lists your server.
2. Pick your server (or type its address like `http://jellyfin.local:8096` or `https://media.example.org`).
3. Sign in with your Jellyfin username & password, or tap **Use a code** for passwordless **Quick Connect**. Your entire library, Continue Watching, and preferences load immediately.

### 2. Link Seerr / Jellyseerr (Optional)
1. Open the **Explore** tab (or **User menu → Settings → Integrations → Seerr / Jellyseerr**).
2. Admit One automatically probes `:5055` (LAN) or `:8443` (HTTPS) on your Jellyfin host — or type any custom Seerr URL.
3. Paste your Seerr API key (*Seerr → Settings → General → API Key*) and click **Test & Save**. It validates live and syncs straight to your Jellyfin profile so your TV and desktop both pick it up automatically. Don't run Seerr? Toggle Explore off cleanly in Settings.

---

## Installing

### 🤖 Option 1: Set Up with an AI Coding Agent (Easiest)

Using an AI coding agent (**Google Antigravity**, **Claude Code**, **Codex**, **OpenCode**, or **Cursor**)? Paste this prompt and let your agent install and configure Admit One for your machine automatically:

```text
Set up Admit One from https://github.com/SpaceLemonade/admit-one-desktop.
Detect my operating system (Linux, Windows, macOS, or Android/Android TV), download the
latest release from GitHub Releases (or build from source with Flutter if needed), make
sure mpv and runtime dependencies are installed, install the app launcher entry, and
launch Admit One so I can sign into my Jellyfin server.
```

### Prebuilt Releases

Prebuilt release packages for **Linux (`tar.gz`)**, **Windows (`zip`)**, **macOS (`zip`)**, and
**Android (`apk`)** are published on the [Releases](https://github.com/SpaceLemonade/admit-one-desktop/releases)
page alongside `SHA256SUMS.txt`.

### Quick Install Guides

- **Linux / Windows / macOS:** Download the archive for your OS from [Releases](https://github.com/SpaceLemonade/admit-one-desktop/releases), extract it, and run `admit-one` (on Linux, make sure `mpv` is installed from your distro's package manager).
- **Android Phone:** Download `admit-one-android.apk` from [Releases](https://github.com/SpaceLemonade/admit-one-desktop/releases), tap it, and allow *"Install unknown apps"* for your browser when prompted.
- **Android TV / Google TV / Fire TV (Sideloading):**
  1. On your TV, go to **Settings → System → About** and click **Android TV OS build** 7 times to unlock **Developer Options**.
  2. Install the free **Downloader** app (by AFTVnews) from the Play Store / Amazon Appstore, then allow **Settings → Apps → Security & restrictions → Unknown sources** for **Downloader**.
  3. Open **Downloader**, enter the direct `admit-one-android.apk` URL from our [Releases](https://github.com/SpaceLemonade/admit-one-desktop/releases) page, and click **Install** — or push from your computer over Wi-Fi with `adb connect <TV_IP>:5555 && adb install admit-one-android.apk`.
- **Samsung Tizen & LG webOS Smart TVs:** See [**Admit One TV**](https://github.com/SpaceLemonade/admit-one-tv) for the dedicated remote-first TV web app with step-by-step Samsung Developer Mode, TizenBrew, and LG webOS install guides.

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
