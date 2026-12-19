#!/usr/bin/env bash
#
# LinuxOps - Installation Script
#
# Installs the monitoring script and configuration under /opt/linuxops,
# enables Nginx and Cron, configures a 5-minute Cron job and log rotation.
# Existing LinuxOps configuration is preserved when the installer is rerun.
#
set -euo pipefail

export LC_ALL=C

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_SCRIPT="$PROJECT_DIR/scripts/monitor.sh"
SOURCE_CONFIG="$PROJECT_DIR/config/thresholds.conf"

INSTALL_DIR="/opt/linuxops"
INSTALLED_SCRIPT="$INSTALL_DIR/scripts/monitor.sh"
INSTALLED_CONFIG="$INSTALL_DIR/config/thresholds.conf"
INSTALLED_LOG_DIR="$INSTALL_DIR/logs"
INSTALLED_LOG_FILE="$INSTALLED_LOG_DIR/linuxops.log"
LOGROTATE_FILE="/etc/logrotate.d/linuxops"

CRON_MARKER="# LinuxOps: automated server health monitoring"
CRON_JOB="*/5 * * * * /opt/linuxops/scripts/monitor.sh >/dev/null 2>&1"
REQUIRED_PACKAGES=(nginx curl cron logrotate util-linux procps iproute2)

TEMP_DIR=""

print_info() {
    printf '[INFO] %s\n' "$*"
}

print_error() {
    printf '[ERROR] %s\n' "$*" >&2
}

cleanup() {
    if [ -n "$TEMP_DIR" ] && [ -d "$TEMP_DIR" ]; then
        rm -rf -- "$TEMP_DIR"
    fi
}

trap cleanup EXIT

require_root() {
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        print_error "This installer must be run as root. Use: sudo ./install.sh"
        return 1
    fi
}

check_platform() {
    if [ ! -r /etc/os-release ]; then
        print_error "Cannot read /etc/os-release. This installer supports Ubuntu Linux only."
        return 1
    fi

    # shellcheck source=/dev/null
    . /etc/os-release

    if [ "${ID:-}" != "ubuntu" ]; then
        print_error "Unsupported operating system: ${PRETTY_NAME:-unknown}. Ubuntu Linux is required."
        return 1
    fi

    if [ ! -d /run/systemd/system ] || ! command -v systemctl >/dev/null 2>&1; then
        print_error "systemd does not appear to be running. A systemd-based Ubuntu system is required."
        return 1
    fi

    if [ ! -r /proc/1/comm ] || [ "$(cat /proc/1/comm 2>/dev/null)" != "systemd" ]; then
        print_error "PID 1 is not systemd. A systemd-based Ubuntu system is required."
        return 1
    fi

    print_info "Detected supported platform: ${PRETTY_NAME:-Ubuntu} with systemd."
}

check_source_files() {
    if [ ! -f "$SOURCE_SCRIPT" ] || [ ! -f "$SOURCE_CONFIG" ]; then
        print_error "Project files are missing. Run install.sh from the complete LinuxOps project directory."
        return 1
    fi
}

package_is_installed() {
    local package="$1"
    local package_status

    package_status="$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null || true)"
    [ "$package_status" = "install ok installed" ]
}

install_dependencies() {
    local missing_packages=()
    local package

    for package in "${REQUIRED_PACKAGES[@]}"; do
        if ! package_is_installed "$package"; then
            missing_packages+=("$package")
        fi
    done

    if [ "${#missing_packages[@]}" -eq 0 ]; then
        print_info "All required packages are already installed."
        return 0
    fi

    print_info "Installing missing packages: ${missing_packages[*]}"
    if ! DEBIAN_FRONTEND=noninteractive apt-get update; then
        print_error "apt-get update failed. Check network access and package sources, then rerun install.sh."
        return 1
    fi

    if ! DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing_packages[@]}"; then
        print_error "Package installation failed. Fix the apt error above, then rerun install.sh."
        return 1
    fi

    print_info "Required packages installed."
}

prepare_directories() {
    mkdir -p -- "$INSTALL_DIR/scripts" "$INSTALL_DIR/config" "$INSTALL_DIR/logs"
    chown root:root "$INSTALL_DIR" "$INSTALL_DIR/scripts" "$INSTALL_DIR/config" "$INSTALL_DIR/logs"
    chmod 0755 "$INSTALL_DIR"
    chmod 0750 "$INSTALL_DIR/scripts" "$INSTALL_DIR/config" "$INSTALL_DIR/logs"
    print_info "Prepared installation directories under $INSTALL_DIR."
}

install_monitor_script() {
    install -o root -g root -m 0750 "$SOURCE_SCRIPT" "$INSTALLED_SCRIPT"
    print_info "Installed monitor script: $INSTALLED_SCRIPT (root:root, mode 0750)."
}

install_configuration() {
    if [ -f "$INSTALLED_CONFIG" ]; then
        # Keep existing settings, but enforce secure ownership and permissions.
        chown root:root "$INSTALLED_CONFIG"
        chmod 0640 "$INSTALLED_CONFIG"
        print_info "Preserved existing configuration: $INSTALLED_CONFIG (root:root, mode 0640)."
    else
        install -o root -g root -m 0640 "$SOURCE_CONFIG" "$INSTALLED_CONFIG"
        print_info "Installed default configuration: $INSTALLED_CONFIG (root:root, mode 0640)."
    fi
}

