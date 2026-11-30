# Cron file conventions

This document captures the conventions every `/etc/cron.d/metal-*` file in this project must follow. It exists because a single non-compliant cron file caused the 2026-06-19 01:30 UTC `metal-evidence` failure: the redirect pointed at `/var/log/gen-evidence.log` where the `<deploy_user>` user had no create permission, and bash rejected the redirect before `push-to-web-host.sh` could run.

## Required rules

### 1. Log path MUST be project-local

```
GOOD:  >> <deploy_path>/logs/<name>.log 2>&1
BAD:   >> /var/log/<name>.log 2>&1
```

`/var/log/` is owned by `root:syslog`, mode `0755`. The `<deploy_user>` user is not in the `syslog` group, so it cannot create new files there. Existing logs under `/var/log/` (e.g. `node-info.log`, `server-status.log`) work only because root pre-created them and chowned to `<deploy_user>`. New cron entries MUST NOT depend on that one-time setup — they MUST log under the project's `logs/` directory, which is owned by `<deploy_user>:<deploy_user>` with mode `0775`.

If the project's `logs/` directory does not yet exist, the cron-installer creates it first:

```sh
sudo -u <deploy_user> mkdir -p <deploy_path>/logs
sudo -u <deploy_user> touch    <deploy_path>/logs/<name>.log
```

### 2. Wrap the work in a compound, redirect (or pipe) the compound

```
GOOD:  { ...stuff... } >> <deploy_home>/.../logs/<name>.log 2>&1
BAD:   ...stuff... >> <deploy_home>/.../logs/<name>.log 2>&1

GOOD:  { ...stuff... } 2>&1 | logger -t <tag>
GOOD:  bash -c "...stuff..." 2>&1 | logger -t <tag>
BAD:   ...stuff... 2>&1 | logger -t <tag>
```

Without the braces (or an equivalent `bash -c "..."` wrapper), a redirect OR a pipe attaches only to the last `simple command` in the chain (POSIX shell rule — a pipeline binds tighter than `&&`). Earlier commands' stdout is discarded by cron (mailed to the operator, but there's no MTA on this host). The braces are an explicit grouping so every command in the chain shares the same log target or pipe destination — `scripts/check-cron-file.sh` Rule 2 enforces this for both the redirect and the pipe form (widened 2026-08-07; see "Alternative form" below for the pipe case in detail).

### 3. Emit start / end markers and capture rc

```
30 1 * * * <deploy_user> { \
    echo "=== <name> start $(date -u +\%FT\%TZ) ==="; \
    cd <repo> && bash scripts/<step1>.sh && bash scripts/<step2>.sh; \
    rc=$?; \
    echo "=== <name> end $(date -u +\%FT\%TZ) rc=$rc ==="; \
} >> <deploy_home>/.../logs/<name>.log 2>&1
```

The start / end lines make every cron run visually obvious in the log. `rc=$?` captures the exit status of the last command in the chain (which, because of `&&`, is either the first failure or the final success). Together they make a future audit answer "did the 2026-06-30 firing complete?" in one `grep`.

### 4. Escape `%` in cron files

Cron treats unescaped `%` as a newline-of-input separator. Inside the command, `\%` makes cron preserve `%` literally so the shell can run `date -u +\%FT\%TZ`. Bare `%` will silently truncate the command at that character.

### 5. Set `SHELL=/bin/bash`, `PATH`, and project-specific env vars at the top

```
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
WEB_PUSH_KEY=<deploy_home>/.ssh/<key>
WEB_HOST_FILE=/etc/freedom-yield/<host-file>
```

cron's default environment is intentionally minimal. Set what your script needs. The values land in the spawned shell's environment (not as shell-local assignments), so children inherit them. Without explicit `SHELL`, cron defaults to `/bin/sh`, which lacks bash features (the `{ ... }` compound works in both, but `$()`, `$RANDOM`, etc., differ).

### 6. Set `FY_LIVE=1` when the cron invokes a side-effecting script

