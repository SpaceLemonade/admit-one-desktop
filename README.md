# Blockbuster (desktop)

Native Linux desktop version of the Blockbuster media app: Flutter/Dart with mpv playback (media_kit),
talking to the Jellyfin server on the Pi. Same Ember look as the TV app (SpaceLemonade/blockbuster-tv).

Build needs: Flutter 3.47 (`~/.local/share/flutter`), clang, cmake, ninja, pkgconf, gtk3, and `mpv` (libmpv).

    flutter run -d linux                       # playback proof (plays one film from the Pi)
    flutter build linux --release              # build/linux/x64/release/bundle/blockbuster
