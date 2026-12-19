#!/usr/bin/env bash
#
# LinuxOps - Server Health Monitoring & Service Recovery
#
# Checks CPU, memory and root disk usage, verifies that Nginx is active,
# restarts Nginx once if needed, and verifies website availability with curl.
#
# Exit codes:
#   0 - monitoring completed without errors (threshold warnings are allowed)
#   1 - a measurement, service recovery, HTTP check or logging step failed
#   2 - configuration file is missing or invalid
#
set -euo pipefail

# Keep existing PATH entries first (useful for tests and custom installs) and
# append standard system paths so the script also works in a minimal Cron environment.
export PATH="${PATH:-/usr/bin:/bin}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C

# Resolve paths from this script's location so the same script works from the
# repository and from the installed copy under /opt/linuxops.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"

CONFIG_FILE="${LINUXOPS_CONFIG:-$PROJECT_DIR/config/thresholds.conf}"
LOG_FILE="${LINUXOPS_LOG_FILE:-$PROJECT_DIR/logs/linuxops.log}"
LOG_DIR=""
LOCK_FILE=""

# Configuration values are empty until loaded and validated from CONFIG_FILE.
CPU_THRESHOLD=""
MEMORY_THRESHOLD=""
DISK_THRESHOLD=""
SERVICE_NAME=""
HEALTH_URL=""
HTTP_TIMEOUT=""

# Print a log line to the terminal and append it to the log file.
log_message() {
    local level="$1"
    shift
    local message="$*"
    local timestamp
    local formatted_line

    timestamp="$(date '+%Y-%m-%d %H:%M:%S')"
    formatted_line="$timestamp [$level] $message"

    printf '%s\n' "$formatted_line"
    if ! printf '%s\n' "$formatted_line" >> "$LOG_FILE"; then
        printf 'ERROR: Unable to write to log file: %s\n' "$LOG_FILE" >&2
    fi
}

# Create the log directory if needed and make sure the log file is writable.
initialize_logging() {
    LOG_DIR="$(dirname -- "$LOG_FILE")"
    LOCK_FILE="${LINUXOPS_LOCK_FILE:-$LOG_DIR/monitor.lock}"

    if ! mkdir -p -- "$LOG_DIR"; then
        printf 'ERROR: Unable to create log directory: %s\n' "$LOG_DIR" >&2
        return 1
    fi

    if ! touch -- "$LOG_FILE" 2>/dev/null || [ ! -w "$LOG_FILE" ]; then
        printf 'ERROR: Log file is not writable: %s\n' "$LOG_FILE" >&2
        return 1
    fi

    return 0
}

# Use flock on file descriptor 9 for the lifetime of this script, so two runs
# cannot overlap. The kernel releases the lock automatically when the script exits.
# Returns 0 when locked, 2 when another run holds the lock, 1 on error.
acquire_monitoring_lock() {
    if ! command -v flock >/dev/null 2>&1; then
        log_message "ERROR" "Required command 'flock' was not found"
        return 1
    fi

    if ! : >> "$LOCK_FILE" 2>/dev/null; then
        log_message "ERROR" "Unable to open lock file: $LOCK_FILE"
        return 1
    fi

    exec 9>>"$LOCK_FILE"

    if ! flock -n 9; then
        log_message "WARNING" "Another monitoring run is already in progress; skipping this run"
        return 2
    fi

    return 0
}

# Remove leading and trailing whitespace from a string.
trim() {
    local value="$1"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
}

