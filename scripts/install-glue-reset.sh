#!/usr/bin/env bash
# Lets Apogee Buddy restart Apogee's ApogeeGlue service after the Mac wakes from sleep, without a password.
#
# Why: after sleep ApogeeGlue can forget the Duet 3's headphone level and report 0 dB / unmuted while the
# hardware is unchanged. Restarting Glue makes it read the real state again. Glue runs as root, so this adds
# one narrow sudoers rule that allows only this command for your account:
#
#     /bin/launchctl kickstart -k system/com.apogeedigital.apogeeglue
#
# Usage:  sudo bash install-glue-reset.sh              install the rule
#         sudo bash install-glue-reset.sh --uninstall  remove it
set -euo pipefail

RULE_FILE="/etc/sudoers.d/apogee-buddy-glue-reset"
GLUE_SERVICE="system/com.apogeedigital.apogeeglue"

if [[ $EUID -ne 0 ]]; then
    echo "Run this with sudo:  sudo bash \"$0\" ${1:-}" >&2
    exit 1
fi

if [[ "${1:-}" == "--uninstall" ]]; then
    rm -f "$RULE_FILE"
    echo "Removed $RULE_FILE"
    exit 0
fi

USER_NAME="${SUDO_USER:-}"
if [[ -z "$USER_NAME" || "$USER_NAME" == "root" ]]; then
    echo "Run this with sudo from your own account, not from a root shell." >&2
    exit 1
fi

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT
printf '%s ALL=(root) NOPASSWD: /bin/launchctl kickstart -k %s\n' "$USER_NAME" "$GLUE_SERVICE" > "$TMP"

# Never install a file sudo cannot parse: that would lock sudo out.
/usr/sbin/visudo -cf "$TMP" > /dev/null
install -m 0440 -o root -g wheel "$TMP" "$RULE_FILE"

echo "Installed $RULE_FILE:"
cat "$RULE_FILE"
echo "Remove it with:  sudo bash \"$0\" --uninstall"
