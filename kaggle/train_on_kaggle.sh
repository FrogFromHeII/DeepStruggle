#!/usr/bin/env bash
# Train a DeepStruggle bot on a free Kaggle GPU, one session (max 12 h) at a time.
#
# Each session: install the toolchain, build the engine, pick up the run from the previous
# session's output (if one is attached as input), train until shortly before Kaggle's 12-hour
# limit, then copy a lean copy of the run directory to /kaggle/working so the next session (and
# the browser workbench, via the exported .onnx) can use it. Training itself goes through
# tools/train.py, as everywhere else in this repository.
#
# Settings (environment variables, all optional):
#   RUN_NAME       run name (default E9-A8-R169-S1)
#   TOTAL_STEPS    the run's whole budget in env steps, across sessions (default 4,000,000,000)
#   SESSION_HOURS  wall time this script may use, setup included (default 11.5)
#   DEVICE         cuda or cpu (default cuda)
#   COMPILE        torch.compile mode for the update: off, default, max-autotune (default max-autotune)
#   EXTRA_ARGS     extra flags for tools/train.py (used by the CPU smoke test)
#   WORK           where the repository is built (default /tmp/DeepStruggle on Kaggle, else ~/ds-work)
#   OUT            where the run is copied at the end (default /kaggle/working)
#   INPUT          where previous sessions' outputs are searched (default /kaggle/input)
set -euo pipefail

