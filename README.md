# 🔥 Disk Full Firefight

> A production incident lab on plain Linux. A server runs out of disk space in **three different ways**, and we **find, fix and prevent** each one.
> No Kubernetes, no Docker, no cloud. Just a laptop, two tiny loop disks and real shell tools.

![Linux](https://img.shields.io/badge/Linux-ext4-blue) ![Bash](https://img.shields.io/badge/Bash-scripts-green) ![License](https://img.shields.io/badge/License-MIT-yellow)

---

## 📖 Table of Contents

1. [Why this project](#-why-this-project)
2. [What this lab proves](#-what-this-lab-proves)
3. [Architecture](#-architecture)
4. [Repo structure](#-repo-structure)
5. [Prerequisites](#-prerequisites)
6. [Quick start](#-quick-start)
7. [Incident A: Runaway log file](#-incident-a-runaway-log-file)
8. [Incident B: Deleted but still open file](#-incident-b-deleted-but-still-open-file)
9. [Incident C: Inode exhaustion](#-incident-c-inode-exhaustion)
10. [Monitoring: check_disk.sh](#-monitoring-check_disksh)
11. [Triage decision flow](#-triage-decision-flow)
12. [How this helps in production](#-how-this-helps-in-production)
13. [Gotchas we hit while building](#-gotchas-we-hit-while-building)
14. [Interview talking points](#-interview-talking-points)
15. [Runbook and postmortem](#-runbook-and-postmortem)
16. [Cleanup](#-cleanup)
17. [License](#-license)

---

## 🎯 Why this project

`No space left on device` is one of the most common production incidents. The hard part is that **the cause is rarely obvious**:

- Sometimes `df` says 100% but `du` cannot find the files.
- Sometimes `df` shows free space and writes **still** fail.
- Sometimes deleting the "big file" makes **nothing** better.

The classic interview question is: **"The disk is full. What do you do?"**
This lab answers it with real, reproducible incidents instead of theory.

## ✅ What this lab proves

| Skill | How it is shown |
|---|---|
| Fast triage | `df -h`, `df -i`, `du` comparison picks the right cause in minutes |
| Safe recovery | Truncate instead of delete, fd truncation with zero downtime |
| Permanent fixes | logrotate rule, scheduled cleanup job |
| Detection | A monitor that alerts on disk **and** inodes **and** deleted-open files |
| Incident culture | Runbook + blameless postmortem with timeline and action items |

---

## 🏗 Architecture

Everything runs on two small **loop devices** (filesystems inside files), so the real laptop disk is never at risk.

```mermaid
flowchart TD
    subgraph LAB["~/ff-lab (image files, ~290 MB)"]
        IMG1["ff-data.img<br/>256 MB"]
        IMG2["ff-inodes.img<br/>32 MB, only 1024 inodes"]
    end

    IMG1 -->|"mount -o loop"| FS1["ext4 at /mnt/ff-data"]
    IMG2 -->|"mount -o loop"| FS2["ext4 at /mnt/ff-inodes"]

    A["Incident A<br/>fake app writing logs, no rotation"] --> FS1
    B["Incident B<br/>process holding a deleted file open"] --> FS1
    C["Incident C<br/>job creating tiny session files"] --> FS2

    LR["logrotate rule<br/>size 30M, rotate 2, compress"] -.->|fixes| A
    TR["truncate via /proc/pid/fd"] -.->|fixes| B
    CR["scheduled find -delete"] -.->|fixes| C

    MON["check_disk.sh<br/>disk % + inode % + lsof -a +L1"] --> FS1
    MON --> FS2
    MON -->|"exit 0 / 1 / 2"| ALERT["OK / WARN 80% / CRIT 90%"]
```

---

## 📁 Repo structure

```
disk-full-firefight/
├── scripts/
│   ├── setup_lab.sh               # create + mount the two loop disks
│   ├── teardown_lab.sh            # stop everything, unmount, delete images
│   ├── incident_a_logfill.sh      # start|stop: runaway log fills the disk
│   ├── incident_b_deleted_open.sh # start|stop: deleted file kept open
│   ├── incident_c_inodes.sh       # create tiny files until inodes run out
│   └── check_disk.sh              # disk + inode + deleted-open monitor
├── config/
│   └── logrotate-fakeapp.conf     # permanent fix for Incident A
├── docs/
│   ├── runbook.md                 # on-call steps
│   └── postmortem.md              # blameless postmortem
├── LICENSE
└── README.md
```

---

## 🧰 Prerequisites

- Ubuntu / any Linux with `bash`, `coreutils`, `util-linux` (`mount`, `losetup`)
- `lsof`, `logrotate`, `cron`
- `sudo` (only for mounting and unmounting)
- About **300 MB** of free disk space while the lab runs

```bash
sudo apt-get install -y lsof logrotate cron
```

## 🚀 Quick start

```bash
git clone https://github.com/sonujha78/disk-full-firefight.git
cd disk-full-firefight
./scripts/setup_lab.sh
./scripts/check_disk.sh; echo "exit: $?"     # all OK, exit 0
```

`setup_lab.sh` creates `~/ff-lab/ff-data.img` (256 MB) and `~/ff-lab/ff-inodes.img` (32 MB, `mkfs.ext4 -N 1024`), mounts them with `mount -o loop`, and gives your user ownership. It is safe to re-run.

> 💡 You will see `Size 224M` but `Avail 206M` on `/mnt/ff-data`. The gap is ext4's **~5% reserved blocks** for root. That is why root can still write when a disk shows "100%".

---

## 🅰 Incident A: Runaway log file

**Story:** an application logs continuously with **no rotation**. The log grows until the disk is full and the app cannot write anything.

```bash
./scripts/incident_a_logfill.sh start
sleep 30
df -h /mnt/ff-data           # 100%
tail -n 3 ~/ff-lab/fakeapp.err   # No space left on device
```

**Diagnose**

```bash
df -h /mnt/ff-data
du -ahx /mnt/ff-data | sort -rh | head -5      # app.log = 206M
lsof /mnt/ff-data/fakeapp/app.log 2>/dev/null  # the app holds it open
```

**Fix now: truncate, do not delete**

```bash
: > /mnt/ff-data/fakeapp/app.log      # 100% -> 1% instantly
```

Deleting a file that a process is writing to does **not** free space (see Incident B). Truncating does.
But 10 seconds later the disk was back at 67%. Truncate only stops the bleeding; the root cause is still there.

**Fix permanently: logrotate** (`config/logrotate-fakeapp.conf`)

```
/mnt/ff-data/fakeapp/app.log {
    size 30M
    rotate 2
    compress
    missingok
    notifempty
    copytruncate
}
```

```bash
logrotate -s ~/ff-lab/logrotate.state config/logrotate-fakeapp.conf
```

Result: disk never went above ~14%, and old logs were kept as `app.log.1.gz` / `app.log.2.gz` (~150K each).
`copytruncate` is used because the app keeps the file open and cannot be told to reopen it.

```bash
./scripts/incident_a_logfill.sh stop && rm -rf /mnt/ff-data/fakeapp
```

---

## 🅱 Incident B: Deleted but still open file

**Story:** the disk is full. Someone deletes a huge log to "free space". But the process still holds the file open, so **nothing changes**.

```bash
./scripts/incident_b_deleted_open.sh start
df -h /mnt/ff-data | tail -1     # 206M used, 100%
du -sh /mnt/ff-data              # 24K  <-- df and du disagree!
```

**Diagnose**

```bash
lsof -a +L1 /mnt/ff-data
# COMMAND   PID   ... SIZE/OFF  NLINK NODE NAME
# sleep   1749360 ... 215646208     0   14 /mnt/ff-data/legacy/huge.log (deleted)

PID=$(cat ~/ff-lab/legacy.pid)
ls -l /proc/$PID/fd | grep deleted      # works even without lsof
```

- `NLINK 0` means the file has no name left, but the inode is alive because an fd is open.
- `-a` makes lsof **AND** the conditions. Without it, `lsof +L1 /mnt/ff-data` lists every deleted file on the whole system.

**Fix now (zero downtime)**

```bash
: > /proc/$PID/fd/3          # 100% -> 1%, process keeps running
```

The other option is restarting the process, which closes the fd and frees the space.

**Lesson:** `rm` only removes the directory entry. Blocks are freed when the **last open file descriptor** is closed.

```bash
./scripts/incident_b_deleted_open.sh stop && rm -rf /mnt/ff-data/legacy
```

---

## 🅲 Incident C: Inode exhaustion

**Story:** a job creates one tiny file per session and never cleans up. `df -h` shows plenty of space, yet every write fails.

```bash
./scripts/incident_c_inodes.sh
# [job] write FAILED at file #1012: No space left on device
df -h /mnt/ff-inodes | tail -1               # 17% used, 22M free (!)
echo hello > /mnt/ff-inodes/test.txt         # No space left on device
```

**Diagnose**

```bash
df -i /mnt/ff-inodes                         # IUse% 100%
du --inodes -x /mnt/ff-inodes | sort -rn | head -5
# 1012  /mnt/ff-inodes/sessions   <-- culprit
```

Every file and directory needs one inode. The filesystem ran out of inodes long before it ran out of blocks.

**Fix now: batch delete with find**

```bash
find /mnt/ff-inodes/sessions -xdev -type f -name 'sess_*' -delete    # 100% -> 2%
```

`rm sessions/*` fails with "Argument list too long" when there are hundreds of thousands of files. `find -delete` does not.

**Fix permanently: scheduled cleanup**

```bash
# Lab version (every minute, files older than 1 min). Production: hourly with -mmin +60,
# or a systemd timer / systemd-tmpfiles rule.
* * * * * find /mnt/ff-inodes/sessions -xdev -type f -name 'sess_*' -mmin +1 -delete
```

Tested: inodes went from 100% to 2% on their own after the cron ran. The cron line was removed afterwards to keep the laptop clean.

---

## 📟 Monitoring: check_disk.sh

```bash
./scripts/check_disk.sh [mount ...]      # default: both lab mounts
WARN=70 CRIT=85 ./scripts/check_disk.sh  # custom thresholds
```

Checks for every mount:
- **disk %** (`df --output=pcent`)
- **inode %** (`df --output=ipcent`)
- **deleted-but-open files** (`lsof -a +L1`)

Exit codes follow the Nagios convention: `0 OK`, `1 WARN (>=80%)`, `2 CRIT (>=90%)`, so it can be plugged into cron, systemd timers or any alerting system.

**Tested against all three incidents:**

| Scenario | disk | inode | deleted-open | exit |
|---|---|---|---|---|
| Healthy | OK 1% | OK 1-2% | none | 0 |
| Incident A | **CRIT 100%** | OK 1% | none | 2 |
| Incident B | **CRIT 100%** | OK 1% | **WARN 1 file** | 2 |
| Incident C | OK 17% | **CRIT 100%** | none | 2 |

> Incident C is the key result: a disk-only monitor would show **17% OK** while the service is down.

---

## 🧭 Triage decision flow

```mermaid
flowchart TD
    S["Writes fail: No space left on device"] --> DF{"df -h: is the mount at 100%?"}
    DF -->|No| DI{"df -i: inodes at 100%?"}
    DI -->|Yes| C["Incident C: inode exhaustion<br/>du --inodes -x, find -delete,<br/>scheduled cleanup"]
    DI -->|No| O["Other: read-only fs, quota,<br/>wrong mount, check dmesg"]
    DF -->|Yes| DU{"du -sh agrees with df?"}
    DU -->|Yes| A["Incident A: real big files<br/>du -ahx | sort -rh, truncate,<br/>logrotate"]
    DU -->|"No, du much smaller"| B["Incident B: deleted but open<br/>lsof -a +L1, truncate /proc/pid/fd/N<br/>or restart process"]
```

---

## 🏭 How this helps in production

| In production | What this lab gives you |
|---|---|
| A 3 a.m. page: "disk full on api-03" | A 2-minute triage path (`df -h` → `df -i` → `du`) instead of guessing |
| The urge to `rm` the biggest file | The habit to check `lsof` first and **truncate** instead of delete |
| Disk "full" right after cleanup | Instant recognition of deleted-but-open files and a no-restart fix |
| Dashboards green, service down | Inode monitoring, which most teams forget |
| Repeat incidents every few weeks | Permanent fixes: logrotate with size caps, scheduled cleanup jobs |
| Knowledge stuck in one person's head | A runbook any on-call engineer can follow |
| Blame after an outage | A blameless postmortem with timeline, root cause and action items |

Real-world places these exact incidents happen: application and access logs, Docker/journal logs on VMs, PHP/session directories, mail queues, cache directories, CI runners with build artifacts, and processes like Java apps or databases that keep rotated logs open.

---

## ⚠ Gotchas we hit while building

These were real mistakes during the build, and each one is a useful lesson:

1. **logrotate and inline comments:** `size 30M  # comment` fails with `unknown unit 'B'`. Comments must be on their own line.
2. **Killing only the parent process:** stopping the fake app killed the parent bash, but child processes still held the log fd, so `rm` freed nothing for a few seconds (a mini Incident B). Fixed with `setsid` and `kill -- -PGID` to kill the whole process group.
3. **lsof ORs options:** `lsof +L1 /mnt/x` lists deleted files from the whole system. Use `lsof -a +L1 /mnt/x`.
4. **Redirection order:** `cmd > file 2>/dev/null` still prints an error if opening `file` fails, because `>` runs first. Use `cmd 2>/dev/null > file`.

---

## 🎤 Interview talking points

- Three causes of `No space left on device`: **blocks, inodes, deleted-but-open files**.
- Why `df` and `du` can disagree, and how `lsof -a +L1` solves it.
- **Truncate vs delete** for a file in use.
- logrotate basics: `size`, `rotate`, `compress`, `copytruncate` (and when to prefer `postrotate` + signal instead).
- ext4 **reserved blocks** (~5%) and why root can still write at 100%.
- Monitor **both** disk and inode usage, with alerts at 80% and 90%.
- A blameless postmortem: timeline, impact, root cause, action items.

---

## 📚 Runbook and postmortem

- [`docs/runbook.md`](docs/runbook.md): on-call steps for each cause
- [`docs/postmortem.md`](docs/postmortem.md): blameless postmortem with timeline and action items

---

## 🧹 Cleanup

```bash
./scripts/teardown_lab.sh
```

It stops the incident processes, removes the lab cron line, unmounts both filesystems (loop devices auto-detach), deletes `/mnt/ff-data`, `/mnt/ff-inodes` and `~/ff-lab`. Your real disk is left exactly as it was.

---

## 📄 License

[MIT](LICENSE) © sonujha78
