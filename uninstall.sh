#!/usr/bin/env bash
#
# LinuxOps - Uninstallation Script
#
# Removes only LinuxOps-managed items after confirmation:
#   - the LinuxOps root Cron entry (other Cron jobs are preserved)
#   - /etc/logrotate.d/linuxops
#   - /opt/linuxops (monitor script, configuration and logs)
# Nginx, Cron, logrotate and installed packages are left untouched.
#
set -euo pipefail

export LC_ALL=C

INSTALL_DIR="/opt/linuxops"
LOGROTATE_FILE="/etc/logrotate.d/linuxops"

CRON_MARKER="# LinuxOps: automated server health monitoring"
CRON_JOB="*/5 * * * * /opt/linuxops/scripts/monitor.sh >/dev/null 2>&1"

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
        print_error "This uninstaller must be run as root. Use: sudo ./uninstall.sh"
        return 1
    fi
}

confirm_uninstall() {
    local answer=""

    printf 'Remove LinuxOps from this system? [y/N]: '
    if ! read -r answer; then
        printf '\n'
        print_info "Uninstallation cancelled. No changes were made."
        return 1
    fi

    case "$answer" in
        y | Y | yes | Yes | YES)
            return 0
            ;;
        *)
            print_info "Uninstallation cancelled. No changes were made."
            return 1
            ;;
    esac
}

remove_cron_job() {
    local before="$TEMP_DIR/crontab.before"
    local after="$TEMP_DIR/crontab.after"
    local cron_error="$TEMP_DIR/crontab.error"
    local line
    local removed=0

    if crontab -u root -l > "$before" 2> "$cron_error"; then
        :
    elif grep -qi 'no crontab' "$cron_error"; then
        print_info "No root crontab found; no LinuxOps Cron job to remove."
        return 0
    else
        print_error "Unable to read the root crontab: $(cat "$cron_error")"
        return 1
    fi

    # Keep every unrelated line exactly as it was.
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            "$CRON_MARKER" | "$CRON_JOB")
                removed=1
                continue
                ;;
        esac
        printf '%s\n' "$line"
    done < "$before" > "$after"

    if [ "$removed" -eq 0 ]; then
        print_info "No LinuxOps Cron job was found; the root crontab is unchanged."
        return 0
    fi

    if ! crontab -u root "$after"; then
        print_error "Failed to update the root crontab."
        return 1
    fi

    print_info "Removed the LinuxOps Cron job. All unrelated Cron jobs were preserved."
}

remove_logrotate_config() {
    if [ ! -f "$LOGROTATE_FILE" ]; then
        print_info "Log rotation configuration not found; nothing to remove."
        return 0
    fi

    if ! rm -f -- "$LOGROTATE_FILE"; then
        print_error "Failed to remove log rotation configuration: $LOGROTATE_FILE"
        return 1
    fi

    print_info "Removed log rotation configuration: $LOGROTATE_FILE."
}

remove_install_directory() {
    if [ ! -d "$INSTALL_DIR" ]; then
        print_info "Installation directory not found; nothing to remove."
        return 0
    fi

    if ! rm -rf -- "$INSTALL_DIR"; then
        print_error "Failed to remove installation directory: $INSTALL_DIR"
        return 1
    fi

    print_info "Removed installation directory: $INSTALL_DIR."
}

main() {
    require_root

    printf 'LinuxOps uninstallation\n\n'
    print_info "The following LinuxOps-managed items will be removed:"
    printf '  - LinuxOps root Cron job (all other Cron jobs are kept)\n'
    printf '  - %s\n' "$LOGROTATE_FILE"
    printf '  - %s (monitor script, configuration and logs)\n\n' "$INSTALL_DIR"
    print_info "Nginx, Cron, logrotate and installed packages will NOT be removed."

    if ! confirm_uninstall; then
        exit 0
    fi

    if ! TEMP_DIR="$(mktemp -d)"; then
        print_error "Unable to create a temporary directory."
        exit 1
    fi

    remove_cron_job
    remove_logrotate_config
    remove_install_directory

    printf '\n'
    print_info "LinuxOps uninstallation completed. Nginx, Cron, logrotate and packages were left untouched."
}

main "$@"
