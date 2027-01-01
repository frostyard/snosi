### Changed
- SSH is off on new Snow and Snowfield installs unless you provide an SSH key during installation; turn it on in Settings → System → Secure Shell.
- If SSH was on before this update, it stays on; turn it off with `sudo systemctl disable --now ssh.socket ssh.service`.
