# Admit One

A cinema-style app for watching your [Jellyfin](https://jellyfin.org) library on a **Linux desktop**
and on **Android phones**. Browse films and shows, spin the Roulette for something to watch, run a
double feature with an intermission, keep a ticket stub for every film you see, and play it all
through [mpv](https://mpv.io), straight from the original file.

It has a sibling for televisions, [Admit One TV](https://github.com/SpaceLemonade/admit-one-tv),
with the same look and the same features. All of them can hand a film to one another with **Play on…**.

> Admit One is an independent project. It is not affiliated with or endorsed by the Jellyfin
> project; it talks to a Jellyfin server you already run, through the server's public API.

| | Linux desktop | Android phone |
|---|---|---|
| Layout | Fixed top bar, keyboard-first, mouse and trackpad too | Tabs along the bottom, one column, touch |
| Player | Window or fullscreen | Turns sideways, picture in picture |
| Build from | `tool/install.sh --build` | `tool/install-phone.sh --build` |

---

## Contents

- [Features](#features)
- [What you need](#what-you-need)
- [Installing](#installing)
- [First start](#first-start)
- [Using it](#using-it)
- [Settings](#settings)
- [Optional extras on the server](#optional-extras-on-the-server)
- [Where things are kept](#where-things-are-kept)
- [Privacy and security](#privacy-and-security)
- [Troubleshooting](#troubleshooting)
- [Development](#development)
- [Credits and licences](#credits-and-licences)

---

## Features

### Themes
- **Eight built-in themes**, each a dark main colour and an accent: Ember (olive and orange, the
  original), Velvet, Drive-In, Matinee, Noir, Arcade, Forest and Rental Night. Or **Custom**: pick
  a main colour and an accent from swatches. Every other shade is worked out from those two, and
  the main colour stays dark, so text and posters always read well.
- The theme belongs to your account: choose it on the laptop and the phone and TV apps follow.

### Browsing
- **Home**: a featured banner, then Continue watching, Next up, My List (your favourites), a
  Recently added row for each film and show library, and a row for each genre.
- **Libraries** as poster grids (Movies, Shows, home videos and mixed folders), loaded a page at a
  time.
- **Collections**: films of the same series (Die Hard, Harry Potter…) gathered automatically from
  the film catalogue ids the server already has. Nothing needs setting up.
- **Search** with results while you type, grouped into Movies, Shows, Episodes, Genres and People.
- **Title pages** with artwork, details, Play or Resume, Start over, Trailer, watched and favourite
  buttons, seasons and episodes for shows, and "More like this". People get a page of what they
  appear in.
- **My List**: the heart on a title page adds it to a home row that updates straight away.
- **Hide watched in home rows**, for a home page of things you haven't seen yet.
- The library's lists and artwork are kept on disk, so the app opens at once and refreshes quietly
  in the background.

### Roulette, Double feature and Channels
- **Roulette**: a slot-machine reel that lands on a random film. Narrow it with a genre and a
  length: under 90 minutes, under 2 hours, or "over by 11 pm" if started now.
- **Double feature**: the reel spins twice, for a film and then a second one that goes with it (by
  the same director; else sharing a genre and made within ten years; else sharing a genre). It
  says why they pair and how long the evening runs. Playing it runs the bumper, the first film,
  "Let's All Go to the Lobby" (1957), a ten-minute intermission (Start now, or End the evening),
  the bumper and the second film. **Swap second** keeps the first film and spins for another
  partner.
- **Channels**: one per genre. Pick one and its films and shows play one after another without
  stopping, unwatched first, with the bumper before each film; a show plays one to three episodes
  in order from where you are in it. "Carry on watching" picks it up again later.

### Stubs
- Every film you have watched as a cream Admit One ticket, with the date, the running time and a
  serial number counted from your first film. Above them, the year so far: films, hours, top genre
  and your longest run of days in a row with a film. (User menu → Stubs.)

### Playback
- Plays through **mpv**, straight from the original file whenever possible. When the connection
  is slow, choose a streaming quality (1080p down to 360p) and the server converts the video; the
  player says so while it starts.
- Audio and subtitle tracks, chapters, audio delay in 10 ms steps, and the next episode.
- **Skip intro / Skip credits** when the server has marked them: do nothing, offer a button, or
  skip without asking.
- **Sleep timer**: the end of this film or episode, or 15, 30, 60 or 90 minutes. The sound fades
  over ten seconds, playback pauses and your place is kept. A timed one carries on into the next
  episode.
- **Theatre bumper**: an optional short clip before a film, picked at random from a server library
  named "Intros".
- **Trailers**: on the desktop streamed from YouTube when `yt-dlp` is installed, otherwise from
  trailer files on the server. On a phone, a YouTube trailer opens in the YouTube app.

### On a phone
- Tabs along the bottom (Home, Collections, each library, Search, Roulette), a slim header with the
  cast button and your account, and the back gesture going back a page.
- The player turns the phone sideways, fills the screen and keeps it awake. Tap to show or hide
  the controls; double-tap the left or right side to go back or forward 10 seconds (more taps add
  more).
- **Picture in picture**: going home while a film plays shrinks it into a small window over other
  apps, with play/pause and 10-second buttons. Tap it to come back; drag it away to stop.
- Leaving the app with picture in picture switched off pauses the film.

### Other devices
- **Play on…** hands what is playing to another of your devices running Admit One or a Jellyfin
  app, at the same point, and stops it here. It works the other way too: while signed in, the app
  is listed to your other devices as "Admit One (<the computer's name>)" or "Admit One (Phone)"
  and plays what they send it.
- **Cast** to a Chromecast or a TV with Chromecast built in, with a remote-control screen, text
  subtitles and automatic next episode. (Not yet while casting: choosing the audio track, and
  picture-based subtitles such as PGS. Some off-brand TVs only play files they can take as they
  are.)

### Accounts
- Finds Jellyfin servers on your local network, remembers the last one, and takes a typed address
  (a host name or IP is enough).
- **Quick Connect** both ways: sign in here by approving a code on a device that's already signed
  in, or sign another device in from here (user menu → Sign in another device).
- Change your password from Settings.
- Audio language, subtitles on or off, subtitle language and next-episode autoplay belong to your
  Jellyfin account, so every device signed in to it follows the same choice.

---

## What you need

- A **Jellyfin server**, version 10.9 or later, reachable from the device.
- **Linux desktop**
  - To run: `mpv` (the app plays through libmpv) and GTK 3. Optional: `yt-dlp`, for online
    trailers.
  - To build: Flutter 3.47 or later with Linux desktop support, plus clang, cmake, ninja,
    pkg-config and the GTK 3 and libmpv development files. For example:
    - Arch: `sudo pacman -S mpv gtk3 clang cmake ninja pkgconf`
    - Debian/Ubuntu: `sudo apt install libmpv-dev libgtk-3-dev clang cmake ninja-build pkg-config`
- **Android phone**
  - Android 7 or later. Builds are made for 64-bit ARM (nearly every phone since about 2017), with
    32-bit ARM and x86-64 builds alongside.
  - To build: Flutter as above, the Android SDK (`ANDROID_HOME`, default `~/Android/Sdk`) and
    Java 21 (`mise.toml` pins it, if you use [mise](https://mise.jdx.dev)).

---

## Installing

Ready-made builds will be attached to this repository's
[Releases](https://github.com/SpaceLemonade/admit-one-desktop/releases) with checksums. Until then,
build from source:

```sh
git clone https://github.com/SpaceLemonade/admit-one-desktop.git
cd admit-one-desktop
flutter pub get
```

### Linux desktop

```sh
tool/install.sh --build     # build the release, then install it for the current user
tool/install.sh             # install the build already in build/
tool/install.sh --remove    # take it out again
```

No root is needed. The script copies the app to `~/.local/share/admit-one`, links
`~/.local/bin/admit-one` (so `admit-one` works in a terminal) and adds Admit One to the
application launcher with its icon.

To build by hand: `flutter build linux --release --no-tree-shake-icons`. The result is
`build/linux/x64/release/bundle/admit-one`. Keep `--no-tree-shake-icons`: without it some icons
are drawn wrong or missing.

### Android phone

Switch on USB debugging on the phone (Settings → About phone → tap *Build number* seven times, then
Settings → System → Developer options → USB debugging), plug it in, then:

```sh
tool/install-phone.sh --build   # build the release APKs and install the 64-bit ARM one over USB
tool/install-phone.sh           # install the APK already built
```

Reinstalling keeps your sign-in, and the script refuses to install while the app is playing
something. With more than one device attached, choose one with `ANDROID_SERIAL=<serial>`.

`flutter build apk --release --split-per-abi` makes one APK per processor type in
`build/app/outputs/flutter-apk/` (about 40 MB each, as each carries its own copy of mpv).

**Signing.** Without a key, release builds are signed with your machine's debug key, which is
fine for your own phone. Builds for other people must be signed with a proper release key: copy
`android/key.properties.example` to `android/key.properties` and follow the notes in it. Keep the
key and its passwords safe and backed up; an app can only be updated with the key it was first
signed with.

---

## First start

1. The app looks for Jellyfin servers on your network and lists them, each with its address. Pick
   yours, or type its address (`192.168.0.10` or `jellyfin.local` is enough; `https://` is tried
   first).
2. Sign in with your Jellyfin user and password, or choose **Use a code** and approve the code on a
   device that's already signed in (the server must have Quick Connect switched on).

That's it. Your password is never stored; the app keeps the access token the server gives it.
Signing out, or Switch user, deletes it and ends the session on the server. The server's address
is remembered for next time.

---

## Using it

### Keyboard (desktop)

Everything works from the keyboard, and with a mouse.

| Where | Key | Does |
|---|---|---|
| Anywhere | Arrows / Enter | Move / open |
| | Esc | Back (or close an open menu) |
| | F or F11 | Fullscreen |
| Player | Space or Enter | Play / pause |
| | ← / → | Back / forward 10 seconds |
| | ↑ / ↓ | Forward / back 60 seconds |
| | A / S / V / C | Audio, subtitles, quality, chapters menus |
| | T | Sleep timer |
| | P | Play on another device |
| | [ / ] | Sound earlier / later by 10 ms |
| | N | Next episode |
| | I | Playback details (codec, decoder, dropped frames) |
| | Esc or Q | Leave the player |
| Bumper | Any key | Skip it |

**Trackpad:** a two-finger swipe steps between the top bar's pages, and goes back from a title or
genre page. In the player a sideways swipe scrubs: five seconds for every 40 pixels of travel.

### Touch (phone)

- Tap a poster to open it, the back gesture to go back; from another tab it returns to Home.
- In the player: tap to show or hide the controls, double-tap either side to skip 10 seconds, drag
  the bar to seek. The small-window button (top right) starts picture in picture.

---

## Settings

User menu → Settings.

| Setting | What it does | Kept |
|---|---|---|
| Audio delay | Plays the sound earlier or later than the picture, in 10 ms steps | This device |
| Audio language | The track chosen when a film has more than one | Your account |
| Show subtitles | Start every film and episode with subtitles on | Your account |
| Subtitle language | The subtitles chosen when they're on | Your account |
| Streaming quality | Original, or a smaller size the server converts to | This device |
| Play the next episode | Start the next episode by itself | Your account |
| Intros / End credits | Do nothing, show a Skip button, or skip without asking | This device |
| Bumper before films | Play a short theatre clip before a film started from the beginning | This device |
| Picture in picture *(phone)* | Keep playing in a small window when you leave the app | This device |
| Stream trailers online *(desktop)* | Use YouTube trailers through `yt-dlp` | This device |
| Start fullscreen *(desktop)* | Open the window filling the screen | This device |
| Theme | The colours of every page: a built-in theme, or Custom (a main colour and an accent) | Your account |
| Hide watched in home rows | Leave watched titles out of My List and the genre rows | This device |
| Password | Change your account's password (the current one is needed) | Your account |
| Reset settings | Put everything back as it started | — |

"Your account" settings are stored on the Jellyfin server, so the TV app and Jellyfin's own apps
follow the same choices.

---

## Optional extras on the server

None of these are required; each makes something nicer when it's there.

- **Bumpers**: a library named **Intros** (hide it from the home screen in Jellyfin) holding short
  clips. One is played at random before a film that starts from the beginning. Use files the
  device can play as they are (H.264/AAC MP4 is safest) so nothing needs converting.
- **Curated genres**: a collections library named **Genres**, holding your own genre collections
  with their own posters. The home rows, Channels and Roulette's genre filter then use those
  instead of Jellyfin's built-in genres.
- **Collection posters**: the server's owner can choose posters for the automatic film
  collections, for every device. Put the pictures beside the server's web pages in
  `/web/admit-one/collection-art/` (inside Jellyfin's web folder) with an `index.json`:
  `{"posters": {"8945": {"file": "8945.jpg", "v": "1"}}}`, keyed by the series' TMDb id; change
  `v` when a picture changes. On the desktop, a file named after the TMDb id (`8945.jpg`) in
  `~/.config/admit-one/collection-art/` replaces both.
- **Intro and credit markers**: Skip intro / Skip credits appear when the server marks those parts
  (Jellyfin's media segments, for example from an intro-detection plugin).
- **Quick Connect**: switch it on in the server's dashboard to sign in with a code.

---

## Where things are kept

| | Linux | Android |
|---|---|---|
| Sign-in (access token) | `~/.config/admit-one/session.json` (readable only by you) | App's private storage |
| Preferences | `~/.config/admit-one/settings.json` | App's private storage |
| Cached lists and artwork | `~/.cache/admit-one/` (up to about 600 MB, oldest artwork pruned) | App's cache |

Deleting the cache is always safe. On Android the app's files are left out of cloud backups and
transfers to a new phone, because they hold your sign-in: sign in again on a new phone.

---

## Privacy and security

- The app talks to your Jellyfin server and nothing else, except YouTube when you play an online
  trailer. No analytics, no tracking, nothing sent to the makers of the app.
- Every `https://` connection, video included, refuses an invalid certificate.
- Your password is never stored. Your access token stays in private storage, and signing out
  ends the session on the server.
- Over the internet, use `https://`. Plain `http://` is fine inside your own home network; the
  sign-in screen warns you if you're about to use it elsewhere.
- Casting gives the TV the stream's address, which contains your access token: cast only to
  devices you trust.

The details, and how to report a security problem privately, are in [SECURITY.md](SECURITY.md).

---

## Troubleshooting

- **No server is found.** The phone or computer must be on the same network as the server. Type
  the address instead (`http://<server-ip>:8096`). Discovery uses UDP port 7359, which some
  routers or firewalls block.
- **"The server couldn't convert this title".** A smaller streaming quality, or a picture-based
  subtitle track, makes the server convert the video, which a small server (a Raspberry Pi, say)
  may not manage. Choose **Original** quality, and a text subtitle track or none.
- **https with a self-signed certificate is refused.** Add its authority to the system's trusted
  certificates on the desktop. On Android, the video player checks against the public authorities
  that ship with the app, so use a certificate from a public authority (Let's Encrypt is free) or
  plain `http://` on your home network.
- **No trailer.** On the desktop, online trailers need `yt-dlp` installed and the setting on.
  Otherwise only trailer files stored on the server are offered.
- **Icons look wrong on the desktop.** Rebuild with `--no-tree-shake-icons`.
- **A cast TV says it can't play something.** Some TVs refuse converted streams; files they can take
  as they are (H.264/AAC MP4) work.

---

## Development

```sh
flutter test                 # everything that needs no server (about 200 tests)
flutter analyze
ADMITONE_TEST_SERVER=http://jellyfin.local:8096 ADMITONE_TEST_TOKEN=... flutter test test/api/live_test.dart
```

The live tests only read from the server. The one that changes watch state is tagged `writes`
and skipped unless asked for (`dart test --run-skipped -t writes`).

### Layout

| Path | What's there |
|---|---|
| `lib/api` | A small Jellyfin client in plain Dart: requests, models, sign-in, server discovery |
| `lib/app` | App logic: settings and their sync, playback, Roulette, Double feature programmes, Channels, collections, Stubs, the disk cache, remote control, the phone/desktop switch (`form_factor.dart`) |
| `lib/screens` | The pages: home, libraries, title, search, Roulette, Stubs, settings, sign-in |
| `lib/widgets` | Shared pieces: top bar and phone tab bar, poster rows and cards, buttons, menus |
| `lib/player` | The mpv player, sleep timer and picture in picture |
| `lib/cast` | Chromecast discovery, the Cast protocol and the remote screen |
| `lib/theme` | The "Ember" look: the themes' colours (`palette.dart`), fonts, page transitions |
| `android/` | The Android app: manifest, `MainActivity.kt` (keep screen on, picture in picture), icons |
| `linux/` | The Linux runner |
| `assets/` | Logo, fonts and their licence, the Lobby clip, the certificate authorities used on Android |
| `tool/` | `install.sh` (desktop) and `install-phone.sh` (Android) |
| `test/` | Unit, widget and live tests |

### Handy switches (development only)

| Variable | Effect |
|---|---|
| `ADMITONE_SESSION_FILE=<path>` | Start signed in with that session file (keep it outside the repository) |
| `ADMITONE_PHONE=1` | Show the phone layout in a desktop window |
| `ADMITONE_START=movies\|shows\|collections\|search\|roulette\|stubs` | Open that page at start |
| `ADMITONE_OPEN=<item id>` (+ `ADMITONE_PLAY=1`) | Open (and play) a title at start |
| `ADMITONE_STATS=1` | Show playback details in the player from the start |
| `ADMITONE_FRAMES=1` | Print frames slower than one refresh |
| `ADMITONE_PREVIEW_DIR=<folder>` | Widget tests save pictures of the pages there |
| `ADMITONE_BUILTIN_GENRES=1` | Ignore a curated Genres library |

### Changes

What changed for people using the app is in [CHANGELOG.md](CHANGELOG.md).

---

## Credits and licences

Admit One is free software under the **GNU General Public License, version 3 or (at your option)
any later version**. See [LICENSE](LICENSE).

It is built with and includes:

- [Flutter](https://flutter.dev) (BSD licence).
- [media_kit](https://github.com/media-kit/media-kit) (MIT licence), which plays through
  [mpv](https://mpv.io) and [FFmpeg](https://ffmpeg.org) (LGPL/GPL).
- The [Bebas Neue](https://github.com/dharmatype/Bebas-Neue) and
  [Hanken Grotesk](https://github.com/marcologous/hanken-grotesk) fonts, under the SIL Open Font
  License 1.1 ([assets/fonts/OFL.txt](assets/fonts/OFL.txt)).
- Mozilla's list of certificate authorities, used for https video on Android (MPL 2.0;
  [assets/certs](assets/certs)).
- "Let's All Go to the Lobby" (1957), a public-domain snack-bar cartoon, for the double-feature
  intermission.

The Jellyfin name is used only to say which server the app works with; the Jellyfin project has no
connection with this app. Film and show details and artwork come from your own server.
