# Notes

Decisions, current state and open work, for picking this project up in a new session.
How to set up and use the machine is in `README.md`; this file covers why it looks the way it does.

## Current state (2026-11-19)

- The server exists: Hetzner **CAX11** (Arm, 2 vCPU, 4 GB, 40 GB) in **nbg1**, Ubuntu 24.04.
- It is on the tailnet as `not-a-gaming-pc` with `tag:devbox`.
- The first full deploy succeeded: `terraform` → `provision` → `setup.sh` ran every section and created the admin user and all client users.
- Not yet verified by hand on the server: rootless Docker, the tool versions, `hidepid`, home directory isolation. See "Open work".

## Decisions

| Area | Decision | Why |
|---|---|---|
| Provider | Hetzner | Cheapest in the EU. CAX11 was the only type in stock in nbg1 |
| Server type | `server_types = ["cax21", "cax31", "cax41"]` in `terraform/variables.tf`, first in stock wins. `keep_disk = false` | Upgraded from CAX11 because 40 GB of disk ran out. All Arm: Hetzner can't resize between Arm and x86. Arm types are often out of stock, so any of the three is acceptable. Growing the disk makes the resize one-way |
| Layout | One server, one Linux user per client, no containers | Simpler than per-client containers (Sysbox) or per-client servers. Isolation comes from users without sudo, `chmod 700` homes, `hidepid`, rootless Docker |
| Docker | Rootless, per user. The system daemon is disabled | Anyone with access to the system daemon is effectively root and could read other clients' homes |
| Disk | No separate volume, no backups | The server is always on; git is the safety net. Terraform ignores `user_data`, `image` and `location` and has `prevent_destroy`, so it never recreates the server |
| Access | Tailscale SSH only. sshd off, Hetzner firewall with no inbound rules | No public attack surface. Tailscale needs only outbound connections |
| Tool install | `cloud-init` does the minimum once (admin user, Tailscale); `scripts/setup.sh` does everything else and is idempotent | Tool changes apply with a push, without rebuilding the server |
| IaC | Terraform, state in HCP Terraform (workspace in Local execution mode), run from GitHub Actions | Secrets stay in GitHub; HCP only stores state |
| CI secrets | GitHub environment `devbox`, limited to `main` | Only workflows on `main` can read them |
| Client list | `CLIENTS` variable in the `devbox` environment, not in the repo | Keeps client names out of the repo so it can be made public. Format: `clients.example.txt` |
| App secrets | Doppler, logged in on demand per user (`doppler login` … `doppler logout`) | Nothing permanent on disk. Doppler is not a security boundary against code running as the same user; least-privilege tokens are |
| Claude Code | Logged in per user through SSO | Separate accounts and settings per client |
| Swap | 4 GB swapfile | 4 GB RAM is tight for several users with Claude, Node and Docker |
| Rex | Superlogical's apt repo, personal server per user (`rex server install`), reached over Tailscale SSH | Sessions live on the server, the Mac app is only a client. No separate port is opened. The install script is not pinned or checksummed |

## Lessons from the first deploys

- **Tailscale tags:** an OAuth client can only create keys for its own tags and the tags those own. The working `tagOwners` is:
  ```hujson
  "tag:devbox": ["autogroup:admin", "tag:ci"],
  "tag:ci":     ["autogroup:admin", "tag:devbox"],
  ```
- **`tailscale/github-action` can log an auth error and still succeed.** `provision.yml` now checks `tailscale status` right after it and fails fast.
- **Workflow order:** `provision` used to run on push in parallel with `terraform` and timed out before the server existed. Now every push goes through `terraform.yml`, which calls `provision` afterwards. `provision` runs on its own only by hand (`gh workflow run provision.yml`), e.g. after changing `CLIENTS`.
- **`Check block assertion failed` warning in Terraform** means the configured types are out of stock in the configured locations. Harmless while the server exists.

## Open work

1. **Rotate the Tailscale OAuth client.** Its secret was pasted into a chat. Create a new client (Auth Keys: Write, tags `tag:devbox` and `tag:ci`), update `TS_OAUTH_CLIENT_ID` and `TS_OAUTH_SECRET` in the `devbox` environment, then delete the old client.
2. **Verify the server by hand**, as each client user:
   ```bash
   echo $SHELL $DEV_PORT_RANGE
   docker run --rm hello-world
   node -v && claude --version && doppler --version && aws --version && az version && jira version && mongosh --version && psql --version
   ps aux | wc -l                # only your own processes
   ls /home/<another-client>     # must fail with "Permission denied"
   ```
3. **First logins per user:** `claude`, `gh auth login`, `doppler login`, `aws configure sso`, `az login --use-device-code`, `jira init`.
4. **Check client Docker images for arm64.** Images built only for x86 run slowly under emulation, or not at all.
5. **Decide on making the repo public.** Client names and the personal email are already out of the repo and its history.
6. **After the first reboot,** check that `hidepid`, the swapfile and the metadata block (`block-metadata.service`) still apply, and that rootless Docker starts for each user.
7. **Revisit the `cgroupfs` workaround.** Rootless Docker with the `systemd` cgroup driver failed on every container start (`unable to apply cgroup configuration ... Interactive authentication required`), even with a correct session, linger and a restarted daemon. `setup.sh` now writes `~/.config/docker/daemon.json` with `native.cgroupdriver=cgroupfs` for each client. Try the default driver again after a Docker or runc upgrade (seen with docker 29.10.0, containerd 2.4.2, runc 1.5.3 on arm64). **Cost:** with `cgroupfs` rootless Docker reports `Cgroup Driver: none` and enforces no resource limits at all (`--memory`, `--cpus`), so one container can exhaust the 4 GB server. Separately, with the `systemd` driver `cpuset` and `io` limits do not work because systemd does not delegate those controllers to users (`docker info` warns about it); fix with `Delegate=cpu cpuset io memory pids` in a `user@.service.d` drop-in if limits per client are needed.
8. **Minor:** GitHub warns that `actions/checkout@v4` targets Node 20; move to a newer major version when convenient.
