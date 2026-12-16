# fyd_notify — the single notify route and its callers

Every notice Metal sends to the operator (validator-host cron jobs, the CI ssh step, scripts run by hand, the off-host external watch on the web host) goes through **one function**, `fyd_notify`, which hands the notice to the shared notify service through its ops `put` endpoint. There is no other send path, no per-caller wrapper, no switch that picks a different sender, and Metal holds no topic. Design: `docs/superpowers/specs/2026-11-30-notify-single-route-design.md`. The usage manual of the shared service lives with the service (its `USAGE.md`); this page is the Metal side — the caller.

## 1. The one call shape

```bash
fyd_notify <priority> <title> <body> || true
```

- Exactly three arguments, no flags. Priority is one of `urgent` `high` `default` `low` `min` (anything else becomes `default` and one log line is written). Build the body in the caller first and pass it as one argument.
- Defined in `scripts/lib/side-effects.sh` (source it, then call it in the same process — no child CLI). Not live (`FY_LIVE` is not `1`) → one `DRY: would notify …` line on stderr and exit 0; nothing is sent or stored.
- Live → it asks the put endpoint once. 204 means delivered.
- Anything but 204 → the notice is **kept in the host's own spool** and sent again later (section 3). A notice is never dropped silently and never sent through a second route.

## 2. Exit codes

| Code | Meaning | What the caller does |
|---|---|---|
| 0 | delivered (204), or kept in the spool, or not live | treat as sent; advance state |
| 2 | could not even be kept (spool dir missing / not writable / full) | do not advance state; the next run re-detects and retries |
| 64 | wrong number of arguments (a Metal bug) | fix the caller; a gate keeps this at zero |

The caller never reads stdout. After a run, a caller that wants totals reads two shell variables that `fyd_notify` adds to: `FYD_NOTIFY_SENT_COUNT` (delivered or kept) and `FYD_NOTIFY_LOST_COUNT` (code 2 or 64). `check-anomalies.sh` and `external-watch.sh` read them at the end of a run.

Caller shapes (the same everywhere):

| Need | Shape |
|---|---|
| fire and forget | `fyd_notify "$p" "$t" "$b" \|\| true` |
| advance state only after the notice is out | `if fyd_notify "$p" "$t" "$b"; then <write state>; fi` |
| must not continue if it cannot be kept | `fyd_notify high "$t" "$b" \|\| exit 5` |
| library not loadable (CI `bash -s` on the host) | `advance-host-checkout.sh` keeps one `if [ "$FYD_LIB_LOADED" -eq 1 ]` branch that logs instead, so the checkout still advances |

## 3. Spool and re-sending

- One kept notice = one small JSON file in the host's private spool directory (non-public, mode-restricted; removed once delivered). It can hold the notice body for a short time; the logs (journal, `cron.err`) never copy the body.
- Identical notices are folded into one file with a repeat count. At most 500 files and 14 days; beyond that new notices are counted as dropped (exit 2) and old ones are removed with a one-line log of the title only.
- Re-send triggers (both call the same function): (1) right after any notice that gets 204, up to 5 kept ones; (2) `scripts/notify-flush.sh` from cron every 15 minutes, up to 50. Oldest first; stop at the first answer that means "ops is not accepting right now". A file whose own content is refused (400, 413) is moved to `rejected/`, a damaged one to `corrupt/` (never deleted), and the run goes on.
- The next notice that gets through carries one extra line: how many are waiting and the oldest time, and how many were dropped. A re-sent notice begins with a line giving its original time, the repeat count, and "possible duplicate" if an earlier try may have been delivered.
- Kept-but-never-fixable cases (bad or missing token, wrong URL, a refusing endpoint) cannot reach the operator through this route by definition. They are visible as the daily status notice not arriving, and in `notify-report.sh` (section 5). The operator accepted this on 2026-11-30.

## 4. Failure words

