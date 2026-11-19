#!/usr/bin/env bash
# Deletes a client user with their home, Docker data, logins and code.
# Usage on the server: sudo ~/not-a-gaming-pc/scripts/remove-client.sh <user>
set -euo pipefail

user="${1:?usage: remove-client.sh <user>}"
[[ $EUID -eq 0 ]] || { echo "must run as root" >&2; exit 1; }
id "$user" >/dev/null 2>&1 || { echo "no such user: $user" >&2; exit 1; }
[[ $(id -u "$user") -ge 1000 ]] || { echo "refusing to remove system user $user" >&2; exit 1; }

echo "This permanently deletes /home/$user, including unpushed code."
read -r -p "Type the user name to confirm: " answer
[[ $answer == "$user" ]] || { echo "aborted"; exit 1; }

loginctl disable-linger "$user"
systemctl stop "user@$(id -u "$user").service" || true
pkill -KILL -u "$user" || true
userdel --remove "$user"
echo "Removed $user. Also delete its line from the CLIENTS variable, or the next deploy recreates it."
