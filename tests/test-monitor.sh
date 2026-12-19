#!/usr/bin/env bash
#
# LinuxOps - Automated Test Suite
#
# Runs the real monitor script in a temporary directory with mocked commands.
# The tests never stop real services, touch real Cron jobs, or generate
# CPU, memory or disk load. Everything runs under "${TMPDIR:-/tmp}".
#
set -uo pipefail

export LC_ALL=C

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"

MONITOR_SCRIPT="$PROJECT_DIR/scripts/monitor.sh"
INSTALL_SCRIPT="$PROJECT_DIR/install.sh"
UNINSTALL_SCRIPT="$PROJECT_DIR/uninstall.sh"
TEST_SCRIPT="$PROJECT_DIR/tests/test-monitor.sh"

if ! TEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/linuxops-test.XXXXXX")"; then
    printf 'ERROR: Unable to create a temporary test directory.\n' >&2
    exit 1
fi

MOCK_BIN_DIR="$TEST_TMP/mock-bin"
MOCK_STATE_DIR="$TEST_TMP/mock-state"
TEST_CONFIG="$TEST_TMP/thresholds.conf"
TEST_LOG="$TEST_TMP/linuxops.log"
TEST_OUTPUT="$TEST_TMP/monitor-output.txt"
TEST_LOCK_FILE="$TEST_TMP/monitor.lock"

TESTS_PASSED=0
TESTS_FAILED=0
TESTS_SKIPPED=0
CURRENT_TEST_FAILURES=0
LAST_EXIT_CODE=0

cleanup() {
    rm -rf -- "$TEST_TMP"
}

trap cleanup EXIT

record_failure() {
    CURRENT_TEST_FAILURES=$((CURRENT_TEST_FAILURES + 1))
    printf '      - %s\n' "$1"
}

assert_exit_code() {
    local expected="$1"

    if [ "$LAST_EXIT_CODE" -ne "$expected" ]; then
        record_failure "expected exit code $expected, got $LAST_EXIT_CODE"
        return 1
    fi
    return 0
}

assert_equals() {
    local expected="$1"
    local actual="$2"
    local description="$3"

    if [ "$expected" != "$actual" ]; then
        record_failure "$description (expected '$expected', got '$actual')"
        return 1
    fi
    return 0
}

assert_file_contains() {
    local file="$1"
    local pattern="$2"
    local description="${3:-}"

    if [ -z "$description" ]; then
        description="file contains '$pattern'"
    fi

    if ! grep -Fq -- "$pattern" "$file" 2>/dev/null; then
        record_failure "$description (missing: $pattern)"
        return 1
    fi
    return 0
}

assert_file_not_contains() {
    local file="$1"
    local pattern="$2"
    local description="${3:-}"

    if [ -z "$description" ]; then
        description="file does not contain '$pattern'"
    fi

    if grep -Fq -- "$pattern" "$file" 2>/dev/null; then
        record_failure "$description (unexpected: $pattern)"
        return 1
    fi
    return 0
}

assert_log_contains() {
    local pattern="$1"
    local description="${2:-}"

    if [ -z "$description" ]; then
        description="log contains '$pattern'"
    fi

    assert_file_contains "$TEST_LOG" "$pattern" "$description"
}

assert_log_not_contains() {
    local pattern="$1"
    local description="${2:-}"

    if [ -z "$description" ]; then
        description="log does not contain '$pattern'"
    fi

    assert_file_not_contains "$TEST_LOG" "$pattern" "$description"
}

assert_output_contains() {
    local pattern="$1"
    local description="${2:-}"

    if [ -z "$description" ]; then
        description="terminal output contains '$pattern'"
    fi

    assert_file_contains "$TEST_OUTPUT" "$pattern" "$description"
}

