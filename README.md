# LinuxOps – Automated Server Health Monitoring & Service Recovery

LinuxOps is a small Bash project for Ubuntu servers. It monitors CPU, memory, disk, Nginx and website availability, restarts Nginx when it is inactive, and writes logs that are rotated automatically. Cron runs it every five minutes.

## 1. Overview

Each run locks itself with `flock`, loads validated settings, checks system resources, checks Nginx (restarting it once if needed), verifies the website with `curl`, and logs the result to the terminal and to `/opt/linuxops/logs/linuxops.log`.

## 2. Problem Statement

Manual server checks are easy to forget, and a stopped Nginx service can take a website offline unnoticed. LinuxOps automates basic health checks and first-level recovery using native Linux tools.

## 3. Objectives

- Monitor CPU, memory and root disk usage against configurable limits.
- Detect an inactive Nginx service and restart it once automatically.
- Verify website availability after the service check.
- Keep simple logs with rotation and prevent overlapping runs.

## 4. Features

- CPU, memory and disk warnings (`80%`, `80%`, `85%` defaults).
- Nginx check with one restart attempt and status verification; recovery is restricted to Nginx.
- HTTP 2xx health check using `curl` with configurable URL and timeout.
- Validated `KEY=value` configuration; existing config is preserved on reinstall.
- Timestamped logs with `INFO`, `OK`, `WARNING`, `ERROR` and `ACTION` levels.
- `flock` overlap protection and `logrotate` log rotation.
- Root Cron job every five minutes; reinstalling does not create duplicates.
- Installer and confirm-first uninstaller that touch only LinuxOps-managed items.

## 5. Technology Stack

Ubuntu Linux, Bash, Nginx, systemd/`systemctl`, Cron, `curl`, `logrotate`, `flock`, `top`, `free`, `df`, `awk`, ShellCheck, Git.

## 6. Architecture

```mermaid
flowchart TD
    Cron["Cron (every 5 min)"] --> Monitor["monitor.sh"]
    Manual["Manual run"] --> Monitor
    Monitor --> Lock{"flock free?"}
    Lock -- "No" --> Skip["Log warning and exit 0"]
    Lock -- "Yes" --> Config["Load and validate thresholds.conf"]
    Config --> Checks["CPU, memory and disk checks"]
    Checks --> Nginx{"Nginx active?"}
    Nginx -- "Yes" --> HTTP["curl HTTP health check"]
    Nginx -- "No" --> Restart["Restart Nginx once and verify"]
    Restart --> HTTP
    HTTP --> Logs["Terminal + logs/linuxops.log"]
    Logs --> Rotate["logrotate"]
```

## 7. Project Directory Structure

```text
LinuxOps/
├── scripts/
│   └── monitor.sh
├── config/
│   └── thresholds.conf
├── tests/
│   └── test-monitor.sh
├── logs/
│   └── .gitkeep
├── install.sh
├── uninstall.sh
├── .gitignore
└── README.md
```

Installation copies the script, config and logs directory under `/opt/linuxops`, adds `/etc/logrotate.d/linuxops`, and adds the root Cron entry.

## 8. Prerequisites

- Ubuntu Linux with `systemd` (PID 1).
- Root access through `sudo`.
- `nginx`, `curl`, `cron`, `logrotate`, `util-linux`, `procps` and `iproute2` (installed by `install.sh` if missing).
- ShellCheck is optional: `sudo apt-get install shellcheck`.

## 9. Installation Instructions

```bash
chmod +x install.sh uninstall.sh scripts/monitor.sh tests/test-monitor.sh
sudo ./install.sh
```

The installer checks Ubuntu/systemd, installs missing packages with `apt`, copies files to `/opt/linuxops` with `root`-only permissions, configures log rotation, enables Cron and Nginx, and installs the Cron job.

- Re-running the installer preserves `/opt/linuxops/config/thresholds.conf` and does not duplicate the Cron entry.
- If Nginx cannot start, the installer reports any process listening on port 80 or 443 and exits without stopping other services or adding the Cron job.

## 10. Configuration Instructions

Edit `/opt/linuxops/config/thresholds.conf` (repository copy: `config/thresholds.conf`):

```conf
CPU_THRESHOLD=80
MEMORY_THRESHOLD=80
DISK_THRESHOLD=85
SERVICE_NAME=nginx
HEALTH_URL=http://localhost
HTTP_TIMEOUT=5
```

- Use `KEY=value` lines only; no quotes or inline comments.
- Thresholds must be whole numbers from 1 to 100. `HTTP_TIMEOUT` is 1 to 30.
- `SERVICE_NAME` must be `nginx`. `HEALTH_URL` must start with `http://` or `https://`.
- Missing or invalid settings log an error and exit with code `2`. Changes apply on the next run.

