# LinuxOps – Automated Server Health Monitoring & Service Recovery

LinuxOps is a lightweight Linux monitoring and automation project built with Bash, systemd, Cron, Nginx and standard command-line tools. It periodically checks server resources, detects when Nginx is inactive, makes one automated restart attempt, verifies website availability and records timestamped logs with automatic log rotation.

It is designed as a small, readable, production-inspired operations project for Ubuntu servers.

---

## 1. Overview

A root Cron job runs the monitoring script every five minutes. Each run:

1. Acquires a `flock` lock so two monitoring runs cannot overlap.
2. Loads and validates settings from `thresholds.conf`.
3. Checks CPU, memory and root filesystem usage against configurable thresholds.
4. Checks whether the Nginx service is active.
5. If Nginx is inactive, logs an error, restarts Nginx once, and verifies that it became active.
6. Verifies website availability with `curl` (HTTP 2xx response).
7. Prints every log line to the terminal and appends it to the monitoring log file.

Logs are rotated by `logrotate` so the log file does not grow without limit.

---

## 2. Problem Statement

Manual health checks are easy to forget, and a stopped Nginx service can take a website offline before anyone notices. On a small Ubuntu server, administrators need a simple, reliable way to:

- notice high resource usage early,
- detect an inactive Nginx service,
- restore Nginx automatically when possible,
- confirm that the website is actually reachable, and
- keep a clear record of what happened.

LinuxOps solves this with native Linux tools instead of a large monitoring platform.

---

## 3. Project Objectives

- Periodically monitor CPU, memory and root disk utilization.
- Generate clear warnings when configurable thresholds are reached.
- Detect Nginx failures and perform a single automated restart attempt.
- Verify website availability after the service check and any recovery.
- Maintain timestamped logs and prevent uncontrolled log growth.
- Run automatically every five minutes using Cron without overlapping runs.
- Provide a safe, repeatable installer and a confirm-first uninstaller.
- Keep the implementation small, beginner-friendly and easy to maintain.

---

## 4. Features

| Area | Implementation |
|---|---|
| CPU monitoring | Uses `top -bn2 -d 1` and parses the second sample in the C locale. Warning by default at 80%. |
| Memory monitoring | Uses `free -m` and calculates `(total - available) / total`. Warning by default at 80%. |
| Disk monitoring | Uses `df -P /` to monitor root filesystem utilization. Warning by default at 85%. Never deletes files. |
| Service monitoring | Uses `systemctl is-active --quiet nginx`. |
| Automated recovery | Restarts only Nginx, at most once per monitoring run, then verifies with `systemctl is-active`. Never stops or restarts unrelated services and never kills processes. |
| HTTP health check | Uses `curl` against a configurable URL with connect and total timeouts. Any HTTP 2xx response passes. |
| Configuration | Validated `KEY=value` file. Missing files, missing keys, unknown keys and invalid values abort monitoring with exit code 2. Existing installed configuration is preserved during reinstall. |
| Logging | `INFO`, `OK`, `WARNING`, `ERROR` and `ACTION` levels. Each entry includes `YYYY-MM-DD HH:MM:SS`. Printed to the terminal and appended to the log file. |
| Log rotation | Installed as `/etc/logrotate.d/linuxops`: daily or when larger than 1 MB, 7 compressed rotations kept. |
| Overlap protection | `flock -n` on a lock file held for the lifetime of the script. An overlapping run logs a warning and exits cleanly. |
| Scheduled automation | Root Cron entry runs the installed script every five minutes using absolute paths. Reinstalling does not create duplicates and preserves unrelated Cron entries. |
| Installation | Checks for Ubuntu + systemd, installs missing packages with `apt`, sets root-only permissions, enables Nginx and Cron, reports port conflicts on start failure, and displays manual run instructions. |
| Uninstallation | Confirmation prompt, removes only LinuxOps-managed Cron lines, logrotate file and `/opt/linuxops`. Leaves Nginx, Cron, logrotate, packages and unrelated Cron jobs untouched. |

