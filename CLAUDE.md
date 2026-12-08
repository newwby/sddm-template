# SDDM-managed repository

This repo is developed by SDDM: a local poller picks up GitHub issues labelled
`sddm:approved` and runs Claude Code headless to complete them.

## Rules for every run

- Work only on the issue you were given. Its title and body are the spec.
- Work on branch `sddm/issue-<N>`, branched from an up-to-date `main`.
- Open a pull request with `gh pr create`. Its body must contain `Closes #<N>`.
- Never merge. The SDDM script merges once CI passes.
- Never edit `tests/acceptance/` unless the issue is labelled `sddm:write-tests`.
  Acceptance tests are written by a separate issue, not by the agent being tested.
- Make the acceptance tests pass. Do not weaken, skip or delete them.
- If a tool you need is denied, do not work around it. Comment on the issue with
  `gh issue comment <N>` starting `blocked:` and name the exact tool rule needed,
  for example `blocked: Bash(cargo:*)`.

## Layout

| Path | Purpose |
|---|---|
| `.sddm/stacks/.<name>/` | Autoload stacks (e.g. `.core`, or a repo's own `.myproject`): always loaded |
| `.sddm/stacks/<stack>/` | Task stacks: loaded only when the issue names them |
| `.sddm/scripts/resolve-tools.ps1` | Works out the allowed / denied tools for a run |
| `.sddm/scripts/setup.ps1` | One-time local setup, run by `sddm new` / `sddm adopt` |
| `tests/acceptance/` | Locked acceptance tests |
| `.github/workflows/ci.yml` | Lock on `tests/acceptance/` + runs each stack's `ci.sh` |

## Stacks

Each stack folder has `tools_approved.json` and `tools_denied.json` (JSON arrays of rules).
An issue names its task stacks on one line of its body, in load order:

```
Stacks: python, npm
```

Load order is task stacks (issue order), then autoload stacks (A-Z). On a conflict the
later stack wins, so autoload stacks beat task stacks, and `.myproject` beats `.core`.