```
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
FY_LIVE=1
15 5 * * * <deploy_user> bash <deploy_home>/.../scripts/check-host-drift.sh 2>&1 | logger -t host-drift
```

`scripts/lib/side-effects.sh` (2026-08-06) gates production side effects that actually go through it — a notice sent through the library's `fyd_notify` (the single notify route), or a `/var/lib/freedom-yield` state-dir write — behind `FY_LIVE=1`. Anything else (unset, `0`, anything but the literal `1`) is a loud dry no-op: the suppressed action logs one `DRY: would ...` line to stderr and returns success. Only cron env headers are meant to carry `FY_LIVE=1`; a test or an interactive shell that doesn't set it stays hermetic by default.

**`push-to-web-host.sh` is the allowlisted script that never checks `FY_LIVE` itself, worth naming explicitly because it is easy to misread as gated.** The other allowlisted scripts source `scripts/lib/side-effects.sh`, or call `fyd_notify`/`fyd_live_write`/`fyd_live_run`/`fyd_is_live`, and are gated inside the script itself.

- **Notices** used to have a second ungated script, the old direct sender script. Since 2026-11-30 there is no such script: every call site, on the validator host and (since the external watch reads `fyd_is_live` too) on the web host, reaches the single `fyd_notify` function, which checks `fyd_is_live` itself before it sends or keeps anything (see `docs/MONITORING_NOTIFY_CALLERS.md`). The off-host watch's cron line carries `FY_LIVE=1` like every other cron; there is no separate live switch for the watch.
- **`push-to-web-host.sh`** has no such wrapper convention at all. Every call site invokes it directly (`bash scripts/push-to-web-host.sh ...`, in crons and in scripts like `append-anchor-history.sh`), and `docs/CYCLE_GATE.md` step 3 states the same conclusion independently: "`push-to-web-host.sh` has no `FY_LIVE` concept at all — every invocation pushes unconditionally." There is no path through which `FY_LIVE=1` changes this script's behavior.

Rule 6 still requires the flag on any cron invoking it, and for `push-to-web-host.sh` that requirement is allowlist POLICY (any cron doing a publish is worth the discipline of an explicit `FY_LIVE=1`), not a functional gate the script honors. See the worked example below for what this means in practice for a cron that chains it.

A cron whose invoked command never notifies, never pushes, and never touches `/var/lib/freedom-yield` does not need the line. `scripts/check-cron-file.sh` Rule 6 enforces this: it fails a candidate cron whose command references a known side-effecting script (or one that sources `scripts/lib/side-effects.sh`) without a `FY_LIVE=1` line, and passes everything else without requiring the line.

`/etc/cron.d/metal-reward-tracker` (2026-09-07, written by `scripts/install-reward-tracker-cron.sh`) is in Rule 6's scope through the second, dynamic layer, not the allowlist: `reward-tracker.sh` sources `scripts/lib/side-effects.sh` and routes its ledger append, state write, digest-file write AND its one-per-matured-cycle notice through it, so without `FY_LIVE=1` every one of those is a dry no-op and a matured cycle's reward would never be recorded. The installer runs the linter as its pre-flight (exit 4 on failure); the generated file passes with Rule 6 reporting `FY_LIVE=1 present (required by: reward-tracker.sh)` (measured 2026-09-07, `Result: 0 violation(s)`).

**This is a per-file judgment, not a per-script one — distinguish the TEMPLATE from what is actually DEPLOYED.** `scripts/vps-bootstrap.sh`'s `step_node_info_cron` / `step_server_status_cron` templates, as currently written, only run `node-info.sh` / `server-status.sh` and overwrite a `public/api/*.json` file directly — no notify, no push, no state dir — so, before rule 7, a cron generated fresh from either template did not need `FY_LIVE=1`. Since rule 7 both templates call `notify-cron-rc.sh` (a side-effecting script) after their end marker and therefore carry `FY_LIVE=1`. But the 2026-07-07 host audit (`docs/audits/constitution-2026-07-07-host-state-audit.md:36`) found the **live, deployed** `metal-node-info` cron additionally chains a `push-to-web-host.sh` publish leg that the template does not generate (one of 9 "publish 系" crons on that host). That deployed file DOES need `FY_LIVE=1` — Rule 6 already detects this correctly, because it reads the actual command line in front of it (`push-to-web-host.sh` is on Rule 6's allowlist) rather than trusting a script-name-based rule of thumb. `metal-server-status` is not on that publish list and remains genuinely out of scope in both the template and (per the same audit) the deployed file. Do not use "`node-info` is out of scope" as a general statement when reasoning about a specific host's cron — always check what that file's command line actually invokes.

