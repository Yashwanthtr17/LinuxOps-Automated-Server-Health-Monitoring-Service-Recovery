# LinuxOps – Automated Server Health Monitoring & Service Recovery

LinuxOps is a small Bash project for Ubuntu/Debian servers. Every five minutes it checks CPU, memory, disk, Nginx, and website health, restarts Nginx once if needed, and writes timestamped logs.

## Project overview

It uses standard Linux tools to check:

- CPU, memory, and root disk (`/`) usage against simple warning thresholds.
- Whether Nginx is running, and whether one restart recovers it.
- Whether `HEALTH_URL` returns an HTTP 2xx response.
- What happened, and when, in a local log file.

It is intended for learning and small servers, not as a full monitoring platform.

## Features

- CPU, memory, and root filesystem checks via `top`, `free`, and `df`.
- Nginx-only recovery: one restart attempt, then a recovery check.
- Website check via `curl` with a five-second timeout and HTTP 2xx check.
- Timestamped logs with `INFO`, `WARNING`, and `ERROR` levels.
- Dedicated Cron job every five minutes; `flock` prevents overlapping runs.
- Weekly log rotation: four compressed copies kept.
- Reinstall-safe setup: root-owned files, existing config content preserved.

## Technology stack

Bash, `top`, `awk`, `free`, `df`, `systemctl`, `curl`, `flock`, Cron, `logrotate`, and `apt-get` on an Ubuntu/Debian systemd host.

## Architecture

```text
Cron (/etc/cron.d/linuxops, every 5 minutes)
  |
  v
flock -n /run/linuxops.lock  (skips overlapping runs)
  |
  v
/opt/linuxops/monitor.sh ---> /opt/linuxops/config.conf
  |-- top / free / df ------> CPU, memory, disk usage
  |-- systemctl ------------> Nginx status; one restart if inactive
  |-- curl -----------------> HEALTH_URL (HTTP 2xx is healthy)
  |
  v
/opt/linuxops/linuxops.log <--- logrotate (separate system timer, weekly)
```

## Project structure

```text
LinuxOps/
├── monitor.sh     # health checks, Nginx recovery, and logging
├── config.conf    # thresholds and health check URL
├── setup.sh       # installs packages, files, Cron job, and log rotation
├── .gitignore     # ignores the runtime log file
└── README.md      # project documentation
```

## Installation

Requirements: Ubuntu/Debian with systemd, `sudo` access, and `apt` with internet access. From the project folder, run:

```bash
sudo bash setup.sh
```

The setup script:

1. Checks root access and systemd.
2. Installs `nginx`, `curl`, `cron`, `logrotate`, `procps`, and `util-linux` with `apt-get`.
3. Copies `monitor.sh` (`755`) and `config.conf` (`600`) to root-owned `/opt/linuxops` (`755`).
4. Keeps an existing `/opt/linuxops/config.conf` on reinstall and only restores root ownership and `600` mode.
5. Writes `/etc/cron.d/linuxops`, a dedicated five-minute Cron job using `flock`. Other Cron files are untouched.
6. Writes `/etc/logrotate.d/linuxops`, then enables and starts `cron` and `nginx`.

## Configuration

The installed config is `/opt/linuxops/config.conf`:

```bash
CPU_THRESHOLD=80
MEMORY_THRESHOLD=80
DISK_THRESHOLD=85
HEALTH_URL=http://localhost
```

- `CPU_THRESHOLD`, `MEMORY_THRESHOLD`, and `DISK_THRESHOLD` must be whole numbers from `1` to `100`. Usage at or above a threshold logs a `WARNING`.
- `HEALTH_URL` is requested for at most five seconds. Only HTTP `2xx` counts as healthy.
- A missing or unsafe config file exits `1`; an invalid threshold or empty URL logs an `ERROR` and exits `2`.

Edit with `sudo nano /opt/linuxops/config.conf`; changes apply on the next run without a restart. `config.conf` is trusted Bash configuration. As root, the monitor only sources it when the file is root-owned with mode `600` and `/opt/linuxops` is root-owned with mode `755`. Do not loosen these permissions. Rerun `sudo bash setup.sh` to repair them; config contents are kept.