create_mock_commands() {
    mkdir -p -- "$MOCK_BIN_DIR" || return 1

    cat > "$MOCK_BIN_DIR/top" <<'MOCK'
#!/usr/bin/env bash
state_dir="${MOCK_STATE_DIR:?}"

if [ -f "$state_dir/top.fail" ]; then
    printf 'mock top: simulated failure\n' >&2
    exit 1
fi

idle="$(cat "$state_dir/cpu_idle")"
printf 'top - mock sample\n'
printf '%%Cpu(s):  0.0 us,  0.0 sy,  0.0 ni, %s id,  0.0 wa,  0.0 hi,  0.0 si,  0.0 st\n' "$idle"
printf '%%Cpu(s):  0.0 us,  0.0 sy,  0.0 ni, %s id,  0.0 wa,  0.0 hi,  0.0 si,  0.0 st\n' "$idle"
MOCK

    cat > "$MOCK_BIN_DIR/free" <<'MOCK'
#!/usr/bin/env bash
state_dir="${MOCK_STATE_DIR:?}"

if [ -f "$state_dir/free.fail" ]; then
    printf 'mock free: simulated failure\n' >&2
    exit 1
fi

total_mb="$(cat "$state_dir/memory_total_mb")"
available_mb="$(cat "$state_dir/memory_available_mb")"
printf '              total        used        free      shared  buff/cache   available\n'
printf 'Mem:          %s         100         100           0         100       %s\n' "$total_mb" "$available_mb"
MOCK

    cat > "$MOCK_BIN_DIR/df" <<'MOCK'
#!/usr/bin/env bash
state_dir="${MOCK_STATE_DIR:?}"

if [ -f "$state_dir/df.fail" ]; then
    printf 'mock df: simulated failure\n' >&2
    exit 1
fi

disk_percent="$(cat "$state_dir/disk_percent")"
printf 'Filesystem     1024-blocks      Used Available Capacity Mounted on\n'
printf '/dev/mockroot        100000     50000     50000      %s%% /\n' "$disk_percent"
MOCK

    cat > "$MOCK_BIN_DIR/systemctl" <<'MOCK'
#!/usr/bin/env bash
state_dir="${MOCK_STATE_DIR:?}"
printf '%s\n' "$*" >> "$state_dir/systemctl.calls"

action="${1:-}"
case "$action" in
    is-active)
        if [ "$(cat "$state_dir/service_state")" = "active" ]; then
            exit 0
        fi
        exit 3
        ;;
    restart)
        service="${2:-}"
        if [ "$service" != "nginx" ]; then
            printf 'mock systemctl: refusing unexpected service %s\n' "$service" >&2
            exit 1
        fi
        if [ -f "$state_dir/systemctl.restart_fail" ]; then
            exit 1
        fi
        if [ -f "$state_dir/systemctl.restart_stays_inactive" ]; then
            printf 'inactive\n' > "$state_dir/service_state"
            exit 0
        fi
        printf 'active\n' > "$state_dir/service_state"
        exit 0
        ;;
    *)
        printf 'mock systemctl: unexpected action %s\n' "$action" >&2
        exit 1
        ;;
esac
MOCK

    cat > "$MOCK_BIN_DIR/curl" <<'MOCK'
#!/usr/bin/env bash
state_dir="${MOCK_STATE_DIR:?}"
mode="$(cat "$state_dir/curl_mode")"
printf '%s\n' "$*" >> "$state_dir/curl.calls"

case "$mode" in
    200)
        printf '200'
        exit 0
        ;;
    503)
        printf '503'
        exit 0
        ;;
    connection_failed)
        exit 7
        ;;
    *)
        printf 'mock curl: unexpected mode %s\n' "$mode" >&2
        exit 1
        ;;
esac
MOCK

    chmod +x \
        "$MOCK_BIN_DIR/top" \
        "$MOCK_BIN_DIR/free" \
        "$MOCK_BIN_DIR/df" \
        "$MOCK_BIN_DIR/systemctl" \
        "$MOCK_BIN_DIR/curl"
}

write_config_file() {
    local file="$1"
    local cpu_threshold="${2:-80}"
    local memory_threshold="${3:-80}"
    local disk_threshold="${4:-85}"
    local service_name="${5:-nginx}"
    local health_url="${6:-http://localhost}"
    local http_timeout="${7:-5}"

    {
        printf '# Temporary configuration generated by test-monitor.sh\n'
        printf 'CPU_THRESHOLD=%s\n' "$cpu_threshold"
        printf 'MEMORY_THRESHOLD=%s\n' "$memory_threshold"
        printf 'DISK_THRESHOLD=%s\n' "$disk_threshold"
        printf 'SERVICE_NAME=%s\n' "$service_name"
        printf 'HEALTH_URL=%s\n' "$health_url"
        printf 'HTTP_TIMEOUT=%s\n' "$http_timeout"
    } > "$file"
}

# Healthy defaults: CPU 25%, memory 40%, disk 35%, Nginx active, HTTP 200.
reset_mock_state() {
    rm -rf -- "$MOCK_STATE_DIR"
    mkdir -p -- "$MOCK_STATE_DIR"

    printf '75.0\n' > "$MOCK_STATE_DIR/cpu_idle"
    printf '1000\n' > "$MOCK_STATE_DIR/memory_total_mb"
    printf '600\n' > "$MOCK_STATE_DIR/memory_available_mb"
    printf '35\n' > "$MOCK_STATE_DIR/disk_percent"
    printf 'active\n' > "$MOCK_STATE_DIR/service_state"
    printf '200\n' > "$MOCK_STATE_DIR/curl_mode"
}