# Validate a whole number and store it in the variable named by $1.
validate_integer_range() {
    local variable_name="$1"
    local value="$2"
    local minimum="$3"
    local maximum="$4"
    local number

    # Limit the length before arithmetic so extremely large values are rejected safely.
    if ! [[ "$value" =~ ^[0-9]+$ ]] || [ "${#value}" -gt 3 ]; then
        log_message "ERROR" "Invalid $variable_name value '$value' (expected a whole number from $minimum to $maximum)"
        return 1
    fi

    number=$((10#$value))
    if (( number < minimum || number > maximum )); then
        log_message "ERROR" "Invalid $variable_name value '$value' (expected a whole number from $minimum to $maximum)"
        return 1
    fi

    printf -v "$variable_name" '%d' "$number"
}

# Automated recovery is restricted to Nginx by design.
validate_service_name() {
    local value="$1"

    if [ "$value" != "nginx" ]; then
        log_message "ERROR" "Invalid SERVICE_NAME value '$value': automated monitoring and recovery is restricted to nginx"
        return 1
    fi

    SERVICE_NAME="$value"
}

# Only plain HTTP or HTTPS URLs without whitespace are accepted.
validate_health_url() {
    local value="$1"

    if ! [[ "$value" =~ ^https?://[^[:space:]]+$ ]]; then
        log_message "ERROR" "Invalid HEALTH_URL value '$value' (expected an http:// or https:// URL without spaces)"
        return 1
    fi

    HEALTH_URL="$value"
}

# Load and validate KEY=value settings without executing the file as shell code.
load_config() {
    CPU_THRESHOLD=""
    MEMORY_THRESHOLD=""
    DISK_THRESHOLD=""
    SERVICE_NAME=""
    HEALTH_URL=""
    HTTP_TIMEOUT=""

    local line
    local line_number=0
    local key
    local value

    if [ ! -f "$CONFIG_FILE" ]; then
        log_message "ERROR" "Configuration file not found: $CONFIG_FILE"
        return 1
    fi

    if [ ! -r "$CONFIG_FILE" ]; then
        log_message "ERROR" "Configuration file is not readable: $CONFIG_FILE"
        return 1
    fi

    while IFS= read -r line || [ -n "$line" ]; do
        line_number=$((line_number + 1))
        line="${line%$'\r'}"
        line="$(trim "$line")"

        # Skip blank lines and comment lines.
        case "$line" in
            '' | '#'*) continue ;;
        esac

        if [[ "$line" != *=* ]]; then
            log_message "ERROR" "Invalid configuration on line $line_number of $CONFIG_FILE: expected KEY=value"
            return 1
        fi

        key="$(trim "${line%%=*}")"
        value="$(trim "${line#*=}")"

        case "$key" in
            CPU_THRESHOLD | MEMORY_THRESHOLD | DISK_THRESHOLD)
                if ! validate_integer_range "$key" "$value" 1 100; then
                    return 1
                fi
                ;;
            HTTP_TIMEOUT)
                if ! validate_integer_range "$key" "$value" 1 30; then
                    return 1
                fi
                ;;
            SERVICE_NAME)
                if ! validate_service_name "$value"; then
                    return 1
                fi
                ;;
            HEALTH_URL)
                if ! validate_health_url "$value"; then
                    return 1
                fi
                ;;
            *)
                log_message "ERROR" "Unknown configuration key '$key' on line $line_number of $CONFIG_FILE"
                return 1
                ;;
        esac
    done < "$CONFIG_FILE"

    # ${!key} reads the variable whose name is stored in $key.
    for key in CPU_THRESHOLD MEMORY_THRESHOLD DISK_THRESHOLD SERVICE_NAME HEALTH_URL HTTP_TIMEOUT; do
        if [ -z "${!key:-}" ]; then
            log_message "ERROR" "Missing required configuration key: $key"
            return 1
        fi
    done

    return 0
}

# Measure CPU utilization with two top samples in batch mode.
# In the C locale the CPU line is:
#   %Cpu(s): us sy ni id wa hi si st
# Field 8 is idle percentage and field 9 is "id,". The second (last) sample is used.
get_cpu_usage() {
    local usage

    usage="$(top -bn2 -d 1 2>/dev/null | awk '
        /^%Cpu/ {
            if ($9 ~ /^id,?$/ && $8 ~ /^[0-9]+(\.[0-9]+)?$/) {
                idle = $8 + 0
                found = 1
            }
        }
        END {
            if (!found) {
                exit 1
            }
            usage = 100 - idle
            if (usage < 0) usage = 0
            if (usage > 100) usage = 100
            printf "%.0f\n", usage
        }
    ')" || return 1

    if ! [[ "$usage" =~ ^[0-9]+$ ]] || (( usage < 0 || usage > 100 )); then
        return 1
    fi

    printf '%s\n' "$usage"
}

# Calculate memory utilization as (total - available) / total using free.
get_memory_usage() {
    local memory_values
    local total_mb
    local available_mb
    local used_mb
    local usage

    memory_values="$(free -m 2>/dev/null | awk '/^Mem:/ { print $2, $7 }')" || return 1
    read -r total_mb available_mb <<< "$memory_values" || return 1

    if ! [[ "$total_mb" =~ ^[0-9]+$ && "$available_mb" =~ ^[0-9]+$ ]]; then
        return 1
    fi

    if (( total_mb <= 0 || available_mb > total_mb )); then
        return 1
    fi

    used_mb=$((total_mb - available_mb))
    usage=$(( (used_mb * 100 + total_mb / 2) / total_mb ))
    printf '%s\n' "$usage"
}

# Read root filesystem utilization from the POSIX-format df output.
get_disk_usage() {
    local usage

    usage="$(df -P / 2>/dev/null | awk 'NR == 2 { gsub(/%/, "", $5); print $5 }')" || return 1

    if ! [[ "$usage" =~ ^[0-9]+$ ]] || (( usage < 0 || usage > 100 )); then
        return 1
    fi

    printf '%s\n' "$usage"
}

