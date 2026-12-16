# Freedom Yield Validator — Operating Model

> **Status:** v0.5 (draft) — v0.5 (2026-12-16): W6 states the order before a push (bundle the change, run the full test suite once on the Mac, one audit, operator approval, push) and the two audit items it adds; the full test suite no longer runs on GitHub, so GitHub's automation is the deploy and the gitleaks and publish-guard jobs directly before it; the cadence table and the responsibility matrix follow. v0.4 (2026-10-08): roles, W6, W7, the cadence table and the responsibility matrix aligned with Constitution v0.9 §5 (manual web-host changes, scoped to this project's `caddy-static` and its own files: operator approves per change in chat, AI executes and verifies). Constitution v0.9 is a loosening amendment, **effective seven days after merge (merged 2026-10-08 10:56 JST → effective 2026-10-15 10:56 JST (merge + 7 days))**; that date has passed (in effect since 2026-10-15 10:56 JST), so the AI may execute a manual web-host change after the operator's per-change approval. v0.3 (2026-10-07): roles and W6 aligned with Constitution v0.8 §5 (CI no longer builds / starts / reloads the site Caddy on the validator host, and touches no container there; effective at merge, a tightening). v0.2 (2026-10-07): roles, W6, W7, the cadence table and the responsibility matrix aligned with Constitution v0.7 §5 (validator-host changes: operator approves per change in chat, AI executes and verifies; CI's fixed validator-host path). Effective immediately: Constitution v0.7 is a clarification approved by the operator on 2026-10-07.
> **Conforms to:** `docs/CONSTITUTION.md`. If this document conflicts with the Constitution, the Constitution prevails.

This document describes **how** the validator is operated day to day. The Constitution describes **what is or is not permitted**; this Operating Model describes the workflows that operate within those bounds.

Like the Constitution, this document is itself public. SECRET items defined in Constitution §4.1 SHALL NOT appear here. CONFIDENTIAL items appear only in categorical form.

---

## Roles and responsibility

- **Operator** — the human accountable for the validator. Holds the staking keys, approves every infrastructure change (per change, explicitly), approves amendments, owns final judgment. The operator's own manual work is limited to keystore unlock / lock, entering passwords and passphrases, wallet-UI operations, and validator key generation / installation / destruction (W5); the operator MAY also execute any change personally.
- **AI assistant** — may research, draft commands, produce reviewable diffs, write verification scripts, and propose plans. MAY execute a validator-host change only after the operator has explicitly approved that specific change in chat (Constitution §5, v0.7; W7), and then MUST verify it against the expected output. Since 2026-10-15 10:56 JST (the Constitution v0.9 effective date) the same applies to a manual web-host change within W7's web-host scope. MAY NOT approve its own work, MAY NOT treat silence, an unlock, or a general instruction as approval, MAY NOT initiate external outreach.
- **CI pipeline** — executes deploys when authorized by a repository-level gate: the web-host deploy, plus the one fixed validator-host path of W6 (deploy-path `mkdir`, host checkout fast-forward with its lossless self-heal, `public/` rsync). Never builds, starts, stops, recreates, reloads or configures any container on the validator host (Constitution v0.8 §5).

The pattern across every workflow below: **AI proposes, operator approves (per change), the AI (or CI under the gate, or the operator personally) executes, AI verifies output against the prior expectation.**

---

## Workflows

### W1 — Daily health (automated)

The validator host runs a periodic job set that:

- Observes `metalgo` health (process, peer count, chain-tip lag, disk and memory headroom; the thresholds stay inside the host and are not published; the daily peer-count and uptime samples are readable at `/api/uptime-recent.json`).
- Appends uptime samples to an append-only journal (operator policy: never overwritten, never truncated; this is a project asset); the public readouts are `/api/uptime-recent.json` (the latest 90 daily samples) and `/api/uptime-cycles.json` (one row per cycle).
- Regenerates the public `/api/*` JSON endpoints and pushes them to the web host through the unidirectional channel established under Constitution §5.
- Delivers a daily digest to the operator's mobile channel at a fixed multi-time cadence (the operator's practice; delivery cannot be observed from outside).

