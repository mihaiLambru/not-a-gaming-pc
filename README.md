# not-a-gaming-pc

A remote work machine on Hetzner. One server, one Linux user per client, reachable only through Tailscale.

```
Hetzner CAX21 (Arm, Nuremberg; fallbacks CAX31, CAX41) · Ubuntu 24.04 · no ports open to the internet
├── mihai        admin, sudo
├── client-a     no sudo · rootless Docker · ports 3000–3999
├── client-b     no sudo · rootless Docker · ports 4000–4999
└── personal     no sudo · rootless Docker · ports 5000–5999
```

| File | Purpose |
|---|---|
| `terraform/` | The server, the firewall and the Tailscale bootstrap key. State lives in HCP Terraform |
| `cloud-init/` | Runs once, when the server is created: the admin user and Tailscale |
| `scripts/setup.sh` | Everything else: packages, rootless Docker, hardening, users. Safe to run any number of times |
| `clients.example.txt` | Format of the client list. The real list lives in the `CLIENTS` secret of the `devbox` GitHub environment |
| `dotfiles/zshrc` | Shared `.zshrc`, overwritten on every deploy. Personal settings go in `~/.zshrc.local` |
| `tailscale/policy.hujson` | Tailscale rules to paste into the admin console |
| `laptop/rpaste` | Sends the image in your clipboard to the server, for Claude Code |

## One-time setup

**1. Hetzner**
- Create a new project used only for this server.
- Security → API tokens → a token with **Read & Write** access. This is `HCLOUD_TOKEN`.

**2. Tailscale**
- Check that MagicDNS is on (DNS → MagicDNS).
- Access controls: add the contents of `tailscale/policy.hujson`. Remove the default allow-all rule, or the server can reach your laptop.
- Settings → OAuth clients → a new client with the **Auth Keys (write)** scope and the tags `tag:devbox` and `tag:ci`. This gives you `TS_OAUTH_CLIENT_ID` and `TS_OAUTH_SECRET`.

**3. HCP Terraform**
- Create an organization and a **CLI-driven** workspace named `not-a-gaming-pc`.
- Workspace → Settings → General → Execution mode: **Local**. Terraform runs in GitHub Actions; HCP only stores the state.
- Account settings → Tokens → a new token. This is `TF_API_TOKEN`.

**4. GitHub**
- Create a repo and push this code.
- Settings → Environments → a new environment `devbox`, with deployment branches limited to `main`.
- In the `devbox` environment, add:
  - **Secrets:** `HCLOUD_TOKEN`, `TF_API_TOKEN`, `TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET`, `CLIENTS` (the client list, in the format of `clients.example.txt`)
  - **Variables:** `TF_CLOUD_ORGANIZATION` (your organization name), `TF_WORKSPACE` = `not-a-gaming-pc`

**5. First deploy**
- Actions → `terraform` → Run workflow. The workflow creates the server, then runs `provision`, which runs `setup.sh`. It takes about 10 minutes.

**6. First login, for each client**
```bash
ssh client-a@not-a-gaming-pc
claude              # SSO login: open the URL on your laptop
gh auth login       # choose "Login with a web browser"
doppler login       # answer "n" to opening a browser, then open the URL on your laptop
aws configure sso
az login --use-device-code
jira init
```

## Daily use

| From | How |
|---|---|
| Terminal | `ssh client-a@not-a-gaming-pc` (sessions that must survive disconnects go in Rex, see the next row) |
| Rex | On your laptop: `rex hosts add devbox ssh://client-a@not-a-gaming-pc`, then `rex -S devbox ls`, or **Add Remote Host…** in Rex for Mac. Sessions live on the server |
| VS Code | Remote-SSH → `client-a@not-a-gaming-pc` |
| Zed | `zed ssh://client-a@not-a-gaming-pc/~/code` |
| Claude Remote Control | `claude remote-control` in a Rex session, then connect from claude.ai or the mobile app |
| Apps running on the server | `http://not-a-gaming-pc:3000` (use the client's port range: `echo $DEV_PORT_RANGE`) |
| Secrets | `doppler run -- npm start`, then `doppler logout` when you're done |
| Images for Claude | On your laptop: `rpaste client-a`, then paste the path into Claude |

For `rpaste`: `brew install pngpaste && ln -s "$PWD/laptop/rpaste" ~/bin/rpaste`.

## Operations

- **New client:** update the `CLIENTS` secret with the full list (`gh secret set CLIENTS --env devbox < clients.txt`). GitHub never shows a secret's value, so keep your own copy; the server has the last deployed one in `~/not-a-gaming-pc/clients.txt`. Then run the `provision` workflow (`gh workflow run provision.yml`).
- **Removing a client:** run `sudo ~/not-a-gaming-pc/scripts/remove-client.sh <user>` on the server, then delete its line from `CLIENTS`.
- **Bigger server:** change `server_types` in `terraform/variables.tf` and push. Terraform uses the first type in the list that is in stock. The server is resized in place (it reboots), the data is kept and the disk grows to the new type's size. Because the disk grows (`keep_disk = false`), the server can't be scaled back down to a type with a smaller disk.
- **Changes to tools, dotfiles or hardening:** edit `scripts/setup.sh` or `dotfiles/zshrc` and push.
- **Changes to `cloud-init/`** only apply to a new server. Terraform ignores them on purpose, so they don't wipe the existing one.

## Good to know

- **No backups.** Anything that matters has to be pushed to git.
- **Deleting the server is blocked** by `prevent_destroy` and `delete_protection`. For a full rebuild: push all your code, disable both protections, then delete the old `not-a-gaming-pc` device in the Tailscale console. Otherwise the new server is named `not-a-gaming-pc-1`.
- **If Tailscale stops working,** there is no other way in: sshd is off and the firewall blocks everything. Recover through the Hetzner console, in rescue mode.
- **`localhost` is shared** by all users. Stick to the port ranges and put passwords on local databases.
