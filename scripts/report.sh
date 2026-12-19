#!/bin/bash

APP_DIR="/opt/linuxops"
REPORT_FILE="$APP_DIR/reports/health-$(date '+%F').txt"

# Write the report and catch redirection or write failures.
if ! {
    echo "LINUXOPS - SYSTEM HEALTH REPORT"
    echo "================================"
    echo "Date: $(date)"
    echo "Hostname: $(hostname)"

    echo
    echo "SYSTEM UPTIME"
    uptime

    echo
    echo "MEMORY USAGE"
    free -h

    echo
    echo "DISK USAGE"
    df -h /

    echo
    echo "NETWORK ADDRESSES"
    hostname -I

    echo
    echo "NGINX STATUS"
    systemctl is-active nginx

    echo
    echo "SSH STATUS"
    systemctl is-active ssh

    echo
} > "$REPORT_FILE"; then
    echo "[ERROR] Failed to write report: $REPORT_FILE" >&2
    exit 1
fi

echo "Report saved: $REPORT_FILE"
