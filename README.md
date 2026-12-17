# pabert-nightly-update

Every night at 04:00: Docker containers ([dockcheck](https://github.com/mag37/dockcheck)) -> OS updates (apt or dnf) -> silent [Pushover](https://pushover.net) notification -> reboot only if needed.

Works on Debian/Ubuntu (apt) and AlmaLinux/Rocky/RHEL/Fedora (dnf), with systemd.

- `files/` script, systemd service and timer
- `install.sh` idempotent installation on one host (run as root)

Easiest is the menu option "Install nightly update script and schedule" of
[pabert-configurator](https://github.com/RoRoo1977/pabert-configurator): it installs the dependencies, asks for the
Pushover keys and installs these files.

Manual install: `sudo bash install.sh [path-to-dockcheck.sh]`, then fill in `/etc/nightly-update.env`
(chmod 600): `PUSHOVER_TOKEN`, `PUSHOVER_USER`, `DOCKCHECK`, `DC_USER` (the user dockcheck runs as).
Keys never belong in this repository. The timer is only enabled when a Pushover token is present.

Logs per run, with old and new container digests and package versions (for rollback), are in
`/var/log/nightly-update/` (root only, kept 90 days).
