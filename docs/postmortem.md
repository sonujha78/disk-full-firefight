# Postmortem: "No space left on device" on the lab data host

**Status:** Resolved  
**Date:** 2026-12-10 (lab exercise)  
**Format:** Blameless. We look at systems and signals, not at people.

## Summary

Three separate incidents caused writes to fail with `ENOSPC` on two ext4 filesystems
(`/mnt/ff-data`, 256 MB and `/mnt/ff-inodes`, 32 MB with 1024 inodes).
Each one looked the same to the application but had a different root cause.

## Impact

| Incident | Filesystem | User-facing effect | Duration (lab) |
|---|---|---|---|
| A | /mnt/ff-data | App could not write logs | ~2 min |
| B | /mnt/ff-data | Disk stayed full after the log was deleted | ~3 min |
| C | /mnt/ff-inodes | New session files failed, disk showed 17% used | ~2 min |

## Timeline (relative to detection)

### Incident A: runaway log
- **T+0** `fakeapp.err` shows `No space left on device`. `df -h` = 100%.
- **First wrong guess:** "delete the log". This would have caused Incident B.
- **T+1m** `du -ahx | sort -rh` finds `fakeapp/app.log` = 206M. `lsof` shows the app holds it open.
- **T+2m** `: > app.log` frees 206M. Disk refills to 67% in 10 s: root cause still active.
- **T+5m** logrotate rule added (size 30M, rotate 2, compress, copytruncate). Disk stays under 15%.

### Incident B: deleted but still open file
- **T+0** Engineer deletes `legacy/huge.log`. `df -h` still 100%, `du -sh` = 24K.
- **First wrong guess:** "df is lagging, wait a bit".
- **T+1m** `lsof -a +L1 /mnt/ff-data` shows PID with the file `(deleted)`, `NLINK 0`.
- **T+2m** `: > /proc/<pid>/fd/3` frees 206M. Process keeps running (zero downtime).

### Incident C: inode exhaustion
- **T+0** Job fails at file #1012. `df -h` shows 22M free.
- **First wrong guess:** "permissions or app bug, the disk has space".
- **T+1m** `df -i` = 100%. `du --inodes -x` points to `sessions/` (1012 inodes).
- **T+2m** `find ... -delete` frees inodes (100% to 2%). Cron cleanup verified.

## Root causes

1. **A:** No log rotation on an app that logs continuously.
2. **B:** `rm` removes only the directory entry. Blocks are freed when the last fd closes.
3. **C:** Job creates one tiny file per session and never cleans up. Inodes run out long before blocks.

## What went well

- `df` vs `du` comparison quickly separated B from A.
- Truncate (instead of delete) recovered space without a restart.
- `du --inodes` found the culprit directory in one command.

## What went wrong (contributing factors found during the response)

- Monitoring watched only disk %, so C was invisible on dashboards.
- First logrotate config failed: inline `#` comments are not allowed after a value.
- Our own stop script killed only the parent process. Children kept the fd open,
  so `rm` did not free space for a few seconds (a mini Incident B).
  Fixed with `setsid` and killing the whole process group.
- `lsof +L1 <mount>` listed every deleted file on the system because lsof ORs options.
  `lsof -a +L1 <mount>` is the correct form.

## Action items

| # | Action | Type | Status |
|---|---|---|---|
| 1 | logrotate rule with size cap and retention for every app log | Prevent | Done |
| 2 | Scheduled cleanup for session files (`-mmin +60`) | Prevent | Done (tested) |
| 3 | `check_disk.sh`: disk AND inode alerts at 80% / 90% | Detect | Done |
| 4 | Alert on deleted-but-open files (`lsof -a +L1`) | Detect | Done |
| 5 | Runbook: "truncate, don't delete" + df/du/df -i triage | Respond | Done |
| 6 | Run app processes in their own process group for clean stops | Prevent | Done |

## Lessons

- "No space left on device" has three causes: blocks, inodes, deleted-but-open files.
- Always check `df -h`, `df -i` and compare with `du` before deleting anything.
- Monitor inodes, not only disk space.