initialize_log_file() {
    if [ -f "$INSTALLED_LOG_FILE" ]; then
        chown root:root "$INSTALLED_LOG_FILE"
        chmod 0640 "$INSTALLED_LOG_FILE"
    else
        install -o root -g root -m 0640 /dev/null "$INSTALLED_LOG_FILE"
    fi

    # Secure an existing lock file if one is left from an earlier run.
    if [ -f "$INSTALLED_LOG_DIR/monitor.lock" ]; then
        chown root:root "$INSTALLED_LOG_DIR/monitor.lock"
        chmod 0640 "$INSTALLED_LOG_DIR/monitor.lock"
    fi

    print_info "Prepared monitoring log file: $INSTALLED_LOG_FILE."
}

configure_logrotate() {
    cat > "$TEMP_DIR/linuxops.logrotate" <<EOF
# Managed by the LinuxOps installer.
# Rotate monitoring logs daily or when they pass 1 MB; keep 7 compressed rotations.
$INSTALLED_LOG_DIR/*.log {
    daily
    rotate 7
    maxsize 1M
    compress
    delaycompress
    missingok
    notifempty
    create 0640 root root
}
EOF

    install -o root -g root -m 0644 "$TEMP_DIR/linuxops.logrotate" "$LOGROTATE_FILE"
    print_info "Configured log rotation: $LOGROTATE_FILE."
}

enable_cron_service() {
    if ! systemctl enable --now cron; then
        print_error "Failed to enable or start the Cron service."
        return 1
    fi
    print_info "Cron service is enabled and running."
}

diagnose_nginx_start_failure() {
    local listeners

    print_error "Nginx failed to start, so the monitoring Cron job was not installed."

    # List processes already listening on the standard HTTP/HTTPS ports.
    listeners="$(ss -ltnp 2>/dev/null | grep -E ':(80|443)[[:space:]]' || true)"

    if [ -n "$listeners" ]; then
        print_error "Port conflict detected on port 80 or 443. Another process is already listening:"
        printf '%s\n' "$listeners" >&2
        print_error "LinuxOps will not stop unrelated processes. Stop or move the conflicting application, then rerun install.sh."
    else
        print_error "No listener was found on port 80 or 443. Check the Nginx error above and run: sudo nginx -t"
        print_error "For details, inspect: sudo journalctl -u nginx -n 30 --no-pager"
    fi
}

enable_and_start_nginx() {
    if ! systemctl enable nginx; then
        print_error "Failed to enable Nginx at boot."
        return 1
    fi

    if systemctl is-active --quiet nginx; then
        print_info "Nginx is enabled and already running."
        return 0
    fi

    print_info "Starting Nginx..."
    if ! systemctl start nginx; then
        diagnose_nginx_start_failure
        return 1
    fi

    if ! systemctl is-active --quiet nginx; then
        diagnose_nginx_start_failure
        return 1
    fi

    print_info "Nginx is enabled and running."
}

install_cron_job() {
    local before="$TEMP_DIR/crontab.before"
    local after="$TEMP_DIR/crontab.after"
    local new_crontab="$TEMP_DIR/crontab.new"
    local cron_error="$TEMP_DIR/crontab.error"
    local line

    # Read the existing root crontab. Only an absent crontab is treated as empty.
    if crontab -u root -l > "$before" 2> "$cron_error"; then
        :
    elif grep -qi 'no crontab' "$cron_error"; then
        : > "$before"
    else
        print_error "Unable to read the root crontab: $(cat "$cron_error")"
        return 1
    fi

    # Copy unrelated jobs unchanged and remove previous LinuxOps entries.
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            "$CRON_MARKER" | "$CRON_JOB") continue ;;
        esac
        printf '%s\n' "$line"
    done < "$before" > "$after"

    {
        cat "$after"
        printf '%s\n' "$CRON_MARKER"
        printf '%s\n' "$CRON_JOB"
    } > "$new_crontab"

    if ! crontab -u root "$new_crontab"; then
        print_error "Failed to install the LinuxOps Cron job."
        return 1
    fi

    print_info "Installed root Cron job: LinuxOps monitoring every 5 minutes."
}

display_status() {
    printf '\n'
    print_info "LinuxOps installation completed successfully."
    printf '\n'
    printf 'Installed components:\n'
    printf '  Monitor script : %s\n' "$INSTALLED_SCRIPT"
    printf '  Configuration  : %s\n' "$INSTALLED_CONFIG"
    printf '  Log file       : %s\n' "$INSTALLED_LOG_FILE"
    printf '  Log rotation   : %s\n' "$LOGROTATE_FILE"
    printf '  Cron schedule  : every 5 minutes in the root crontab\n'
    printf '  Services       : nginx and cron enabled\n'
    printf '\n'
    printf 'Run a health check manually (output is shown and appended to the log):\n'
    printf '  sudo %s\n' "$INSTALLED_SCRIPT"
    printf '\n'
    printf 'View recent logs:\n'
    printf '  sudo tail -n 20 %s\n' "$INSTALLED_LOG_FILE"
    printf '\n'
    printf 'Inspect the root Cron entries:\n'
    printf '  sudo crontab -l\n'
}

main() {
    require_root
    check_platform
    check_source_files

    if ! TEMP_DIR="$(mktemp -d)"; then
        print_error "Unable to create a temporary directory."
        exit 1
    fi

    install_dependencies
    prepare_directories
    install_monitor_script
    install_configuration
    initialize_log_file
    configure_logrotate
    enable_cron_service
    enable_and_start_nginx
    install_cron_job
    display_status
}

main "$@"
