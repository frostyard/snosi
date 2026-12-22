# Chrome Stable local staging helper

A local-only, unprivileged helper that lays out an already unpacked
`google-chrome-stable` amd64 package under `usr/`. It is **not** a published
image, not registered in any build, and does not claim a working browser.

```
python3 shared/packages/chrome/stage.py SOURCE DEST
```

- `SOURCE`: a trusted, already verified and unpacked package directory.
- `DEST`: a path that does not yet exist, inside a private temporary
  workspace (its parent must exist). It is built in a temporary sibling and
  renamed on success. A failure leaves no `DEST`.

## What it does

- Copies `opt/google/chrome` to `usr/lib/google-chrome`, excluding `cron/`,
  keeping bytes and modes. `chrome-sandbox` must be a regular file with mode
  04755 and keeps it; no other file may carry setuid, setgid or sticky bits.
- Creates relative symlinks `usr/bin/google-chrome-stable` and
  `usr/bin/google-chrome` to the relocated wrapper.
- Copies `google-chrome.desktop` and `com.google.Chrome.desktop` unchanged.
- Links `product_logo_{16,24,32,48,64,128,256}.png` into
  `usr/share/icons/hicolor/SIZExSIZE/apps/google-chrome.png`.
- Emits nothing but `usr/`: no `opt`, `etc`, package scripts or alternatives,
  and it does not make Chrome the default.

It fails nonzero for an existing `DEST` (including a symlink), overlapping
source and destination, missing input, a wrong sandbox mode, or any symlink or
special file in the selected payload, an unreadable payload directory, or a
`cron` entry that is not a real directory (only the real top-level `cron/`
subtree is excluded). It never follows input symlinks for
selected paths and ignores unrelated source links such as
`etc/cron.daily/google-chrome` and `usr/bin/google-chrome-stable`.

## Trust assumptions

`SOURCE` is trusted and its signature and checksums were verified elsewhere.
Nothing from it is executed. There are no concurrent writers to `SOURCE` or
`DEST`. The helper never uses sudo, the network, mounts or installs.

Unprivileged staging does not establish final root ownership; the setuid bit
is only meaningful once the files are owned by root. The browser sandbox is
never disabled or worked around.

## Remaining gates before any distribution

- Package verification (signature, checksums) of the real input.
- Final root ownership and mode of the staged tree, including `chrome-sandbox`.
- mkosi `gui-base` closure and its guards.
- Both test suites.
- Deferred Trixie and Forky validation gate: the staged payload must be
  validated against both Debian Trixie and Forky bases before any use; this
  slice does neither.
- Runtime sandbox check and Edge coexistence.
- Update mechanism.
- Redistribution rights and licensing review.

Tests: `node --test test/chrome-stage.test.mjs` (synthetic trees only).