Anomaly thresholds:

- Process-down event.
- Peer-count drop below the configured floor.
- Disk above the configured ceiling.
- Validator absent from the active set.

When any anomaly fires, an out-of-band push is delivered in addition to the digest (the operator's practice; not observable from outside).

Implementing scripts live in `scripts/` in this repository; alert routing parameters live outside the repository, per Constitution §4.1 S5: each sender keeps only its own token and URL files and holds no topic: the validator host has its own, and the off-host external watch on the web host (`docs/MONITORING_OPS.md` §14) has a separate, dedicated one of its own (the operator's practice; not observable from outside). The watch's result, `/api/watch-status.json`, sits behind edge access control and is readable only by the operator.

### W2 — Weekly review (operator + AI)

Operator and AI together review, once per week:

- Persistence stream freshness across all five long-running streams.
- Web-host access log for anomalous patterns (sustained traffic spikes from non-bot sources, repeated probes of specific endpoints).
- Peers dashboard changes — relevant public validator-set changes such as new validators, departures, and fee or self-stake shifts.
- Any monitoring log entry from the past seven days.

Output: optional new entries to the monitoring log; optional threshold adjustments proposed by AI and approved by operator.

### W3 — Monthly cycle renewal

A registered validation cycle has a finite duration. Renewal happens before expiry so stake does not idle.

**Pre-notification cadence:** the operator is notified 14 / 7 / 3 / 1 day before expiry via push (not observable from outside).

**Renewal steps:**

1. Operator confirms next-cycle parameters: self-stake, fee, duration, delegation receipt policy.
2. Operator executes the `AddPermissionlessValidatorTx` from a wallet of their choice on a UI of their choice.
3. Operator records the new transaction ID, start time, and end time in the public uptime history JSON via a normal repository commit.
4. AI verifies the new entry is reflected in `/api/validator.json`, in the renewal calendar feed, and on the public site after deploy.

Self-stake adjustments that materially shift public posture (large step up or step down) are constitutional decisions requiring a deliberate review. Smaller step adjustments are operating decisions.

Detailed runbook: `docs/VALIDATOR_RENEWAL.md`.

### W4 — Incident response

**Trigger sources:** `metalgo` process failure, peer-count drop below threshold, disk or memory saturation, sustained absence from the active set, web-host outage, push channel silent for longer than the digest cadence.

**Response priority follows Constitution §2:** validator health first.

- In a degraded state, the operator MAY disable observability components (dashboards, push notifications, persistence-stream writers) to protect the validator process. Observability outages SHALL NOT cause validator action.
- Every incident produces an entry on the public incident page summarizing what happened, when, scope of impact, and resolution. SECRET items (Constitution §4.1) MUST NOT appear in incident entries.
- A postmortem is written for any incident lasting longer than one hour or affecting active-set membership.

Detailed runbook: `docs/INCIDENT_RESPONSE.md`.

### W5 — Key rotation

**Cadence:** at least once per year, and on any suspected compromise.

**Operator-only:** rotation requires direct access to the validator host and to backup storage. AI MAY draft the procedure, document expected outputs, and verify post-rotation outputs against expectations, but cannot perform key generation, key installation, or backup updates.

**Post-rotation invariant:** at least three independent backups MUST exist in differing encryption states across differing storage media before the previous key material is destroyed.

Detailed runbook: `docs/KEY_ROTATION.md`.

### W6 — Web deploy

**Trigger:** push to `main` of this repository. Every push to `main` runs the workflow once (no path filter, so a docs-only push also runs it).

**Before the push (v0.5):** the order is *bundle the change → run the full test suite once locally → one audit → operator approval → push*. The test suite is not run on GitHub, and nothing is tested again after the push.

1. Bundle the change into the commit that will be pushed. Run `bash scripts/check-commit.sh run <commit>` once on that exact commit (a merge creates a new commit and the record no longer applies, so merge first or fast-forward with `--ff-only`).
2. The audit has two items on top of the usual ones:
   - `bash scripts/check-commit.sh verify <the commit to push>` exits 0.
   - GitHub's automation is only the deploy and the gitleaks and publish-guard jobs directly before it: no job runs the same commit's tests again, nothing waits on GitHub for a sync or a result, and no scheduled job has been added.
3. The operator approves the push explicitly in chat; only then is the push made.
4. After the push, only a short check that the deploy arrived and works is done (the steps under *Discipline requirements*). Do not re-run the tests or the audit for the same change.

**Gating:** a repository-level variable enables the deploy job. When disabled, all deploy jobs skip cleanly. The gitleaks and publish-guard jobs run on every push and the deploy job needs both.

**Flow:** the CI pipeline (`.github/workflows/deploy.yml`) acts on the validator host along one fixed path (Constitution §5) — ensures the deploy path exists ("Ensure deploy path exists", `mkdir -p`), advances the host's repository checkout to the pushed commit with `scripts/advance-host-checkout.sh` ("Advance host checkout to origin/main": fast-forward only, after discarding `public/` deploy dirt and a lossless self-heal that reverts or removes only files byte-identical to the incoming commit), and rsyncs the deploy-built `public/` tree into it ("Rsync public/ to VPS") — and then rsyncs `public/` to the web host (the public origin). By operator decision of 2026-10-07 (Constitution v0.8) no web server is deployed to the validator host (its site Caddy was removed), and the workflow runs no command that builds, starts, stops, recreates, reloads or configures a container there. The fast-forward delivers every tracked file, including the `metalgo` compose files and scripts the host's cron runs (a script change takes effect at the cron's next tick; a compose-file change takes effect only through W7). The workflow runs no command that touches the `metalgo` container, its data volume or keys, or edits crontab, packages, or firewall; any such change is W7.

**Discipline requirements:**

- Code changes affecting the cached shell (CSS, JS, service worker) MUST bump the cache version constant in the same commit. Absence of a bump is a release defect.
- The web host's site container stays behind its nginx (the shape of `docker-compose.behind-proxy.yml`); this repository's CI deploy only rsyncs `public/` to the web host and starts no container there. A change to the site container's Caddyfile is not part of W6: it reaches the web host only as a W7 web-host change (`scripts/web-host-caddy-apply.sh`, `docs/DEPLOY_SETUP.md` §9), which validates the file in a throwaway, network-less container from the running image and reloads `caddy-static` in place.
- Post-deploy, the operator verifies: the site responds, `/api/validator.json` returns current data, a representative subpage renders without console errors. AI verifies these same checks if requested.

Detailed runbook: `docs/DEPLOY_SETUP.md`.

### W7 — Validator-host change (and manual web-host change)

**Scope:** any change to the validator host beyond what the daily health job manages — config edits, script updates, dependency upgrades, `metalgo` version bumps, cron table edits, host-level package installs, OS updates, firewall edits.

**Web-host scope (Constitution v0.9 §5; in effect since 2026-10-15 10:56 JST):** a manual change on the shared web host follows the same flow, limited to this project's own container `caddy-static` (commands inside it such as `caddy reload`, and a throwaway, network-less validation container from its running image) and this project's own files there (e.g. its Caddyfile and the dated backups beside it). Creating, recreating, stopping or removing `caddy-static`, any other project's container or files, and any host-wide operation (host nginx, system cron, firewall, packages) are outside it. The current procedure is `docs/DEPLOY_SETUP.md` §9. The operator MAY also execute such a change personally.

**Flow:**

1. AI drafts the change as a reviewable diff or a sequence of commands. Each command lists its expected output.
2. AI proposes a rollback plan.
3. Operator reviews and explicitly approves **that change** in chat. An approval covers only the change it names; silence, a keystore unlock, or a standing / general instruction is not approval. Destructive actions (Constitution §3.3) need their own explicit approval.
4. AI executes it on the host, exactly as approved (the operator MAY execute it personally instead). Password / passphrase entry and keystore unlock / lock remain the operator's own manual work.
5. AI verifies post-change output against the expected output produced in step 1. A mismatch halts and surfaces for operator decision.

Validator-host changes are **not** part of the CI auto-deploy (whose validator-host path is limited to W6). Each one is approved by the operator per change (Constitution §5, v0.7). The same holds for manual web-host changes (Constitution §5, v0.9): CI's web-host path is the `public/` rsync only.

### W8 — Strategic review

At the end of each cycle, operator and AI review:

- Monitoring log signals accumulated during the cycle.
- Delegation patterns: new delegators, departures, duration choices, fee sensitivity.
- Peer-set changes: validator-set composition changes, fee-distribution shifts, notable arrivals or departures.
- External announcements relevant to the network, including protocol, foundation, or public infrastructure updates.

Output: optional updates to the backlog of public-facing improvements (disclosure standard upgrades, new public data feeds, runbook refinements).

Strategy framing itself is not amended in this Operating Model.

### W9 — Code-change discipline

For every code change merged to `main`:

- A change touching both EN and JA pages MUST audit both side by side before merge. Language leakage across surfaces is a recurring defect class and is caught only by parallel review.
- A change that renames a concept, alert definition, or model MUST be matched against a full-repository search of the old name; every surface using the old name MUST update in the same change.
- A change to shell assets (CSS, JS, service worker) MUST bump the cache version constant in the same commit.
- A change that adds an external API call MUST include a TTL cache layer; raw uncached calls to third-party services are prohibited by operating practice.
- A change that imports a new dependency MUST be reviewed for license, supply-chain reputation, and necessity. Default answer to new dependencies is "no".

### W10 — External communication

- Inbound inquiries are received through a single anonymous-safe channel. Aggregate metadata (count, week, broad category) MAY be published as a public artifact; specific sender information MUST NOT.
- The default posture is inbound-first. Outbound contact with network-related entities requires explicit operator approval and MUST be limited to a specific operational purpose.
- AI assistants MUST NOT independently initiate such outreach, MUST NOT draft outreach unsolicited, and MUST NOT suggest content for outreach unless the operator has decided to make contact and has asked for drafting help.

### W11 — Audit-document discipline (append-only)

Audit documents — the files under `docs/audits/`, and any file that records a compliance finding, a verification result, or a dated observation snapshot — are an **append-only audit trail**. The value of the trail is that it preserves *what was claimed, what was wrong, and what was corrected*, so it MUST NOT be rewritten to hide its own history.

- A published finding, snapshot, or verification result MUST NOT be edited in place. Corrections are made either by striking the old text (`~~old~~`) and appending a dated `**REVISION <UTC>**` note, or by appending a new snapshot/entry that supersedes the prior one behind a deprecation marker. The prior record stays readable.
- Numeric corrections, additions, and meaning changes are all covered by the rule above: they use strike + `REVISION`, never a silent in-place rewrite.
- Every audit label and every task label MUST be date-scoped, so a finding is never ambiguous about which cycle or day it belongs to.

**Carve-out — forbidden-literal purge (the only exception).** When an audit document contains a **secret, PII, or forbidden literal** — the categories protected by Constitution §3.3 (operational prohibitions) and §4.1 (SECRET), for example a service-provider name, a validator host IP address, or an SSH key name — the strike-and-`REVISION` rule cannot be applied, because striking the literal (`~~forbidden~~`) leaves it in tracked content. That defeats the purge and trips `scripts/publish-guard.sh`. Strike-preservation and forbidden-literal purge are physically incompatible for this class, so for this class only the purge overrides append-only:

- The forbidden literal MUST be removed by **in-place replacement**, not by strike.
- The replacement MUST preserve the record's meaning with a neutral generic term (for example, "the validator host") or a `<placeholder>`, so the audit value of the entry survives the redaction.
- The purge MUST be a **single-purpose commit** whose message states the purge reason. No other content change — numeric correction, addition, or meaning change — may be mixed into a purge commit; those remain subject to the strike + `REVISION` rule and belong in a separate commit.

**Basis.** This carve-out was adjudicated 🟡 in `docs/audits/constitution-2026-07-06T11-45-audit.md` (finding ①/C12) as "the override is justified but its codification remained open pending operator ratification". The operator **ratified the carve-out on 2026-07-07**; this subsection is that ratification in authoritative form. The pattern matches prior redactions of forbidden literals in this repository (for example, the 2026-07-03 handle/company purge).

---

## Cadence summary

| Workflow | Cadence | Primary owner | Automation |
|---|---|---|---|
| W1 Daily health | Continuous, sub-hour | Automated | Yes |
| W2 Weekly review | Weekly | Operator + AI | Manual |
| W3 Cycle renewal | Monthly | Operator | Pre-alerts automated; tx by operator |
| W4 Incident response | On trigger | Operator (decisions); AI (drafts) | Alerting automated |
| W5 Key rotation | Annual and on compromise | Operator | None |
| W6 Web deploy | On `main` push (after the pre-push check and audit) | Operator (approval) → CI | Yes, gated |
| W7 Validator-host change (and manual web-host change) | On need | Operator (approval per change) → AI (execution + verification) | None |
| W8 Strategic review | Per cycle | Operator + AI | Manual |
| W9 Code discipline | Per change | Operator + AI | Some lints |
| W10 External communication | On trigger | Operator | None |
| W11 Audit-document discipline | Per audit / per correction | Operator + AI | `publish-guard` |

## Responsibility matrix (condensed)

| Activity | Operator | AI | CI |
|---|:-:|:-:|:-:|
| Approve a change | ✅ | ❌ | ❌ |
| Generate, install, or destroy a key | ✅ | ❌ | ❌ |
| Execute a validator-host command | ✅ | ✅ (only after per-change operator approval in chat) | ✅ (W6 fixed path only) |
| Execute the web-host deploy of `public/` (W6) | ✅ (via PR merge) | ❌ | ✅ (when gate enabled) |
| Execute a manual web-host change (W7 web-host scope, e.g. the Caddyfile apply of `docs/DEPLOY_SETUP.md` §9) | ✅ | ✅ (only after per-change operator approval in chat) | ❌ |
| Run the full test suite before the push (W6; `scripts/check-commit.sh`) | ✅ | ✅ | ❌ |
| Draft a command or diff | ✅ | ✅ | ❌ |
| Verify output against expectation | ✅ | ✅ | ❌ |
| Read repository state | ✅ | ✅ | ✅ |
| Initiate external outreach | ✅ | ❌ | ❌ |
| Open an amendment PR | ✅ | ✅ (proposal) | ❌ |
| Merge an amendment | ✅ | ❌ | ❌ |

---

## Out of scope for this document

- Defense layering for the web side — see `docs/SECURITY_LAYERS.md`.
- Disaster recovery procedures — see `docs/DISASTER_RECOVERY.md`.
- Initial setup and mainnet migration — see `docs/VALIDATOR_HOST_SETUP.md`, `docs/MAINNET_MIGRATION.md`, `docs/TAHOE_PIPELINE.md`.
- Tax, accounting, insurance, corporate compliance — out of scope of this entire repository per Constitution §8.

## See also

- `docs/CONSTITUTION.md` — the principles this document implements.
- `docs/INCIDENT_RESPONSE.md` — detailed runbook for W4.
- `docs/KEY_ROTATION.md` — detailed runbook for W5.
- `docs/VALIDATOR_RENEWAL.md` — detailed runbook for W3.
- `docs/DEPLOY_SETUP.md` — detailed runbook for W6.
