#!/bin/bash

set -o pipefail

APP_DIR="/opt/linuxops"
LOG_FILE="$APP_DIR/logs/security.log"

{
    echo
    echo "================================"
    echo "Security check: $(date '+%F %T')"
    echo "================================"

    echo
    echo "SYSTEM ERRORS - LAST HOUR"
    if ! journalctl -n 0 --no-pager >/dev/null 2>&1; then
        echo "[ERROR] System journal unavailable"
        echo
        echo "FAILED SSH LOGIN ATTEMPTS - LAST HOUR"
        echo "[WARNING] SSH monitoring unavailable: system journal unavailable"
    else
        if ! journalctl -p err --since "1 hour ago" --no-pager 2>&1; then
            echo "[ERROR] Journal command failed while reading system errors"
        fi

        echo
        echo "FAILED SSH LOGIN ATTEMPTS - LAST HOUR"
        if ! systemctl is-active --quiet ssh.service &&
            ! systemctl is-active --quiet ssh.socket; then
            echo "[WARNING] SSH monitoring unavailable: ssh service is not active"
        elif ! SSH_LOGS=$(journalctl -u ssh --since "1 hour ago" --no-pager 2>&1); then
            echo "[ERROR] Journal command failed while reading SSH logs"
        elif printf '%s\n' "$SSH_LOGS" |
            grep -Ei 'Failed password|Invalid user|authentication failure'; then
            echo "[WARNING] Failed SSH login attempts found in the last hour"
        else
            echo "[INFO] No matching failed SSH login attempts found"
        fi
    fi
} | tee -a "$LOG_FILE"
