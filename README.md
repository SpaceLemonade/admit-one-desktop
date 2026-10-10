# Blockbuster (desktop)

Native Linux desktop version of the Blockbuster media app: Flutter/Dart with mpv playback (media_kit),
talking to the Jellyfin server on the Pi. Same Ember look as the TV app (SpaceLemonade/blockbuster-tv).

Build needs: Flutter 3.47 (`~/.local/share/flutter`), clang, cmake, ninja, pkgconf, gtk3, and `mpv` (libmpv).

    flutter run -d linux                       # playback proof (plays one film from the Pi)
    flutter build linux --release --no-tree-shake-icons   # build/linux/x64/release/bundle/blockbuster
                                               # (the full icon font: the trimmed one draws wrong icons)
    tool/install.sh --build                    # build, then install for this user: app launcher entry,
                                               # `blockbuster` command; the emulator version stays as
                                               # `blockbuster-emulator`. tool/install.sh --remove undoes it.