## 11. Manual Execution Commands

```bash
sudo /opt/linuxops/scripts/monitor.sh
sudo tail -n 20 /opt/linuxops/logs/linuxops.log
sudo crontab -l
```

Exit codes: `0` = completed (warnings allowed), `1` = monitoring error, `2` = invalid configuration.

## 12. Cron Automation Explanation

The installer adds this entry to root's crontab:

```cron
# LinuxOps: automated server health monitoring
*/5 * * * * /opt/linuxops/scripts/monitor.sh >/dev/null 2>&1
```

- The script uses its own location, sets `LC_ALL=C`, and adds standard system paths for the Cron environment.
- `flock -n` on `/opt/linuxops/logs/monitor.lock` skips a run if the previous one is still active.
- Only previous LinuxOps Cron lines are replaced; unrelated Cron jobs are kept.
- `/etc/logrotate.d/linuxops` rotates logs daily or above 1 MB, keeping 7 compressed copies.

## 13. Example Monitoring Logs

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

Nginx inactive and recovered:

```text
2026-01-01 10:05:01 [ERROR] Nginx is inactive
2026-01-01 10:05:01 [ACTION] Restarting Nginx
2026-01-01 10:05:02 [OK] Nginx recovered successfully
2026-01-01 10:05:02 [OK] HTTP health check passed (HTTP 200)
2026-01-01 10:05:02 [INFO] Health check completed
```

## 14. Service Recovery Demonstration

Run this only on a dedicated test machine or VM. Stopping Nginx interrupts any site it serves.

```bash
sudo systemctl stop nginx
sudo /opt/linuxops/scripts/monitor.sh
systemctl is-active nginx
curl -sS -o /dev/null -w '%{http_code}\n' --max-time 5 http://localhost
sudo tail -n 20 /opt/linuxops/logs/linuxops.log
```

The log should show `Nginx is inactive`, `Restarting Nginx`, `Nginx recovered successfully`, and `HTTP health check passed (HTTP 200)`.

## 15. Testing Instructions

```bash
bash -n scripts/monitor.sh install.sh uninstall.sh tests/test-monitor.sh
shellcheck scripts/monitor.sh install.sh uninstall.sh tests/test-monitor.sh
bash tests/test-monitor.sh
```

The test script uses temporary mock commands for `top`, `free`, `df`, `systemctl` and `curl`. It does not stop real services, change Cron or generate system load. It covers syntax, ShellCheck, config validation, threshold warnings, normal monitoring, Nginx detection/recovery, recovery and HTTP failures, measurement failures, logging and `flock`.

Expected result with ShellCheck installed: `12 passed, 0 failed, 0 skipped`. Real installation, Cron execution and Nginx recovery should be verified once on an Ubuntu machine.

## 16. Troubleshooting Guide

| Problem | What to check |
|---|---|
| Monitor exits with code `2` | Run it manually and check `thresholds.conf` for missing keys, invalid values, quotes or inline comments. |
| Nginx fails to start during install | Run `sudo nginx -t`, `sudo journalctl -u nginx -n 30`, and `sudo ss -ltnp` to find a port 80/443 conflict. Fix it and rerun `sudo ./install.sh`. |
| Nginx recovery failed | Run `sudo systemctl status nginx` and check Nginx configuration/logs. Only one restart is attempted per run. |
| HTTP health check failed | Run `curl -v --max-time 5 http://localhost`; confirm `HEALTH_URL`, Nginx status and a 2xx response. |
| Run skipped by lock | Another monitor run is active. Check with `pgrep -af monitor.sh`. |
| Cron does not run | Check `sudo systemctl status cron`, `sudo crontab -l`, and run the monitor manually. |
| Logs are not rotating | Test with `sudo logrotate -d /etc/logrotate.d/linuxops` and check `/opt/linuxops/logs`. |

## 17. Uninstallation Instructions

```bash
sudo ./uninstall.sh
```

The uninstaller asks for confirmation, then removes only the LinuxOps Cron lines, `/etc/logrotate.d/linuxops` and `/opt/linuxops`. Nginx, Cron, logrotate, installed packages and unrelated Cron jobs are left untouched.

## 18. Current Limitations

- Checks run every five minutes and CPU uses a one-second `top` sample, so short spikes can be missed.
- Supports Ubuntu with systemd and monitors only Nginx, the root filesystem `/`, and HTTP 2xx responses (no redirects or authentication).
- Recovery is limited to one Nginx restart; it does not fix configuration problems.
- No email or dashboard alerts; results are stored only in the local log file.