### 7. Tell the operator once when a job fails, and once when it recovers

A cron line that only writes its end marker to a log tells nobody. `/etc/cron.d/metal-renewal-ics` failed with rc=1 every morning for 24 days (2026-11-07 to 2026-11-30) and no notice was sent. So right after the end marker, call `scripts/notify-cron-rc.sh <cron file name> "$rc"`:

```
30 1 * * * <deploy_user> { \
    echo "=== <name> start $(date -u +\%FT\%TZ) ==="; \
    cd <repo> && bash scripts/<step>.sh; \
    rc=$?; \
    echo "=== <name> end $(date -u +\%FT\%TZ) rc=$rc ==="; \
    bash <repo>/scripts/notify-cron-rc.sh <name> "$rc"; \
} >> <deploy_home>/.../logs/<name>.log 2>&1
```

- `<name>` is the cron file name under `/etc/cron.d/` (it must match `^[a-z0-9][a-z0-9-]{0,63}$`). One state line per job lives in `$(fyd_state_dir)/cron-rc/<name>.state`: `ok`, or `fail <UTC time of the first failure>`.
- The first failure sends one high-priority notice through `fyd_notify`. Failures that follow send nothing. The first success after a failure sends one "recovered" notice.
- The state moves only when `fyd_notify` returned 0. A notice that could not be kept is sent again on the next run.
- The script always exits 0 (64 for a wrong argument list): it never changes the cron line's own rc. An rc that is not exactly `0` (empty, `abc`, `-1`) counts as a failure.
- Because the script sends through `fyd_notify` and writes through `fyd_live_write`, the cron file needs `FY_LIVE=1` (rule 6). `scripts/check-cron-file.sh` enforces that on its own; `tests/cron-generators-lint/` checks that every generator's line carries the call.
- A job whose generator is not in this repo (`cron_installer_in_repo: false` in `deploy/publication.json`) gets the same call added by hand on the host.

#### The `logger` form, and the third argument

A line that sends its output to syslog carries the same markers and the same call; the `{ ... }` group is piped to `logger` instead of appended to a file (the start / end markers are written the way `scripts/vps-bootstrap.sh` writes them):

```
15 5 * * * <deploy_user> { echo "=== <name> start $(date -u +\%FT\%TZ) ==="; bash <repo>/scripts/<script>.sh; rc=$?; echo "=== <name> end $(date -u +\%FT\%TZ) rc=$rc ==="; bash <repo>/scripts/notify-cron-rc.sh <name> "$rc" <handled codes>; } 2>&1 | logger -t <tag>
```

`notify-cron-rc.sh <name> <rc> [<handled codes>]`: the optional third argument is `1`..`255` joined by commas (`1,2`). It lists the rcs on which the job's own script has already called `fyd_notify` on every path, so one failure is not two notices.

- An rc in the list sends nothing and leaves the state alone: it is neither the start of a failure nor a recovery.
- rc 0 and any other non-zero rc behave as before.
- A list of any other shape (empty element, not a number, `0`, above 255, a space, a leading zero) is treated as no list at all: every non-zero rc counts (the safe side), one line goes to stderr, the exit stays 0.
- More than three arguments is exit 64.
- An rc that can come from an implicit abort (`set -e` / `set -u`, ordinarily 1) and an rc that a script returns on a run where it suppresses a repeat notice never go into the list: a quiet path would leave both the script and the cron silent.
- A number goes into the list only after every `exit N` / `return N` of the script was read and a `fyd_notify` call was found before each one. A path that stays quiet (a once-per-outage counter, a missing library, a plain `exit 2` before the notice) keeps its number out of the list: two notices are better than none.

