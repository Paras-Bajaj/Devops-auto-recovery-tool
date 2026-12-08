#!/usr/bin/env bash
set -euo pipefail

STATE_TYPE="$1"
CURRENT_STATE="$2"
TARGET_HOST="$3"
SSH_KEY="/etc/nagios4/.ssh/id_ed25519"
LOG_FILE="/var/log/nagios4/self_heal.log"

if [[ "$STATE_TYPE" == "HARD" && "$CURRENT_STATE" == "CRITICAL" ]]; then
  echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') [TRIGGER] Restarting nginx on $TARGET_HOST" >> "$LOG_FILE"
  ssh -i "$SSH_KEY" -o BatchMode=yes -o StrictHostKeyChecking=no "ubuntu@${TARGET_HOST}" \
    "sudo systemctl restart nginx" >> "$LOG_FILE" 2>&1
fi