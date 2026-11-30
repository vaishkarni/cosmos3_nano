#!/usr/bin/env bash
# Pre-download the gated models notebooks 03/04 need (~75 GB) into the Hugging Face cache.
#   ~/precache-models.sh          (needs a Hugging Face login: HF_TOKEN at launch, or notebook 01)
#
# Why: the framework fetches models with its own `hf` CLI, for which Xet must stay disabled
# (HF_HUB_DISABLE_XET=1, it crashes on Cosmos-Guardrail1). Without Xet a node can crawl at
# ~1.5 MB/s (measured 2026-11-30 on an H200: hours for the 35 GB Nano weights). The Jupyter
# venv's `hf` works with Xet (~110 MB/s on the same node), and the framework then finds
# everything already cached and starts at once.
set -uo pipefail
source "$HOME/.cosmos3-dli.env" 2>/dev/null || true
HF="${JUPYTER_VENV:-/opt/dli-jupyter}/bin/hf"
FRAMEWORK="${COSMOS3_REPO:-/opt/cosmos3-framework}"
export HF_HUB_DISABLE_XET=0

"$HF" auth whoami >/dev/null 2>&1 || { echo "Not logged in to Hugging Face - run notebook 01 first, then ~/precache-models.sh"; exit 1; }

# The framework pins the guardrail revision; read it from its source so both stay in step.
GUARD_REV=$(grep -A2 'repository="nvidia/Cosmos-Guardrail1"' "$FRAMEWORK/cosmos_framework/auxiliary/guardrail/common/core.py" 2>/dev/null \
            | grep -oE 'revision="[0-9a-f]+"' | grep -oE '[0-9a-f]{7,}' | head -1 || true)

rc=0
fetch() {  # fetch <repo> [revision]
  local s; s=$(date +%s)
  if timeout 1800 "$HF" download "$1" --repo-type model ${2:+--revision "$2"} >/dev/null 2>"/tmp/precache-$$.err"; then
    echo "  cached $1${2:+ @ ${2:0:9}} in $(( $(date +%s) - s )) s"
  else
    echo "  WARNING: could not cache $1: $(tail -1 "/tmp/precache-$$.err" | cut -c1-200)"; rc=1
  fi
  rm -f "/tmp/precache-$$.err"
}
fetch nvidia/Cosmos-Guardrail1 "${GUARD_REV:-}"
fetch nvidia/Cosmos3-Nano
fetch nvidia/Cosmos3-Nano-Policy-DROID
du -sh "${HF_HOME:-$HOME/.cache/huggingface}/hub" 2>/dev/null | awk '{print "  Hugging Face cache: " $1}'
exit $rc
