# LinuxOps – Linux Server Monitoring, Automation & Self-Healing

LinuxOps is a lightweight Linux automation project built using Bash scripting. It monitors server resources, checks network connectivity, automatically recovers Nginx, creates backups, generates system health reports and monitors system logs.

The project uses native Linux tools and Cron to automate routine server administration tasks.

## Features

- CPU, memory and disk utilization monitoring
- Network connectivity checks
- Nginx service monitoring and automatic recovery
- HTTP website availability checks
- Automated local backups
- Daily system health reports
- System error and failed SSH login monitoring
- Scheduled automation using Cron
- Timestamped logging and log rotation

## Technology Stack

Linux, Ubuntu, Bash, systemd, Cron, SSH, Git, Nginx, ShellCheck.

## Architecture

```mermaid
flowchart TD
    A[Cron Scheduler] --> B[Resource Monitoring]
    A --> C[Service Recovery]
    A --> D[Backup]
    A --> E[Health Report]
    A --> F[Security Monitoring]

    B --> G[Event Logs]
    C --> G
    D --> G
    F --> G
    D --> H[Backup Archives]
    E --> I[Health Reports]
    J[Logrotate] --> G
```

## Project Structure

```text
LinuxOps/
├── scripts/
│   ├── monitor.sh
│   ├── recovery.sh
│   ├── backup.sh
│   ├── report.sh
│   └── security.sh
├── config.conf
├── setup.sh
├── .gitignore
└── README.md
```

## Installation

Requirements:

- Ubuntu Linux with systemd
- Sudo access
- Internet connection for package installation

```bash
git clone https://github.com/Yashwanthtr17/LinuxOps-Automated-Server-Health-Monitoring-Service-Recovery.git

cd LinuxOps-Automated-Server-Health-Monitoring-Service-Recovery

sudo bash setup.sh
```

LinuxOps is installed under /opt/linuxops.

If an older LinuxOps installation exists, `sudo bash setup.sh` keeps existing `/opt/linuxops/config.conf` settings and adds `NETWORK_HOST=1.1.1.1` only if that setting is missing. It replaces `/etc/cron.d/linuxops` and `/etc/logrotate.d/linuxops` with the current versions. Existing logs and obsolete files under `/opt/linuxops` are left untouched; after checking the new logs under `/opt/linuxops/logs/`, archive or remove the old `/opt/linuxops/monitor.sh` and `/opt/linuxops/linuxops.log` manually if they are no longer needed. Older root crontab entries are not removed automatically; see Removing obsolete Cron entries from older installations below.

## Configuration

```bash
sudo nano /opt/linuxops/config.conf
```

Default settings:

| Setting | Value |
|---|---|
| CPU threshold | 80% |
| Memory threshold | 80% |
| Disk threshold | 85% |
| Network host | 1.1.1.1 |
| Health URL | http://localhost |

The installed configuration is a trusted Bash file owned by root with mode `600` inside the root-owned `/opt/linuxops` directory. The scripts only source `/opt/linuxops/config.conf` and never load the repository copy as root. Thresholds must be whole numbers from `1` to `100`; invalid values cause `monitor.sh` to log an error and exit `1`.

## Usage

Each manual command uses the same `flock` lock as Cron, so manual and scheduled runs do not overlap.

Run individual scripts manually:

```bash
sudo flock -n /run/linuxops-monitor.lock /opt/linuxops/scripts/monitor.sh

sudo flock -n /run/linuxops-recovery.lock /opt/linuxops/scripts/recovery.sh

sudo flock -n /run/linuxops-backup.lock /opt/linuxops/scripts/backup.sh

sudo flock -n /run/linuxops-report.lock /opt/linuxops/scripts/report.sh

sudo flock -n /run/linuxops-security.lock /opt/linuxops/scripts/security.sh
```

View generated files:

```bash
sudo ls /opt/linuxops/logs
sudo ls /opt/linuxops/backups
sudo ls /opt/linuxops/reports
```

View monitoring logs:

```bash
sudo tail -f /opt/linuxops/logs/monitor.log
```

## Cron Automation

| Task | Schedule |
|---|---|
| Resource monitoring | Every 5 minutes |
| Nginx recovery | Every 5 minutes |
| Security monitoring | Every hour |
| Backup | Daily at 2 AM |
| Health report | Daily at 8 AM |

View scheduled jobs:

```bash
cat /etc/cron.d/linuxops
systemctl status cron
```

All jobs are stored in the dedicated `/etc/cron.d/linuxops` file. Reinstalling replaces this file instead of creating duplicate jobs. Older installations may also have left a LinuxOps job in root's crontab; remove it manually as described below.

### Removing obsolete Cron entries from older installations

Older LinuxOps releases sometimes installed a job in root's crontab instead of `/etc/cron.d/linuxops`. `setup.sh` does not edit root's crontab, so check for and remove those entries manually without affecting unrelated jobs.

Identify possible LinuxOps entries:

```bash
sudo crontab -l
sudo grep -RIni 'linuxops' /etc/crontab /etc/cron.d 2>/dev/null
```

