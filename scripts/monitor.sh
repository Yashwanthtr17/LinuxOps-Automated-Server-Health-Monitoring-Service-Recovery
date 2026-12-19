#!/bin/bash

set -o pipefail
export LC_ALL=C

APP_DIR="/opt/linuxops"
LOG_FILE="$APP_DIR/logs/monitor.log"

# Load monitoring settings from the installed, root-owned configuration.
# shellcheck source=/dev/null
source "$APP_DIR/config.conf" || exit 1

# Write timestamped logs to the terminal and log file.
log() {
    echo "$(date '+%F %T') $1" | tee -a "$LOG_FILE"
}

# Check that a threshold is a whole number from 1 to 100.
validate_threshold() {
    local name="$1"
    local value="$2"

    if ! [[ "$value" =~ ^[0-9]+$ ]] ||
        [ "$value" -lt 1 ] ||
        [ "$value" -gt 100 ]; then
        log "[ERROR] Invalid $name: $value"
        exit 1
    fi
}

# Compare resource usage with its threshold.
check_usage() {
    local name="$1"
    local usage="$2"
    local threshold="$3"

    if ! [[ "$usage" =~ ^[0-9]+$ ]]; then
        log "[ERROR] Unable to measure $name"
        return 1
    fi

    if [ "$usage" -ge "$threshold" ]; then
        log "[WARNING] $name usage: $usage%"
    else
        log "[OK] $name usage: $usage%"
    fi
}

validate_threshold "CPU_THRESHOLD" "$CPU_THRESHOLD"
validate_threshold "MEMORY_THRESHOLD" "$MEMORY_THRESHOLD"
validate_threshold "DISK_THRESHOLD" "$DISK_THRESHOLD"

log "[INFO] Health check started"

result=0

# CPU usage = 100 - idle percentage.
CPU=$(top -bn2 -d 1 | awk '/^%Cpu/ {
    idle=$8
} END {
    if (idle != "") printf "%.0f", 100-idle
}') || CPU=""

# Memory usage based on available memory.
MEMORY=$(free | awk '/^Mem:/ && $2 > 0 {
    printf "%.0f", ($2-$7)*100/$2
}') || MEMORY=""

# Root filesystem usage.
DISK=$(df -P / | awk 'NR==2 {
    gsub(/%/, "", $5)
    print $5
}') || DISK=""

check_usage "CPU" "$CPU" "$CPU_THRESHOLD" || result=1
check_usage "Memory" "$MEMORY" "$MEMORY_THRESHOLD" || result=1
check_usage "Disk" "$DISK" "$DISK_THRESHOLD" || result=1

# Check network connectivity.
if ping -c 2 -W 2 "$NETWORK_HOST" >/dev/null 2>&1; then
    log "[OK] Network host reachable"
else
    log "[WARNING] Network host not reachable"
fi

log "[INFO] Health check completed"

exit "$result"