Logged as `metal-notify: <action> <word>` (action: `put`, `spooled`, `flushed`, `dropped`, `lost`; never the title, body, token or URL, except the title of a notice dropped for age):

`http_<code>` (400/401/404/405/413/503/507 and any other three digits), `curl_<number>`, `no_curl`, `no_jq`, `bad_text`, `no_token`, `no_url`, `bad_token`, `bad_url`, `bad_conf_perms`, `too_long`, `no_spool_dir`, `spool_full`, `corrupt`. Ambiguous answers (other three-digit codes, timeout, empty reply, cut connection) mark the kept notice "possibly delivered". The full table with what each word means and whether re-sending stops is section 7 of the design.

## 5. Reading the state: `scripts/notify-report.sh`

Read-only; writes and sends nothing. One screen: how many notices are kept, the oldest time, counts per last-failure word, the dropped count, and the counts of put / spooled / flushed / dropped lines in the journal. Use it when the daily status notice has not arrived, and after any change on a host (the host-change steps check it).

## 6. Where the pieces are

| Piece | Role |
|---|---|
| `scripts/lib/side-effects.sh` (`fyd_notify`) | the only entry |
| `scripts/lib/notify-send.sh` | compose, one put, keep on failure, re-send after 204 |
| `scripts/lib/notify-text.sh` | title, body, uptime footer, delay lines, length cut |
| `scripts/lib/notify-put.sh` | read token and URL (permissions checked), one put, map the answer to a word |
| `scripts/lib/notify-spool.sh` | keep, fold, order, delete, lock, limits |
| `scripts/lib/notify-config.sh` | every constant (paths, limits, patterns); nothing else defines them |
| `scripts/notify-flush.sh` | cron re-send (not an entry for new notices) |
| `scripts/notify-report.sh` | read-only status |
| `scripts/install-notify-route.sh` | validator host: place the token and URL, make the spool dir, put the re-send cron in place, remove the old lines; one mode per run |

Each sender holds only its own token and URL files; no sender holds a topic.

## 7. Caller inventory

