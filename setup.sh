#!/bin/bash
# LinuxOps setup: install packages, copy files, set up Cron and log rotation.
set -euo pipefail
# Check root access and systemd.
if [ "$(id -u)" -ne 0 ]; then echo "ERROR: Run with: sudo bash setup.sh" >&2; exit 1; fi
if [ ! -d /run/systemd/system ]; then echo "ERROR: systemd is required." >&2; exit 1; fi
# Install required packages.
apt-get update
apt-get install -y nginx curl cron logrotate procps util-linux
# Copy monitor.sh and config.conf to /opt/linuxops as root.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="/opt/linuxops"
mkdir -p "$APP_DIR"; chown root:root "$APP_DIR"; chmod 755 "$APP_DIR"
install -o root -g root -m 755 "$SCRIPT_DIR/monitor.sh" "$APP_DIR/monitor.sh"
# Keep an existing config on reinstall, then enforce safe ownership and mode.
if [ ! -f "$APP_DIR/config.conf" ]; then install -o root -g root -m 600 "$SCRIPT_DIR/config.conf" "$APP_DIR/config.conf"; fi
chown root:root "$APP_DIR/config.conf"; chmod 600 "$APP_DIR/config.conf"
# Run every 5 minutes; flock skips a run if the previous one is still active.
cat > /etc/cron.d/linuxops <<'EOF'
# LinuxOps health check every 5 minutes.
*/5 * * * * root /usr/bin/flock -n /run/linuxops.lock /opt/linuxops/monitor.sh >/dev/null 2>&1
EOF
chown root:root /etc/cron.d/linuxops; chmod 644 /etc/cron.d/linuxops
# Rotate the log weekly and keep four compressed copies.
cat > /etc/logrotate.d/linuxops <<'EOF'
/opt/linuxops/linuxops.log {
    weekly
    rotate 4
    compress
    missingok
    notifempty
    create 640 root root
}
EOF
chown root:root /etc/logrotate.d/linuxops; chmod 644 /etc/logrotate.d/linuxops
# Start and enable Cron and Nginx now and at boot.
systemctl enable --now cron nginx
echo "LinuxOps setup complete."
echo "Run monitor: sudo /opt/linuxops/monitor.sh"
echo "View log:    sudo tail -f /opt/linuxops/linuxops.log"
