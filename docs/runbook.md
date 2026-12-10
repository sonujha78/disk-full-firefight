# Runbook: "No space left on device"

On-call guide for a Linux host where writes fail with `ENOSPC`.
There are three common causes. Diagnose first, then fix.

## 1. Triage (first 2 minutes)

```bash
df -h            # which filesystem is full (blocks)?
df -i            # or is it inodes?
./scripts/check_disk.sh   # disk + inode + deleted-open check
```

| Symptom | Likely cause | Go to |
|---|---|---|
| `df -h` 100%, `du` agrees | Runaway file (logs) | A |
| `df -h` 100%, `du` much smaller | Deleted but still open file | B |
| `df -h` has space, `df -i` 100% | Inode exhaustion | C |

## A. Runaway log file

**Diagnose**
```bash
du -ahx <mount> | sort -rh | head -20
find <mount> -xdev -type f -size +100M
lsof <file>                     # is a process writing to it?
```

**Fix now:** truncate, do NOT delete a file a process is writing to.
```bash
: > <file>
```

**Fix permanently:** logrotate with a size cap (see `config/logrotate-fakeapp.conf`).
```bash
logrotate -d /etc/logrotate.d/<app>   # dry run
logrotate -f /etc/logrotate.d/<app>   # force once
```
Note: logrotate does not allow inline `#` comments after a value.

## B. Deleted but still open file

**Diagnose**
```bash
df -h <mount>; du -sh <mount>          # do they disagree?
lsof -a +L1 <mount>                     # -a = AND, else lsof lists the whole system
ls -l /proc/<pid>/fd | grep deleted     # when lsof is not installed
```

**Fix now (zero downtime):** truncate through the file descriptor.
```bash
: > /proc/<pid>/fd/<n>
```
Or restart the process so it closes the fd.

**Lesson:** `rm` only removes the name. Space is freed when the last fd closes.

## C. Inode exhaustion

**Diagnose**
```bash
df -i <mount>
du --inodes -x <mount> | sort -rn | head
```

**Fix now:** batch delete with find (`rm *` fails with "Argument list too long").
```bash
find <dir> -xdev -type f -name '<pattern>' -mmin +60 -delete
```

**Fix permanently:** scheduled cleanup (cron, systemd timer or `systemd-tmpfiles`)
and alert on inode usage, not only disk usage.

## Escalation and safety

- Never `rm -rf` blindly on a production mount. Check with `lsof` first.
- ext4 reserves ~5% blocks for root, so root can still write at "100%".
- Alert thresholds: WARN 80%, CRIT 90%, for both disk and inodes.
- After recovery, write a blameless postmortem (`docs/postmortem.md`).