# Log OK below the threshold, or WARNING when usage reaches the threshold.
report_usage() {
    local resource="$1"
    local usage="$2"
    local threshold="$3"

    if (( usage >= threshold )); then
        log_message "WARNING" "$resource usage is ${usage}% (threshold: ${threshold}%)"
    else
        log_message "OK" "$resource usage: ${usage}%"
    fi
}

monitor_cpu() {
    local cpu_usage

    if ! cpu_usage="$(get_cpu_usage)"; then
        log_message "ERROR" "Unable to measure CPU usage"
        return 1
    fi

    report_usage "CPU" "$cpu_usage" "$CPU_THRESHOLD"
    return 0
}

monitor_memory() {
    local memory_usage

    if ! memory_usage="$(get_memory_usage)"; then
        log_message "ERROR" "Unable to measure memory usage"
        return 1
    fi

    report_usage "Memory" "$memory_usage" "$MEMORY_THRESHOLD"
    return 0
}

monitor_disk() {
    local disk_usage

    if ! disk_usage="$(get_disk_usage)"; then
        log_message "ERROR" "Unable to measure disk usage"
        return 1
    fi

    report_usage "Disk" "$disk_usage" "$DISK_THRESHOLD"
    return 0
}

# Restart Nginx once and verify that it became active. Never touches other services.
recover_nginx_service() {
    # Extra safety check: refuse recovery for anything other than Nginx.
    if [ "$SERVICE_NAME" != "nginx" ]; then
        log_message "ERROR" "Automated recovery refused: only nginx may be restarted"
        return 1
    fi

    log_message "ACTION" "Restarting Nginx"

    if ! systemctl restart "$SERVICE_NAME"; then
        log_message "ERROR" "Nginx recovery failed: restart command failed"
        return 1
    fi

    if systemctl is-active --quiet "$SERVICE_NAME"; then
        log_message "OK" "Nginx recovered successfully"
        return 0
    fi

    log_message "ERROR" "Nginx recovery failed: service is still inactive after restart"
    return 1
}

# Verify Nginx is running; attempt one recovery when it is inactive.
check_service() {
    if systemctl is-active --quiet "$SERVICE_NAME"; then
        log_message "OK" "Nginx service is running"
        return 0
    fi

    log_message "ERROR" "Nginx is inactive"

    if recover_nginx_service; then
        return 0
    fi

    return 1
}

# Verify the website returns an HTTP 2xx response within the configured timeout.
check_http_health() {
    local http_code=""
    local curl_status=0

    http_code="$(curl --silent --globoff --output /dev/null --write-out '%{http_code}' \
        --connect-timeout "$HTTP_TIMEOUT" --max-time "$HTTP_TIMEOUT" \
        --url "$HEALTH_URL" 2>/dev/null)" || curl_status=$?

    if [ "$curl_status" -ne 0 ]; then
        log_message "ERROR" "HTTP health check failed for $HEALTH_URL (curl exit code $curl_status)"
        return 1
    fi

    if ! [[ "$http_code" =~ ^[0-9]{3}$ ]]; then
        log_message "ERROR" "HTTP health check failed for $HEALTH_URL (unexpected response '$http_code')"
        return 1
    fi

    if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
        log_message "OK" "HTTP health check passed (HTTP $http_code)"
        return 0
    fi

    log_message "ERROR" "HTTP health check failed for $HEALTH_URL (HTTP $http_code)"
    return 1
}

# Run every check and count failures. A failed check does not stop later checks.
run_monitoring_checks() {
    local error_count=0

    if ! monitor_cpu; then
        error_count=$((error_count + 1))
    fi
    if ! monitor_memory; then
        error_count=$((error_count + 1))
    fi
    if ! monitor_disk; then
        error_count=$((error_count + 1))
    fi
    if ! check_service; then
        error_count=$((error_count + 1))
    fi
    if ! check_http_health; then
        error_count=$((error_count + 1))
    fi

    if (( error_count > 0 )); then
        log_message "ERROR" "Health check completed with $error_count error(s)"
        return 1
    fi

    log_message "INFO" "Health check completed"
    return 0
}

main() {
    # Create new files as owner-only writable (directories 0750, files 0640 with default umask 022).
    umask 027

    if ! initialize_logging; then
        exit 1
    fi

    local lock_status=0
    acquire_monitoring_lock || lock_status=$?
    if [ "$lock_status" -eq 2 ]; then
        # Another run is active; skipping is expected and not an error for Cron.
        exit 0
    fi
    if [ "$lock_status" -ne 0 ]; then
        exit 1
    fi

    if ! load_config; then
        log_message "ERROR" "Configuration validation failed; monitoring aborted"
        exit 2
    fi

    log_message "INFO" "Health check started"

    if ! run_monitoring_checks; then
        exit 1
    fi
}

main "$@"
