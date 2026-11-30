#!/usr/bin/env bash
# Use with Brev VM Mode and Install Jupyter on the host enabled.
# Brev owns the Jupyter server on port 8888; this script only prepares its kernels.
set -euo pipefail
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ $EUID -ne 0 ]]; then exec sudo -E bash "$0" "$@"; fi
TARGET_USER="${TARGET_USER:-${SUDO_USER:-ubuntu}}"
[[ "$TARGET_USER" == root ]] && TARGET_USER=ubuntu
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
[[ -n "$TARGET_HOME" ]] || { echo "Target user not found: $TARGET_USER" >&2; exit 1; }
export TARGET_USER
STATE_FILE="$REPO_DIR/.browser-setup-state.json"
state() {
  python3 - "$STATE_FILE" "$1" "$TARGET_USER" <<'PY'
import datetime, json, os, sys
path, state, user = sys.argv[1:]
tmp = path + '.tmp'
with open(tmp, 'w') as f:
    json.dump({'state': state, 'user': user,
               'updated_utc': datetime.datetime.now(datetime.timezone.utc).isoformat()}, f)
os.replace(tmp, path)
PY
  chown "$TARGET_USER:$TARGET_USER" "$STATE_FILE"
}
trap 'state failed' ERR
state installing
# Existing setup creates the environments and starts NIM asynchronously.
bash "$REPO_DIR/brev-setup.sh"
# User kernels already contain the correct interpreter paths and environment.
# Add copies to the system Jupyter data directory so managed Jupyter can find them
# even if its kernel search path does not include the ubuntu user directory.
JUPYTER=/opt/dli-jupyter/bin/jupyter
for kernel in dli-python3 cosmos3; do
  "$JUPYTER" kernelspec install \
    "$TARGET_HOME/.local/share/jupyter/kernels/$kernel" \
    --prefix=/usr/local --name="$kernel" --replace
 done
"$JUPYTER" kernelspec list
state ready
printf '\nBROWSER SETUP READY\nOpen notebooks/00_start_here.ipynb in Brev managed Jupyter.\n'
printf 'NIM may still be downloading; the welcome notebook checks its readiness separately.\n'