reset_test_environment() {
    reset_mock_state
    write_config_file "$TEST_CONFIG"
    rm -f -- "$TEST_LOG" "$TEST_OUTPUT" "$TEST_LOCK_FILE"
}

run_monitor() {
    local config_file="${1:-$TEST_CONFIG}"
    local log_file="${2:-$TEST_LOG}"

    MOCK_STATE_DIR="$MOCK_STATE_DIR" \
    PATH="$MOCK_BIN_DIR:$PATH" \
    LINUXOPS_CONFIG="$config_file" \
    LINUXOPS_LOG_FILE="$log_file" \
    bash "$MONITOR_SCRIPT" > "$TEST_OUTPUT" 2>&1
    LAST_EXIT_CODE=$?
}

test_bash_syntax() {
    local script

    for script in "$MONITOR_SCRIPT" "$INSTALL_SCRIPT" "$UNINSTALL_SCRIPT" "$TEST_SCRIPT"; do
        if ! bash -n "$script"; then
            record_failure "bash -n reported a syntax error in $script"
        fi
    done
}

test_shellcheck() {
    local script

    for script in "$MONITOR_SCRIPT" "$INSTALL_SCRIPT" "$UNINSTALL_SCRIPT" "$TEST_SCRIPT"; do
        if ! shellcheck "$script"; then
            record_failure "ShellCheck reported issues in $script"
        fi
    done
}

test_configuration_validation() {
    # Threshold outside the allowed range.
    reset_test_environment
    write_config_file "$TEST_CONFIG" 150 80 85 nginx http://localhost 5
    run_monitor
    assert_exit_code 2
    assert_log_contains "Invalid CPU_THRESHOLD value '150'"

    # Recovery must be restricted to Nginx.
    reset_test_environment
    write_config_file "$TEST_CONFIG" 80 80 85 apache2 http://localhost 5
    run_monitor
    assert_exit_code 2
    assert_log_contains "Invalid SERVICE_NAME value 'apache2'"

    # Missing configuration file.
    reset_test_environment
    rm -f -- "$TEST_CONFIG"
    run_monitor
    assert_exit_code 2
    assert_log_contains "Configuration file not found"

    # Missing required key.
    reset_test_environment
    printf 'CPU_THRESHOLD=80\nMEMORY_THRESHOLD=80\nDISK_THRESHOLD=85\nSERVICE_NAME=nginx\nHTTP_TIMEOUT=5\n' > "$TEST_CONFIG"
    run_monitor
    assert_exit_code 2
    assert_log_contains "Missing required configuration key: HEALTH_URL"

    # Invalid URL scheme.
    reset_test_environment
    write_config_file "$TEST_CONFIG" 80 80 85 nginx ftp://localhost 5
    run_monitor
    assert_exit_code 2
    assert_log_contains "Invalid HEALTH_URL value 'ftp://localhost'"

    # Monitoring must not start when configuration is rejected.
    assert_log_not_contains "[INFO] Health check started"
}

test_custom_configuration() {
    reset_test_environment
    write_config_file "$TEST_CONFIG" 20 80 85 nginx http://127.0.0.1:8080/health 3
    run_monitor
    assert_exit_code 0
    assert_log_contains "[WARNING] CPU usage is 25% (threshold: 20%)"
    assert_file_contains "$MOCK_STATE_DIR/curl.calls" "--url http://127.0.0.1:8080/health"
    assert_file_contains "$MOCK_STATE_DIR/curl.calls" "--max-time 3"
    assert_file_contains "$MOCK_STATE_DIR/curl.calls" "--connect-timeout 3"
}

test_resource_threshold_warnings() {
    reset_test_environment
    printf '10.0\n' > "$MOCK_STATE_DIR/cpu_idle"
    printf '100\n' > "$MOCK_STATE_DIR/memory_available_mb"
    printf '92\n' > "$MOCK_STATE_DIR/disk_percent"
    run_monitor

    assert_exit_code 0
    assert_log_contains "[WARNING] CPU usage is 90% (threshold: 80%)"
    assert_log_contains "[WARNING] Memory usage is 90% (threshold: 80%)"
    assert_log_contains "[WARNING] Disk usage is 92% (threshold: 85%)"
    assert_log_contains "[INFO] Health check completed"
}

