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
  itself; cast only to
  devices you trust. Cast devices identify themselves with a device certificate that never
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
