# Changelog

What changed for people using the app, newest first. One short entry per change that a user would
notice; internal work stays in the commit history. When a version is released, rename
"Unreleased" to the version and date, tag that commit (`git tag v0.1.0`), and start a new
"Unreleased" section above it.

## Unreleased

The first version. Everything below is new.

### On a phone (Android)
- Admit One runs on Android phones. Tabs along the bottom (Home, Collections, each library,
  Search, Roulette), a slim header with the cast button and your account, and pages laid out in
  one column with phone-sized posters. The back gesture goes back a page, and from another tab
  to Home.
- The player turns the phone sideways and fills the screen, and keeps it awake. Tap to show or
  hide the controls; double-tap the left or right side to go back or forward 10 seconds (more
  taps add more). Audio, subtitles, quality, chapters, Play on… and the sleep timer are along the
  bottom. Putting the phone away pauses the film.
- Picture in picture: going home while a film plays shrinks it into a small window over other
  apps, with play/pause and 10-second buttons; tap it to come back, or drag it away to stop the
  film. The player has a button for it too, and it can be switched off in Settings.
- Trailers that are only on YouTube open in the YouTube app.
- The phone appears as "Admit One (Phone)" in other devices' Play on… lists.

### Browsing
- A genre row on the home page scrolls through the whole genre, loading more as you go, instead
  of stopping at twenty titles and a "See all" card. Its shuffled order holds as you scroll.
- The app opens on a cinema marquee whose bulbs light up and run before it fades into Home
  (skipped when the system asks for less motion). The same marquee is the logo in the top bar,
  and the app icon is a film-strip ticket.
- Home with a featured banner, Continue Watching, Next Up, and a Recently Added row for each film
  and show library.
- Movies, Shows and Genres as poster grids. Genres come from a curated "Genres" collections
  library when the server has one, otherwise from Jellyfin's own genres.
- Search with results while typing, grouped into Movies, Shows, Episodes, Genres and People.
- Title pages with artwork, details, Play or Resume, Start over, Trailer, watched and favourite
  buttons, seasons and episodes for shows, and "More like this". People have a page listing what
  they appear in.
- Roulette: a slot-machine style random film picker. Filters narrow what it spins: a genre, and
  a length (under 90 minutes, under 2 hours, or over by 11 pm if started now).
- Double feature (in Roulette): the reel spins twice, for a film and then a second one that goes
  with it: by the same director, else sharing a genre and made within ten years, else sharing a
  genre. It says why they pair and how long the evening runs. Play runs the bumper, the first
  film, a ten-minute intermission (Start now, or End the evening), the bumper and the second
  film. Swap second keeps the first film and spins for another partner.
- The intermission of a double feature opens with "Let's All Go to the Lobby" (1957), the classic
  snack-bar cartoon, before the countdown. It comes with the app.
- One fixed top bar; pages slide beneath it. Everything works from the keyboard (arrows, Enter,
  Esc) and with a mouse.
- The library's lists and artwork are kept on disk, so the app opens at once and refreshes in the
  background.

- My List: a home row of your favourite films and shows, after Next up. The heart on a title
  page adds to it, and the row updates straight away; it is hidden while you have no favourites.
- "Hide watched in home rows" (Settings, off by default) leaves watched films and finished shows
  out of My List and the genre rows. Continue watching and Next up are not affected.
- Stubs (in the user menu): every film you have watched, as a cream Admit One ticket (the TV
  app's design) with the date you watched it, its running time and a serial number counted from your
  first film. Above them, the year so far: films, hours, top genre and longest run of days in a
  row with a film.

### Playback
- Plays through mpv, straight from the original file by default.
- On-screen controls: seek bar, audio and subtitle menus, audio delay in 10 ms steps, next
  episode, fullscreen.
- Streaming quality (Original, 1080p, 720p, 480p, 360p) for slower connections: the server
  converts the video, the player says so while it starts, and reports when a conversion fails.
- Trailers stream online when yt-dlp is installed, otherwise from trailer files on the server.
- Cast to a Chromecast: pick a device from the top bar and Play goes to the TV, with a
  remote-control screen on the computer. Text subtitles can be switched from the remote, an
  episode rolls into the next one, and the TV shows the show, season and episode. (Choosing the
  audio track and picture-based subtitles are not available while casting yet.)
- Optional theatre bumper before a film, from a server library named "Intros".
- Sleep timer (T, or the moon in the player's bar): Off, the end of this film or episode, or 15,
  30, 60 or 90 minutes. When it runs out the sound fades over ten seconds, playback pauses and the
  player closes, keeping your place. A timed one carries on through the next episode; it is
  cleared when you leave the player. The cast remote has the same timer.
- Play on… (P, or the TV button in the player's bar) hands what is playing to another of your
  devices that is running Admit One or a Jellyfin app, at the same point, and stops it here. The
  other way round works too: while signed in, Admit One is listed to your other devices as
  "Admit One (Laptop)", and opens the player when one of them sends it something (pause, carry
  on, stop and seek from there are followed as well).
- Channels: one per genre. Pick one and its films and shows play one after another without
  stopping, unwatched first, with the theatre bumper before each film; a show plays one to three
  episodes in order from where you are in it. Esc leaves; coming back, "Carry on watching" picks
  the channel up where you left it.
- A computer is listed to your other devices under its own name ("Admit One (den-pc)") rather
  than as "Admit One (Laptop)", so two computers are told apart.

### Signing in and settings
- Themes (Settings → Theme): eight built-in colour themes, or a custom one made from a main colour
  and an accent. The choice is kept on the server, so the phone, laptop and TV apps all follow it.
- Names written on tiles (channels, genres) shrink to fit instead of breaking inside a word on a
  narrow phone screen.
- Finds Jellyfin servers on the local network, remembers the last one used, and accepts a typed
  address (a host name or IP is enough).
- Settings for audio delay, audio and subtitle language, subtitles on by default, streaming
  quality, the bumper, online trailers and starting fullscreen.
- Audio language, subtitles on or off, subtitle language and playing the next episode by itself
  belong to your account: they are read from the server and sent back when changed, so the TV and
  Jellyfin's other apps follow the same choice. Without the server the last known values apply.
- Change your password from Settings (the current one is required).
- Quick Connect, both ways. Sign in here without typing a password: choose "Use a code" and
  approve the code on a device that is already signed in. And sign another device in from here:
  "Sign in another device" in the user menu takes the code a TV, phone or browser is showing.
- User menu with Settings, Switch user and Sign out.

### Security
- Video streams from an `https://` server now refuse an invalid certificate, like the rest of the
  app (mpv doesn't check unless told to). Android carries Mozilla's list of certificate
  authorities for this.
- Android: the sign-in is left out of cloud backups and transfers to a new phone.
- Switch user now also ends the session on the server, as Sign out does.
- A broken or hostile server can't make the app open other files or programs: converted streams
  are only taken from the server's own address, only real YouTube links count as trailers, ids
  in requests and in other devices' commands must be real Jellyfin ids, and replies, pictures
  and Cast messages have size limits.
- Server discovery prefers an answer giving its own address over one pointing elsewhere.
- Picture-in-picture buttons can't be pressed by other apps on older Android versions.

### Installing
- `tool/install.sh` installs for the current user with a launcher entry and icon.
- `tool/install-phone.sh` builds and installs the Android version on a phone over USB.
