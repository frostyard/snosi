### Changed
- New Snow and Snowfield installs no longer listen for scanner sharing; on a normal update, computers already listening keep listening.
- To share your scanner, list the computers you want to allow in `/etc/sane.d/saned.conf` and run `sudo systemctl enable --now saned.socket`.
