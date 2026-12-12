#!/usr/bin/env bash
# Provisions not-a-gaming-pc. Safe to run any number of times.
# GitHub Actions runs it on every push; by hand: sudo ~/not-a-gaming-pc/scripts/setup.sh
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ADMIN_USER="${ADMIN_USER:-mihai}"
NVM_VERSION="v0.40.3"
JIRA_CLI_VERSION="1.7.0"
GO_VERSION="1.27.4" # when changing it, update both checksums (https://go.dev/dl/)
GO_SHA256_AMD64="7226736c2339719cda28fbf3a54d71aa63bcefe376e98cef00034268dab24840"
GO_SHA256_ARM64="3392582988a273a87ab5043ee1b2c9c17a2c3c00580bf9326c47a2e0aaaeac92"
SPACESHIP_VERSION="v4.22.7"

[[ $EUID -eq 0 ]] || { echo "setup.sh must run as root" >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive

log() { printf '\n==> %s\n' "$*"; }

ARCH="$(dpkg --print-architecture)" # amd64 or arm64
CODENAME="$(. /etc/os-release && echo "$VERSION_CODENAME")"

# add_apt_repo <name> <key-url> <repo-spec>: keys may be ASCII-armored or binary.
add_apt_repo() {
  local name=$1 key_url=$2 spec=$3 key=/etc/apt/keyrings/$1.gpg tmp
  if [[ ! -f $key ]]; then
    tmp="$(mktemp)"
    curl -fsSL "$key_url" -o "$tmp"
    if grep -q "BEGIN PGP" "$tmp"; then gpg --dearmor <"$tmp" >"$key"; else cp "$tmp" "$key"; fi
    chmod 644 "$key"
    rm -f "$tmp"
  fi
  echo "deb [arch=$ARCH signed-by=$key] $spec" >"/etc/apt/sources.list.d/$name.list"
}

# as_user <user> <command>: runs in the user's home with their systemd user instance.
as_user() {
  local user=$1 uid
  uid="$(id -u "$user")"
  for _ in $(seq 30); do [[ -S /run/user/$uid/bus ]] && break; sleep 1; done
  runuser -u "$user" -- env HOME="/home/$user" XDG_RUNTIME_DIR="/run/user/$uid" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" PATH="/home/$user/.local/bin:/usr/local/bin:/usr/bin:/bin" \
    bash -c "cd ~ && $2" </dev/null # keep it from reading clients.txt off the loop's stdin
}

install_dotfiles() {
  local user=$1
  install -m 644 -o "$user" -g "$user" "$REPO_DIR/dotfiles/zshrc" "/home/$user/.zshrc"
  usermod -s /usr/bin/zsh "$user"
}

# rex_server <user>: Rex's personal server, a systemd user service that survives logouts.
rex_server() {
  loginctl enable-linger "$1"
  # Only when it is not running, so a push does not kill the user's sessions.
  as_user "$1" 'rex server status >/dev/null 2>&1 || rex server install'
}

# --- System packages ------------------------------------------------------------

log "Packages"
apt-get update -qq
apt-get install -y -qq curl ca-certificates gnupg unzip jq iptables
install -d -m 755 /etc/apt/keyrings
add_apt_repo docker https://download.docker.com/linux/ubuntu/gpg \
  "https://download.docker.com/linux/ubuntu $CODENAME stable"
add_apt_repo github-cli https://cli.github.com/packages/githubcli-archive-keyring.gpg \
  "https://cli.github.com/packages stable main"
add_apt_repo mongodb https://pgp.mongodb.com/server-8.0.asc \
  "https://repo.mongodb.org/apt/ubuntu $CODENAME/mongodb-org/8.0 multiverse"
add_apt_repo doppler https://packages.doppler.com/public/cli/gpg.DE2A7741A397C129.key \
  "https://packages.doppler.com/public/cli/deb/debian any-version main"
add_apt_repo azure-cli https://packages.microsoft.com/keys/microsoft.asc \
  "https://packages.microsoft.com/repos/azure-cli/ $CODENAME main"
apt-get update -qq
apt-get purge -y -qq tmux # replaced by Rex
apt-get install -y -qq \
  zsh zsh-autosuggestions git postgresql-client gh mongodb-mongosh doppler protobuf-compiler azure-cli \
  docker-ce docker-ce-cli containerd.io docker-ce-rootless-extras docker-buildx-plugin docker-compose-plugin \
  uidmap dbus-user-session slirp4netns

log "AWS CLI"
if ! command -v aws >/dev/null; then
  tmp="$(mktemp -d)"
  curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-$(uname -m).zip" -o "$tmp/awscli.zip"
  unzip -q "$tmp/awscli.zip" -d "$tmp"
  "$tmp/aws/install"
  rm -rf "$tmp"
fi

log "jira-cli $JIRA_CLI_VERSION"
if ! jira version 2>/dev/null | grep -q "$JIRA_CLI_VERSION"; then
  tmp="$(mktemp -d)"
  jira_arch="$([[ $ARCH == arm64 ]] && echo arm64 || echo x86_64)"
  curl -fsSL "https://github.com/ankitpokhrel/jira-cli/releases/download/v$JIRA_CLI_VERSION/jira_${JIRA_CLI_VERSION}_linux_$jira_arch.tar.gz" |
    tar -xz -C "$tmp"
  install -m 755 "$(find "$tmp" -type f -name jira | head -1)" /usr/local/bin/jira
  rm -rf "$tmp"
fi

log "Rex"
# Superlogical's script adds their apt repository (pinned above Ubuntu's unrelated Perl "rex"),
# so later updates arrive with apt-get upgrade. It is not version-pinned or checksummed.
if ! command -v rex >/dev/null; then
  curl -fsSL https://pkgs.superlogical.com/rex/install.sh | sh
fi
if rex -v 2>&1 | grep -q '(R)?ex'; then
  echo "Perl rex shadows Superlogical's Rex; check apt-cache policy rex" >&2
  exit 1
fi

log "Go $GO_VERSION"
# From go.dev: Ubuntu 24.04's golang-go package is stuck on 1.22.
if [[ "$(head -1 /usr/local/go/VERSION 2>/dev/null)" != "go$GO_VERSION" ]]; then
  tmp="$(mktemp -d)"
  go_sha="$([[ $ARCH == arm64 ]] && echo "$GO_SHA256_ARM64" || echo "$GO_SHA256_AMD64")"
  curl -fsSL "https://go.dev/dl/go$GO_VERSION.linux-$ARCH.tar.gz" -o "$tmp/go.tar.gz"
  echo "$go_sha  $tmp/go.tar.gz" | sha256sum -c --quiet
  rm -rf /usr/local/go # unpacking over an old release leaves a broken mix
  tar -xzf "$tmp/go.tar.gz" -C /usr/local
  rm -rf "$tmp"
fi
ln -sf /usr/local/go/bin/go /usr/local/go/bin/gofmt /usr/local/bin/

log "spaceship-prompt $SPACESHIP_VERSION"
# One root-owned copy for all users; dotfiles/zshrc loads it from here.
spaceship_dir=/usr/local/share/spaceship-prompt
if [[ "$(git -C "$spaceship_dir" describe --tags --exact-match 2>/dev/null)" != "$SPACESHIP_VERSION" ]]; then
  rm -rf "$spaceship_dir.new"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$SPACESHIP_VERSION" \
    https://github.com/spaceship-prompt/spaceship-prompt.git "$spaceship_dir.new"
  chmod -R u=rwX,go=rX "$spaceship_dir.new"
  rm -rf "$spaceship_dir"
  mv "$spaceship_dir.new" "$spaceship_dir"
fi

# --- Docker: rootless only --------------------------------------------------------

log "Docker (rootless)"
# Anyone with access to the system daemon is effectively root, so it stays off.
systemctl disable --now docker.service docker.socket >/dev/null 2>&1 || true
rm -f /var/run/docker.sock
# Ubuntu 24.04 restricts unprivileged user namespaces; rootlesskit needs an exception.
cat >/etc/apparmor.d/usr.bin.rootlesskit <<'EOF'
abi <abi/4.0>,
include <tunables/global>

"/usr/bin/rootlesskit" flags=(unconfined) {
  userns,
  include if exists <local/usr.bin.rootlesskit>
}
EOF
apparmor_parser -r /etc/apparmor.d/usr.bin.rootlesskit

# --- Swap -------------------------------------------------------------------------

log "Swap"
# Small servers (4 GB on CAX11) run out of memory with several users and Docker.
if [[ ! -f /swapfile ]]; then
  fallocate -l 4G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
fi
swapon --show=NAME --noheadings | grep -qx /swapfile || swapon /swapfile
grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >>/etc/fstab

# --- Hardening --------------------------------------------------------------------

log "Hardening"
# Users can't see each other's processes (and the tokens in their command lines).
groupadd -f procview
for u in "$ADMIN_USER" polkitd; do id "$u" >/dev/null 2>&1 && usermod -aG procview "$u"; done
procview_gid="$(getent group procview | cut -d: -f3)"
sed -i '\#^proc /proc #d' /etc/fstab
echo "proc /proc proc defaults,hidepid=invisible,gid=$procview_gid 0 0" >>/etc/fstab
mount -o "remount,hidepid=invisible,gid=$procview_gid" /proc

# The metadata service serves user-data (with the Tailscale bootstrap key) to anyone.
cat >/etc/systemd/system/block-metadata.service <<'EOF'
[Unit]
Description=Block the Hetzner metadata service for non-root users
After=network-pre.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'iptables -C OUTPUT -d 169.254.169.254 -m owner ! --uid-owner 0 -j REJECT 2>/dev/null || iptables -I OUTPUT -d 169.254.169.254 -m owner ! --uid-owner 0 -j REJECT'

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now block-metadata.service >/dev/null
systemctl restart block-metadata.service

# --- Users ------------------------------------------------------------------------

log "Admin user $ADMIN_USER"
install_dotfiles "$ADMIN_USER"
rex_server "$ADMIN_USER"

while read -r user ports _; do
  [[ -z $user || $user == \#* ]] && continue
  log "Client user $user ($ports)"

  id "$user" >/dev/null 2>&1 || useradd --create-home --shell /usr/bin/zsh "$user"
  chmod 700 "/home/$user"
  install_dotfiles "$user"
  # As the user, not root: root would follow a symlink planted here and hand over its target.
  runuser -u "$user" -- env HOME="/home/$user" PORTS="$ports" bash -c '
    set -e
    cd ~
    install -d -m 700 inbox code .config .config/not-a-gaming-pc
    echo "export DEV_PORT_RANGE=$PORTS" >.config/not-a-gaming-pc/env
  ' </dev/null

  # Keeps the user's services (Docker, claude remote-control) running without a login.
  loginctl enable-linger "$user"
  rex_server "$user"

  as_user "$user" '
    set -euo pipefail
    if [[ ! -f ~/.config/systemd/user/docker.service ]]; then
      dockerd-rootless-setuptool.sh install >/dev/null
    fi
    # Workaround: with the systemd cgroup driver runc reaches for the system bus and fails with
    # "Interactive authentication required" on every container start. cgroupfs avoids D-Bus.
    cfg=~/.config/docker/daemon.json
    want="{\"exec-opts\": [\"native.cgroupdriver=cgroupfs\"]}"
    mkdir -p ~/.config/docker
    changed=0
    if [[ "$(cat "$cfg" 2>/dev/null)" != "$want" ]]; then
      echo "$want" >"$cfg"
      changed=1
    fi
    systemctl --user enable --now docker >/dev/null 2>&1
    # Restart only when the config changed, so a push does not bounce running containers.
    if [[ $changed == 1 ]]; then systemctl --user restart docker; fi

    if [[ ! -d ~/.nvm ]]; then
      curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/'"$NVM_VERSION"'/install.sh | PROFILE=/dev/null bash >/dev/null
    fi
    source ~/.nvm/nvm.sh
    nvm install --lts --no-progress >/dev/null
    nvm alias default "lts/*" >/dev/null

    # Claude Code updates itself after the first install.
    [[ -x ~/.local/bin/claude ]] || curl -fsSL https://claude.ai/install.sh | bash >/dev/null
  '
done < <(cat "$REPO_DIR/clients.txt" 2>/dev/null || echo "warning: no clients.txt, skipping client users" >&2)

log "Done"
