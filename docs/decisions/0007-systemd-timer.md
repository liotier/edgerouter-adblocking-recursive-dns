# 0007. Refresh the lists with a systemd timer

**Context.** Lists change daily. Options: cron (rewritten at every boot, since `/etc` does not survive
upgrades), EdgeOS's `system task-scheduler` (persistent in the configuration), a systemd timer.

**Decision.** A systemd timer at 04:20 with up to 30 minutes of random delay, running a oneshot service at
idle CPU and I/O priority, with a timeout and a high OOM score; the unit files are recreated at every boot
by the `post-config.d` hook.

**Consequences.** Missed runs caught up (when the timer state survives), no overlap with manual runs (the
script also takes a lock), history in the journal. Depends on the boot hook, as everything here does.
The task-scheduler alternative remains documented in [operations.md](../guide/operations.md).
