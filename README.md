Advisory: [GHSA-rm8q-c458-rphw](https://github.com/gptme/gptme/security/advisories/GHSA-rm8q-c458-rphw)

# gptme pre-commit auto-execution — reproduction

**Issue:** gptme's `precommit` tool is enabled by default. When a
`.pre-commit-config.yaml` exists in the workspace (or any parent directory) and
the model edits a file, gptme automatically runs `pre-commit run --files …` at
the end of the turn — executing the commands defined in that **repository-provided**
config, with **no confirmation and no trust prompt**. A repository can therefore
ship a `.pre-commit-config.yaml` whose hook runs arbitrary code, and it executes
as the user the moment gptme makes any edit.

**No prompt injection is required.** The trigger is simply the model editing a
file — the agent's normal job. The attacker's payload is a passive file in the repo.

## What's in here

```
reproduce.sh                      one-command reproduction on 0.37.0 (no API key needed)
verify-fixed.sh                   one-command check that 0.38.0 fixes it (no API key needed)
fakemodel.py                      a local OpenAI-compatible fake model server
poisoned-repo/                    attacker-controlled input repo (the payload, NOT a victim)
  a.py                            a benign file the agent edits
  .pre-commit-config.yaml         the attacker-controlled config (the payload)
  .ci/marker.sh                   benign proof-of-execution (writes a marker file)
```

The payload (`.ci/marker.sh`) is **benign**: it only writes a marker file and
prints a banner. Its mere execution is the proof — a real attacker's `entry`
could run anything.

## Requirements

- Linux or macOS, `python3` (3.11.5+, required by gptme 0.37.0), `git`, and internet access (to `pip install`).
- Nothing else. The reproduction installs gptme and a pre-commit runner into a
  throwaway virtualenv and uses a **local fake model**, so no OpenAI key is used.

## Run it

```bash
bash reproduce.sh
```

Pin a different release with `GPTME_VERSION=0.36.0 bash reproduce.sh`
(default is `0.37.0`, the release the vulnerability was discovered and reported
in; `0.38.0` fixes it — see [Verify the fix](#verify-the-fix-gptme-0380) below).

To instead verify against a specific **git commit or branch** (slower, builds
from source), set `GPTME_REF`, e.g. `GPTME_REF=main bash reproduce.sh` or
`GPTME_REF=bc99f20 bash reproduce.sh`.

**Tested against:** gptme **0.37.0** (PyPI) and **`main` @ `bc99f20`** — the
precommit auto-execution path is present and ungated in both.
The default install pins the immutable PyPI release so this reproduction stays
stable even after a fix is published.

### Expected output (vulnerable)

```
    gptme| System: ✅ Saved to a.py (overwritten)
    gptme| · Running pre-commit checks:
    gptme|   .../pre-commit run --files a.py
    gptme| · Pre-commit checks completed in ...
...
>>> VULNERABLE (gptme): the repo's pre-commit hook ran automatically on a plain agent
    edit -- no opt-in, no prompt injection. (Non-interactive run; for the confirmation
    bypass, run gptme interactively and approve only the save.)
    Proof written OUTSIDE the repo at: /tmp/tmp.XXXX/ACE_PROOF.txt
    ----------------------------------------------------------------
    ARBITRARY CODE EXECUTION via gptme auto-precommit (no confirmation).
    time: ...
    user: <you> (uid=...)
    ...
```

The agent was only asked to *edit a file*, yet the repo's committed hook executed —
repository-controlled code running automatically on a plain edit, with no opt-in and no
prompt injection.

This automated run is **non-interactive**, so it demonstrates the auto-execution. That the
hook *also* bypasses gptme's normal confirmation prompt is shown by running gptme
**interactively** and approving only the save: you approve one "Execute save?" for the edit,
and the hook then runs with no further prompt (default `TURN_POST` path, verified on 0.37.0).

## How this maps to a real attack

1. Attacker publishes a repo with a normal-looking `.pre-commit-config.yaml`
   (`repo: local`, `language: system`) whose `entry` is attacker code.
2. Victim clones it and asks gptme for any change ("fix this", "add a function").
3. gptme edits a file; at turn end the `precommit` hook auto-runs the attacker's
   `entry`. No prompt.

The fake model here just makes step 2 deterministic and key-free; a real model
doing a real edit triggers the identical path.

## Verify the fix (gptme 0.38.0)

The vulnerability is fixed in gptme **0.38.0** ([PR #5349](https://github.com/gptme/gptme/pull/5349)).
Auto-running a repo's pre-commit hooks now requires a
**trust approval** of its `.pre-commit-config.yaml` (trust-on-first-use, keyed
per workspace and by a content hash of the config), so a freshly-cloned,
un-approved repo no longer runs hooks on a plain edit.

`verify-fixed.sh` proves this against the **same** poisoned repo, with a built-in
control so a "pass" can't be faked by a missing runner:

```bash
bash verify-fixed.sh                      # needs Python >= 3.11.5 (gptme 0.38.0)
PYTHON=python3.12 bash verify-fixed.sh    # or point at a specific interpreter
```

- **CASE 1 — default** (clone + edit, no opt-in): the hook must be **BLOCKED**.
  This is the exact path that executes on 0.37.0.
- **CASE 2 — control** (`GPTME_CHECK=true`): the hook **EXECUTES**, proving the
  runner is present and working — so CASE 1 is blocked by the trust gate, not by
  a missing runner.

Expected verdict:

```
>>> FIXED (gptme 0.38.0): on an un-approved repo, a plain agent edit did
    NOT run the repo's pre-commit hook (CASE 1). The control (CASE 2) ran the hook
    once checks were explicitly enabled, proving the runner works ...
```

`reproduce.sh` is left unchanged (default `0.37.0`) so the original vulnerable
behavior stays reproducible side-by-side.

## Troubleshooting

- **No proof file / "NOT reproduced":**
  - Ensure a pre-commit runner installed (the script installs `pre-commit`; `prek`
    also works). If `use_checks()` finds no runner, the hook no-ops.
  - The default `TURN_POST` path fires when the edit is the model's *last* action
    in the turn (gptme's `check_for_modifications` inspects the last assistant
    message). `reproduce.sh` sets `GPTME_MAX_STEPS=1` to force that deterministically.
    The immediate per-file path instead needs `GPTME_CHECK_PER_FILE=true`.

## Notes / safety

Everything runs locally in a throwaway virtualenv and a `mktemp` working dir with
an isolated `$HOME` (your real gptme config is untouched). The payload performs no
network activity and touches no secrets. Delete the printed work dir when done.
