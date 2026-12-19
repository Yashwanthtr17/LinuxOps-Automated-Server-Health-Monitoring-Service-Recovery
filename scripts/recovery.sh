#!/bin/bash

APP_DIR="/opt/linuxops"
LOG_FILE="$APP_DIR/logs/recovery.log"

# Load settings from the installed, root-owned configuration.
# shellcheck source=/dev/null
source "$APP_DIR/config.conf" || exit 1

# Write timestamped logs to the terminal and log file.
log() {
    echo "$(date '+%F %T') $1" | tee -a "$LOG_FILE"
}

result=0

# Check and recover Nginx.
if systemctl is-active --quiet nginx; then
    log "[OK] Nginx is running"
else
    log "[WARNING] Nginx is not running"
    log "[ACTION] Restarting Nginx"

    if systemctl restart nginx &&
        systemctl is-active --quiet nginx; then
        log "[OK] Nginx recovered successfully"
    else
        log "[ERROR] Nginx recovery failed"
        result=1
    fi
fi

# Verify website availability.
if HTTP_CODE=$(curl -sS \
    -o /dev/null \
    -w '%{http_code}' \
    --max-time 5 "$HEALTH_URL"); then
    if [[ "$HTTP_CODE" == 2[0-9][0-9] ]]; then
        log "[OK] Website is accessible: HTTP $HTTP_CODE"
    else
        log "[ERROR] Website health check failed: HTTP $HTTP_CODE"
        result=1
    fi
else
    log "[ERROR] Website health check failed: curl error"
    result=1
fi

exit "$result"