---

## 5. Technology Stack

- Ubuntu Linux
- Bash
- Nginx
- systemd and `systemctl`
- Cron
- `curl`
- `logrotate`
- `flock` (util-linux)
- Standard utilities: `top`, `free`, `df`, `awk`, `grep`, `date`, `ss`, `install`, `mktemp`
- ShellCheck for static analysis
- Git and GitHub for version control and portfolio hosting

No Docker, Kubernetes, Jenkins, Ansible, Terraform, Python, Node.js, databases, Prometheus or Grafana are used.

---

## 6. Architecture

```mermaid
flowchart TD
    A["Cron (root)<br/>every 5 minutes"] --> B["/opt/linuxops/scripts/monitor.sh"]
    M["Manual run<br/>sudo /opt/linuxops/scripts/monitor.sh"] --> B
    B --> C{"flock acquired?"}
    C -- "No" --> D["Log WARNING<br/>skip this run, exit 0"]
    C -- "Yes" --> E["Load and validate<br/>config/thresholds.conf"]
    E -- "Invalid" --> F["Log ERROR<br/>exit 2"]
    E -- "Valid" --> G["Check CPU, memory and disk"]
    G --> H{"Is Nginx active?"}
    H -- "Yes" --> J["HTTP health check with curl"]
    H -- "No" --> I["Log ERROR, restart Nginx once,<br/>verify service state"]
    I --> J
    J --> K["Print to terminal and append to<br/>/opt/linuxops/logs/linuxops.log"]
    K --> L["logrotate rotates logs<br/>daily or above 1 MB, 7 kept"]
```

---

## 7. Project Directory Structure

```text
LinuxOps/
├── scripts/
│   └── monitor.sh          # Monitoring, recovery, logging and locking logic
├── config/
│   └── thresholds.conf     # Configurable thresholds, service, URL and timeout
├── tests/
│   └── test-monitor.sh     # Isolated mock-based automated test suite
├── logs/
│   └── .gitkeep            # Keeps the logs directory in Git
├── install.sh              # Installs and configures LinuxOps on Ubuntu
├── uninstall.sh            # Removes only LinuxOps-managed items after confirmation
├── .gitignore              # Excludes logs, lock files, temp files and editor files
└── README.md               # Project documentation
```

After installation, the files are placed at:

```text
/opt/linuxops/
├── scripts/monitor.sh          # root:root, mode 0750
├── config/thresholds.conf      # root:root, mode 0640
└── logs/                       # root:root, mode 0750
    ├── linuxops.log            # root:root, mode 0640
    └── monitor.lock            # created by the monitor at runtime

/etc/logrotate.d/linuxops       # root:root, mode 0644
```

The monitor also resolves its own directory, so running `scripts/monitor.sh` from the repository uses the repository's `config/` and `logs/` directories.

---

## 8. Prerequisites

- Ubuntu Linux (22.04 or newer recommended) with `systemd` running as PID 1.
- Root privileges through `sudo` for installation and uninstallation.
- `apt` and access to configured Ubuntu package repositories if dependencies are missing.
- Port 80 or 443 available if Nginx needs to listen there; the installer reports conflicts and does not stop unrelated processes.
- For development and testing:
  - Bash 4 or newer
  - `curl`, `flock`, standard coreutils
  - ShellCheck (optional): `sudo apt-get install shellcheck`

The automated tests do not need Nginx, systemd, Cron or root privileges. They use a temporary directory under `${TMPDIR:-/tmp}` and mocked commands.

---

## 9. Installation Instructions

Run the installer from the project directory:

```bash
cd LinuxOps
chmod +x install.sh uninstall.sh scripts/monitor.sh tests/test-monitor.sh
sudo ./install.sh
```

The installer performs these steps:

