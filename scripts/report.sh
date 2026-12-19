#!/bin/bash

APP_DIR="/opt/linuxops"
if ! REPORT_DATE=$(date '+%F'); then
    echo "[ERROR] Failed to determine report date" >&2
    exit 1
fi
REPORT_FILE="$APP_DIR/reports/health-$REPORT_DATE.txt"

result=0

# Write the report and catch command, redirection, or write failures.
{
    REPORT_TIME=$(date) || result=1
    REPORT_HOST=$(hostname) || result=1

    echo "LINUXOPS - SYSTEM HEALTH REPORT"
    echo "================================"
    echo "Date: $REPORT_TIME"
    echo "Hostname: $REPORT_HOST"

    echo
    echo "SYSTEM UPTIME"
    uptime || result=1

    echo
    echo "MEMORY USAGE"
    free -h || result=1

    echo
    echo "DISK USAGE"
    df -h / || result=1

    echo
    echo "NETWORK ADDRESSES"
    hostname -I || result=1

    echo
    echo "NGINX STATUS"
    NGINX_STATUS=$(systemctl is-active nginx 2>/dev/null) || true
    echo "${NGINX_STATUS:-unavailable}"

    echo
    echo "SSH STATUS"
    SSH_STATUS=$(systemctl is-active ssh 2>/dev/null) || true
    echo "${SSH_STATUS:-unavailable}"

    echo
} > "$REPORT_FILE"
status=$?

if [ "$status" -ne 0 ] || [ "$result" -ne 0 ]; then
    echo "[ERROR] Failed to generate report: $REPORT_FILE" >&2
    exit 1
fi

echo "Report saved: $REPORT_FILE"