The six `logger` crons (`tests/cron-generators-lint/` pins each file name and list):

| cron file name | script | handled codes | what the other exits do |
|---|---|---|---|
| `metal-host-drift` | `check-host-drift.sh` | `1` | 2 (not a git checkout, no notice on that path) and 3 (library missing) are counted by the cron |
| `metal-host-advance` | `advance-host-checkout.sh` | none | every non-zero rc is counted. 1 stays out because an implicit abort under `set -e` (a failed `exec 9>` on the lock file) ends the script with rc 1 and no notice. 2 (not a git checkout) has no notice either |
| `metal-identity-pins` | `check-identity-pins.sh` | `2,4` | 1 and 5 (library missing) are counted by the cron. 3 stays out because the run that is suppressed as a repeat ends with rc 3 without calling `fyd_notify` (a repeat is not announced) |
| `metal-pulsevm-watch` | `check-pulsevm-upstream.sh` | `3` | 4 and 5 are quiet inside the script until the third failure in a row, so the cron counts them (a first notice on the first day) |
| `metal-reward-tracker` | `reward-tracker.sh` | none | every non-zero rc is counted |
| `metal-anchor-publish-health` | `check-anchor-publish-health.sh` | `2,4,5` | 1 and 6 (library missing) are counted by the cron. 3 stays out because the run that is suppressed as a repeat ends with rc 3 without calling `fyd_notify` (a repeat is not announced) |

## Alternative form: piping to `logger` instead of a log file

A single-command cron line can pipe its output straight to `logger` instead
of redirecting into a project log file — e.g. the real `metal-host-advance`
entry:

```
45 4 * * * <deploy_user> { echo "=== metal-host-advance start $(date -u +\%FT\%TZ) ==="; bash <deploy_path>/scripts/advance-host-checkout.sh; rc=$?; echo "=== metal-host-advance end $(date -u +\%FT\%TZ) rc=$rc ==="; bash <deploy_path>/scripts/notify-cron-rc.sh metal-host-advance "$rc"; } 2>&1 | logger -t host-advance
```

(Since 2026-11-30 the `logger` lines carry the start / end markers and the failure notice of rule 7, see "The `logger` form, and the third argument" there. The paragraphs below describe the `logger` sink itself.)

This is intentional: `logger -t <tag>` writes each invocation straight into
syslog with its own timestamp, so there is no project log file to wrap a
redirect around, and syslog already gives per-invocation timestamps (e.g.
`journalctl -t host-advance`); the start / end markers add the rc of each run.

The line above elides the env header to keep the focus on the piping style —
it is not the whole installed file. The real `/etc/cron.d/metal-host-advance`
(written by `scripts/install-metal-host-advance-cron.sh`) DOES carry
`FY_LIVE=1`, because `advance-host-checkout.sh` calls `fyd_notify` on its
anomaly paths and is on Rule 6's side-effecting allowlist. Do not read that
as "the whole script is gated," though: per `advance-host-checkout.sh:143-166`,
`FY_LIVE=1` governs only the notice (`fyd_notify`) channel — the git mutations
(fetch, `checkout -- public/`, self-heal, `pull --ff-only`) that are this
cron's entire purpose are deliberately ungated and run the same either way.
A missing `FY_LIVE=1` here would silence anomaly alerts, not the advance
itself.

`/etc/cron.d/metal-reward-tracker` is the same shape — a single
`bash <repo>/scripts/reward-tracker.sh 2>&1 | logger -t reward-tracker`
line (no `&&` chain, so Rule 2 has nothing to check; syslog via
`journalctl -t reward-tracker`) under an env header that carries
`FY_LIVE=1`, which there gates every write the script performs, not just
its alert channel (see Rule 6 above).

