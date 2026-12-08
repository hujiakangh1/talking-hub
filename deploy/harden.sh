#!/usr/bin/env bash
# One-time hardening of the server (Ubuntu) this stack runs on. Safe to run again.
#
#   sudo ./harden.sh
#
# - firewall (ufw): only SSH, 80 and 443 come in; SSH is rate limited
# - SSH: keys only, no passwords; skipped while no account has an authorized key
# - fail2ban bans addresses that keep failing to log in over SSH
# - security updates install automatically every day
# - .env and the database dumps become readable by their owner only
#
# status.sh checks each of these afterwards.
set -euo pipefail
cd "$(dirname "$0")"

if [ "$(id -u)" != 0 ]; then
  echo "Run as root: sudo ./harden.sh" >&2
  exit 1
fi
if ! command -v apt-get > /dev/null; then
  echo "This script supports Ubuntu/Debian only." >&2
  exit 1
fi

step() { printf '\n== %s\n' "$1"; }

step "Packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q ufw fail2ban python3-systemd unattended-upgrades > /dev/null
echo "ufw, fail2ban and unattended-upgrades installed"

# Ports sshd listens on, e.g. "22".
ssh_ports=$(sshd -T 2>/dev/null | awk '$1 == "port" {print $2}' | sort -u)
ssh_ports=${ssh_ports:-22}

step "Firewall"
ufw default deny incoming > /dev/null
ufw default allow outgoing > /dev/null
for port in $ssh_ports; do
  ufw limit "${port}/tcp" comment ssh > /dev/null
done
ufw allow 80/tcp comment http > /dev/null
ufw allow 443/tcp comment https > /dev/null
ufw --force enable > /dev/null
ufw status verbose | sed -n '1,/^$/p'
echo "Allowed in: SSH (${ssh_ports//$'\n'/, }, rate limited), 80, 443."
echo "PostgreSQL and Redis are not published by docker compose, so they stay unreachable."

step "SSH"
# Turning passwords off without a working key would lock everyone out.
key_owners=""
for home in /root /home/*; do
  if [ -s "$home/.ssh/authorized_keys" ] && grep -qE '(^| )(ssh-|ecdsa-|sk-)' "$home/.ssh/authorized_keys"; then
    key_owners="$key_owners $(basename "$home")"
  fi
done
if [ -z "$key_owners" ]; then
  echo "!! No account has an SSH key in ~/.ssh/authorized_keys: password login left on."
  echo "!! Add your public key, check you can log in with it, then run this script again."
else
  conf=/etc/ssh/sshd_config.d/10-talking-hub.conf
  # sshd keeps the first value it reads, and this file sorts before 50-cloud-init.conf.
  cat > "$conf" <<'EOF'
# Written by talking-hub deploy/harden.sh
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
MaxAuthTries 3
LoginGraceTime 30
EOF
  if sshd -t; then
    systemctl try-reload-or-restart ssh 2> /dev/null || systemctl try-reload-or-restart sshd
    echo "Keys only (accounts with a key:${key_owners}). Keep this session open and"
    echo "check that a new SSH login works before you log out."
  else
    rm -f "$conf"
    echo "!! sshd rejected the new settings; nothing changed." >&2
    exit 1
  fi
fi

step "fail2ban"
cat > /etc/fail2ban/jail.d/talking-hub.local <<EOF
# Written by talking-hub deploy/harden.sh
[sshd]
enabled = true
backend = systemd
port = $(echo "$ssh_ports" | paste -sd, -)
maxretry = 5
findtime = 10m
bantime = 1h
EOF
systemctl enable --now fail2ban > /dev/null 2>&1
systemctl restart fail2ban
sleep 2
fail2ban-client status sshd | grep -i "currently banned" | sed 's/^[ |`-]*//' || true
echo "5 failed SSH logins within 10 minutes ban the address for an hour."

step "Automatic security updates"
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
systemctl enable --now unattended-upgrades > /dev/null 2>&1 || true
echo "Security updates install daily. The server is not rebooted automatically:"
echo "status.sh reports when a reboot has been pending for over a week."

step "File permissions"
if [ -f .env ]; then
  chmod 600 .env
  echo ".env: readable by its owner only"
fi
mkdir -p backups
find backups -maxdepth 1 -type f -exec chmod 600 {} +
echo "backups/: dumps readable by root only (backup.sh writes new ones that way too)"

echo
echo "Done. Check the result with: sudo ./status.sh"
