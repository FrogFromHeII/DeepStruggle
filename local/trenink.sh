#!/usr/bin/env bash
# Train a DeepStruggle bot on your own Linux computer (CPU only), resumable.
#
#   bash ~/trenink.sh            install what is missing (first time only), then train
#   Ctrl+C                       stop; the newest bot is exported to the desktop as bot_latest.onnx
#   bash ~/trenink.sh            again: continues where it stopped
#   bash ~/trenink.sh export     only export the newest bot, no training
#
# Settings (environment variables, all optional):
#   DS_DIR        where the code and the run live (default ~/DeepStruggle)
#   RUN_NAME      run name (default E9-A8-R169-S2)
#   THREADS       CPU threads for training (default: all but one)
#   TOTAL_STEPS   the run's whole budget in env steps (default 4,000,000,000)
#   SKIP_INSTALL  1: never install system packages (no password prompt; used by automat.sh)
set -euo pipefail

DS_DIR=${DS_DIR:-$HOME/DeepStruggle}
RUN_NAME=${RUN_NAME:-E9-A8-R169-S2}
TOTAL_STEPS=${TOTAL_STEPS:-4000000000}
SNAPSHOT_STEPS=${SNAPSHOT_STEPS:-250000}
NUM_ENVS=${NUM_ENVS:-256}
NPROC=$(nproc)
THREADS=${THREADS:-$(( NPROC > 1 ? NPROC - 1 : 1 ))}
REPO_URL=${REPO_URL:-https://github.com/FrogFromHeII/DeepStruggle}
REPO_BRANCH=${REPO_BRANCH:-kaggle-training}
DESKTOP=$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Plocha")
[ -d "$DESKTOP" ] || DESKTOP=$HOME
say() { echo; echo ">>> $*"; }

# ------------------------------------------------------------------ install (first time)
need_clang() {
  for c in clang++-22 clang++-21 clang++-20 clang++-19 clang++-18; do command -v "$c" >/dev/null && return 1; done
  if command -v clang++ >/dev/null; then
    local major; major=$(clang++ -dumpversion | cut -d. -f1)
    [ "$major" -ge 18 ] && return 1
  fi
  return 0
}

install_system() {
  local pkgs=()
  for p in git curl cmake make libgomp1 xdg-user-dirs; do
    dpkg -s "$p" >/dev/null 2>&1 || pkgs+=("$p")
  done
  if need_clang; then
    if apt-cache show clang-18 >/dev/null 2>&1; then
      pkgs+=(clang-18 llvm-18 lld-18)
    else
      say "Instaluji překladač clang 18 z apt.llvm.org (systém má jen starší verzi)"
      sudo apt-get update -q
      sudo apt-get install -y -q wget lsb-release software-properties-common gnupg
      wget -qO /tmp/llvm.sh https://apt.llvm.org/llvm.sh
      sudo bash /tmp/llvm.sh 18
      pkgs+=(lld-18)
    fi
  fi
  if [ ${#pkgs[@]} -gt 0 ]; then
    say "Instaluji systémové balíčky: ${pkgs[*]} (zeptá se na heslo k počítači)"
    sudo apt-get update -q
    sudo apt-get install -y -q "${pkgs[@]}"
  fi
}

install_python() {
  if ! command -v uv >/dev/null && [ ! -x "$HOME/.local/bin/uv" ]; then
    say "Instaluji uv (správce Pythonu)"
    curl -LsSf https://astral.sh/uv/install.sh | sh
  fi
  export PATH="$HOME/.local/bin:$PATH"
  cd "$DS_DIR"
  if [ ! -x .venv/bin/python ]; then
    say "Instaluji Python a knihovny (stáhne asi 1 GB, chvíli to potrvá)"
    uv venv --python "$(sed 's/^ts-//' .python-version)" .venv
    # torch for the CPU only: the default build would download several GB of NVIDIA libraries.
    uv pip install --python .venv/bin/python torch --index-url https://download.pytorch.org/whl/cpu
    uv pip install --python .venv/bin/python -r requirements.txt
  fi
}

get_code() {
  if [ ! -d "$DS_DIR/.git" ]; then
    say "Stahuji kód do $DS_DIR"
    git clone --depth 1 --branch "$REPO_BRANCH" "$REPO_URL" "$DS_DIR"
  else
    git -C "$DS_DIR" pull -q --ff-only 2>/dev/null || echo "(aktualizace kódu se nepovedla, pokračuji se stávajícím)"
  fi
  # Keep ~/trenink.sh itself up to date, then run the new copy.
  if [ "${DS_UPDATED:-0}" != 1 ] && [ -f "$DS_DIR/local/trenink.sh" ] && ! cmp -s "$0" "$DS_DIR/local/trenink.sh"; then
    cp "$DS_DIR/local/trenink.sh" "$HOME/trenink.sh"
    DS_UPDATED=1 exec bash "$HOME/trenink.sh" "$@"
  fi
}

build_engine() {
  cd "$DS_DIR"
  export PATH="$DS_DIR/.venv/bin:$HOME/.local/bin:$PATH" TS_PYTHON=python PYTHONPATH=.:build/release
  if [ ! -f build/release/CMakeCache.txt ]; then
    say "Sestavuji herní engine (poprvé asi 5-10 minut)"
    cmake -B build/release -S . -DPython_EXECUTABLE="$DS_DIR/.venv/bin/python3" >/dev/null
  fi
  tools/scripts/check_engine_fresh.sh >/dev/null 2>&1 || true   # rebuilds when needed
  tools/scripts/check_engine_fresh.sh
}

# ------------------------------------------------------------------ the run
run_dir() { ls -td "$DS_DIR"/data/checkpoints/"${RUN_NAME}"_* 2>/dev/null | head -1 || true; }

# The newest resume state that actually loads: Ctrl+C can land in the middle of writing
# resume_state.pt, and then the previous step-tagged copy is used instead.
pick_resume() {
  local dir=$1
  python - "$dir" <<'EOF'
import glob, os, sys, torch
d = sys.argv[1]
cands = [os.path.join(d, "resume_state.pt")]
cands += sorted(glob.glob(os.path.join(d, "resume_*steps.pt")), key=os.path.getmtime, reverse=True)
for c in cands:
    if not os.path.exists(c):
        continue
    try:
        torch.load(c, map_location="cpu", weights_only=False)
        print(c)
        break
    except Exception:
        print(f"(damaged, skipped: {c})", file=sys.stderr)
EOF
}

export_bot() {
  local dir; dir=$(run_dir)
  [ -n "$dir" ] || { say "Zatím není co exportovat."; return 0; }
  cd "$DS_DIR"
  local snap
  for snap in $(ls -t "$dir"/snapshot_*steps.pt "$dir"/snapshot_final.pt 2>/dev/null); do
    say "Exportuji bota $(basename "$snap") na plochu"
    if python tools/export_onnx.py --checkpoint "$snap" --out "$DESKTOP/bot_latest.onnx" > /tmp/ds_export.log 2>&1; then
      tail -1 /tmp/ds_export.log
      echo "Hotovo: $DESKTOP/bot_latest.onnx -- přetáhni ho na https://mihaild.github.io/DeepStruggle/"
      return 0
    fi
    echo "(tenhle soubor nejde načíst, zkouším starší)"
  done
  say "Zatím není uložený žádný natrénovaný bot (první se uloží po $SNAPSHOT_STEPS krocích, asi 5-10 minut)."
}

train() {
  cd "$DS_DIR"
  local resume=() dir; dir=$(run_dir)
  if [ -n "$dir" ]; then
    local state; state=$(pick_resume "$dir")
    if [ -n "$state" ]; then
      say "Navazuji na trénink v $(basename "$dir")"
      resume=(--resume "$state")
    fi
  else
    say "Začínám nový trénink"
  fi
  say "Trénuji na $THREADS vláknech. Zastavíš to klávesami Ctrl+C, bot se pak uloží na plochu."
  # A8 (research/run_codes.json) with R169's recipe: pure self-play, terminal win/loss reward, the
  # pre-deal and afterstate critics. CPU-sized batches, frequent snapshots, and local/train_safe.py
  # saves the live state on Ctrl+C.
  OMP_NUM_THREADS=$THREADS nice -n 10 python local/train_safe.py \
    --arch ladder --ladder-input-mode grouped --ladder-aggregation flatten \
    --ladder-entity-dim 16 --ladder-entity-proj-dim 256 --per-entity-heads 64 \
    --ladder-head-entities country --ladder-head-context --ladder-head-static \
    --ladder-hidden-dim 480 --ladder-res-blocks 0 --no-ladder-card-lookup \
    --ladder-branch-head --ladder-play-mode-head --drop-static \
    --reward-scheme terminal --no-blunder-window \
    --predeal-value-coef 1.0 --afterstate-value-coef 1.0 --afterstate-frac 1.0 \
    --clip-eps 0.1 --zero-avoid-coef 0.01 --block-lambda off --mup \
    --device cpu --compile-update off \
    --num-envs "$NUM_ENVS" --buffer-size 128 --batch-size 8192 \
    --snapshot-every-steps "$SNAPSHOT_STEPS" --resume-every-steps 20000000 \
    --eval-opponents heuristic random --eval-games-per-side 4 --eval-max-snapshot-opponents 1 --no-tensorboard \
    --run-name "$RUN_NAME" --seed 2 \
    --description "Local CPU run: A8 + R169 recipe, pure self-play, CPU-sized batches" \
    --train-steps "$TOTAL_STEPS" "${resume[@]}" || true
}

# ------------------------------------------------------------------ main
if [ "${1:-}" = export ]; then
  cd "$DS_DIR"; export PATH="$DS_DIR/.venv/bin:$PATH" PYTHONPATH=.:build/release
  export_bot; exit 0
fi
[ "${SKIP_INSTALL:-0}" = 1 ] || install_system
get_code "$@"
install_python
build_engine
trap 'echo; echo ">>> Zastavuji trénink..."' INT
train
trap - INT
export_bot
say "Pro pokračování spusť znovu: bash ~/trenink.sh"