**What each rule actually checks, per line** (corrected 2026-08-07 — this
section previously said Rule 2 only looks at `>>`, which stopped being true
the day Rule 2 was widened to also catch a `&&` chain piped to `logger`):

- **Rule 3** (start/end markers + `rc=$?`) only ever applies to a line
  containing a literal `>>`. A `| logger` line has no `>>`, so Rule 3 never
  engages for it — this part is unchanged.
- **Rule 2** applies to any line with a **top-level `&&` chain**, not just
  lines containing `>>`. It requires the chain's sink — `>>`, a bare `>`, OR
  a `|` pipe — to cover the WHOLE chain: a pipeline binds tighter than
  `&&`, so `A && B 2>&1 | logger` pipes only `B`'s output; `A`'s is
  discarded by cron (mailed to the operator, but there's no MTA on this
  host) — the exact same POSIX-precedence problem as the un-braced `>>`
  case in rule 2 above, not a different one. A line with **no** `&&` — like
  `metal-host-advance` above, a single command — has no chain for Rule 2 to
  check at all, so it reports 0 violations for that line regardless of
  whether it redirects, pipes, or does neither. That part is still true and
  still by design, not a gap: there is nothing to scope-mismatch when there
  is only one command. **This is a guarantee about one `&&` chain, not about
  the whole line**: `;`- and `||`-joined statements are entirely outside
  Rule 2's scope, and a correctly-wrapped `{ ... } | sink` group elsewhere on
  the same line satisfies the check by itself, so an independent unwrapped
  `;`-separated chain sharing that line has the identical redirect-scope
  problem but is not detected (see `scripts/check-cron-file.sh`'s own "Known
  gaps" comment; no production cron line in this repo has ever had this
  shape).

**A chained command piped to `logger` MUST still be wrapped**, exactly like
the `>>` case — either with `{ ... }` (sink placed right after the closing
brace) or by running the whole chain inside a single `bash -c "..."`
invocation (the chain is then opaque to cron; the outer pipe scopes that one
process). The real `freedom-yield-peer-geo` entry uses the second form:

```
GOOD:  bash -c "cd <repo> && python3 scripts/peer-geo.py && bash scripts/push-to-web-host.sh peer-geo.json" 2>&1 | logger -t peer-geo
GOOD:  { cmd1 && cmd2 ; } 2>&1 | logger -t <tag>
BAD:   cmd1 && cmd2 2>&1 | logger -t <tag>          # only cmd2 reaches the tag
```

Use the plain `| logger -t <tag>` form (no wrapper needed) only for a
**single command with no `&&` chain**, when syslog is an acceptable
destination; use `{ ... } >> logs/<name>.log 2>&1` or a wrapped/`bash -c`
pipe form from rules 1-3 above when the entry chains multiple scripts with
`&&` and needs a project-local, greppable log file (or syslog with all
commands' output preserved).

## Worked example: `/etc/cron.d/metal-evidence`

This block was captured on 2026-06-19 when the file was live-patched to
fix the `/var/log` redirect bug (see "Related lessons" below) — compliant
with every rule that existed at the time, and a record of that day's edit
rather than a transcript of what the host holds now (see the note below the
block). **It was never updated for Rule 6** (`FY_LIVE=1`, added 2026-08-06,
above): the block as it stood until 2026-08-17 invoked
`push-to-web-host.sh` without the flag, so feeding it to
`scripts/check-cron-file.sh` FAILED Rule 6 — measured, exact message
`references side-effecting script(s) (push-to-web-host.sh) but the file has
no 'FY_LIVE=1' line`. A worked example in the doc that teaches this
project's cron conventions was, itself, non-compliant with one of the five
rules it documents. Corrected below to also satisfy Rule 6.

**This is a reference shape, not a live transcript of the deployed file.**
This repo has no host access to confirm byte-for-byte what
`/etc/cron.d/metal-evidence` holds on the validator host at any given
moment — read the block below as "what a compliant `metal-evidence` cron
file must contain," not as a current-state claim about production. (The
mechanisms that keep a doc's prescribed shape and the deployed file in
sync at all — `scripts/check-cron-file.sh` at install time, and this doc's
own review process — are the actual guarantee; this doc cannot substitute
for re-reading the live file when that matters.)

