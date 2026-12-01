#!/usr/bin/env bash
# Read-only health check for this Brev launchable. It never installs, changes or stops anything.
#   healthcheck.sh preflight   machine facts + warnings, printed at the start of setup
#   healthcheck.sh selfcheck   what attendees will touch; ends with one READY / NOT READY line
# Run it any time on a node:  ~/healthcheck.sh
set -u
MODE=${1:-selfcheck}
FAILS=(); WARNS=()
ok()   { printf '  ok    %s\n' "$*"; }
warn() { printf '  WARN  %s\n' "$*"; WARNS+=("$*"); }
bad()  { printf '  FAIL  %s\n' "$*"; FAILS+=("$*"); }
have() { command -v "$1" >/dev/null 2>&1; }
http() { curl -s -m 5 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null; }
dk()   { docker "$@" 2>/dev/null || sudo -n docker "$@" 2>/dev/null; }   # docker group may not apply to this shell yet
gpu_mib() { nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | head -1; }

preflight_common() {  # $1 = min GPU MiB (warn below), $2 = min free GB on / (warn below), $3 = 1 if a desktop is needed
  echo "== preflight: $KIT  $(date -u +%FT%TZ)"
  echo "  machine   $(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || echo '?') / $(cat /sys/class/dmi/id/product_name 2>/dev/null || echo '?') / host $(hostname) / user $(id -un)"
  echo "  os        $( (. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}") ) / kernel $(uname -r)"
  echo "  cpu, ram  $(nproc) cores / $(free -g | awk '/Mem:/{print $2}') GiB"
  local free_gb; free_gb=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
  echo "  disk      ${free_gb} GB free on / ($(df -h --output=size / | tail -1 | tr -d ' ') total)"
  [ "${free_gb:-0}" -lt "$2" ] && warn "only ${free_gb} GB free on /; this kit wants about $2 GB"
  if have nvidia-smi && nvidia-smi >/dev/null 2>&1; then
    local n name mib drv cuda owner
    n=$(nvidia-smi --query-gpu=name --format=csv,noheader | wc -l); name=$(nvidia-smi --query-gpu=name --format=csv,noheader | head -1)
    mib=$(gpu_mib); drv=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1)
    cuda=$(nvidia-smi | grep -oE 'CUDA Version: [0-9.]+' | grep -oE '[0-9.]+$')
    owner=$(dpkg -S "$(readlink -f "$(command -v nvidia-smi)")" 2>/dev/null | head -1 | cut -d: -f1)
    echo "  gpu       ${n} x ${name}, ${mib} MiB"
    echo "  driver    ${drv} (CUDA ${cuda:-?}), installed from: ${owner:-NVIDIA .run installer / not an apt package}"
    [ "${mib:-0}" -lt "$1" ] && warn "GPU has ${mib} MiB; this kit was verified with at least $1 MiB"
  else
    warn "nvidia-smi is missing or not working: no usable GPU driver"
  fi
  if have docker; then
    echo "  docker    $(dk version --format '{{.Server.Version}}' || echo '?'), nvidia runtime: $(dk info 2>/dev/null | grep -q 'Runtimes:.*nvidia' && echo yes || echo NOT REPORTED)"
  else echo "  docker    not installed"; fi
  echo "  toolchain gcc: $(have gcc && gcc -dumpversion || echo missing) | Xorg: $(have Xorg && echo present || echo missing) | NVIDIA X driver: $(ls /usr/lib/x86_64-linux-gnu/nvidia/xorg/nvidia_drv.so /usr/lib/xorg/modules/drivers/nvidia_drv.so 2>/dev/null | head -1 | grep -q . && echo present || echo missing) | python3: $(python3 -V 2>&1 | cut -d' ' -f2) | uv: $(have uv && uv --version | cut -d' ' -f2 || ls "$HOME/.local/bin/uv" >/dev/null 2>&1 && echo present || echo missing)"
  if [ "$3" = 1 ]; then have Xorg || echo "  note      no X server yet; setup installs it for the browser desktop"; fi
  local c; c=$(curl -s -m 8 -o /dev/null -w '%{http_code}' https://huggingface.co 2>/dev/null); echo "  network   huggingface.co http ${c:-none} | github.com http $(curl -s -m 8 -o /dev/null -w '%{http_code}' https://github.com 2>/dev/null)"
  [ ${#WARNS[@]} -eq 0 ] && echo "  preflight: no warnings" || echo "  preflight: ${#WARNS[@]} warning(s) above (setup continues)"
}
check_desktop() {  # noVNC + GPU rendering on :0
  [ "$(http http://localhost:6080/vnc.html)" = 200 ] && ok "browser desktop answers on port 6080" || bad "browser desktop (noVNC, port 6080) is not answering; try ~/start-desktop.sh, see journalctl -u gpu-desktop"
  local r; r=$(DISPLAY=:0 glxinfo -B 2>/dev/null | grep -i 'OpenGL renderer' | cut -d: -f2-)
  case "$r" in *NVIDIA*) ok "desktop renders on the GPU:$r" ;; "") bad "no X display on :0 (Xorg not running)" ;; *) bad "desktop is NOT rendering on the NVIDIA GPU:$r" ;; esac
}
verdict() {
  echo
  if [ ${#FAILS[@]} -eq 0 ]; then
    [ ${#WARNS[@]} -eq 0 ] && echo "READY: $KIT (all checks passed)" || { echo "READY: $KIT, with ${#WARNS[@]} warning(s):"; printf '   - %s\n' "${WARNS[@]}"; }
    return 0
  fi
  echo "NOT READY: $KIT, ${#FAILS[@]} problem(s):"; printf '   - %s\n' "${FAILS[@]}"
  [ ${#WARNS[@]} -gt 0 ] && { echo "  and ${#WARNS[@]} warning(s):"; printf '   - %s\n' "${WARNS[@]}"; }
  return 1
}
KIT="Cosmos 3 Nano workshop"
if [ "$MODE" = preflight ]; then
  preflight_common 80000 200 0
  m=$(gpu_mib); [ -n "$m" ] && [ "$m" -lt 46000 ] && echo "  note      under 46 GB of GPU memory: the Reasoner runs with a halved context and takes most of the card; notebooks 03/04 are unlikely to fit"
  [ -n "$m" ] && [ "$m" -ge 46000 ] && [ "$m" -lt 120000 ] && echo "  note      under 120 GB of GPU memory: stop the Reasoner (~/nim.sh stop) before notebooks 03/04"
  exit 0
fi
echo "== self-check: $KIT  $(date -u +%FT%TZ)"
source "$HOME/.cosmos3-dli.env" 2>/dev/null || true
nvidia-smi >/dev/null 2>&1 && ok "GPU driver works ($(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader | head -1))" || bad "nvidia-smi does not work"
m=$(gpu_mib); [ -n "$m" ] && [ "$m" -lt 120000 ] && warn "GPU has ${m} MiB: stop the Reasoner (~/nim.sh stop) before notebooks 03/04, they may not fit beside it"
J=/opt/dli-jupyter/bin/jupyter
if [ -x "$J" ]; then
  ks=$("$J" kernelspec list 2>/dev/null)
  for k in dli-python3 cosmos3; do echo "$ks" | grep -q "^ *$k " && ok "Jupyter kernel '$k' registered" || bad "Jupyter kernel '$k' is not registered"; done
  /opt/dli-jupyter/bin/python -c "import openai, huggingface_hub, PIL, requests" 2>/dev/null && ok "notebook 01/02 environment imports openai, huggingface_hub" || bad "notebook 01/02 environment (/opt/dli-jupyter) is missing packages"
else bad "/opt/dli-jupyter is missing (kernels for notebooks 00-02)"; fi
F=/opt/cosmos3-framework
out=$(cd "$F" 2>/dev/null && LD_LIBRARY_PATH= .venv/bin/python -c "import torch, cosmos_framework; assert torch.cuda.is_available(), 'torch sees no GPU'; print('OK torch', torch.__version__)" 2>&1 | tail -1)
case "$out" in OK*) ok "framework environment (notebooks 03/04): ${out#OK }, GPU visible, at $(git -C "$F" rev-parse --short HEAD 2>/dev/null)" ;; *) bad "framework environment check failed: ${out:0:160}" ;; esac
miss=""; for d in reasoner/assets generator/audiovisual generator/transfer generator/action; do [ -d "/opt/cosmos/cookbooks/cosmos3/$d" ] || miss="$miss $d"; done
[ -z "$miss" ] && ok "cookbook assets present under /opt/cosmos" || bad "cookbook assets missing under /opt/cosmos/cookbooks/cosmos3:$miss"
[ -e /dli/task/02_world_reasoning.ipynb ] && ok "/dli/task points at the notebooks" || bad "/dli/task does not point at the notebooks"
grep -q "uv" "$HOME/.local/share/jupyter/kernels/cosmos3/kernel.json" 2>/dev/null || [ -x "$HOME/.local/bin/uv" ] && ok "uv available to the framework" || bad "uv is not installed (~/.local/bin/uv); notebook 03 model download will fail"
# Reasoner NIM (notebook 02)
if dk ps --format '{{.Names}}' | grep -qx cosmos3-reasoner; then
  if [ "$(http http://localhost:8000/v1/health/ready)" = 200 ]; then ok "Reasoner NIM is ready on port 8000"
  else rc=$(dk inspect cosmos3-reasoner --format '{{.RestartCount}}'); [ "${rc:-0}" -ge 3 ] && bad "Reasoner NIM keeps restarting ($rc times): ~/nim.sh logs" || warn "Reasoner NIM is still starting (first start downloads ~10 GB); notebook 00 re-checks it"; fi
elif [ -s "$HOME/.ngc_api_key" ]; then bad "Reasoner NIM container is not running although an API key was given: ~/nim.sh start, then ~/nim.sh logs"
else warn "no NGC/NVIDIA API key was given, so the Reasoner NIM is not running: export NGC_API_KEY=nvapi-...; ~/nim.sh start (needed for notebook 02)"; fi
# Hugging Face login + gated models (notebooks 03/04)
HUB="${HF_HOME:-$HOME/.cache/huggingface}/hub"
if [ -s "${HF_HOME:-$HOME/.cache/huggingface}/token" ]; then
  ok "Hugging Face login present"
  for r in Cosmos-Guardrail1 Cosmos3-Nano Cosmos3-Nano-Policy-DROID; do
    d="$HUB/models--nvidia--$r"
    if ls -d "$d"/snapshots/* >/dev/null 2>&1 && [ -z "$(find "$d" -name '*.incomplete' 2>/dev/null | head -1)" ]; then ok "model nvidia/$r cached ($(du -shL "$d" 2>/dev/null | cut -f1))"
    else bad "model nvidia/$r is not fully cached: run ~/precache-models.sh (otherwise notebooks 03/04 download it slowly)"; fi
  done
else warn "no Hugging Face login: run notebook 01, then ~/precache-models.sh, before notebooks 03/04"; fi
systemctl is-active --quiet jupyter 2>/dev/null && ok "Brev Jupyter service is active" || warn "Brev's jupyter.service is not active (fine if you use ~/start-jupyter.sh or VS Code)"
fg=$(df -BG --output=avail / | tail -1 | tr -dc 0-9); [ "${fg:-0}" -ge 40 ] && ok "${fg} GB free on /" || warn "only ${fg} GB free on /; generated videos and model downloads need room"
verdict
