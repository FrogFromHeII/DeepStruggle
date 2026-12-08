#!/usr/bin/env python3
"""Run tools/train.py so that Ctrl+C (SIGINT) loses nothing, for the local CPU run (trenink.sh).

tools/train.py writes its resume state only at each snapshot, and a Ctrl+C between two snapshots
dropped everything since the last one (on a laptop CPU, tens of minutes). This wrapper, without
changing the training code:

* writes every resume state atomically (a temporary file, then a rename) with SIGINT held off, so a
  Ctrl+C can never leave a half-written resume_state.pt;
* on Ctrl+C, writes one more resume state from the live model and trainer, at the trainer's own
  step counter, plus a snapshot_<steps>steps.pt of the weights (the playable network), and then
  exits quietly instead of printing a traceback.
"""

from __future__ import annotations

import os
import runpy
import signal
import sys
import time
from typing import Any, Dict, Optional

os.environ.setdefault("OMP_WAIT_POLICY", "PASSIVE")   # as tools/train.py, before torch loads
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, ROOT)

import ts_engine  # noqa: E402, F401 -- loaded first, as tools/train.py does
import torch  # noqa: E402

import ai.training.generic_trainer as gt  # noqa: E402

_original_save = gt.save_resume_state
_last: Dict[str, Any] = {}


def _atomic(save: Any, path: str, *args: Any, **kwargs: Any) -> None:
    old = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGINT})
    try:
        tmp = path + ".tmp"
        save(tmp, *args, **kwargs)
        os.replace(tmp, path)
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, old)


def _safe_save(path: str, model: torch.nn.Module, trainer: Any, iteration: int, total_env_steps: int,
               elapsed_seconds: float, seed: Optional[int] = None, ema: Any = None,
               seeds: Optional[Dict[str, Optional[int]]] = None) -> None:
    kwargs: Dict[str, Any] = {"seed": seed, "ema": ema, "seeds": seeds}
    _atomic(_original_save, path, model, trainer, iteration, total_env_steps, elapsed_seconds, **kwargs)
    if os.path.basename(path) == gt.RESUME_FILENAME:
        _last.update(path=path, model=model, trainer=trainer, iteration=iteration,
                     elapsed=elapsed_seconds, at=time.time(), kwargs=kwargs)


gt.save_resume_state = _safe_save


def _save_on_stop() -> Optional[int]:
    """The live state at Ctrl+C, or None before the first resume state (nothing to anchor it to)."""
    if not _last:
        return None
    trainer = _last["trainer"]
    model = _last["model"]
    steps = int(getattr(trainer, "total_env_steps", 0))
    iteration = int(getattr(trainer, "total_iterations", _last["iteration"]))
    elapsed = float(_last["elapsed"]) + (time.time() - float(_last["at"]))
    signal.signal(signal.SIGINT, signal.SIG_IGN)   # a second Ctrl+C must not cut this short
    _atomic(_original_save, _last["path"], model, trainer, iteration, steps, elapsed, **_last["kwargs"])
    snap = os.path.join(os.path.dirname(_last["path"]), f"snapshot_{steps}steps.pt")
    _atomic(lambda p: torch.save(model.state_dict(), p), snap)
    return steps


def main() -> None:
    sys.argv = [os.path.join(ROOT, "tools", "train.py")] + sys.argv[1:]
    try:
        runpy.run_path(sys.argv[0], run_name="__main__")
    except KeyboardInterrupt:
        print("\n>>> Trénink přerušen, ukládám aktuální stav...", flush=True)
        steps = _save_on_stop()
        if steps is None:
            print(">>> Ještě nebyl uložen žádný stav (ukládá se poprvé hned po spuštění).", flush=True)
        else:
            print(f">>> Uloženo: {steps:,} kroků tréninku.", flush=True)


if __name__ == "__main__":
    main()
