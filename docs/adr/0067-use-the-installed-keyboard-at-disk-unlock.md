# 0067 — Use the installed keyboard at disk unlock

- **Status:** Accepted
- **Date:** 2026-12-30

## Context

The installed system's keyboard setting is on the encrypted root. Before
opening it, both the console and the splash can instead use US, even when
the installer was used with a German or French keyboard. A VM trial
demonstrated typed unlock with those maps, plus unattended TPM boot after
update and rollback with disposable signing keys.

## Decision

Build default pc105 US, German and French maps into the UKI's signed
initramfs with dracut. The same table generates the kernel console maps,
selects the XKB configuration and names the layout on both prompts. The
selector loads the kernel console map and writes `/etc/default/keyboard`
inside the initrd before Plymouth starts; on Debian, this is the file its
XKB backend reads. Plymouth's terminal input uses the kernel console map.
Mask Debian dracut's console-setup udev hooks in the initrd so a late
console event cannot restore the packaged US map. There is no startup
chooser.

With a compatible image the installer writes only the layout ID plus one
newline to `EFI/frostyard/unlock-layout` on the EFI System Partition (ESP).
The initramfs reads the ESP identified by systemd-boot, mounts it privately
and read-only, and accepts exactly `us`, `de` or `fr` followed by one LF.
The lookup waits up to eight seconds for the identified ESP; if it does
not appear in time, cannot be read or has no valid hint, use US and say
so. Only the console prompt and Plymouth startup order on the selector;
the TPM and root cryptsetup job do not.

Run the selector and keymap parser using the built initramfs's own tools
before writing the build marker `/usr/lib/snosi/unlock-layout-v1`. Only
secure assembly of a marked build emits the OCI config label
`io.snosi.bootc.unlock-layout=1`. The installer uses that exact value on
the verified immutable image selected for install; old images have no
such promise. Version 1 means exactly these three defaults, not variants
or options.

## Consequences

An ESP edit can only select one of the known maps or US fallback; it cannot
supply a map, label, command, or unlock credential. Both the old installer
with the new image and the new installer with an old image keep US at
startup, and images never add hints on update. Unsupported variants keep
the installer warning. Plymouth shows the layout notice at splash startup,
including on an unattended boot. The hint is neither an authentication
factor nor TPM policy input.

The changed initramfs changes the measured UKI bytes. Assemble and sign the
whole UKI and its PCR-11 policy normally; do not append an overlay after
dracut. Prove install, update and rollback with rebuilt artifacts before
presenting the change as ready; a main push runs automatic publication.
Rolling back to a pre-layout UKI restores US even if an ESP hint remains.
The console compiler drops German's `dead_belowmacron`; it is not
portable between startup prompts and should not be used in a disk
passphrase.

## Alternatives considered

- **One signed start file per layout:** It multiplies the artifacts and
  gives the installer another measured boot identity to choose.
- **Read keymaps from the ESP or encrypted root:** The ESP is not a trusted
  source of code or data for keymap loading; the root is not open yet.
- **Offer a chooser at startup:** It adds an interaction to a path that
  also needs to run unattended.

## References

- Shapes: [Secure bootc operations](../bootc-secure-operations.md#startup-keyboard)
  and the [build pipeline](../design/build-pipeline.md#secure-bootc-assembly).
- Builds on: [ADR-0027](0027-seal-lockdown-into-the-secure-uki-command-line.md) and the sealed UKI splash policy.
