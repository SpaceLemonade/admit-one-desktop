# Security

## Reporting a problem

Please report security problems privately, not in a public issue: use **Report a vulnerability**
under this repository's Security tab (GitHub's private reporting). Say what you found, how to
reproduce it and which version you used. You will get an answer within a week, and credit in the
release notes if you would like it.

Problems in the Jellyfin server itself are best reported to the Jellyfin project.

## What the app holds and where it sends things

- **Sign-in.** The app never stores your password. It keeps the access token your server issues in
  `~/.config/admit-one/session.json`, in a folder and file readable only by your user. Signing
  out deletes it and ends the session on the server.
- **Account settings and password.** Audio and subtitle language, subtitles on or off and
  next-episode autoplay are stored in your account on your server, so other devices follow them.
  Changing your password sends the current and the new one to your server and nowhere else;
  neither is kept by the app.
- **Other devices.** While you are signed in, the app keeps a live connection to your server so
  your other devices can send it something to play ("Play on…"), and pause or stop it. Only
  devices signed in to the same account (or the server's administrators) can do that. The
  connection is signed with your token in a header, not in its address.
- **Quick Connect.** Signing in with a code means the server hands this computer a session once
  a signed-in device approves the code; no password is typed here. Approving a code from this
  app signs whatever device is showing it in to your account, so only approve a code you can see
  on a device of your own.
- **Network.** The app talks to the Jellyfin server you choose, and to nothing else, with one
  exception: playing an online trailer fetches it from YouTube through `yt-dlp`, if you have that
  installed and the setting is on. There is no analytics or tracking, and nothing is sent to the
  makers of this app.
- **Finding servers.** On the sign-in screen the app asks devices on your local network whether
  they are a Jellyfin server (one small UDP packet each, private address ranges only). It always
  shows a found server's address beside its name; check it is the one you expect.
- **Casting.** Looking for Chromecast devices sends a query on your local network (mDNS, for
  `_googlecast._tcp`). When you cast, the device is given the address of the stream on your
  server (and of any subtitles), which contains your access token, so that it can fetch them
  itself; cast only to devices you trust. Cast devices identify themselves with a device certificate that never
  matches their address, so, like every Cast sender, the app accepts that connection without
  checking the certificate. It stays on your local network.
- **On disk.** Library lists and artwork are cached in `~/.cache/admit-one` so the app opens
  quickly. The folder is readable only by your user, and the saved lists are removed when you sign
  out or sign in as someone else. Deleting that folder is always safe. Preferences are in
  `~/.config/admit-one/settings.json`.
- **Logs.** Stream and subtitle addresses contain your access token. The app does not print them;
  code that needs to log an address must pass it through `redactSecrets()` in `lib/api`.

## Using it safely

- Over the internet, connect to your server with `https://`. With plain `http://` your password
  and token cross the network unprotected; the sign-in screen warns you when that would happen
  outside your local network.
- Sign-in and library requests refuse an invalid https certificate. If your server uses a
  self-signed certificate, add its authority to your system's trusted certificates. (Known gap:
  the video stream itself is fetched by mpv, which does not check certificates unless told to;
  see the issue tracker.)
- Install builds from this repository's releases and check the published checksum, or build from
  source.