1. Refuses to run unless it is run as root.
2. Checks that the OS is Ubuntu and that systemd is PID 1.
3. Checks for `nginx`, `curl`, `cron`, `logrotate`, `util-linux`, `procps` and `iproute2`; installs missing packages with `apt-get`.
4. Creates `/opt/linuxops`, `scripts/`, `config/` and `logs/` with `root:root` ownership and restrictive permissions.
5. Installs the monitor script (`0750`) and configuration (`0640`).
6. Preserves an existing `/opt/linuxops/config/thresholds.conf` on repeat installs while re-enforcing its ownership and permissions.
7. Prepares the log file and installs `/etc/logrotate.d/linuxops`.
8. Enables and starts the `cron` service.
9. Enables Nginx and starts it if it is not already running.
   - If Nginx cannot start, the installer checks for listeners on ports 80 and 443 with `ss`, reports any conflicting process, and exits without installing the Cron job. It does not stop unrelated applications.
10. Adds the root Cron job, replacing only previous LinuxOps entries.
11. Displays the installed paths and manual commands.

Re-running `sudo ./install.sh` is safe: it updates the monitor script, keeps your existing configuration, keeps a single LinuxOps Cron entry, and preserves unrelated Cron jobs.

After a successful install, run a manual check:

```bash
sudo /opt/linuxops/scripts/monitor.sh
```

---

## 10. Configuration Instructions

The configuration file is `config/thresholds.conf` in the repository and `/opt/linuxops/config/thresholds.conf` after installation.

```bash
# LinuxOps monitoring configuration
# One KEY=value per line. Do not use quotes or inline comments.
CPU_THRESHOLD=80
MEMORY_THRESHOLD=80
DISK_THRESHOLD=85
SERVICE_NAME=nginx
HEALTH_URL=http://localhost
HTTP_TIMEOUT=5
```

| Setting | Default | Validation | Behavior |
|---|---|---|---|
| `CPU_THRESHOLD` | `80` | Whole number from 1 to 100 | Logs `WARNING` when CPU usage is greater than or equal to this percentage. |
| `MEMORY_THRESHOLD` | `80` | Whole number from 1 to 100 | Logs `WARNING` when `(total - available) / total` is greater than or equal to this percentage. |
| `DISK_THRESHOLD` | `85` | Whole number from 1 to 100 | Logs `WARNING` when root filesystem (`/`) usage is greater than or equal to this percentage. |
| `SERVICE_NAME` | `nginx` | Must be exactly `nginx` | Any other value is rejected. Automated recovery is restricted to Nginx. |
| `HEALTH_URL` | `http://localhost` | Must start with `http://` or `https://` and contain no spaces | URL checked by `curl`. Any HTTP 2xx response is considered healthy. |
| `HTTP_TIMEOUT` | `5` | Whole number from 1 to 30 | Used for both `--connect-timeout` and `--max-time` of the `curl` check. |

Configuration rules:

- Blank lines and lines starting with `#` are ignored.
- Each setting must use `KEY=value` without quotes or inline comments.
- Unknown keys, missing required keys, empty values and invalid values are rejected.
- Configuration is parsed as data, not executed as shell code.
- On configuration errors, monitoring stops with exit code `2` and the reason is logged.
- Successful monitoring runs exit `0`, even when threshold warnings were logged. Monitoring errors exit `1`.

To change settings in an installed system, edit the installed file (not the repository copy):

```bash
sudo nano /opt/linuxops/config/thresholds.conf
sudo chown root:root /opt/linuxops/config/thresholds.conf
sudo chmod 0640 /opt/linuxops/config/thresholds.conf
```

Changes are read on the next monitoring run.

For isolated testing only, the monitor honors these optional environment overrides: `LINUXOPS_CONFIG` (configuration file), `LINUXOPS_LOG_FILE` (log file) and `LINUXOPS_LOCK_FILE` (lock file). Leave them unset for normal installation and Cron use.

---

## 11. Manual Execution Commands

Run the installed monitor as root:

```bash
sudo /opt/linuxops/scripts/monitor.sh
echo "Exit code: $?"
```

