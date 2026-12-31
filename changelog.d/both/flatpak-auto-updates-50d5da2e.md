### Added
- Snow and Snowfield update Flatpak apps in the background, pause on metered networks, and leave updates that change permissions or need a new runtime for you to review in Bazaar.
- The app store has no switch for Snow’s automatic updates; to turn them off for your account, run `systemctl --user mask --now snow-flatpak-update.timer`.
- If you previously chose **Manual** in Bazaar, restore Snow’s updates by running `flatpak run --env=GSETTINGS_BACKEND=keyfile --command=gsettings io.github.kolunmi.Bazaar reset io.github.kolunmi.Bazaar auto-update`; if you also masked the timer, run `systemctl --user unmask snow-flatpak-update.timer` and sign out and back in.
