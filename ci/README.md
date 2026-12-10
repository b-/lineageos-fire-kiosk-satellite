# LineageOS ford: local CI with Komodo (DRAFT v2)


## Flow
1. **Trigger.** You push to your fork's `komodo-deploy` branch, after merging upstream by hand. GitHub calls `https://komodo.shark-perch.ts.net/listener/github/action/lineage-ford/komodo-deploy`. You can also click **Run** on the Action in Komodo.
2. **Action `lineage-ford`** runs in Komodo core on VM 126.
   - **PullRepo `lineage-ford-build`.** Its `on_pull` hook runs on `build-vm` (VM 140) and calls `ci/vm/ci-build.sh`. That fast-forwards `/home/ubuntu/ford-kiosk-satellite` to the pushed commit and runs the existing `scripts/build-ford.sh`, which starts the detached docker build.
   - **Polls** the `lineage-18.1-ford-build` container every minute, for up to 12h, until it exits. A non-zero exit fails the run.
   - **PullRepo `lineage-ford-deploy`.** Its hook runs `ci/vm/ci-deploy.sh`, which pushes the zip over Wi-Fi adb and queues a TWRP **OpenRecoveryScript**: backup, install, wipe cache/dalvik. It then reboots to recovery and waits for the tablet to come back booted.
3. **Watching it:** Komodo → Actions → `lineage-ford` shows the live log, and `build-vm` → Containers shows the build log.

## Setup
1. **Fork.** Add `ci/` to your fork. On VM 140, run `git remote add fork git@github.com:b-/lineageos-fire-kiosk-satellite.git` in `/home/ubuntu/ford-kiosk-satellite`. Add `~ubuntu/.ssh/id_ed25519_github.pub` as a read-only deploy key on the fork.
2. **Komodo.** If the fork is private, add a git account for it. Import `ci/komodo/resources.toml` with a Resource Sync or the UI, and paste in the Action script. Set `KOMODO_WEBHOOK_SECRET` if you haven't already.
3. **GitHub webhook.** Settings → Webhooks → the URL above. Content type: JSON. Secret: the same webhook secret. Events: push.
4. **Tablet.** Wi-Fi adb has to come back on by itself after a reboot (`persist.adb.tcp.port=5555`). adbd has to be root, which it is today. TWRP has to be installed on ford.

## Check me / to verify 👀
- **Security:** Komodo is on Funnel and anyone can register. Set `KOMODO_DISABLE_USER_REGISTRATION=true`.
- `execute_and_poll` and the shape of the `InspectDockerContainer` result are based on komodo_client 2.1.1. Test once on 2.3.3.
- `build-ford.sh` must leave the container around after it exits, not use `--rm`. The last run's container is still there, so this looks fine.
- If the flash fails, the tablet sits in TWRP with no network, and you'll need to touch it. A USB cable to host port 3-8, which is already passed through to VM 140, would make deploy recoverable.
- VM 140 has about 48 GB of free disk. ccache and old zips will grow.

## Upstream sync
`.github/workflows/pull-upstream.yml` + `.github/scripts/pull.sh` replace the wei/pull app and read their rules from `.github/pull.yml`. Needs Settings → Actions → General → **Allow GitHub Actions to create and approve pull requests**.

## Komodo gotchas
- On VM 140, create `/etc/komodo/repos/lineage-ford-build` and `/etc/komodo/repos/lineage-ford-deploy` once. Komodo 2.3.3's PullRepo fails on a repo that hasn't been cloned.
- TWRP deploy notes: on this build `/sdcard` is a tmpfs in Android, so the zip goes to `/data/media/0/lineage-ci`. The ORS script must end with `reboot`. Only the newest `ci-*` TWRP backup is kept.
- **Never run CloneRepo on `lineage-ford-deploy`.** In 2.3.3, clone also runs `on_pull`, so it would flash the tablet.
- The Action's script is embedded in `resources.toml`. Edit both files together, or a sync will revert the script.
- The webhook uses the global `KOMODO_WEBHOOK_SECRET`, from `/opt/komodo/compose.env` on VM 126.