Or run the repository copy directly (it uses the repository's `config/thresholds.conf` and `logs/linuxops.log`):

```bash
chmod +x scripts/monitor.sh
sudo ./scripts/monitor.sh
```

Useful commands:

```bash
# View recent monitoring logs
sudo tail -n 20 /opt/linuxops/logs/linuxops.log

# Follow logs while testing
sudo tail -f /opt/linuxops/logs/linuxops.log

# Inspect the scheduled root Cron entries
sudo crontab -l

# Check service and website status
systemctl is-active nginx
curl -I --max-time 5 http://localhost
```

Exit codes:

| Code | Meaning |
|---|---|
| `0` | Monitoring completed. Threshold warnings and a recovered Nginx failure are allowed. |
| `1` | A measurement, service check/recovery, HTTP check or logging setup failed. |
| `2` | Configuration file is missing or invalid. |

Log levels: `INFO`, `OK`, `WARNING`, `ERROR`, `ACTION`.

---

## 12. Cron Automation Explanation

The installer adds two lines to the root crontab:

```cron
# LinuxOps: automated server health monitoring
*/5 * * * * /opt/linuxops/scripts/monitor.sh >/dev/null 2>&1
```

- The absolute path to the installed script is used; no repository files are needed after installation.
- The script sets `LC_ALL=C` and appends standard system paths to `PATH`, so commands work in the minimal Cron environment.
- The script writes log lines to `/opt/linuxops/logs/linuxops.log` itself. Cron output is redirected to `/dev/null` so the same entries are not emailed or duplicated.
- The script acquires a non-blocking `flock` on `/opt/linuxops/logs/monitor.lock` using file descriptor 9. If the previous run is still active, the new run logs `[WARNING] Another monitoring run is already in progress; skipping this run`, exits `0`, and lets the next five-minute schedule try again.
- The lock is released automatically by the kernel when the script exits, even if it fails.
- On every install, existing lines matching the LinuxOps marker or Cron job are removed before the two lines are appended. All unrelated Cron jobs are preserved, so repeated installation never creates duplicates.

To check that Cron is working after installation, wait up to five minutes and inspect:

```bash
sudo systemctl status cron --no-pager
sudo tail -n 20 /opt/linuxops/logs/linuxops.log
```

### Log Rotation

The installer writes `/etc/logrotate.d/linuxops`:

```text
/opt/linuxops/logs/*.log {
    daily
    rotate 7
    maxsize 1M
    compress
    delaycompress
    missingok
    notifempty
    create 0640 root root
}
```

Ubuntu's packaged `logrotate` timer/cron handles rotation. Logs are rotated daily, or earlier when they exceed 1 MB, and up to 7 compressed rotations are kept. The monitor opens the log file for each append, so it keeps working after rotation without restarting.

---

## 13. Example Monitoring Logs

All examples below use timestamps for illustration; actual values and timestamps depend on the server.

Healthy server:

```text
2026-01-01 10:00:00 [INFO] Health check started
2026-01-01 10:00:01 [OK] CPU usage: 25%
2026-01-01 10:00:01 [OK] Memory usage: 40%
2026-01-01 10:00:01 [OK] Disk usage: 35%
2026-01-01 10:00:01 [OK] Nginx service is running
2026-01-01 10:00:01 [OK] HTTP health check passed (HTTP 200)
2026-01-01 10:00:01 [INFO] Health check completed
```

Nginx inactive, restarted once and recovered:

```text
2026-01-01 10:05:00 [INFO] Health check started
2026-01-01 10:05:01 [OK] CPU usage: 12%
2026-01-01 10:05:01 [OK] Memory usage: 38%
2026-01-01 10:05:01 [OK] Disk usage: 41%
2026-01-01 10:05:01 [ERROR] Nginx is inactive
2026-01-01 10:05:01 [ACTION] Restarting Nginx
2026-01-01 10:05:02 [OK] Nginx recovered successfully
2026-01-01 10:05:02 [OK] HTTP health check passed (HTTP 200)
2026-01-01 10:05:02 [INFO] Health check completed
```

Resource threshold warnings (run still completes with exit code `0`):

```text
2026-01-01 10:10:01 [WARNING] CPU usage is 92% (threshold: 80%)
2026-01-01 10:10:01 [WARNING] Memory usage is 86% (threshold: 80%)
2026-01-01 10:10:01 [WARNING] Disk usage is 91% (threshold: 85%)
```

Recovery and HTTP failures (run exits with code `1`):

```text
2026-01-01 10:15:01 [ERROR] Nginx is inactive
2026-01-01 10:15:01 [ACTION] Restarting Nginx
2026-01-01 10:15:01 [ERROR] Nginx recovery failed: restart command failed
2026-01-01 10:15:01 [ERROR] HTTP health check failed for http://localhost (curl exit code 7)
2026-01-01 10:15:01 [ERROR] Health check completed with 2 error(s)
```

---

## 14. Service Recovery Demonstration

> **Warning:** Perform this demonstration only on a dedicated Ubuntu test machine or disposable virtual machine. Stopping Nginx interrupts any website it serves. Do not stop Nginx on a production or shared system.

1. Confirm the service is running:

   ```bash
   systemctl is-active nginx
   curl -sS -o /dev/null -w '%{http_code}\n' --max-time 5 http://localhost
   ```

2. Simulate a failure by stopping Nginx:

   ```bash
   sudo systemctl stop nginx
   systemctl is-active nginx || true
   ```

3. Run the monitor manually:

   ```bash
   sudo /opt/linuxops/scripts/monitor.sh
   echo "Exit code: $?"
   ```

4. Verify recovery:

   ```bash
   systemctl is-active nginx
   curl -sS -o /dev/null -w '%{http_code}\n' --max-time 5 http://localhost
   sudo tail -n 20 /opt/linuxops/logs/linuxops.log
   ```

Expected result: the log shows `[ERROR] Nginx is inactive`, `[ACTION] Restarting Nginx`, `[OK] Nginx recovered successfully`, and `[OK] HTTP health check passed (HTTP 200)`. The monitor exits with code `0` when recovery and the HTTP check succeed.

If Cron runs during your manual test, the second run is skipped by `flock` and logs a warning; this is expected.

The automated test suite covers this workflow with a mocked `systemctl` and never stops a real service.

---

## 15. Testing Instructions

Run the automated suite from the repository:

```bash
cd LinuxOps
bash tests/test-monitor.sh
```

Optional direct static checks:

```bash
bash -n scripts/monitor.sh install.sh uninstall.sh tests/test-monitor.sh
shellcheck scripts/monitor.sh install.sh uninstall.sh tests/test-monitor.sh
```

What the test suite does:

- Creates a temporary directory with `mktemp -d` and removes it on exit.
- Places mock `top`, `free`, `df`, `systemctl` and `curl` commands in a temporary `mock-bin` directory that is placed first in `PATH`.
- Runs the real `scripts/monitor.sh` with `LINUXOPS_CONFIG` and `LINUXOPS_LOG_FILE` pointed at temporary files.
- Never stops real services, modifies root's crontab, writes to `/opt/linuxops`, installs packages, or generates CPU, memory or disk load.

Automated test coverage:

1. Bash syntax validation for all four scripts.
2. ShellCheck validation for all four scripts. If `shellcheck` is not installed, this test is reported as `SKIP` and the rest of the suite still runs.
3. Configuration validation: out-of-range threshold, non-Nginx service, missing file, missing key and invalid URL scheme.
4. Custom configuration values: custom CPU threshold, custom health URL and custom timeout are passed to the checks.
5. Resource threshold warnings for CPU, memory and disk.
6. Normal service monitoring: all checks pass, no restart is attempted.
7. Nginx failure detection and successful recovery: exactly one `restart nginx` call, two status checks, site verified afterwards.
8. Unsuccessful service recovery: failed restart command and a service that remains inactive after restart. Confirms only one restart attempt and exit code `1`.
9. HTTP health check failure: non-2xx response (`503`) and connection failure (curl exit code `7`).
10. Measurement failure handling: failed CPU, memory and disk commands are logged as errors while later checks still run.
11. Log generation and append: timestamp/level format, terminal display, and appending across runs without overwriting.
12. Overlapping execution lock: a held `flock` causes the run to log a warning, skip checks and exit `0`.

Expected summary with ShellCheck installed:

```text
Test summary: 12 passed, 0 failed, 0 skipped
```

### Manual Integration Validation on Ubuntu

The automated tests mock system commands, so verify real integration once on an Ubuntu machine with systemd after installing:

```bash
# 1. Check services enabled by the installer
systemctl is-active nginx
systemctl is-active cron

# 2. Check the Cron entry exists exactly once
sudo crontab -l

# 3. Check installed ownership and permissions
sudo stat -c '%U:%G %a %n' /opt/linuxops /opt/linuxops/scripts /opt/linuxops/config /opt/linuxops/logs /opt/linuxops/scripts/monitor.sh /opt/linuxops/config/thresholds.conf /etc/logrotate.d/linuxops

# 4. Dry-run log rotation configuration (does not rotate files)
sudo logrotate -d /etc/logrotate.d/linuxops

# 5. Run manually and inspect the log
sudo /opt/linuxops/scripts/monitor.sh
sudo tail -n 20 /opt/linuxops/logs/linuxops.log

# 6. Wait up to 5 minutes and confirm Cron appended new entries
sudo tail -n 20 /opt/linuxops/logs/linuxops.log
```

Then perform the Nginx recovery demonstration from a dedicated test machine as described in section 14.

---

## 16. Troubleshooting Guide

### Installation says the OS or systemd is unsupported

- Confirm Ubuntu and systemd:

  ```bash
  cat /etc/os-release
  cat /proc/1/comm
  systemctl --version
  ```

- `cat /proc/1/comm` must print `systemd`. Containers or WSL instances without systemd enabled are not supported for the full installation.

### Installer reports an Nginx port conflict

- Inspect listeners on ports 80 and 443:

  ```bash
  sudo ss -ltnp | grep -E ':(80|443)[[:space:]]'
  ```

- The installer does not stop unrelated processes. Stop or reconfigure the conflicting application, then rerun `sudo ./install.sh`.
- If no listener is reported, check Nginx configuration and logs:

  ```bash
  sudo nginx -t
  sudo journalctl -u nginx -n 30 --no-pager
  ```

- After fixing the issue, rerun `sudo ./install.sh`. Existing LinuxOps configuration is preserved and the Cron job is installed once Nginx starts.

### Monitor exits with code 2

- Configuration was missing or invalid. Read the `[ERROR]` line in the terminal output:

  ```bash
  sudo /opt/linuxops/scripts/monitor.sh
  sudo cat /opt/linuxops/config/thresholds.conf
  ```

- Check for typos in keys, values outside allowed ranges, a `SERVICE_NAME` other than `nginx`, quotes, or inline comments.

### Nginx recovery failed

- Inspect the service and its logs:

  ```bash
  sudo systemctl status nginx --no-pager
  sudo nginx -t
  sudo journalctl -u nginx -n 50 --no-pager
  ```

- LinuxOps makes only one restart attempt per run and does not edit Nginx configuration. Fix the underlying problem (for example a bad Nginx config or port conflict); the next scheduled run will try again.

### HTTP health check failed

- Test the URL manually and note the HTTP status or curl exit code:

  ```bash
  curl -v --max-time 5 http://localhost
  ```

- Common curl exit codes: `6` host could not be resolved, `7` connection refused, `28` operation timed out.
- Check `HEALTH_URL` and `HTTP_TIMEOUT` in the installed configuration, and confirm Nginx is listening and returning a 2xx response.
- The HTTP check fails for any non-2xx status and does not follow redirects.

### A run was skipped because another run is in progress

- This is expected overlap protection. Look for:

  ```text
  [WARNING] Another monitoring run is already in progress; skipping this run
  ```

- Check for a slow or stuck run:

  ```bash
  pgrep -af monitor.sh
  ```

- The lock is released automatically when the running monitor exits.

### Logs are not updating

- Check the log file and directory permissions:

  ```bash
  sudo ls -la /opt/linuxops/logs
  sudo tail -n 20 /opt/linuxops/logs/linuxops.log
  ```

- Run the monitor manually to see errors directly; Cron discards terminal output because it is redirected to `/dev/null`.
- Confirm the filesystem is not full: `df -h /`.

### Cron does not seem to run the monitor

- Check the Cron service and root crontab:

  ```bash
  sudo systemctl status cron --no-pager
  sudo crontab -l
  ```

- Run the exact Cron command manually to see errors:

  ```bash
  sudo /opt/linuxops/scripts/monitor.sh
  ```

- Re-run `sudo ./install.sh` if the Cron entry is missing; it does not create duplicate entries.

### Log rotation does not appear to run

- Dry-run the configuration:

  ```bash
  sudo logrotate -d /etc/logrotate.d/linuxops
  ```

- Check Ubuntu's logrotate timer/cron:

  ```bash
  systemctl list-timers --all --no-pager | grep logrotate
  dpkg -l logrotate
  ```

- The monitor must be writing to `/opt/linuxops/logs/linuxops.log` for rotation to matter.

### CPU, memory or disk measurement failed

- Test the underlying commands as the same environment would run them:

  ```bash
  top -bn2 -d 1 | grep '^%Cpu'
  free -m
  df -P /
  ```

- Re-run `sudo ./install.sh` to reinstall missing dependencies.
- Measurement failures for one resource are logged as `[ERROR]` and the remaining checks still run.

---

## 17. Uninstallation Instructions

Run the uninstaller from the project directory:

```bash
cd LinuxOps
chmod +x uninstall.sh
sudo ./uninstall.sh
```

The uninstaller lists exactly what will be removed and asks for confirmation (`[y/N]`). Answering anything other than `y`, `Y`, `yes`, `Yes` or `YES` cancels without making changes.

After confirmation, it removes only:

- The LinuxOps marker and Cron job lines from root's crontab. All unrelated Cron jobs are preserved.
- `/etc/logrotate.d/linuxops`.
- `/opt/linuxops`, including the monitor script, configuration and logs.

It does **not**:

- stop or uninstall Nginx,
- stop or uninstall Cron or logrotate,
- remove installed system packages,
- modify firewall rules or unrelated system configuration.

---

## 18. Current Limitations

- Designed for a single Ubuntu server with systemd, `apt` and Cron; other distributions and init systems are not supported.
- Automated recovery is intentionally limited to Nginx and performs at most one restart per monitoring run. It does not repair configuration, reload other services or kill processes.
- Monitoring is periodic (every five minutes), not real-time. Brief resource spikes or service outages between runs may be missed.
- CPU is measured from a one-second `top` sample, so very short spikes can be missed.
- Memory utilization is based on `total - available` from `free -m`.
- Disk monitoring covers only the root filesystem (`/`); other mounts and inode usage are not checked.
- HTTP checking accepts only 2xx responses, does not follow redirects, and supports no authentication, custom headers or request bodies.
- Alerts exist only as log entries and terminal output; there is no email, chat, pager or dashboard notification.
- Checks run sequentially. A slow HTTP timeout delays later log entries, though overlap protection prevents concurrent runs.
- Log rotation depends on Ubuntu's `logrotate` schedule (daily by default) with a 1 MB size threshold checked when `logrotate` runs.
- The installer configures Nginx and Cron but does not manage firewall rules, TLS certificates or Nginx site configuration.
- Logs and configuration are local plain-text files; there is no central log collection, metrics history or web interface.
- Automated tests use mocked system commands. A real installation, Cron execution and Nginx recovery demonstration must be validated manually on Ubuntu.