```cron
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
FY_LIVE=1
WEB_PUSH_KEY=<deploy_home>/.ssh/<key>
WEB_HOST_FILE=/etc/freedom-yield/<host-file>
30 1 * * * <deploy_user> { \
    echo "=== metal-evidence start $(date -u +\%FT\%TZ) ==="; \
    cd <deploy_path> && \
        bash scripts/gen-evidence.sh && \
        bash scripts/push-to-web-host.sh evidence.json; \
    rc=$?; \
    echo "=== metal-evidence end $(date -u +\%FT\%TZ) rc=$rc ==="; \
} >> <deploy_path>/logs/gen-evidence.log 2>&1
```

`FY_LIVE=1` is required here because `push-to-web-host.sh` is on Rule 6's
side-effecting allowlist above — not because either script this cron runs
actually reads the variable. Neither does: `push-to-web-host.sh` has zero
`FY_LIVE`/`side-effects.sh` references (see the note under Rule 6 above),
and `gen-evidence.sh` likewise has zero. Both scripts run identically with
or without the flag; the flag's only effect here is satisfying Rule 6's
allowlist policy.

(The file as installed is one logical line; the line continuations above
are for readability — and that distinction is not cosmetic for testing:
feeding `scripts/check-cron-file.sh` the pretty-printed multi-line form
above verbatim fails Rule 3 (it inspects the physical line carrying the
redirect in isolation and does not see the start/end markers and `rc=$?`
that sit on earlier physical lines of the same logical command); joining
it back to one physical line first, exactly as it would be installed, is
required before linting. Verified with the two `<placeholder>` values
filled in and the continuations joined: `Result: 0 violation(s)`
(measured 2026-08-17). If you copy this block to test it, join it to one
line first, the same way you would before installing it.)

## Before installing a new cron file

Run the pre-flight linter against the file you intend to install:

```sh
scripts/check-cron-file.sh /tmp/proposed-cron-file
```

The linter checks rules 1, 2, 3, 4, 5, 6 above and refuses files that violate them. Install only after the linter passes:

```sh
sudo cp -a /etc/cron.d/<name> /root/<name>.cron.bak.$(date -u +\%Y\%m\%dT\%H\%M\%SZ)
sudo cp /tmp/proposed-cron-file /etc/cron.d/<name>
sudo chmod 0644 /etc/cron.d/<name>
sudo systemctl reload cron 2>/dev/null  # optional; cron auto-reloads on next minute
```

## After installing

Run the cron-equivalent body manually as `<deploy_user>` with a clean environment to confirm the fix:

```sh
sudo -u <deploy_user> env -i \
    SHELL=/bin/bash \
    PATH=/usr/local/bin:/usr/bin:/bin \
    HOME=<deploy_home> \
    LOGNAME=<deploy_user> \
    USER=<deploy_user> \
    <ALL_PROJECT_ENV_VARS> \
    bash -c '<exact-command-body-from-cron-file>'
echo "manual_rc=$?"
```

A `manual_rc=0` plus a fresh entry in the log file proves the chain works end-to-end. The next scheduled cron firing should reproduce the same result.

## Related lessons

- `scripts/operator-local/gen-identity.sh` validates JSON with `jq empty`, not `jq -e empty` — the `empty` filter produces no output, so `-e` returns exit 4 on valid JSON.
- `scripts/sync-to-validator-host.sh` refuses to run if `REMOTE_PATH` looks like a local macOS path; the old default chain resolved to `${LOCAL_REPO_ROOT}/scripts/` and tried to mkdir that on the validator host.
- `.github/workflows/deploy.yml` rsync `--delete` requires every runtime-generated `public/api/*.json` to be individually excluded; otherwise each main-branch push wipes them off the web host.