test_normal_service_monitoring() {
    reset_test_environment
    run_monitor

    assert_exit_code 0
    assert_log_contains "[INFO] Health check started"
    assert_log_contains "[OK] CPU usage: 25%"
    assert_log_contains "[OK] Memory usage: 40%"
    assert_log_contains "[OK] Disk usage: 35%"
    assert_log_contains "[OK] Nginx service is running"
    assert_log_contains "[OK] HTTP health check passed (HTTP 200)"
    assert_log_contains "[INFO] Health check completed"
    assert_log_not_contains "[ACTION]"

    if grep -Fq "restart" "$MOCK_STATE_DIR/systemctl.calls" 2>/dev/null; then
        record_failure "restart was called even though Nginx was already active"
    fi
}

test_nginx_failure_and_recovery() {
    reset_test_environment
    printf 'inactive\n' > "$MOCK_STATE_DIR/service_state"
    run_monitor

    assert_exit_code 0
    assert_log_contains "[ERROR] Nginx is inactive"
    assert_log_contains "[ACTION] Restarting Nginx"
    assert_log_contains "[OK] Nginx recovered successfully"
    assert_log_contains "[OK] HTTP health check passed (HTTP 200)"
    assert_log_contains "[INFO] Health check completed"
    assert_equals "active" "$(cat "$MOCK_STATE_DIR/service_state")" "service state after recovery"
    assert_equals "1" "$(grep -c '^restart ' "$MOCK_STATE_DIR/systemctl.calls")" "restart attempt count"
    assert_equals "2" "$(grep -c '^is-active ' "$MOCK_STATE_DIR/systemctl.calls")" "status check count"

    if grep -Fvq "nginx" "$MOCK_STATE_DIR/systemctl.calls"; then
        record_failure "systemctl was called for an unexpected service"
    fi
}

test_unsuccessful_service_recovery() {
    # The restart command itself fails.
    reset_test_environment
    printf 'inactive\n' > "$MOCK_STATE_DIR/service_state"
    touch "$MOCK_STATE_DIR/systemctl.restart_fail"
    run_monitor

    assert_exit_code 1
    assert_log_contains "[ERROR] Nginx is inactive"
    assert_log_contains "[ACTION] Restarting Nginx"
    assert_log_contains "[ERROR] Nginx recovery failed: restart command failed"
    assert_log_contains "[ERROR] Health check completed with 1 error(s)"
    assert_equals "1" "$(grep -c '^restart ' "$MOCK_STATE_DIR/systemctl.calls")" "restart attempt count after failed restart"
    assert_equals "inactive" "$(cat "$MOCK_STATE_DIR/service_state")" "service state after failed restart"

    # The restart command returns success, but Nginx is still inactive.
    reset_test_environment
    printf 'inactive\n' > "$MOCK_STATE_DIR/service_state"
    touch "$MOCK_STATE_DIR/systemctl.restart_stays_inactive"
    run_monitor

    assert_exit_code 1
    assert_log_contains "[ERROR] Nginx recovery failed: service is still inactive after restart"
    assert_log_contains "[ERROR] Health check completed with 1 error(s)"
    assert_equals "1" "$(grep -c '^restart ' "$MOCK_STATE_DIR/systemctl.calls")" "only one restart attempt is allowed per run"
}

test_http_health_check_failure() {
    # The website responds, but not with a 2xx status.
    reset_test_environment
    printf '503\n' > "$MOCK_STATE_DIR/curl_mode"
    run_monitor

    assert_exit_code 1
    assert_log_contains "[OK] Nginx service is running"
    assert_log_contains "[ERROR] HTTP health check failed for http://localhost (HTTP 503)"
    assert_log_contains "[ERROR] Health check completed with 1 error(s)"

    # curl cannot connect to the website.
    reset_test_environment
    printf 'connection_failed\n' > "$MOCK_STATE_DIR/curl_mode"
    run_monitor

    assert_exit_code 1
    assert_log_contains "[ERROR] HTTP health check failed for http://localhost (curl exit code 7)"
    assert_log_contains "[ERROR] Health check completed with 1 error(s)"
}

test_measurement_failure_handling() {
    reset_test_environment
    touch "$MOCK_STATE_DIR/top.fail" "$MOCK_STATE_DIR/free.fail" "$MOCK_STATE_DIR/df.fail"
    run_monitor

    assert_exit_code 1
    assert_log_contains "[ERROR] Unable to measure CPU usage"
    assert_log_contains "[ERROR] Unable to measure memory usage"
    assert_log_contains "[ERROR] Unable to measure disk usage"
    # Later checks still run after a measurement failure.
    assert_log_contains "[OK] Nginx service is running"
    assert_log_contains "[OK] HTTP health check passed (HTTP 200)"
    assert_log_contains "[ERROR] Health check completed with 3 error(s)"
}

