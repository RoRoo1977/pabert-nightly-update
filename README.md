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

Self update: at the start of every run the script compares its `VERSION` with the one on GitHub and, when newer and syntactically valid, replaces itself (previous one kept as `nightly-update.sh.prev`) and restarts. A failed check never blocks the run. Switch it off with `NIGHTLY_NO_SELFUPDATE=1` in `/etc/nightly-update.env`, or point it at a fork or a pinned tag with `NIGHTLY_UPDATE_URL=<raw url>`. The service and timer files are not updated this way; re-run the installer for those.

Missing dependencies: when dockcheck (at `DOCKCHECK`) or `regctl` is not there, the script downloads them (dockcheck from `mag37/dockcheck`, regctl from the regclient releases) and logs it. Switch it off with `NIGHTLY_NO_FETCH_DEPS=1` in `/etc/nightly-update.env`. `jq` and Docker itself are not installed by the job.

Logs per run, with old and new container digests and package versions (for rollback), are in
`/var/log/nightly-update/` (root only, kept 90 days).