Method: `git grep -n "fyd_notify" -- scripts/` (the gate in `tests/` counts one definition and one call shape). Callers on the validator host: `check-anomalies.sh`, `daily-status.sh`, `notify-evidence-health.sh`, `reward-tracker.sh`, `notify-anchor-transition.sh`, `check-watch-validators.sh`, `check-host-drift.sh`, `advance-host-checkout.sh`, `append-anchor-history.sh`, `check-pulsevm-upstream.sh`, `check-identity-pins.sh`, `check-anchor-publish-health.sh`, `run-anchor-pipeline.sh`, `cycle-transition.sh`, `notify-cron-rc.sh` (a cron job's first failure and first recovery; state in `cron-rc/`, advanced only when `fyd_notify` returns 0). On the web host: `external-watch.sh` (its own bundled copy of the library files, spool under its own home; live is decided by the same `fyd_is_live`, the cron line carries `FY_LIVE=1`). Scripts run on a Mac have no token and no spool: a live call returns 2 and logs `lost no_spool_dir`; callers do not advance state.

Behaviour that depends on a caller's `set` flags is unchanged by this route: `fyd_notify` returns 0, 2 or 64 and never aborts the shell by itself; a caller under `set -e` that wants to carry on writes `|| true`.

## 8. Example: transitions that hold state until delivered

`check-anomalies.sh`, `check-watch-validators.sh` and `external-watch.sh` advance a transition's state only when `fyd_notify` returns 0 (delivered or kept). On 2 the field stays at its old value and the next run re-detects the transition and tries again. Titles and meanings of the individual notices are in `docs/MONITORING_OPS.md`.

## 9. Cron entries that reach `fyd_notify`

Which cron lines can end in a `fyd_notify` call, read from the cron files the repo's installers write (the files are rendered into a temporary directory, never read from a host) by `tests/cron-notifiers/list_cron_notifiers.py`. This table is the single list of them; per-transition design documents point here and do not copy it.

- `transition` rows: the cron line, or a script it runs, reaches a notifier whose name or step belongs to a cycle transition (`cycle`, `anchor`, `transition`, `renewal`).
- `unknown` rows: something the tool does not see or cannot resolve, listed so that nothing is invisible: a cron whose installer is not in the repo (`unknown:host-only`), a script an installer places under `/etc/cron.daily` (`unknown:periodic-script`), and a path that is built from the account's home directory at run time (`unknown:var-path`). Whether they reach `fyd_notify` is not known from the repo.
- the `all-crons` row stands for the failure notice every cron line ends with (`scripts/notify-cron-rc.sh`).
- `daily` rows (a cron job that reaches `fyd_notify` but is not a transition) are only counted.
- Rows: how many tool rows have the same cells.

The table is checked by `tests/cron-notifiers/test-cron-notifiers.sh` (case P12): a cron template that changes the result fails the pre-push check until the block below is replaced by the one that `CRON_NOTIFIERS_PRINT_DOC=1 bash tests/cron-notifiers/test-cron-notifiers.sh` prints.

<!-- cron-notifiers:begin -->
| Cron | Installer | Entry | Reaches `fyd_notify` in | How | Relation | Runs on | Rows |
|---|---|---|---|---|---|---|---|
| `*` | `-` | `scripts/notify-cron-rc.sh` | `scripts/notify-cron-rc.sh` | `all-crons` | `daily` | `all` | 1 |
| `check-validator-period` | `vps-bootstrap.sh` | `scripts/vps-bootstrap.sh` | `-` | `unknown:periodic-script` | `unknown` | `validator-host` | 1 |
| `freedom-yield-peer-geo` | `-` | `-` | `-` | `unknown:host-only` | `unknown` | `validator-host` | 1 |
| `metal-anchor-publish-health` | `install-metal-anchor-publish-health-cron.sh` | `scripts/check-anchor-publish-health.sh` | `scripts/check-anchor-publish-health.sh` | `cron:check-anchor-publish-health.sh(i)` | `transition` | `validator-host` | 1 |
| `metal-anchor-watch` | `install-anchor-watch-alert-only.sh` | `scripts/notify-anchor-transition.sh` | `scripts/notify-anchor-transition.sh` | `env:notify-anchor-transition.sh(i)` | `transition` | `validator-host` | 1 |
| `metal-anchor-watch` | `install-anchor-watch-alert-only.sh` | `scripts/watch-anchor-events.sh` | `scripts/notify-anchor-transition.sh` | `cron:watch-anchor-events.sh>var:notify-anchor-transition.sh(i)` | `transition` | `validator-host` | 1 |
| `metal-cycle-history` | `-` | `-` | `-` | `unknown:host-only` | `unknown` | `validator-host` | 1 |
| `metal-evidence` | `-` | `-` | `-` | `unknown:host-only` | `unknown` | `validator-host` | 1 |
| `metal-fy-external-watch` | `install-web-host-external-watch.sh` | `$HOME/metal-fy-watch/etc/notify-relay` | `-` | `unknown:var-path` | `unknown` | `web-host` | 2 |
| `metal-fy-external-watch` | `install-web-host-external-watch.sh` | `$HOME/metal-fy-watch/state/notify-spool` | `-` | `unknown:var-path` | `unknown` | `web-host` | 2 |
| `metal-node-health` | `-` | `-` | `-` | `unknown:host-only` | `unknown` | `validator-host` | 1 |
| `metal-peer-validators` | `-` | `-` | `-` | `unknown:host-only` | `unknown` | `validator-host` | 1 |
| `metal-renewal-ics` | `-` | `-` | `-` | `unknown:host-only` | `unknown` | `validator-host` | 1 |
| `metal-uptime-history` | `-` | `-` | `-` | `unknown:host-only` | `unknown` | `validator-host` | 1 |

Rows of relation `daily` (counted, not listed): 10
<!-- cron-notifiers:end -->