START=$(date +%s)
RUN_NAME=${RUN_NAME:-E9-A8-R169-S1}
TOTAL_STEPS=${TOTAL_STEPS:-4000000000}
SESSION_HOURS=${SESSION_HOURS:-11.5}
DEVICE=${DEVICE:-cuda}
COMPILE=${COMPILE:-max-autotune}
EXTRA_ARGS=${EXTRA_ARGS:-}
OUT=${OUT:-/kaggle/working}
INPUT=${INPUT:-/kaggle/input}
REPO_URL=${REPO_URL:-https://github.com/FrogFromHeII/DeepStruggle}
REPO_BRANCH=${REPO_BRANCH:-kaggle-training}
if [ -z "${WORK:-}" ]; then
  if [ -d /kaggle ]; then WORK=/tmp/DeepStruggle; else WORK=$HOME/ds-work/DeepStruggle; fi
fi
DEADLINE=$(( START + $(python3 -c "print(int(float('$SESSION_HOURS') * 3600))") ))
log() { echo "[kaggle $(date -u +%H:%M:%S)] $*"; }

# ---------------------------------------------------------------- 1. toolchain
log "1/5 toolchain"
if ! command -v clang >/dev/null || ! command -v ld.lld >/dev/null || ! command -v llvm-ar >/dev/null; then
  SUDO=""; [ "$(id -u)" != 0 ] && SUDO=sudo
  $SUDO apt-get -o Acquire::Retries=3 update -q
  $SUDO apt-get -o Acquire::Retries=3 install -y -q clang llvm lld libgomp1 cmake
fi
if ! command -v uv >/dev/null; then
  curl -LsSf https://astral.sh/uv/install.sh | sh
  export PATH="$HOME/.local/bin:$PATH"
fi

# ---------------------------------------------------------------- 2. code + Python env
log "2/5 code and Python packages"
if [ ! -d "$WORK/.git" ]; then
  mkdir -p "$(dirname "$WORK")"
  git clone --depth 1 --branch "$REPO_BRANCH" "$REPO_URL" "$WORK"
fi
cd "$WORK"
if [ ! -x .venv/bin/python ]; then
  uv venv --python "$(cat .python-version | sed 's/^ts-//')" .venv
  uv pip install --python .venv/bin/python -r requirements.txt
fi
export PATH="$WORK/.venv/bin:$PATH" TS_PYTHON=python PYTHONPATH=.:build/release
gpu_ok() {
  python - <<'EOF'
import sys, torch
ok = torch.cuda.is_available()
print("torch", torch.__version__, "cuda available:", ok)
if ok:
    print("GPU:", torch.cuda.get_device_name(0), "capability", torch.cuda.get_device_capability(0))
    torch.zeros(1, device="cuda").add_(1)   # fails here if this build has no kernels for the card
sys.exit(0 if ok else 1)
EOF
}
if [ "$DEVICE" = cuda ] && ! gpu_ok; then
  # PyPI's torch is built for the newest CUDA; an older driver needs a build for an older CUDA.
  for cu in cu130 cu128 cu126; do
    log "retrying with torch built for $cu"
    uv pip install --python .venv/bin/python --reinstall-package torch torch \
      --index-url "https://download.pytorch.org/whl/$cu" && gpu_ok && break
  done
  gpu_ok || { log "no usable GPU: in Kaggle pick Accelerator 'GPU T4 x2' (P100 is too old for this torch)"; exit 1; }
fi

# ---------------------------------------------------------------- 3. engine
log "3/5 engine build"
cmake -B build/release -S . -DPython_EXECUTABLE="$WORK/.venv/bin/python3" >/dev/null
tools/scripts/check_engine_fresh.sh || true   # a fresh directory rebuilds and exits 1 by design
tools/scripts/check_engine_fresh.sh

# ---------------------------------------------------------------- 4. previous session
log "4/5 looking for the previous session's run in $INPUT"
mkdir -p data/checkpoints
RESUME_ARGS=()
PREV=$(find "$INPUT" -maxdepth 6 -type f -name resume_state.pt -path "*${RUN_NAME}_*" 2>/dev/null \
       | xargs -r ls -t 2>/dev/null | head -1 || true)
if [ -n "$PREV" ]; then
  PREV_DIR=$(dirname "$PREV")
  RUN_DIR="data/checkpoints/$(basename "$PREV_DIR")"
  log "continuing $PREV_DIR"
  rm -rf "$RUN_DIR"; cp -r "$PREV_DIR" "$RUN_DIR"
  RESUME_ARGS=(--resume "$RUN_DIR/resume_state.pt")
else
  log "no previous run found: starting a new one"
fi

# ---------------------------------------------------------------- 5. train
# A8 (research/run_codes.json) with R169's recipe: pure self-play (no opponent pool, the
# flagship since 2026-11-15), terminal win/loss reward, the pre-deal and afterstate critics.
log "5/5 training until $(date -u -d "@$DEADLINE" +%H:%M) UTC"
ARGS=(
  --arch ladder --ladder-input-mode grouped --ladder-aggregation flatten
  --ladder-entity-dim 16 --ladder-entity-proj-dim 256 --per-entity-heads 64
  --ladder-head-entities country --ladder-head-context --ladder-head-static
  --ladder-hidden-dim 480 --ladder-res-blocks 0 --no-ladder-card-lookup
  --ladder-branch-head --ladder-play-mode-head --drop-static
  --reward-scheme terminal --no-blunder-window
  --predeal-value-coef 1.0 --afterstate-value-coef 1.0 --afterstate-frac 1.0
  --clip-eps 0.1 --zero-avoid-coef 0.01 --block-lambda off --mup --batch-size 16384
  --compile-update "$COMPILE"
  --device "$DEVICE"
  --run-name "$RUN_NAME" --seed 1
  --description "Kaggle free-GPU run: A8 + R169 recipe, pure self-play"
  --train-steps "$TOTAL_STEPS"
  --eval-opponents heuristic random --eval-games-per-side 20
  --no-tensorboard
)
# shellcheck disable=SC2206
ARGS+=($EXTRA_ARGS)

python tools/train.py "${ARGS[@]}" "${RESUME_ARGS[@]}" 2>&1 | tee -a train_session.log &
TRAIN_PID=$!

# Stop shortly after a fresh resume_state.pt has been written once the deadline has passed, so the
# state the next session starts from is never cut in half (torch.save is not atomic).
RUN_DIR_NOW=""
while kill -0 "$TRAIN_PID" 2>/dev/null; do
  sleep 30
  if [ -z "$RUN_DIR_NOW" ]; then
    RUN_DIR_NOW=$(ls -td data/checkpoints/"${RUN_NAME}"_* 2>/dev/null | head -1 || true)
  fi
  if [ "$(date +%s)" -ge "$DEADLINE" ] && [ -n "$RUN_DIR_NOW" ]; then
    STATE="$RUN_DIR_NOW/resume_state.pt"
    BEFORE=$(stat -c %Y "$STATE" 2>/dev/null || echo 0)
    log "deadline reached: waiting for the next resume state"
    HARD_STOP=$(( DEADLINE + 1800 ))
    while kill -0 "$TRAIN_PID" 2>/dev/null; do
      NOW_M=$(stat -c %Y "$STATE" 2>/dev/null || echo 0)
      if [ "$NOW_M" != "$BEFORE" ]; then sleep 90; break; fi
      if [ "$(date +%s)" -ge "$HARD_STOP" ]; then log "no new state in 30 min, stopping anyway"; break; fi
      sleep 10
    done
    pkill -INT -f "tools/train.py" || true
    sleep 20
    pkill -KILL -f "tools/train.py" || true
    break
  fi
done
wait "$TRAIN_PID" || true

# ---------------------------------------------------------------- save a lean copy
RUN_DIR_NOW=$(ls -td data/checkpoints/"${RUN_NAME}"_* 2>/dev/null | head -1 || true)
if [ -z "$RUN_DIR_NOW" ]; then log "no run directory was written"; exit 1; fi
python - "$RUN_DIR_NOW/resume_state.pt" <<'EOF'
import sys, torch
torch.load(sys.argv[1], map_location="cpu", weights_only=False)
print("resume state loads:", sys.argv[1])
EOF
DEST="$OUT/$(basename "$RUN_DIR_NOW")"
log "copying the run to $DEST"
rm -rf "$DEST"; mkdir -p "$DEST"
# Everything small, the newest resume state and the newest snapshot (the playable network).
find "$RUN_DIR_NOW" -maxdepth 1 -type f ! -name '*.pt' ! -name run.pid -exec cp {} "$DEST"/ \;
cp "$RUN_DIR_NOW/resume_state.pt" "$DEST"/
LATEST=$(ls -t "$RUN_DIR_NOW"/snapshot_*.pt 2>/dev/null | head -1 || true)
[ -n "$LATEST" ] && cp "$LATEST" "$DEST"/
cp train_session.log "$DEST"/ 2>/dev/null || true
if [ -n "$LATEST" ]; then
  python tools/export_onnx.py --checkpoint "$LATEST" --out "$OUT/bot_latest.onnx" || log "ONNX export failed"
fi
log "done in $(( ($(date +%s) - START) / 60 )) min"
du -sh "$OUT"/* || true