## Usage

```bash
sudo /opt/linuxops/monitor.sh           # run all checks now
sudo tail -f /opt/linuxops/linuxops.log # follow the log
```

The Cron job runs every five minutes and discards terminal output because results are written to the log. If the previous run is still active, `flock -n` skips the new one. `logrotate` rotates the log weekly and keeps four compressed copies.

| Exit code | Meaning |
|---|---|
| `0` | Checks completed; warnings are allowed |
| `1` | A check failed, or the config file is missing/unsafe |
| `2` | Configuration values are invalid or could not be loaded |

## Example logs

Example lines (illustration only):

```text
2026-01-15 09:00:01 [INFO] Health check started
2026-01-15 09:00:02 [INFO] CPU usage is 12%
2026-01-15 09:00:02 [WARNING] Memory usage is 83% (threshold: 80%)
2026-01-15 09:00:02 [INFO] Disk usage is 47%
2026-01-15 09:00:02 [WARNING] Nginx is not running. Restarting Nginx once...
2026-01-15 09:00:03 [INFO] Nginx recovered successfully
2026-01-15 09:00:03 [INFO] HTTP check passed (200)
2026-01-15 09:00:03 [INFO] Health check completed
```

A failed check logs `[ERROR]`, for example `HTTP check failed for http://localhost (curl error)`.

## Manual testing

Failure tests stop live services. Perform them only on a dedicated test machine you can safely disrupt.

1. **Normal monitoring.** Run `sudo /opt/linuxops/monitor.sh; echo $?`. Expected: timestamped `INFO` lines and exit code `0`. A `WARNING` is also normal if usage is above a threshold.
2. **Threshold warnings.** On a test machine, temporarily set `CPU_THRESHOLD=1` (or another threshold) with `sudo nano /opt/linuxops/config.conf`, run the monitor, and confirm a `WARNING` when usage is at or above `1%`. Restore your values afterwards.
3. **Nginx failure and recovery.** On a dedicated test machine only, run `sudo systemctl stop nginx`, then `sudo /opt/linuxops/monitor.sh`, then `sudo systemctl is-active nginx`. Expected: a `WARNING`, one restart attempt, `Nginx recovered successfully`, and `active`.
4. **HTTP health check.** Run `curl -I --max-time 5 http://localhost`; expect HTTP `2xx`. To test failure, temporarily set `HEALTH_URL=http://localhost:9`, run the monitor, and expect an HTTP `ERROR` and exit code `1`; then restore the URL.
5. **Cron execution.** Run `cat /etc/cron.d/linuxops` and `sudo systemctl is-active cron`. Expected: the five-minute job and `active`. Watch `sudo tail -f /opt/linuxops/linuxops.log`; a new check should appear every five minutes.
6. **Log generation.** After a run, use `sudo tail -n 12 /opt/linuxops/linuxops.log` and `sudo ls -l /opt/linuxops/linuxops.log`. Expected: timestamped lines in a root-owned file with mode `640`. Check rotation rules without rotating with `sudo logrotate -d /etc/logrotate.d/linuxops`.

## Uninstallation

Remove only LinuxOps files and its scheduled job:

```bash
sudo rm -f /etc/cron.d/linuxops
sudo rm -f /etc/logrotate.d/linuxops
sudo rm -f /run/linuxops.lock
sudo rm -rf /opt/linuxops
```

Installed packages (`nginx`, `cron`, etc.) and running services are left alone. Other Cron and logrotate files are untouched. Remove packages or the cloned folder separately if no longer needed.

## Limitations

- Five-minute schedule and one-second CPU sample can miss short spikes. High usage only logs a warning and does not free resources.
- Nginx only, with one restart attempt per run. Configuration errors and other services are not repaired.
- HTTP check accepts only `2xx`, does not follow redirects, and does not check page content, login, or certificate details.
- Local log file only; there are no email alerts or dashboards. Log rotation depends on the system `logrotate` timer.
- Requires root for setup, Cron, and service control. It is not a high-availability or full monitoring solution.