test_log_generation() {
    local lines_before
    local lines_after
    local first_line

    reset_test_environment
    run_monitor

    if [ ! -s "$TEST_LOG" ]; then
        record_failure "log file was not created or is empty: $TEST_LOG"
        return 0
    fi

    if grep -Evq '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} \[(INFO|OK|WARNING|ERROR|ACTION)\] .+$' "$TEST_LOG"; then
        record_failure "every log line must contain a timestamp, a valid level and a message"
    fi

    # Log entries are displayed in the terminal as well as appended to the file.
    assert_output_contains "[INFO] Health check started"
    assert_output_contains "[OK] CPU usage: 25%"

    lines_before="$(grep -c '' "$TEST_LOG")"
    first_line="$(head -n 1 "$TEST_LOG")"

    run_monitor
    lines_after="$(grep -c '' "$TEST_LOG")"

    assert_equals "$((lines_before * 2))" "$lines_after" "second run appends the same number of log entries"
    assert_equals "$first_line" "$(head -n 1 "$TEST_LOG")" "first log entry is preserved after the second run"
}

test_overlapping_execution_lock() {
    local lock_ready="$TEST_TMP/lock-ready"
    local lock_pid
    local waited=0

    reset_test_environment
    rm -f -- "$lock_ready"

    # Hold the same lock file the monitor uses, like a slow concurrent run would.
    (
        exec 9>>"$TEST_LOCK_FILE"
        flock 9 || exit 1
        : > "$lock_ready"
        exec sleep 30
    ) &
    lock_pid=$!

    while [ ! -f "$lock_ready" ] && [ "$waited" -lt 50 ]; do
        sleep 0.1
        waited=$((waited + 1))
    done

    if [ ! -f "$lock_ready" ]; then
        record_failure "could not acquire the test lock with flock"
        kill "$lock_pid" 2>/dev/null || true
        wait "$lock_pid" 2>/dev/null || true
        return 0
    fi

    run_monitor

    kill "$lock_pid" 2>/dev/null || true
    wait "$lock_pid" 2>/dev/null || true

    assert_exit_code 0
    assert_log_contains "[WARNING] Another monitoring run is already in progress; skipping this run"
    assert_log_not_contains "[INFO] Health check started"

    if [ -f "$MOCK_STATE_DIR/systemctl.calls" ]; then
        record_failure "service checks ran even though another monitoring run held the lock"
    fi
}

run_test() {
    local test_name="$1"
    local test_function="$2"

    CURRENT_TEST_FAILURES=0
    "$test_function"

    if [ "$CURRENT_TEST_FAILURES" -eq 0 ]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        printf 'PASS  %s\n' "$test_name"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        printf 'FAIL  %s (%d failed assertion(s))\n' "$test_name" "$CURRENT_TEST_FAILURES"
    fi
}

main() {
    if ! create_mock_commands; then
        printf 'ERROR: Unable to create mock commands in %s\n' "$MOCK_BIN_DIR" >&2
        exit 1
    fi

    printf 'LinuxOps test suite (isolated mocks; real services are not touched)\n\n'

    run_test "Bash syntax validation" test_bash_syntax

    if command -v shellcheck >/dev/null 2>&1; then
        run_test "ShellCheck validation" test_shellcheck
    else
        printf 'SKIP  ShellCheck validation (shellcheck is not installed)\n'
        TESTS_SKIPPED=$((TESTS_SKIPPED + 1))
    fi

    run_test "Configuration validation" test_configuration_validation
    run_test "Custom configuration values" test_custom_configuration
    run_test "Resource threshold warnings" test_resource_threshold_warnings
    run_test "Normal service monitoring" test_normal_service_monitoring
    run_test "Nginx failure detection and recovery" test_nginx_failure_and_recovery
    run_test "Unsuccessful service recovery" test_unsuccessful_service_recovery
    run_test "HTTP health check failure" test_http_health_check_failure
    run_test "Measurement failure handling" test_measurement_failure_handling
    run_test "Log generation and append" test_log_generation
    run_test "Overlapping execution lock" test_overlapping_execution_lock

    printf '\nTest summary: %d passed, %d failed, %d skipped\n' "$TESTS_PASSED" "$TESTS_FAILED" "$TESTS_SKIPPED"

    if [ "$TESTS_FAILED" -gt 0 ]; then
        return 1
    fi
    return 0
}

main "$@"
