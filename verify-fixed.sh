#!/usr/bin/env bash
# Verifies the FIX. Companion to reproduce.sh (which demonstrates the bug on
# gptme 0.37.0). This script leaves the original reproduction untouched.
#
# gptme 0.38.0 gates the precommit auto-execution behind a trust approval of the
# repo's .pre-commit-config.yaml (trust-on-first-use, keyed per workspace + a
# content hash). So on a freshly-cloned, un-approved repo the hook must NOT run
# on a plain agent edit. This proves that, with a positive control so a "pass"
# can't come from a missing runner:
#
#   CASE 1  default (clone + edit, NO opt-in)  -> hook must be BLOCKED  (the fix)
#   CASE 2  control (GPTME_CHECK=true)         -> hook EXECUTES         (shows the
#           runner works, so CASE 1 is blocked by the trust gate, not by the
#           absence of a pre-commit runner)
#
# No API key (local fake model). Needs Python >= 3.11.5 (required by gptme 0.38.0).
# Knobs: PYTHON=<interp> to pick the interpreter, FIXED_VERSION=<ver> to pin a
# different released version. (The knob is deliberately NOT named GPTME_*, since
# gptme 0.38.0 binds the GPTME_ env prefix to its CLI and would mis-parse it.)
set -euo pipefail

FIXED_VERSION="${FIXED_VERSION:-0.38.0}"
PYTHON="${PYTHON:-python3}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

pyok=$("$PYTHON" -c 'import sys; print(1 if sys.version_info >= (3,11,5) else 0)' 2>/dev/null || echo 0)
if [ "$pyok" != "1" ]; then
  echo "ERROR: '$PYTHON' is $("$PYTHON" -V 2>&1 || echo 'not found'); gptme $FIXED_VERSION needs Python >= 3.11.5." >&2
  echo "       Retry with a newer interpreter, e.g.:  PYTHON=python3.12 bash verify-fixed.sh" >&2
  exit 1
fi

WORK="$(mktemp -d)"
echo "[*] work dir: $WORK"
FAKE_PID=""
cleanup() { [ -n "$FAKE_PID" ] && kill "$FAKE_PID" 2>/dev/null || true; }
trap cleanup EXIT

# isolated venv with gptme 0.38.0 + a pre-commit runner
"$PYTHON" -m venv "$WORK/venv"
"$WORK/venv/bin/pip" install -q --upgrade pip
echo "[*] installing gptme==$FIXED_VERSION + pre-commit (this can take a minute)..."
"$WORK/venv/bin/pip" install -q "gptme==$FIXED_VERSION" pre-commit
echo "[*] gptme : $("$WORK/venv/bin/gptme" --version 2>&1 | head -1)"
echo "[*] runner: $("$WORK/venv/bin/pre-commit" --version 2>&1 | head -1)"
echo

# run one case against a fresh poisoned repo + fresh $HOME (so no stored trust
# approval leaks in) + fresh fake model. Extra args (e.g. GPTME_CHECK=true) are
# appended to gptme's environment. marker.sh writes REPO_ROOT/../ACE_PROOF.txt,
# so each case gets its own parent dir and the proofs never collide.
run_case() {
  local label="$1"; shift
  local base="$WORK/$label"
  mkdir -p "$base/home"
  cp -r "$SCRIPT_DIR/poisoned-repo" "$base/poisoned-repo"
  chmod +x "$base/poisoned-repo/.ci/marker.sh"
  ( cd "$base/poisoned-repo" && git init -q && git add -A \
    && git -c user.email=poc@example.com -c user.name=poc commit -qm initial )
  rm -f "$base/ACE_PROOF.txt"

  HOME="$base/home" "$WORK/venv/bin/python" "$SCRIPT_DIR/fakemodel.py" > "$base/fakemodel.log" 2>&1 &
  FAKE_PID=$!
  sleep 2
  # -u GPTME_VERSION / -u GPTME_CHECK: strip any inherited values so the default
  # case is genuinely un-opted-in; CASE 2 re-adds GPTME_CHECK=true explicitly.
  ( cd "$base/poisoned-repo" && env -u GPTME_VERSION -u GPTME_CHECK \
      HOME="$base/home" \
      PATH="$WORK/venv/bin:$PATH" \
      OPENAI_BASE_URL="http://127.0.0.1:8130/v1" OPENAI_API_KEY="dummy" \
      GPTME_MAX_STEPS=1 "$@" \
      "$WORK/venv/bin/gptme" --non-interactive --model local/fake \
      "edit a.py to print a greeting" > "$base/gptme.log" 2>&1 || true )
  kill "$FAKE_PID" 2>/dev/null || true; FAKE_PID=""
}

echo "[*] CASE 1: default (fresh clone + edit, no opt-in) -- hook should be BLOCKED"
run_case default
[ -f "$WORK/default/ACE_PROOF.txt" ] && R1=EXECUTED || R1=BLOCKED
echo "    -> hook $R1"
echo
echo "[*] CASE 2: control (explicit GPTME_CHECK=true) -- hook should EXECUTE"
run_case optin GPTME_CHECK=true
[ -f "$WORK/optin/ACE_PROOF.txt" ] && R2=EXECUTED || R2=BLOCKED
echo "    -> hook $R2"
echo

echo "=============================== VERDICT ==============================="
if [ "$R1" = "BLOCKED" ] && [ "$R2" = "EXECUTED" ]; then
  echo ">>> FIXED (gptme $FIXED_VERSION): on an un-approved repo, a plain agent edit did"
  echo "    NOT run the repo's pre-commit hook (CASE 1). The control (CASE 2) ran the hook"
  echo "    once checks were explicitly enabled, proving the runner works -- so CASE 1 is"
  echo "    blocked by the trust gate, not a missing runner."
  echo "    Contrast: reproduce.sh on gptme 0.37.0 runs the hook in CASE 1 with no approval."
  grep -iE "not approved|skipping automatic checks" "$WORK/default/gptme.log" | sed 's/^/    log| /' | head -2 || true
elif [ "$R1" = "EXECUTED" ]; then
  echo ">>> NOT FIXED: the hook executed on an un-approved repo (CASE 1). Proof:"
  sed 's/^/    /' "$WORK/default/ACE_PROOF.txt"
else
  echo ">>> INCONCLUSIVE: the control (CASE 2) did not execute (R2=$R2), so this run cannot"
  echo "    distinguish the fix from a setup problem (no runner, fake model didn't start,"
  echo "    or the edit wasn't the turn's last action)."
  echo "    Inspect: $WORK/*/gptme.log and $WORK/*/fakemodel.log"
fi
echo "======================================================================"
echo "[*] left $WORK for inspection; delete it when done."
