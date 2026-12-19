#!/bin/bash

set -e

APP_DIR="/opt/linuxops"
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Check root access.
if [ "$(id -u)" -ne 0 ]; then
    echo "Run using: sudo bash setup.sh"
    exit 1
fi

# Check Ubuntu and systemd.
if ! grep -q '^ID=ubuntu$' /etc/os-release 2>/dev/null; then
    echo "Ubuntu Linux is required."
    exit 1
fi

if [ "$(ps -p 1 -o comm=)" != "systemd" ]; then
    echo "Ubuntu with systemd is required."
    exit 1
fi

# Reject symlinks and paths that are unsafe to modify as root.
check_existing_path() {
    local path="$1"
    local expected_type="$2"

    if [ -L "$path" ]; then
        echo "Unsafe symbolic link: $path" >&2
        exit 1
    fi

    if [ ! -e "$path" ]; then
        return 0
    fi

    if [ "$(stat -c '%u' "$path")" -ne 0 ] ||
        [ -n "$(find "$path" -maxdepth 0 -perm /022 -print)" ]; then
        echo "Unsafe ownership or permissions: $path" >&2
        exit 1
    fi

    if [ "$expected_type" = "directory" ] && [ ! -d "$path" ]; then
        echo "Expected a directory: $path" >&2
        exit 1
    fi

    if [ "$expected_type" = "file" ] && [ ! -f "$path" ]; then
        echo "Expected a regular file: $path" >&2
        exit 1
    fi
}

check_existing_path "$APP_DIR" "directory"
check_existing_path "$APP_DIR/scripts" "directory"
check_existing_path "$APP_DIR/logs" "directory"
check_existing_path "$APP_DIR/backups" "directory"
check_existing_path "$APP_DIR/reports" "directory"
check_existing_path "$APP_DIR/scripts/monitor.sh" "file"
check_existing_path "$APP_DIR/scripts/recovery.sh" "file"
check_existing_path "$APP_DIR/scripts/backup.sh" "file"
check_existing_path "$APP_DIR/scripts/report.sh" "file"
check_existing_path "$APP_DIR/scripts/security.sh" "file"
check_existing_path "$APP_DIR/config.conf" "file"
check_existing_path "/etc/cron.d/linuxops" "file"
check_existing_path "/etc/logrotate.d/linuxops" "file"

# Install required packages.
apt-get update
apt-get install -y nginx curl cron logrotate \
    iputils-ping procps util-linux shellcheck

# Create installation directories.
install -d -o root -g root -m 755 "$APP_DIR"

install -d -o root -g root -m 750 \
    "$APP_DIR/scripts" \
    "$APP_DIR/logs" \
    "$APP_DIR/backups" \
    "$APP_DIR/reports"

# Install scripts.
install -o root -g root -m 750 \
    "$PROJECT_DIR"/scripts/*.sh "$APP_DIR/scripts/"

# Preserve existing configuration and add settings from the previous version.
if [ -e "$APP_DIR/config.conf" ]; then
    if ! grep -q '^[[:space:]]*NETWORK_HOST=' "$APP_DIR/config.conf"; then
        printf '\nNETWORK_HOST=1.1.1.1\n' >> "$APP_DIR/config.conf"
    fi

    chown root:root "$APP_DIR/config.conf"
    chmod 600 "$APP_DIR/config.conf"
else
    install -o root -g root -m 600 \
        "$PROJECT_DIR/config.conf" "$APP_DIR/config.conf"
fi

# Start and verify Cron and Nginx before installing the scheduled jobs.
if ! systemctl enable --now cron; then
    echo "Cron failed to start. Check: systemctl status cron" >&2
    exit 1
fi

if ! systemctl enable --now nginx; then
    echo "Nginx failed to start. Check: systemctl status nginx" >&2
    exit 1
fi

# Install scheduled jobs in a dedicated file to avoid duplicates.
cat > /etc/cron.d/linuxops <<'EOF'
SHELL=/bin/bash
PATH=/usr/sbin:/usr/bin:/sbin:/bin

*/5 * * * * root flock -n /run/linuxops-monitor.lock /opt/linuxops/scripts/monitor.sh >/dev/null
*/5 * * * * root flock -n /run/linuxops-recovery.lock /opt/linuxops/scripts/recovery.sh >/dev/null
0 * * * * root flock -n /run/linuxops-security.lock /opt/linuxops/scripts/security.sh >/dev/null
0 2 * * * root flock -n /run/linuxops-backup.lock /opt/linuxops/scripts/backup.sh >/dev/null
0 8 * * * root flock -n /run/linuxops-report.lock /opt/linuxops/scripts/report.sh >/dev/null
EOF

chown root:root /etc/cron.d/linuxops
chmod 644 /etc/cron.d/linuxops

# Configure log rotation.
cat > /etc/logrotate.d/linuxops <<'EOF'
/opt/linuxops/logs/*.log {
    weekly
    rotate 4
    compress
    missingok
    notifempty
    create 640 root root
}
EOF

chown root:root /etc/logrotate.d/linuxops
chmod 644 /etc/logrotate.d/linuxops

echo "LinuxOps installed successfully."
echo "Installation directory: /opt/linuxops"
echo "Cron configuration: /etc/cron.d/linuxops"
