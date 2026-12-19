#!/bin/bash
# LinuxOps monitor: check server health, restart Nginx once, and write logs.
# Exit codes: 0 = completed, 1 = check or config file error, 2 = invalid config.
export LC_ALL=C
umask 027

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.conf"
LOG_FILE="$SCRIPT_DIR/linuxops.log"
# Values loaded from config.conf below.
CPU_THRESHOLD=""
MEMORY_THRESHOLD=""
DISK_THRESHOLD=""
HEALTH_URL=""
# config.conf is trusted Bash code. As root, only source a root-owned config
# file from a root-owned folder that ordinary users cannot change.
if [ ! -f "$CONFIG_FILE" ]; then echo "ERROR: Missing config file: $CONFIG_FILE" >&2; exit 1; fi
if [ "$(id -u)" -eq 0 ]; then
    if [ "$(stat -c '%u:%a' "$CONFIG_FILE" 2>/dev/null)" != "0:600" ] ||
       [ "$(stat -c '%u:%a' "$SCRIPT_DIR" 2>/dev/null)" != "0:755" ]; then
        echo "ERROR: Unsafe config permissions. Run setup.sh again." >&2
        exit 1
    fi
fi

# Print a timestamped line to the terminal and append it to the log file.
log() { echo "$(date '+%Y-%m-%d %H:%M:%S') [$1] $2" | tee -a "$LOG_FILE"; }
# Load the trusted configuration.
# shellcheck source=/dev/null
if ! source "$CONFIG_FILE"; then log "ERROR" "Failed to load $CONFIG_FILE"; exit 2; fi
# Thresholds must be whole numbers from 1 to 100.
validate_threshold() {
    if ! [[ "$2" =~ ^[0-9]+$ ]] || [ "$2" -lt 1 ] || [ "$2" -gt 100 ]; then
        log "ERROR" "Invalid $1: '$2' (must be 1-100)"; exit 2
    fi
}
validate_threshold CPU_THRESHOLD "$CPU_THRESHOLD"
validate_threshold MEMORY_THRESHOLD "$MEMORY_THRESHOLD"
validate_threshold DISK_THRESHOLD "$DISK_THRESHOLD"
if [ -z "$HEALTH_URL" ]; then log "ERROR" "HEALTH_URL is empty"; exit 2; fi

# Measure a resource and log its usage or a warning at/above its limit.
check_resource() {
    local usage limit
    case "$1" in
        CPU) usage="$(top -bn2 -d 1 2>/dev/null | awk '/^%Cpu/ { idle=$8 } END { if (idle!="") printf "%.0f", 100-idle }')"; limit="$CPU_THRESHOLD" ;;
        Memory) usage="$(free -m 2>/dev/null | awk '/^Mem:/ && $2>0 { printf "%.0f", ($2-$7)*100/$2 }')"; limit="$MEMORY_THRESHOLD" ;;
        Disk) usage="$(df -P / 2>/dev/null | awk 'NR==2 { gsub(/%/,"",$5); if ($5 ~ /^[0-9]+$/) print $5 }')"; limit="$DISK_THRESHOLD" ;;
    esac
    if [ -z "$usage" ]; then log "ERROR" "Unable to measure $1 usage"; return 1; fi
    if [ "$usage" -ge "$limit" ]; then log "WARNING" "$1 usage is ${usage}% (threshold: ${limit}%)"
    else log "INFO" "$1 usage is ${usage}%"; fi
}

# Restart only Nginx, once, and verify that it recovered.
check_nginx() {
    if systemctl is-active --quiet nginx; then log "INFO" "Nginx is running"; return 0; fi
    log "WARNING" "Nginx is not running. Restarting Nginx once..."
    if ! systemctl restart nginx; then log "ERROR" "Nginx restart failed"; return 1; fi
    if systemctl is-active --quiet nginx; then log "INFO" "Nginx recovered successfully"; return 0; fi
    log "ERROR" "Nginx did not recover after restart"; return 1
}

# Check the website with curl and a 5 second timeout; HTTP 2xx is healthy.
check_http() {
    local code
    if ! code="$(curl --silent --output /dev/null --write-out '%{http_code}' --max-time 5 --url "$HEALTH_URL")"; then
        log "ERROR" "HTTP check failed for $HEALTH_URL (curl error)"; return 1
    fi
    case "$code" in
        2[0-9][0-9]) log "INFO" "HTTP check passed ($code)"; return 0 ;;
        *) log "ERROR" "HTTP check failed for $HEALTH_URL (HTTP $code)"; return 1 ;;
    esac
}

# Run every check so one failure does not hide the others.
main() {
    local result=0
    log "INFO" "Health check started"
    check_resource CPU || result=1
    check_resource Memory || result=1
    check_resource Disk || result=1
    check_nginx || result=1
    check_http || result=1
    if [ "$result" -eq 0 ]; then log "INFO" "Health check completed"
    else log "ERROR" "Health check completed with errors"; fi
    return "$result"
}

main "$@"