Look for a comment such as `# LinuxOps: automated server health monitoring` or a job that runs `/opt/linuxops/scripts/monitor.sh` or another `/opt/linuxops` script. The current `/etc/cron.d/linuxops` file is managed by `setup.sh` and should not be edited by hand.

Remove only the obsolete LinuxOps comment and job lines from the file where they appear. For root's crontab, run `sudo crontab -e`, delete those specific lines and save; keep every unrelated job. If an older entry is in another cron file, edit only that file and remove only the LinuxOps lines.

Verify the remaining entries:

```bash
sudo crontab -l
cat /etc/cron.d/linuxops
```

## Service Recovery

Perform this demonstration only on a dedicated test machine.

```bash
sudo systemctl stop nginx

sudo flock -n /run/linuxops-recovery.lock /opt/linuxops/scripts/recovery.sh

systemctl is-active nginx

curl -I http://localhost
```

The recovery script detects the stopped Nginx service, attempts one restart and checks website availability. If Nginx is already active, an unsuccessful website check logs an error without restarting Nginx.

## Example Output

The following is illustrative output, not actual test evidence.

```text
[OK] CPU usage: 15%
[OK] Memory usage: 42%
[OK] Disk usage: 30%
[OK] Network host reachable
[WARNING] Nginx is not running
[ACTION] Restarting Nginx
[OK] Nginx recovered successfully
[OK] Website is accessible: HTTP 200
```

## Script Validation

```bash
shellcheck setup.sh scripts/*.sh
```

Check Bash syntax for every script individually:

```bash
bash -n setup.sh
bash -n scripts/monitor.sh
bash -n scripts/recovery.sh
bash -n scripts/backup.sh
bash -n scripts/report.sh
bash -n scripts/security.sh
```

Manual testing on a disposable Ubuntu system:

| Test | Command | Expected result |
|---|---|---|
| Monitoring | `sudo flock -n /run/linuxops-monitor.lock /opt/linuxops/scripts/monitor.sh` | Timestamped CPU, memory, disk and network results in `/opt/linuxops/logs/monitor.log`; exit `0`. Invalid thresholds or failed measurements log `[ERROR]` and exit `1`; a failed ping may just mean ICMP is blocked. |
| Recovery | On a test machine: `sudo systemctl stop nginx`, then `sudo flock -n /run/linuxops-recovery.lock /opt/linuxops/scripts/recovery.sh` | Nginx restarts once and `Website is accessible: HTTP 200` is logged. If Nginx is active but the HTTP check fails, an error is logged and the script exits `1` without restarting Nginx. |
| Backups | `sudo flock -n /run/linuxops-backup.lock /opt/linuxops/scripts/backup.sh` | `[OK] Backup created` in `/opt/linuxops/logs/backup.log` and a new archive in `/opt/linuxops/backups`; inspect it with `sudo tar -tzf <archive>`. |
| Reports | `sudo flock -n /run/linuxops-report.lock /opt/linuxops/scripts/report.sh` | `Report saved: /opt/linuxops/reports/health-YYYY-MM-DD.txt` and a readable report. Command or write failures print an error and exit `1`; inactive SSH is shown as a status. |
| Security logs | `sudo flock -n /run/linuxops-security.lock /opt/linuxops/scripts/security.sh` | Recent system errors and failed SSH login matches, or `[INFO] No matching failed SSH login attempts found`, in `/opt/linuxops/logs/security.log`. Journal command failures log `[ERROR]` and exit `1`; inactive SSH logs a warning. |
| Cron execution | `cat /etc/cron.d/linuxops` and `systemctl status cron` | Cron is active and the file contains the five jobs once; scheduled runs create new logs, backups and reports. |

## Troubleshooting

| Problem | Command |
|---|---|
| Nginx not running | `systemctl status nginx` |
| Website unavailable | `curl -I http://localhost` |
| Cron not running | `systemctl status cron` |
| Nginx errors | `sudo journalctl -u nginx -n 20` |
| Port conflict | `sudo ss -ltnp` |
| Disk usage | `df -h` |
| Memory usage | `free -h` |

## Uninstallation

Disable LinuxOps scheduled jobs and remove its log rotation configuration:

```bash
sudo rm -f /etc/cron.d/linuxops
sudo rm -f /etc/logrotate.d/linuxops
```

If you upgraded from a release that installed a LinuxOps job in root's crontab, remove that obsolete entry manually as described in Removing obsolete Cron entries from older installations.

Confirm that no LinuxOps scripts are still running:

```bash
pgrep -af '/opt/linuxops/scripts/'
```

Wait until the command shows no LinuxOps scripts. Preserve any required backups, reports and logs from `/opt/linuxops/backups`, `/opt/linuxops/reports` and `/opt/linuxops/logs`, then remove the installed directory:

```bash
sudo rm -rf /opt/linuxops
```

Do not remove shared packages or stop Nginx or Cron, because other services may depend on them.

## Limitations

- Designed for a single Ubuntu server.
- Automatic recovery is restricted to Nginx.
- Resource warnings are recorded locally.
- Network checks depend on ICMP availability; a failed ping does not necessarily mean the server has no network connection.
- SSH log monitoring depends on SSH and journal availability; no matching log lines does not guarantee the system is secure.
- Backups and reports are stored locally and require periodic cleanup.
- No external alerts or dashboards.
