#!/bin/bash

umask 027

APP_DIR="/opt/linuxops"
BACKUP_DIR="$APP_DIR/backups"
LOG_FILE="$APP_DIR/logs/backup.log"

BACKUP_FILE="$BACKUP_DIR/nginx-$(date '+%F-%H%M%S').tar.gz"

# Archive Nginx configuration and the default website directory.
if tar -czf "$BACKUP_FILE" -C / etc/nginx var/www/html; then
    echo "$(date '+%F %T') [OK] Backup created: $BACKUP_FILE" |
        tee -a "$LOG_FILE"
else
    echo "$(date '+%F %T') [ERROR] Backup failed" |
        tee -a "$LOG_FILE"

    rm -f -- "$BACKUP_FILE"
    exit 1
fi
