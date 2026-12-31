# 0077 — Offer download help for Windows programs

- **Status:** Proposed
- **Date:** 2026-12-31

## Context

Snow and Snowfield offer File Roller as a core Flatpak. Its Windows
executable association cannot help someone install an app for Snow. Wine registers the same
association and its loader can run a program without asking. A MIME claim
from a program runner is not consent to run the file.

## Decision

Set `application/x-msdownload` in Snow's `/etc/xdg/gnome-mimeapps.list`,
ahead of Forky's File Roller default for its alias
`application/x-ms-dos-executable`. Trixie has the same MIME hierarchy but
no such default. On both suites GIO falls back from PE, DOS and NE types to
`application/x-msdownload`. Set only the parent default so saved choices
on the parent and on individual subtypes continue to work. Use the same
opener for the other Windows types claimed by Wine's loader (batch files,
Windows shortcuts and Internet shortcuts), except MSI.

Bottles is the only program runner the opener uses: its file-open path asks
the user to select a bottle before it runs a program. It must be associated
with the file's type (an inherited executable association is enough for PE,
DOS and NE). Otherwise `.bat` and `.url` keep their `text/plain` fallback:
look up the saved or system text default with GIO and open the original file
in that app, normally Text Editor. Do not redispatch on the Windows type or
hand off through the text default to a Wine loader, Bottles or the opener.
If no eligible app launches successfully, show **How to get apps on Snow**
without passing the file to the window. When the window opens for a Windows
program or shortcut, it also says that the file is made for Windows, so Snow
did not run it; the opener tells the fixed help window this without forwarding
the file. Help reached by a `.bat` or `.url` because no text app is available
keeps the original text. Keep the Debian package handler selection unchanged.

The shared opener sets `StartupNotify=true` on its desktop entry. Files
launches the entry through `Exec`, not D-Bus, and GIO puts the startup ID in
both `XDG_ACTIVATION_TOKEN` and `DESKTOP_STARTUP_ID`. On handoff, an `Exec`
target such as Bottles inherits that environment. For a `DBusActivatable`
target, the opener supplies the received ID to GIO's launch context, using
the Wayland token first and the desktop startup ID as a fallback. GIO sends
that ID in both `activation-token` and `desktop-startup-id` in `Open`
platform data for targets with `StartupNotify=true`. This preserves the
normal GIO launch path, including Flatpak file forwarding, and does not
invent an ID when the caller supplied none.

## Consequences

Without a saved default, Wine is not the automatic handler for files in
these MIME types. Existing associations remain offered in **Open With**;
explicit choices for the file's type bypass the opener. Recognized `.dll`,
`.sys` and `.efi` files inherit the executable parent default and show help
when there is no Bottles handoff. MSI and non-Windows defaults are unchanged.
Files that the MIME database cannot recognize as Windows types (such as a
headerless `.com` identified as generic binary data) keep their normal
handling and do not inherit Wine's executable association.

## Alternatives considered

- **Append a data default:** too late to override the Forky GNOME default.
- **Match filename extensions:** misses extensionless programs and cannot
  distinguish arbitrary binary data from a headerless DOS program.
- **Forward to any associated handler:** would make Wine run the file
  instead of asking the user.

## References

- Shapes: [Default applications](../design/overview.md#default-applications),
  [VM checks](../design/testing.md#snow-app-downloads)
- Builds on: [ADR-0074](0074-offer-download-help-for-debian-packages.md)
- Wine: Debian `wine` examples in `10.0~repack-6` and `12.0~rc3~repack-1`,
  [Wine 11.0 loader entry](https://github.com/wine-mirror/wine/blob/wine-11.0/loader/wine.desktop)
- Bottles 67.13: [desktop entry](https://github.com/bottlesdevs/Bottles/blob/67.13/data/com.usebottles.bottles.desktop.in.in),
  [file open](https://github.com/bottlesdevs/Bottles/blob/67.13/bottles/frontend/main.py)
