# Cronicle jobs

Every event here is disabled: the host's jobs run as systemd timers ([Scheduled jobs](../scripts/README.md#scheduled-jobs)), the brief weekly run is a GitHub Actions `schedule` in Jubstaaa/brief, and `droplet backup` is replaced by the restic backup. The definitions stay only until Cronicle is retired, so the deploy's sync keeps them disabled.

`scripts/sync-cronicle.sh plan` prints what would be created or updated and which fields drifted; `apply` does it. Every deploy runs `apply` on the host after the stacks (see [Deployment](../README.md#deployment)). Events are matched by title; events that exist only in Cronicle are reported and never deleted.
