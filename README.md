# Admit One (desktop)

A desktop app for watching your [Jellyfin](https://jellyfin.org) library: films, shows, genres,
search, and a "Roulette" random film picker, with playback through mpv. Built with Flutter for
Linux, keyboard-first (arrows, Enter, Esc) and equally usable with a mouse. It has a sibling for
televisions, [Admit One TV](https://github.com/SpaceLemonade/admit-one-tv).

Admit One is an independent project. It is not affiliated with or endorsed by the Jellyfin project;
it talks to a Jellyfin server you already run, through the server's public API.

It can also cast to a Chromecast or a TV with Chromecast built in on the same network, with text
subtitles and automatic next episode. Not available while casting yet: choosing the audio track,
and picture-based subtitles (PGS, DVD). Some off-brand TVs refuse converted streams and play only
files they can take as they are.

## What you need

- A Jellyfin server (10.9 or later) reachable from this computer.
- To run: `mpv` (the app plays through libmpv) and GTK 3. Optional: `yt-dlp`, for streaming
  trailers online; without it only trailer files stored on the server are offered.
- To build: Flutter 3.47 or later with Linux desktop support, plus clang, cmake, ninja, pkgconf
  and the GTK 3 development files.

## Build and install

    flutter build linux --release --no-tree-shake-icons   # result: build/linux/x64/release/bundle/admit-one
    tool/install.sh --build     # build, then install for the current user
    tool/install.sh --remove    # take it out again

`--no-tree-shake-icons` matters: with the trimmed icon font the app draws wrong or missing icons.
`tool/install.sh` needs no root. It copies the app to `~/.local/share/admit-one`, links
`~/.local/bin/admit-one`, and adds an entry to the application launcher.

### On an Android phone

The same code builds for Android phones (64-bit ARM, Android 7 or later), with a phone layout:
tabs along the bottom and a touch player that turns sideways. Building needs the Android SDK
(`ANDROID_HOME`, default `~/Android/Sdk`) and Java 21 (see `mise.toml`).

    tool/install-phone.sh --build   # build the release APK and install it on the phone plugged in over USB
    tool/install-phone.sh           # install the APK already built

USB debugging has to be on. The sign-in survives reinstalling. On the laptop, `ADMITONE_PHONE=1`
shows the phone layout in a window, for development.

## First start

The app looks for Jellyfin servers on your network and lists them; pick one, or type its address
(a host name or IP is enough). Then sign in with your Jellyfin user, or, if the server has Quick
Connect switched on, choose "Use a code" and approve the code shown on a device that is already
signed in. To sign a TV in from here, open the user menu and choose "Sign in another device". The session is kept in
`~/.config/admit-one/` (the access token in `session.json`, readable only by you; preferences in
`settings.json`). Signing out removes the session and remembers the server's address.

Most settings stay on this computer. Four belong to your Jellyfin account and are kept on the
server as well, so every device signed in to it follows them: audio language, subtitles on or off,
subtitle language, and playing the next episode by itself.

## Development

    flutter test                 # everything that needs no server
    ADMITONE_TEST_SERVER=http://server:8096 ADMITONE_TEST_TOKEN=... flutter test test/api/live_test.dart

The live tests only read from the server; the one test that changes watch state is tagged `writes`
and skipped unless asked for (`dart test --run-skipped -t writes`). To start the app already signed
in during development, point `ADMITONE_SESSION_FILE` at a session file kept outside the repository.

Layout: `lib/api` is a small pure-Dart Jellyfin client (no Flutter imports); `lib/screens` and
`lib/widgets` are the interface; `lib/player` is the mpv player; `lib/theme` holds the "Ember" look.

## Licence

Admit One is free software, released under the GNU General Public License, version 3 or (at your option) any later version. See [LICENSE](LICENSE).
It plays video through mpv (via media_kit) and talks to a Jellyfin server; it is an independent project, not affiliated with Jellyfin.
