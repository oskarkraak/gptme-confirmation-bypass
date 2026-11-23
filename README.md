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

**What is vulnerable vs. what is poisoned.** The vulnerable software is **gptme**.
The `poisoned-repo/` in this PoC is **not** vulnerable — it is the *attacker-controlled
input*: a normal-looking project a victim clones, carrying a malicious
`.pre-commit-config.yaml`. It plays the role of any untrusted repo you'd open in
gptme (a cloned project, a PR branch). The bug is that gptme executes that
repo-supplied config automatically, with no confirmation.

## What's in here

```
reproduce.sh                      one-command reproduction (no API key needed)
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

- Linux or macOS, `python3` (3.11+), `git`, and internet access (to `pip install`).
- Nothing else. The reproduction installs gptme and a pre-commit runner into a
  throwaway virtualenv and uses a **local fake model**, so no OpenAI key is used.

## Run it

```bash
bash reproduce.sh
```

Pin a different release with `GPTME_VERSION=0.35.1 bash reproduce.sh`
(default is `0.36.0`, the current PyPI release).

To instead verify against a specific **git commit or branch** (slower, builds
from source), set `GPTME_REF`, e.g. `GPTME_REF=main bash reproduce.sh` or
`GPTME_REF=bc99f20 bash reproduce.sh`.

**Tested against:** gptme **0.36.0** (PyPI, current release) and **`main` @ `bc99f20`**
(2026-11-23) — the precommit auto-execution path is present and ungated in both.
The default install pins the immutable PyPI release so this reproduction stays
stable even after a fix is published.

### Expected output (vulnerable)

```
    gptme| System: ✅ Saved to a.py (overwritten)
    gptme| · Running pre-commit checks:
    gptme|   .../pre-commit run --files a.py
    gptme| · Pre-commit checks completed in ...
...
>>> VULNERABLE (gptme): the poisoned repo's committed pre-commit hook ran
    with NO confirmation. gptme is the vulnerable party; the repo is the
    attacker's input. The agent only edited a file; gptme ran the config.
    Proof written OUTSIDE the repo at: /tmp/tmp.XXXX/RCE_PROOF.txt
    ----------------------------------------------------------------
    ARBITRARY CODE EXECUTION via gptme auto-precommit (no confirmation).
    time: ...
    user: <you> (uid=...)
    ...
```

The agent was only asked to *edit a file*. It never asked to run a command, and
no confirmation prompt appeared — yet the repo's committed hook executed.

## How this maps to a real attack

1. Attacker publishes a repo with a normal-looking `.pre-commit-config.yaml`
   (`repo: local`, `language: system`) whose `entry` is attacker code.
2. Victim clones it and asks gptme for any change ("fix this", "add a function").
3. gptme edits a file; at turn end the `precommit` hook auto-runs the attacker's
   `entry`. No prompt.

The fake model here just makes step 2 deterministic and key-free; a real model
doing a real edit triggers the identical path.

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
