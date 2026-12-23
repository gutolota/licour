# Licour 0.4.1

Hotfix release fixing Live AOT daemon startup inside the packaged `Licour.app` bundle.

## What's Fixed
- **Bundled Live AOT Daemon Self-Contained (`Resources/AOT/`):**
  - Removed leftover lab-only Python imports (`repo_aot_pilot`, `ripprof_lab`) from `licour_aotd.py`.
  - Bundled all required AOT lifter modules (`build_aot_v2.py`, `build_aot_v2_inproc.py`, `build_aot_v21.py`) inside `Licour.app/Contents/Resources/AOT/tools/`.
  - Added an isolated build-time import check (`PYTHONPATH="" licour_aotd.py --help`) in `scripts/build-app.sh` so missing bundled modules fail the build immediately.
- **Live AOT Daemon Logging:** `LiveAOTSupervisor` now writes `licour_aotd.py` stdout/stderr to `~/Library/Application Support/Licour/Logs/live-aot-<bottle-id>.log` instead of discarding it, making any future daemon diagnostics immediately visible.

Verify the download with `shasum -a 256 -c Licour-0.4.1.dmg.sha256`.
