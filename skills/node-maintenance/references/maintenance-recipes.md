# Node Maintenance Recipes

The concrete layer behind `/node-maintenance`: the posture catalog, the
inventory join that decides what applies, the probes that measure it, and the
commands each outcome composes once derived.

**This file does not duplicate other skills' commands.** Where a maintenance
outcome's remedy already belongs to another command — hardening repair to
`/bootstrap-node`, backup setup and restore proof to `/backup-use-case` and
`/restore-use-case`, credential rotation to `secrets` — this file derives the
*finding* and emits the invocation. It never re-implements the fix. Schemas
live in the `conventions` skill; this file assumes them.

## Contents

- [The posture catalog](#the-posture-catalog) — the twenty outcomes, closed set
- [The inventory join](#the-inventory-join) — what is read, and what it decides
- [The bundled assessment probe](#the-bundled-assessment-probe) — one read-only
  round trip
- [Outstanding OS package updates are applied](#outstanding-os-package-updates-are-applied)
  — outcome contract
- [The intrusion-prevention ban ledger is readable](#the-intrusion-prevention-ban-ledger-is-readable)
  — outcome contract
- [TLS material is inventoried with its expiry](#tls-material-is-inventoried-with-its-expiry)
  — outcome contract
- [Image currency and targeted restart](#image-currency-and-targeted-restart)
- [Log hygiene](#log-hygiene)
- [Fact freshness](#fact-freshness)
- [Backup coverage and proof](#backup-coverage-and-proof)
- [Credential rotation windows](#credential-rotation-windows)
- [Tailnet reachability](#tailnet-reachability)
- [Security audit](#security-audit) — the eight review items; each node is its
  own baseline
- [Telemetry sampling](#telemetry-sampling)
- [Baselines and anomalies](#baselines-and-anomalies)
- [Resource drain](#resource-drain) — the node-level KPI against probed capacity
- [Risk and cost classification](#risk-and-cost-classification)
- [The findings report](#the-findings-report)
- [Rendering the automation](#rendering-the-automation)
- [Run log](#run-log)
- [What this file does NOT do](#what-this-file-does-not-do)

---

## The posture catalog

Twenty outcomes. The set is **closed** — a fork cannot add an id, because an id
without a derivation and a verification here is a promise nothing can keep.
Adding one is a change to this file and the skill that reads it.

Each item states an end state. What work that implies is derived per run from
the inventory; on a node where the triggering inventory is absent, the item
reports `n/a` and costs nothing.

| id | Outcome — true when… | Applies when | Disposition | DRIFT severity |
|---|---|---|---|---|
| `container-images-current` | every declared container runs what its pinned tag resolves to today | ≥1 active use-case declares containers | **acts** | note |
| `os-packages-current` | no outstanding security-relevant package updates remain | always | **acts** | note |
| `logs-bounded` | no log store on the node grows without bound | always | **acts** | note |
| `node-facts-fresh` | `system_facts` describes the box as it is now | always | **acts** | note |
| `tls-material-valid` | no TLS material sits inside its renewal window | ≥1 active use-case declares a TLS-bearing port or a certificate volume | **acts** where a renewer exists | **gating** |
| `intrusion-prevention-reviewed` | the ban ledger has been read and anomalies surfaced | `hardening.fail2ban` is `enabled` | **reports** | note |
| `tailnet-healthy` | the node is reachable on the tailnet under its declared name | `hardening.tailscale` is `joined` | **reports** → `/bootstrap-node` | **gating** |
| `data-recoverable` | every active use-case's data is backed up **and proven restorable** | ≥1 active use-case declares volumes | **reports** → `/backup-use-case`, `/restore-use-case --test` | **gating** |
| `credentials-within-rotation-window` | no declared secret is past its stated rotation window | ≥1 secrets manifest declares `rotates:` | **reports** → `secrets` | note |
| `resources-within-baseline` | every container's CPU and memory behave the way its own baseline says they do | ≥1 active use-case declares containers | **reports**; acts only on an accepted re-base | note |
| `logs-within-baseline` | no container's error output has risen above its own baseline | ≥1 active use-case declares containers | **reports**; acts only on an accepted re-base | note |
| `resource-drain-current` | `node.yaml:resource_drain` describes the box's drain as of this sweep — one KPI percent, the tightest-resource headroom | `node.yaml:hardware` is present | **acts** — writes the `resource_drain` block, agent-present only | note |
| `node-hardening-holds` | live firewall, fail2ban, sshd, kernel and swap state still match what `hardening.*` claims | any of those `hardening.*` fields is not `unknown` | **reports** → `/bootstrap-node` | note |
| `access-reviewed` | no unexpected root-equivalent, passwordless or key-holding account, and no unreviewed sudo rule | always | **reports** | note |
| `privileged-files-within-baseline` | the setuid/setgid and world-writable sets are the ones last accepted | always | **reports**; re-base on acceptance | note |
| `persistence-reviewed` | every scheduled job is framework-owned or already seen | always | **reports**; re-base on acceptance | note |
| `exposure-matches-declaration` | every non-loopback listener is declared | always | **reports** | note |
| `auth-events-reviewed` | no unexpected login or privilege use since the last sweep | always | **reports** | note |
| `file-integrity-verified` | every file change since the last re-base is explained, against a trusted database | `hardening.file_integrity` is `enabled` | **reports**; acts only on an accepted re-base | note |
| `build-toolchain-absent` | no compiler or build system is installed | always | **reports** | note |

**DRIFT severity** classifies an item's drift for unattended notification,
not its work: `gating` means unattended operation of the node depends on the
outcome — the node cannot pull, serve, or recover its data without it — so
its drift must reach a human; `note` is everything else. The column holds
the **defaults**; either manifest layer may override an item's severity
(`conventions/references/maintenance-manifest.md` § "Schema"). Severity is a
capability question about the node, never a distro one.

**Per-use-case items** judge each active use-case on its own, so a node-layer
`exclude: [<slug>]` can take one use-case out of the item's scope
(`conventions/references/maintenance-manifest.md` § "Field descriptions").
Today only one item is per-use-case: `data-recoverable`. `exclude` on any
other item is refused.

**Acts** means this skill owns the remedy and will perform it on acceptance.
**Reports** means another command owns it; the finding ends in a ready-to-paste
invocation, never in this skill doing the work itself. The split is not
stylistic — a remedy implemented twice drifts, and the second copy is the one
nobody updates.

---

## The inventory join

Built from the working copy before anything touches the node. Every input
already exists; none of it is collected specially for maintenance.

| Source | Fields read | Decides |
|---|---|---|
| `nodes/maintenance.yaml` + `nodes/<node>/maintenance.yaml` | merged `posture[]`, `schedule`, skill-written half | which items run, in which mode, and the reported deviations |
| `nodes/<node>/use-cases/*.md` (excluding `_retired/`) | `status`, `containers`, `ports`, `volumes`, `spec.containers.*.image`, `spec.containers.*.resources`, `has_secrets`, `last_applied` | the applicability of image, TLS, log and backup items; the declared drain projection |
| `nodes/<node>/use-cases/*.backup.yaml` | `schedule`, `retention.keep`, `automation_rendered_commit`, `last_backup*`, `last_restore_test*` | every `data-recoverable` finding |
| `nodes/backup-targets.yaml` + node layer | merged target list | whether a declared backup has a target that still exists |
| `nodes/<node>/use-cases/*.secrets.yaml` | key names, `rotates`, `purpose` | `credentials-within-rotation-window` |
| `nodes/<node>/use-cases/*.audit.yaml` | the `telemetry:` block only | thresholds, exclusions, and the baseline both telemetry items judge against |
| `nodes/notify.yaml` + node layer | presence, event routing | whether the rendered automation publishes, and what |
| `nodes/<node>/node.yaml` | `system_facts.*`, `hardening.*`, `hardware.*`, `resource_drain`, `tailscale_hostname`, `ssh.public_key_fingerprint`, `detected` | dialect selection, the applicability of the security items, the drain KPI's denominator and last value, and which key on `doccap` is the admin's |
| `nodes/<node>/maintenance.yaml` (skill-written half) | `security_baseline` | what each security-audit item compares against |
| `nodes/<node>/journal/*.md` | most recent `scope: maintenance` entry; every entry since the last integrity re-base | how long since the last sweep; the recorded integrity hash and the paths framework commands wrote |

Two rules govern the join:

1. **Only `status: active` use-cases contribute work.** A `planned` use-case
   has no runtime to maintain; a `retired` one is gone. `planned` docs are
   still counted in the report's header line, because a node with six planned
   and one active use-case is a node in the middle of something.
2. **Absent input is a finding, not an error.** No backup manifest for an
   active use-case with volumes is precisely what `data-recoverable` exists to
   say. No `maintenance.yaml` anywhere means first run. An absent
   `system_facts` block means every fact is unknown and `node-facts-fresh`
   fires with maximum urgency. The one exception is a use-case the item
   excludes (rule 3). For that slug the absence is a recorded decision, not
   an oversight.
3. **An excluded slug contributes nothing to that item.** A use-case listed in
   a per-use-case item's merged `exclude` is outside that item's scope on this
   node. It yields no finding, no verdict, no evidence and no DRIFT. Every
   other item still judges it. An item whose only applicable use-cases are
   all excluded reports `N/A`.

### Fork-wide awareness

The posture merge is what makes one node's sweep aware of the infrastructure.
Two things are reported from it on every run:

- **Deviations** — each merged item whose `mode` or `exclude` came from the
  node layer rather than the fork-wide layer, with its `note`. An `off` with
  no note is itself worth flagging. An exclusion lists its slugs; it cannot
  lack a note, because the merge refuses one without.
- **Absent fork-wide layer** — if `nodes/maintenance.yaml` does not exist,
  there is no infrastructure-wide bar at all and every node is improvising.
  Say so once, and offer to author it.

Sibling nodes' own directories are **read-only** to this run and only their
`maintenance.yaml` is consulted, to answer "is this node the exception?". No
sibling node's state is probed, written, or connected to.

---

## The bundled assessment probe

One read-only round trip, issued as a single `NODE_RUN` that follows the
shape of `/audit-use-case`'s Tier 1 probe. It emits `<key>=<value>` lines on
stdout and nothing else, so a partial failure inside the script costs one key
rather than the whole assessment.

**Pass the script as an argument, with stdin from `/dev/null`**
(`bash -c '<probe>' probe </dev/null`), never as a `bash -s` heredoc. With
the heredoc, the script *is* stdin, so any command inside it that reads stdin
consumes the rest of the script, and the keys after it silently go missing. A
package manager asking to import a repository key is the case on record. Also
give that query its own non-interactive "assume no" option, so a prompt
declines instead of waiting.

Header assignments the agent substitutes before sending:

```bash
SLUGS="<space-separated active slugs>"
IMAGES="<space-separated pinned image references>"
PKG_CHECK="<confirmed update-check idiom — see the package-update contract>"
BAN_READ="<confirmed ban-ledger read idiom — see the ban-ledger contract>"
TLS_PATHS="<space-separated candidate certificate paths>"
SSHD_EFFECTIVE_CONFIG_CMD="<node.yaml:ssh.effective_config_cmd, or empty>"
INTEGRITY_PROBES="<tool|db-path-cmd pair, as onboard-recipes.md's probe takes it>"
AUTH_READ="<confirmed auth-event read idiom — see § \"Authentication events are reviewed\">"
OWNER_QUERY="<confirmed package owner query, or empty>"
```

Every unresolved substitution is left **empty**, never guessed. An empty
`PKG_CHECK` makes the probe emit `packages=no-probe`, which the report renders
as "no verified update-check idiom for this node's package manager yet" — an
honest gap, not a silent pass. This is the same discipline `audit-recipes.md`
applies to its firewall read-back.

Keys the probe emits:

| key | value | feeds |
|---|---|---|
| `uptime_s` | seconds since boot | reboot-pending context |
| `reboot_required` | `yes` / `no` / `unknown` | `os-packages-current` |
| `packages` | count of pending updates, or `no-probe` | `os-packages-current` |
| `image:<ref>` | local digest of that pinned reference | `container-images-current` |
| `unit:<name>` | `active` / `failed` / `inactive` / `absent` | restart targeting; `resources-within-baseline` (`restart-or-oom` dead-unit check for non-oneshot containers) |
| `jlog_user_bytes` | disk used by the user journal | `logs-bounded` |
| `jlog_system_bytes` | disk used by the system journal | `logs-bounded` |
| `jlog_user_oldest` | epoch seconds of the oldest entry the user journal still holds, or `empty` | `logs-bounded` retention audit |
| `jlog_system_oldest` | epoch seconds of the oldest entry the system journal still holds, or `empty` | `logs-bounded` retention audit |
| `runlog:<slug>` | byte size of that use-case's backup run log | `logs-bounded` |
| `wlayer:<container>` | writable-layer size | `logs-bounded` |
| `bans` | ban count, or `no-probe` | `intrusion-prevention-reviewed` |
| `tls:<path>` | expiry as a UTC date, or `unreadable` | `tls-material-valid` |
| `tailnet` | `online` / `offline` / `no-probe` | `tailnet-healthy` |
| `timer:<slug>` | backup timer state | `data-recoverable` |
| `fact:<key>` | re-probed `system_facts` value | `node-facts-fresh` |
| `tsamples:<slug>` | `<line count>\|<newest sample epoch>`, or `absent` | both telemetry items |
| `telemetry_timer` | `active` / `inactive` / `absent` | both telemetry items |
| `juser_readable` | `yes` / `empty` / `unreadable` | `resources-within-baseline` (`restart-or-oom` source health) |
| `urestarts:<unit>` | count of automatic-restart events (`MESSAGE_ID=5eb03494b6584870a536b337290809b3`, exact `USER_UNIT`) since the last sweep, or `no-probe` | `resources-within-baseline` (`restart-or-oom`) |
| `uooms:<unit>` | count of OOM-kill events (`MESSAGE_ID=fe6faa94e7774663a0da52717891d8ef`, exact `USER_UNIT`) since the last sweep, or `no-probe` | `resources-within-baseline` (`restart-or-oom`) |
| `mem_total_kb` | `MemTotal` from `/proc/meminfo`, kB | `resource-drain-current` |
| `mem_available_kb` | `MemAvailable` from `/proc/meminfo`, kB | `resource-drain-current` |
| `loadavg1` | the 1-minute load average from `/proc/loadavg` | `resource-drain-current` |
| `cpu_threads` | logical processor count (`nproc`) | `resource-drain-current` |
| `podman_root` | the mount holding the podman store (`podman info` graph root, resolved to its filesystem) | `resource-drain-current` |
| `fs:<mount>` | `<used_kb>\|<total_kb>` for each local filesystem holding the podman store or a declared volume root; tmpfs excluded | `resource-drain-current` |
| `notify_helper` | `present` / `absent` | whether the automation can publish |
| `sshd_*`, `root_akeys`, `responder`, `responders_probed`, `sysctl_*`, `kernel_dropin`, `ts_advertises_routes`, `firewall_status`, `fail2ban`, `swap`, `swappiness`, `swap_fstab`, `swap_dropin`, `swap_zram_unit` | as `onboard-node/references/onboard-recipes.md` § "Inventory probes" emits them | `node-hardening-holds` |
| `uid0:<account>`, `emptypw:<account>`, `shell:<account>` | `1` per account, or `no-probe` | `access-reviewed` |
| `akeys:<account>` | comma-separated key fingerprints | `access-reviewed` |
| `sudoers_valid` | `yes` / `no` / `no-probe` | `access-reviewed` |
| `sudo_rule:<file>:<line>` | rule kind (`nopasswd`, `shell`, `wildcard`, `all`) | `access-reviewed` |
| `suid:<path>`, `sgid:<path>`, `ww:<path>` | `1`, or `owned:<package>` when `OWNER_QUERY` claims it | `privileged-files-within-baseline` |
| `persist:<identifier>` | `1` | `persistence-reviewed` |
| `listen:<proto>:<addr>:<port>` | owning process name | `exposure-matches-declaration` |
| `auth:<counter>` | count since `last_maintenance`, or `no-probe` | `auth-events-reviewed` |
| `auth_window_from` | oldest timestamp the log source still holds | `auth-events-reviewed` |
| `toolchain:<binary>` | its path | `build-toolchain-absent` |
| `integrity_db_hash` | `sha256:<hex>`, or `absent` | `file-integrity-verified` |

The probe **never writes**, never installs, and never restarts anything. A node
that is unreachable produces no keys at all; the run continues against the
repo-only half of the inventory and marks every node-dependent item `unknown`,
which is a materially useful report on its own — it still finds an active
use-case that has never had a restore tested.

---

## Outstanding OS package updates are applied

**Goal.** The node carries no outstanding security-relevant package updates
from its configured sources, and the agent knows whether the result requires a
reboot to take effect.

**Fact.** `system_facts.package_manager` — already discovered by
`/bootstrap-node` or `/onboard-node`. This section never re-derives it; it
reuses the confirmed value exactly as
`backup-use-case/references/backup-recipes.md` § "Backup tooling" does. When
the key is absent or `unknown`, do not guess: run the manager-detection probe
that `bootstrap-node/references/hardening-recipes.md` § "Package installation"
already specifies, record the result, and continue from there.

**Deriving an unseen dialect.** Any package manager that can serve this outcome
has four properties, and they are what to look for rather than a name:

1. A **refresh** operation that updates its index of available versions from
   configured sources, without changing installed packages.
2. A **query** operation that lists upgradable packages and exits zero when
   there are none — read-only, safe to run on every sweep.
3. An **apply** operation that upgrades packages already installed, and that
   can be run without interactive prompts.
4. Ideally, a way to distinguish security-relevant updates from the rest. Many
   managers have no such distinction; where it is absent, treat every pending
   update as in scope and say so in the report rather than inventing a filter.

Separately, determine whether the box signals a **pending reboot** — usually a
sentinel file or a manager sub-command. If nothing on the system signals it,
emit `reboot_required=unknown` rather than `no`; claiming a reboot is
unnecessary when nothing was asked is worse than admitting ignorance.

If nothing on the box manages packages, this item reports `n/a` permanently.
There is no fallback and none is wanted — a node whose packages nothing tracks
is not a node this outcome can be true of, and refusing to invent one is the
honest result. The refusal names the failing check, never the system.

**Verification.** After the apply operation exits zero, re-run the **query**
operation from property 2. The outcome holds when it reports nothing pending.
Any package that remains pending after a successful apply is reported by name —
held back versions and dependency conflicts are normal, and silently counting
them as done would make the outcome a lie. Re-check the reboot signal after the
apply, not before.

**Do not proceed on an unverified derivation.** A query idiom that has not been
observed to exit zero on a clean system cannot distinguish "nothing pending"
from "command misused", and the whole item rests on that distinction.

**Record.** Write the confirmed manager to
`node.yaml:system_facts.package_manager` if it was absent or corrected, journal
the run, and append the verified refresh/query/apply triple to Observed
dialects below.

### Observed dialects — evidence, not the supported list

| package_manager | refresh + query | apply | reboot signal | verified on | date |
|---|---|---|---|---|---|
| dnf5 | `dnf -q --assumeno check-upgrade </dev/null`, run as non-root. Its metadata refresh is implicit. Exit 0 = nothing pending, 100 = pending. Add `--security` for the security-relevant subset. A non-root query prompts to import a third-party repo key, and `--assumeno` declines it | not yet exercised | `dnf -q needs-restarting` (exit 0 = not needed) | lab, Fedora 44 x86_64 (report-only sweep) | 2026-10-14 |
<!-- Add a row the first time a triple is derived and verified on real
     hardware, per the derivation rules in
     conventions/references/distro-agnosticism.md. A missing row means
     nobody has been there yet — never that a manager is unsupported. -->

---

## The intrusion-prevention ban ledger is readable

**Goal.** The agent can enumerate the node's currently banned sources and the
jails producing them, so a run can surface anomalies — a jail that has banned
nothing in months, a ban count that jumped an order of magnitude, a jail that
is configured but not running.

This item **reports only**. It never unbans, never edits jail configuration,
and never changes the intrusion-prevention service's state; that is node
hardening, and re-running `/bootstrap-node` owns it.

**Fact.** `hardening.fail2ban` says only *whether* intrusion prevention is on.
There is deliberately no `system_facts` key naming the tool, and none should be
added — a fact earns a slot only when a skill branches on it structurally, and
this is probe-on-demand tool presence. Record what is found in the open
`system_facts.capabilities` map instead, as `present` or `absent`.

**Deriving an unseen dialect.** An intrusion-prevention implementation that can
serve this outcome offers:

1. A **status** query naming the active jails (or the equivalent grouping),
   read-only.
2. A **per-jail** query listing currently banned sources and a cumulative
   count.
3. Both runnable without stopping or reloading the service.

Where the implementation exposes only an aggregate count and no per-jail
breakdown, take the aggregate and report the reduced fidelity rather than
skipping the item. Where the service is enabled but exposes no machine-readable
ledger at all, emit `bans=no-probe`; an unreadable ledger is itself the
finding, because nobody is reviewing what they cannot read.

**Verification.** The status query exits zero and names at least one jail on a
node where `hardening.fail2ban` is `enabled`. Zero jails on an enabled service
is a **finding**, not a verification failure — it means protection is running
and guarding nothing, which is exactly the kind of thing this sweep exists to
notice.

**Record.** `system_facts.capabilities.<discovered tool>: present`, journaled,
plus a row below. The ban counts themselves are **not** written to git — they
are volatile operational state, and the journal entry carries the narrative.

### Observed dialects — evidence, not the supported list

| capability | status query | per-jail query | verified on | date |
|---|---|---|---|---|
| fail2ban | `sudo -n fail2ban-client status` | `sudo -n fail2ban-client status <jail>` (currently/total banned, total failed) | lab, Fedora 44 x86_64 (report-only sweep) | 2026-10-14 |

---

## TLS material is inventoried with its expiry

**Goal.** Every certificate a use-case depends on is known to the run, with its
expiry, so material inside its renewal window is surfaced before it expires
rather than after.

**Fact.** No `system_facts` key, for the same reason as the ban ledger: this is
probe-on-demand tool presence, recorded under `system_facts.capabilities`.
Candidate certificate paths come from the **inventory**, not from a filesystem
sweep: an active use-case's declared volumes, and the conventional bind-mount
root for each. A node-wide search for certificate-shaped files is explicitly
not done — it is slow, it finds material no use-case declares, and acting on
undeclared material is the opposite of what the framework does.

**Deriving an unseen dialect.** Two capabilities, and they are independent:

1. **Reading an expiry** from a certificate file. Any implementation that can
   print a certificate's `notAfter` in a parseable form will do. This is the
   part that must exist for the item to function at all; without it, emit
   `tls:<path>=unreadable` and report that the node has TLS material nobody can
   inspect.
2. **Renewing**, which is optional and separate. A renewer is recognised by:
   it owns the material (it issued it), it can be invoked non-interactively,
   and it exits non-zero when renewal fails rather than leaving stale material
   in place. Where a use-case's certificates are issued by something the node
   does not run — an upstream proxy, a platform-managed certificate, material
   an admin copies in by hand — there is **no renewer**, and the correct
   behaviour is to report the expiry and stop. Inventing a renewal for material
   the node does not own is how a working service breaks at 04:30.

**Verification.** After any renewal, re-read the expiry from property 1 and
confirm it moved further out than it was. A renewer that exits zero without
advancing `notAfter` has not renewed anything, and this is the only check that
catches it. Then confirm the consuming container has picked the material up —
most do not re-read certificates without a reload — and reload it if the
use-case declares how.

**Do not proceed on an unverified derivation.** Never schedule a renewal
unattended that has not been watched to succeed interactively on this node; the
promotion gate in `conventions/references/maintenance-manifest.md` enforces
this for every item, and it matters most here.

**Record.** `system_facts.capabilities` for the reader and, if present, the
renewer. Expiry dates are **not** written to git — they change on every
renewal and the node is their source of truth.

### Observed dialects — evidence, not the supported list

| capability | read expiry | renew | verified on | date |
|---|---|---|---|---|
<!-- No rows yet — unexercised against a live node. -->

---

## Image currency and targeted restart

No dialect: podman is the framework's target shape, so it is named directly.

Applies to every container declared by an active use-case. The declaration
pins a tag, and a pinned tag is not immutable — upstreams rebuild tags for
security fixes, which is the entire reason this item exists.

A container that sets `build` (a locally built image, `podman-quadlets` §
"Built images") is checked through its Containerfile instead. Each `FROM`
pins a digest, and a digest never moves, so such an image is `current` by
construction and this item never pulls or rebuilds it. Moving the base to a
newer release is a `/modify-use-case` that edits the `FROM` line. Being
current by construction does not mean being up to date: report each
digest-pinned base (a `FROM`, or an `image:` pinned by `@sha256:`) as
**needs a manual check against upstream releases**, never as `current`,
because comparing a digest reference with itself always matches.

1. **Resolve what is running.** For each declared image reference, read the
   local digest:

   ```bash
   podman image inspect --format '{{.Digest}}' <ref>
   ```

2. **Resolve what the tag points at now**, without changing anything:

   ```bash
   podman manifest inspect <ref>
   ```

   A registry that cannot be reached is `unknown` for that image, not
   `current`. Rate limits are common; report them as what they are.

3. **Compare.** Equal digests mean current. Different digests mean the tag has
   been rebuilt and the node is behind.

4. **Pull, on acceptance only** — this is a long step and lingers as
   `dd-maintenance-images`:

   ```bash
   podman pull <ref>
   ```

5. **Restart only what actually changed.** Map each refreshed image back to the
   containers that declare it, and restart those units alone:

   ```bash
   systemctl --user restart <slug>-<role>.service
   ```

   Respect `depends_on`: restart in declared dependency order, and where a
   use-case declares a dependency chain, restarting the dependency first avoids
   a dependent coming up against a service that is still going down.

**Verification.** After the restart, the unit is `active` and the container's
digest matches what was pulled. A unit that comes back `failed` is reported
immediately with its last log lines, and the run does not continue restarting
further containers of that same use-case — one broken restart is a finding, a
cascade is an outage.

Pulling without restarting is a legitimate, lower-risk choice and is offered
separately in the menu: the new image sits on disk and takes effect at the next
natural restart.

---

## Log hygiene

No dialect: journald and podman are both target shape.

Three stores grow, and they grow for different reasons:

1. **The systemd journals** (user and system). Bounded by configuration, not
   by deletion. Read current usage:

   ```bash
   journalctl --user --disk-usage
   journalctl --disk-usage
   ```

   Where usage exceeds the threshold the run reports against, vacuum to a
   bounded size or age:

   ```bash
   journalctl --user --vacuum-size=<limit>
   ```

   Prefer setting a durable limit in the journal's own configuration over
   repeatedly vacuuming by hand — a sweep that has to vacuum every month is
   reporting a missing configuration, and should say so rather than quietly
   absorbing the work forever.

2. **Backup run logs** — `/var/lib/drydocc/backups/<slug>.runlog`, one line per
   run, forever. `backup-use-case/references/backup-recipes.md` § "Run log"
   defines the format and explicitly leaves rotation here. Rotate by truncating
   to the most recent entries, never by deleting the file: the file's existence
   is what tells `/backup-use-case` where to resume its journal catch-up, and
   lines older than the manifest's `last_backup` have already been journaled
   and are safe to drop. A use-case job's run log,
   `/var/lib/drydocc/jobs/<slug>-<name>.log` (`podman-quadlets` § "Jobs"), is
   rotated the same way: truncated to its most recent lines, never deleted.
   Its last line is what the audit and the overdue check read.

3. **Container writable layers**, which is a different problem wearing the same
   clothes:

   ```bash
   podman ps --size --format json
   ```

   Growth here is an application writing outside its declared mounts. This item
   **reports** it and does not prune — the data is undeclared, a rebuild would
   destroy it, and deciding what it is belongs to `/audit-use-case`'s
   unmanaged-mutation findings. Emit the finding with a pointer to that command.

4. **Telemetry samples** — `/var/lib/drydocc/telemetry/<slug>.samples`. Keep
   twice the use-case's `telemetry.window` and drop older lines; a baseline is
   never computed from more than one window, and the second window is what an
   accepted re-base reads. Truncate in place, like the backup run logs.

5. **The notification log** — `/var/lib/drydocc/notify.log`. Keep the last
   30 days. Lines older than `last_maintenance` have been folded into a journal
   entry already.

6. **The evidence store** — `/var/lib/drydocc/evidence/`, the bounded raw
   output tails § "Rendering the automation" writes for drifting items and
   the job and backup automations write for failing runs. Delete files older
   than the **retention floor** — `max(14 days, sweep interval + 24h)`,
   computed at render time. Evidence files anchor nothing, so deletion is
   correct here, unlike the run logs: a file's whole content is the evidence
   for one run, and the alert that named it has already been delivered.

**Retention audit.** An evidence store nobody can read after a day is not an
evidence store. Resolve the *effective* retention of each journal — the age
of the oldest entry it still holds:

```bash
journalctl --user -o short-iso | head -n1
journalctl -o short-iso | head -n1
```

Retention is now minus that timestamp; an empty journal retains nothing.
Either journal below the retention floor (sweep interval + 24h) is DRIFT:
name the resolved duration in the finding and recommend the durable limit
this item already prefers over repeated vacuuming. A node whose uptime is
shorter than the floor is exempt — its journal cannot yet cover what has not
happened. The evidence store is framework-bounded and keeps alert evidence
regardless; the audit is about the journal an admin reaches for next. The
resolved durations are recorded in the run's journal entry — they are
figures, not log content.

**Verification.** Re-read the usage figure after acting and confirm it dropped
below the threshold. For the run log, the samples files, and the notification
log, confirm the file still exists and its newest line is unchanged. For the
evidence store, confirm no file older than the retention floor remains.

This is the lowest-risk item in the catalog and the natural first candidate for
promotion to unattended — with the writable-layer half staying report-only
regardless of mode, because it never acts.

---

## Fact freshness

`node.yaml:system_facts.detected` records when the node's facts were last
established. Facts drift: a box gains a firewall, loses a tool, changes its
service configuration, or is upgraded across a major release that renames its
own idioms.

A release upgrade performed by `/upgrade-node` re-probes the facts itself,
so this item finds them fresh afterwards. An upgrade done outside the
framework is exactly what it catches.

Report the age of `detected`. Where it exceeds the staleness window the run
uses, or where `system_facts` is absent entirely, re-run the same probes
`/bootstrap-node` uses to establish facts, compare each against what is
recorded, and write back **only** the keys that actually changed.

This item writes exactly one block of `node.yaml` — `system_facts`. The other
block maintenance owns, `resource_drain`, belongs to `resource-drain-current`
(§ "Resource drain").
`hardening.*` is never touched here even when a probe reveals it is wrong —
that block describes protections whose repair belongs to the bootstrap
audit-and-repair pass, and recording a corrected value without repairing it
would make the file claim a posture nobody restored. Report the discrepancy and
emit `/bootstrap-node <node>` instead.

**Verification.** Re-read the written file and confirm each changed key parses
and holds the probed value. Set `detected` to today only after the write
succeeds — a `detected` date ahead of the facts it claims to describe is worse
than a stale one.

An **open vocabulary** applies: a probe returning a value nobody has recorded
before is legal and is written verbatim. It is never normalised to something
already in the file, and it never causes a refusal on its own.

---

## Backup coverage and proof

Pure inventory reasoning plus two probed facts. This item **reports**; every
remedy is another command's. Its scope is every active use-case declaring
volumes, minus the slugs in its merged `exclude`. None of the findings below
applies to an excluded slug, finding 0 included.

Findings, in descending order of seriousness:

0. **Restore owed.** The use-case owes a restore per
   `conventions/references/journal.md` § "Rebuilt, not yet restored": it was
   rebuilt and its data never came back, whatever its volumes now contain.
   Emit `/restore-use-case <slug>`, and suppress finding 5 for it — a timer
   that is not running is the safe state until the restore happens.
1. **Unprotected.** An active use-case declaring volumes with no
   `<slug>.backup.yaml` at all. Emit `/backup-use-case <slug>`.
2. **Unproven.** A manifest whose `last_restore_test` is `null`. A backup
   nobody has restored is a hypothesis, not a backup — this is the finding the
   whole item exists for, and it is reported at the same weight as having no
   backup, because operationally it is nearly the same thing. Emit
   `/restore-use-case <slug> --test`.
3. **Stale proof.** `last_restore_test` older than every snapshot currently
   retained — roughly `retention.keep` × the backup interval. The proof refers
   to data that no longer exists on the target.
4. **Stale automation.** The manifest's content no longer matches
   `automation_rendered_commit`: the live timer was rendered from an older
   manifest. Emit `/backup-use-case <slug>`.
5. **Not running.** `timer:<slug>` reports the backup timer inactive or absent
   while a manifest exists.
6. **Overdue.** `last_backup` older than `schedule` implies, allowing one
   missed cycle before reporting — a node that was off overnight is not a
   failure.
7. **Orphaned target.** The manifest names a `target` that no longer exists in
   the merged target list.

The probed half is small:

```bash
systemctl --user is-active drydocc-backup-<slug>.timer
systemctl --user list-timers --all drydocc-backup-<slug>.timer
```

**Verification.** None — this item changes nothing. Its correctness is the
correctness of the inventory join, and a finding it emits is verified by the
command it hands off to.

---

## Credential rotation windows

Pure repo reasoning. Read every active use-case's `<slug>.secrets.yaml` and
each merged backup target's key list, and compare each key's `rotates:` window
against the last recorded rotation.

Report keys past their window, keys with no recorded rotation at all, and keys
whose window the node cannot evaluate. Emit the `secrets` invocation for each.

This item **never rotates anything**, and the reason is worth stating: rotation
is a multi-step operation that updates a vault, rewrites an env file atomically,
and reloads the consuming services in an order that depends on the use-case. It
belongs to the command that owns secrets, and performing it from a maintenance
sweep — least of all an unattended one — would risk leaving a service holding a
credential that no longer works.

Never read, print, or journal a secret **value**. Key names, purposes, and
dates only. A key marked `rotates: never` is skipped silently; some keys, such
as the passphrase encrypting existing backup snapshots, make every prior
snapshot unreadable if rotated, and the correct number of times to suggest that
is zero.

---

## Tailnet reachability

Reports only. Confirm the node is online on the tailnet under the name
`node.yaml:tailscale_hostname` records:

```bash
tailscale status --json
```

Findings: the daemon not running; the node online under a **different** name
than the profile records (a rename nobody wrote down, which breaks every
`on_client` invocation); expiring node keys; and the profile claiming
`hardening.tailscale: joined` while the node is not. A node recorded as
`deferred` — hardened, its tailnet join still owed (a lab-built node) — is
not `joined`, so this item does not apply to it; the owed join is
`/bootstrap-node`'s to finish, not a health failure.

Every remedy here is bootstrap's — emit `/bootstrap-node <node>` and stop. A
maintenance sweep that re-authenticates a tailnet is a sweep that can lock an
admin out of the box it is running on.

On DRIFT, the sweep's evidence tail (§ "Rendering the automation") is the raw
status output this probe already reads — node-local only. The published
summary stays sanitized: the node's own name and state, never a peer's name
or address.

Where the daemon is absent entirely, this is `n/a` rather than a failure; a
node reached on its fallback port is a supported shape.

---

## Security audit

Eight items review how the node has changed since it was hardened. Seven of
them **report only**. `file-integrity-verified` acts only on an accepted
re-base. Rules that hold for all eight:

- **Each node is its own baseline.** An item compares the live state with
  `security_baseline` in the node layer's skill-written half
  (`conventions/references/maintenance-manifest.md`). There are no expected
  counts per system: a stock install's number of privileged binaries says
  nothing about this box. With no baseline yet, the first run records one and
  **lists everything it recorded** in the report. A baseline nobody looked at
  only proves the node has not changed since it was already wrong.
- **A rebuilt or replaced box starts over.** The baseline described another
  box when either of these holds:
  - `node.yaml:identity.machine_id_hash` differs from what the baseline was
    recorded against, or
  - a `/bootstrap-node`, `/onboard-node` or `/upgrade-node` journal entry
    newer than `security_baseline.recorded` initialised a new integrity
    database. An in-place release upgrade keeps the machine id, yet every
    system file in scope changed with it.

  Say so in the report, and record a fresh baseline the way a first run does,
  listing all of it. Comparing a new box with the old one's state only
  produces alarms nobody can act on.
- **Re-basing is the admin's.** `[s] accept <id>` (§ "The findings report")
  writes the current state as the new baseline for one item, after its
  changes have been shown. It is never part of `[a]` and never runs
  unattended, whatever the item's `mode`.
- **Nothing is removed.** No account is locked, no privilege bit cleared, no
  scheduled job deleted, no package uninstalled. Each of those is a judgement
  about this box's purpose, and the admin makes it on the node.
- **Framework-owned state is exempt by name, and the report says so.** The
  exemptions are `/etc/sudoers.d/doccap`, the `doccap` account, units named
  `drydocc-*`, the quadlets of declared use-cases, and the admin key whose
  fingerprint `node.yaml:ssh.public_key_fingerprint` records. A rule that
  exempts silently is indistinguishable from a rule that missed something.
- **Never journal or commit** a password hash, key material, a source
  address, a file's contents, or a scheduled job's command line. That last
  one can hold credentials. Record paths, local account names, unit names,
  counts, and `sha256:` digests. Show the full detail on the admin's terminal
  during the run and nowhere else.
- **Privileged reads use `sudo -n`.** A refused read emits `no-probe` for
  that key, never an empty list. An unreadable shadow database is not a node
  without passwords.

### Hardening still holds

**Goal.** What `node.yaml:hardening` claims is what the node is doing right
now: the firewall is enforcing, fail2ban is running, the effective sshd
config and every drydocc kernel key match the baseline, root holds no
authorized key, no link-local name responder answers beyond loopback, and
host swap is active, persisted, and at the recorded `swap` particulars —
kind, device, size, swappiness. A `swap: disabled` claim (the deliberate
opt-out) holds when no swap is active.

**Report-only.**

No dialect of its own. The probe emits the same `sshd_*`, `root_akeys`,
`responder`, `sysctl_*`, `kernel_dropin` and `ts_advertises_routes` keys that
`onboard-node/references/onboard-recipes.md` § "Inventory probes" defines,
plus the firewall status, fail2ban's unit state, and the swap keys (`swap`,
`swappiness`, `swap_fstab`, `swap_dropin`, `swap_zram_unit`). Each field is
classified by that file's § "Hardening classification rules". The
classification lives there once, not here. `file_integrity` is judged by
`file-integrity-verified` and `tailscale` by `tailnet-healthy`.

A field that classifies `drift` against a profile that says it is at
baseline is the finding. The remedy is always `/bootstrap-node <node>`
(audit-&-repair). This item never rewrites a drop-in, re-applies sysctl, or
writes `node.yaml:hardening`.

### Access is reviewed

**Goal.** Nobody can act as root or log in in a way the baseline does not
know about.

**Report-only.**

No dialect. The account and sudo databases are read through their own tools
(`getent`, `visudo`), never by parsing a file whose location could differ.

| check | probe | finding |
|---|---|---|
| UID 0 | `getent passwd \| awk -F: '$3==0{print $1}'` | any account other than `root`: **critical** |
| empty password | `sudo -n getent shadow \| awk -F: '$2==""{print $1}'`. Emit names only, never the second field | any name: **critical**. A locked (`!` or `*`) field is fine |
| interactive accounts | `getent passwd` accounts whose shell is listed in `/etc/shells` and is not a no-login shell | any name not in `security_baseline.accounts.login_shell` |
| key holders | every account with a non-empty authorized-keys file, at the path(s) sshd's effective `authorizedkeysfile` names | any account not in `security_baseline.accounts.authorized_keys`. `root` holding keys is `node-hardening-holds`' finding (`ssh_root_login`), so it is not reported twice. An account that shares root's home (an `operator` with home `/root`) is covered by the same finding |
| `doccap`'s keys | `ssh-keygen -lf` over each line of `doccap`'s authorized-keys file | any fingerprint other than `ssh.public_key_fingerprint` |
| sudoers syntax | `sudo -n visudo -c` | non-zero exit: **critical**, because the next sudo edit can lock `doccap` out |
| sudo rules | every rule in the main sudoers file and its include directory, except `/etc/sudoers.d/doccap` | `NOPASSWD`; a command spec that is a shell, an editor, a pager or an interpreter; a wildcard in a command path; an `ALL` command spec for anyone except the framework drop-in. Report the file, the line number and the rule kind. Two kinds of `ALL` rule are **information, not findings**: one granting `root` (who already has every right), and one granting a group with no members (`getent group`). A member joining that group later turns it into a finding on the next sweep |

`doccap`'s passwordless rule is the one deliberate exception. Unattended
timers and agents need sudo without a prompt, and the account is reachable
only by key. Every other passwordless rule is somebody else's, and nobody
reviewed it.

`sudo -l -U <account>` gives each interactive account's effective rights,
which can come from a group the rule scan cannot see. Show it for every
account the scan flagged.

### Privileged files are within baseline

**Goal.** The set of setuid and setgid files, and the set of world-writable
paths, is the one the admin last accepted.

**Report-only.**

No dialect. Scan every **local, block-backed** filesystem: `/` and every
other mount point the mount table backs with a local block device, each
with `-xdev`. Skip pseudo, network and overlay filesystems. A separate `/var`
or `/home` is where a planted binary would hide from a scan of `/` alone.

```bash
# per local mount point $M
sudo -n find "$M" -xdev \( -perm -4000 -o -perm -2000 \) -type f -print 2>/dev/null
sudo -n find "$M" -xdev -perm -0002 ! -type l \
  ! \( -type d -perm -1000 \) -print 2>/dev/null       # sticky dirs (/tmp) are by design
```

Exclude `doccap`'s container storage (`~doccap/.local/share/containers`).
Image layers carry their own setuid binaries, and those are the images'
business, judged by `container-images-current`.

| change | verdict |
|---|---|
| a setuid/setgid path not in the baseline | DRIFT. Note "package-owned" when the package manager's owner query claims the path |
| any **world-writable** setuid/setgid file | **critical**, whatever the baseline says |
| a world-writable path not in the baseline | DRIFT |
| a baseline path that is gone | reported, not a finding |

This item tracks **which** paths carry the bits. Whether a file's contents
changed is `file-integrity-verified`'s job.

#### Observed dialects — evidence, not the supported list
| package_manager | owner query | verified on | date |
|---|---|---|---|
| dnf5 | `rpm -qf --qf '%{NAME}' <path>` | lab, Fedora 44 x86_64 (report-only sweep) | 2026-10-14 |

### Persistence is reviewed

**Goal.** Every scheduled job on the node is either the framework's own or
one the admin has already seen.

**Report-only.**

**Fact.** None. The scheduler's own tools are asked, never their spool
directories, since where a scheduler keeps its spool varies:

- **Timers:** system timers, and `doccap`'s user timers, through its user
  manager (`systemctl --user` with `XDG_RUNTIME_DIR` set for `doccap`).
  Lingering keeps that manager running.
- **cron**, when a cron implementation is present: the system crontab, the
  drop-in directory and the periodic directories, plus `crontab -l -u <account>`
  for every account. The per-account form works whatever the spool path is.
- **One-shot jobs**, when an `at` implementation is present: its queue.

Each entry gets a stable identifier: `timer:<unit>`, `user-timer:<unit>`,
`cron-file:<path>`, `crontab:<account>:sha256:<digest of the entry>`, or
`at:<account>:sha256:<digest>`. The digest stands in for the command line,
which is never recorded. An entry that is neither framework-owned (a
`drydocc-*` unit) nor in `security_baseline.persistence` is DRIFT. Show its
full text on the terminal, and only there.

**Deriving an unseen scheduler.** A scheduler serves this outcome when it can
list its jobs per account, read-only. A scheduler that cannot list its jobs
emits `persist=no-probe`. A scheduled job nobody can list is the finding.

#### Observed dialects — evidence, not the supported list
| scheduler | list query | verified on | date |
|---|---|---|---|
| systemd timers | `systemctl list-timers --all --no-legend` (system); `systemctl --user list-timers --all --no-legend` as `doccap` (user). No cron or `at` was installed on that box | lab, Fedora 44 x86_64 (report-only sweep) | 2026-10-14 |

### Exposure matches declaration

**Goal.** Every socket listening beyond loopback is one the framework
expects: the fallback SSH port, the tailnet daemon, a port an active
use-case declares, or one in `security_baseline.listeners`.

**Report-only.**

No dialect. `ss -lntupH`, the same read § "Adoption variant" in
`bootstrap-node/references/hardening-recipes.md` uses. A listener on a
loopback address is out of scope. One bound to the wildcard address is
exposed on every interface, which is wider than one bound to the tailnet
address only. Say which.

An undeclared listener is DRIFT. Whether the firewall lets it through
decides the severity. **On the client surface**, the run also connects from
the client to each undeclared TCP listener on the node's reachable address:

- answers from off-node: **critical**
- refused or filtered: DRIFT

UDP cannot be confirmed this way. Say so rather than calling it closed.
Per-use-case rule drift is `/audit-use-case`'s. This item reports only
listeners **no** declaration accounts for.

### Authentication events are reviewed

**Goal.** Since the last sweep, nobody got in, or got root, by a path the
baseline does not expect.

**Report-only.**

**Fact.** The log source is probe-on-demand, not a `system_facts` key.
Prefer the journal when it is persistent and its oldest entry predates
`last_maintenance`. Otherwise use the file the system log daemon writes the
authentication facility to, asked from that daemon's own config. Select by
the **program identifier** (`sshd`, `sudo`, the tailnet daemon), never by a
unit name, since the SSH unit's name varies.

Counts since `last_maintenance`, never content:

| counter | finding |
|---|---|
| sources with a burst of failures followed by a success | any: **critical**. Record the count, never the address |
| accepted logins as `root` | any: **critical**, because root login is off |
| accepted logins by an account other than `doccap` | any. Name the account |
| sudo by an account other than `doccap` | any. Name the account |
| account-creation events | any. Cross-check them against `access-reviewed`'s account diff |
| tailnet SSH sessions | reported, not a finding. They bypass sshd entirely and log under the tailnet daemon |

A window the log no longer covers is reported with the date it reaches
back to. A rotated-away window is not a clean window.

#### Observed dialects — evidence, not the supported list
| log source | query | verified on | date |
|---|---|---|---|
| persistent journal | `sudo -n journalctl -o short-iso -t sshd -t sshd-session -t sudo -t useradd --since <last_maintenance>`. Accepted logins log under `sshd-session` on current OpenSSH, so select both identifiers | lab, Fedora 44 x86_64 (report-only sweep) | 2026-10-14 |

### File integrity is verified

**Goal.** Every change to a file in scope since the last re-base is
explained, and the database the check trusts is the one whose hash left the
node.

**Fact.** `system_facts.capabilities.<tool>`, recorded by § "File integrity"
in `bootstrap-node/references/hardening-recipes.md`. That section holds
the tool's init, check and update idioms. This one reuses them and derives
nothing new.

1. **Trust the database first.** Hash it and compare the result with the
   newest recorded hash: `security_baseline.integrity_db_hash`, cross-checked
   against the journal entry that wrote it. A mismatch is **critical**: the
   database was rewritten outside the framework. Stop here, because a check
   against an untrusted database proves nothing. On the first sweep
   `security_baseline` is still `null`, so the journal entry from
   `/bootstrap-node`, `/onboard-node` or `/upgrade-node` that initialised the
   database is the only record. Take the hash from that entry, and record it
   in the manifest once it matches. The same applies whenever such an entry
   is newer than `security_baseline.recorded` (after a release upgrade, for
   example): that entry's hash is the one to trust, not the baseline's, and
   a match with it is not a rewrite.
2. **Check.** Run the tool's check through `NODE_RUN_LINGER` as
   `dd-maintenance-integrity`, since it can run for minutes.
3. **Explain each changed path.** A change is explained when
   - the package manager changed the package that owns it since the last
     re-base (its own history or owner query, the same dialect as
     `privileged-files-within-baseline`), or
   - a journaled framework command since the last re-base names it: quadlets,
     env files, sshd and sysctl drop-ins, the firewall store.

   Anything else is unexplained and is DRIFT. Report paths only.
4. **Re-base on acceptance** (`[s] accept file-integrity-verified`). Show
   every changed path first, unexplained ones at the top. The acceptance is
   taken with the menu, but the re-base **runs last**: after every other
   accepted item and after § "Rendering the automation". The rendered
   script and units live in `~doccap/.config`, which is in scope, so a
   re-base taken before them records a database the same run already broke.
   A 2026-10 lab run did exactly that. When its turn comes, run the tool's
   update, promote the new database, hash it, and record the hash in the
   manifest and this run's journal entry. Risk `low`: it writes the node's
   database and nothing else.

**Verification.** After a re-base, an immediate check reports no changes.

**Record.** `security_baseline.integrity_db_hash` and `rebased.<id>`. The
journal names the hash and the count of explained and unexplained paths.

### No build toolchain is installed

**Goal.** The node carries no compiler or build system. On a box that only
runs containers, a toolchain mainly serves someone building something the
admin did not.

**Report-only.**

No dialect: `command -v` over the candidates `cc`, `gcc`, `g++`, `c++`,
`clang`, `make`, `cmake`, `ld` and `as`. Any hit is DRIFT, reported with its
path. When the package manager can say why the package is installed
(explicitly, or as a dependency), say that too. Interpreters are listed for
information, not as findings: `python3` is **exempt**
(`system_facts.capabilities.python3` backs probe parsing), and so are others
a package depends on. This item never removes anything, because removing a
package on an adopted box can take a service with it. A node that legitimately
builds things turns the item `off` with a `note`.

---

## Telemetry sampling

**Goal.** Every declared container's CPU, non-reclaimable memory, memory
limit, writable layer, automatic restarts, OOM kills, and log warning/error
counts are sampled on schedule without storing log content. `mem_bytes`
measures only the container's own non-reclaimable memory and does not move
when only reclaimable file cache moves; automatic restarts and OOM kills of
quadlet containers are captured from the user service manager's journal rather
than lost when `--rm` removes a restarted container.

**Fact.** `system_facts.service_manager: systemd` (hard gate for user timers
and the user journal) and unified cgroup v2 (`memory.stat` under
`/sys/fs/cgroup<State.CgroupPath>`). No distro dialect selects here: podman,
journald, systemd timers, and cgroup v2 are target shape. The only per-node
derivation is confirming which `podman stats` template fields yield raw
numbers for CPU and memory limit on this node's podman, verified on first
render (below).

The sampler is a **one-shot timer, not a daemon**. Rendered on-node only,
never committed. Its state (`telemetry/`, `telemetry.lock`) is brought up per
§ "Rendering the automation" before the first render — the sampler renders
independently of the sweep but shares that bring-up.

- **Script** — `~/.config/drydocc/telemetry.sh`. Its header carries the
  render-contract marker `# drydocc-contract: 3` — bump the number whenever
  this render contract changes; a script whose marker differs, or is absent,
  is stale.

  **Upgrade across the memory-metric change (pre-v3 → v3):** if
  `~/.config/drydocc/telemetry.sh` already exists with a `# drydocc-contract:`
  older than `3` (or absent), move each existing
  `/var/lib/drydocc/telemetry/<slug>.samples` aside to
  `<slug>.samples.pre-v3-<ts>` before enabling the new script so old
  cgroup-total samples never mix into a new non-reclaimable baseline window.
  On a fresh node where `telemetry.sh` does not yet exist, leave any existing
  files untouched.

  The script takes a lock (`/var/lib/drydocc/telemetry.lock`, `flock -n`),
  reads the previous sample time from `/var/lib/drydocc/telemetry/last`, and
  for each active use-case whose `telemetry.enabled` is not `false`, for each
  declared container, appends one line to
  `/var/lib/drydocc/telemetry/<slug>.samples`:

  ```
  <epoch>|<container>|<cpu_pct>|<mem_bytes>|<mem_limit_bytes>|<wlayer_bytes>|<restart_count>|<oom_killed>|<warn_n>|<err_n>
  ```

  A field that could not be read is `-`, never `0`: a stopped container has no
  memory figure, and zero would enter the baseline as a real one.

  The readings:

  ```bash
  # CPU percent and memory limit (raw numbers — NOT .ContainerStats.MemUsage,
  # which includes reclaimable file-backed page cache)
  podman stats --no-stream --no-reset --format '{{.Name}}|{{.ContainerStats.CPU}}|{{.ContainerStats.MemLimit}}' <container…>

  # Non-reclaimable memory from the container's unified cgroup memory.stat
  # (excludes reclaimable file cache / file_mapped and slab_reclaimable;
  # includes anon, shmem/tmpfs, and unreclaimable kernel allocations)
  cg_pid=$(podman inspect --format '{{.State.CgroupPath}}|{{.State.Pid}}' <container> 2>/dev/null || true)
  cg="${cg_pid%%|*}"; pid="${cg_pid#*|}"
  [ -n "$cg" ] || [ -z "$pid" ] || [ "$pid" = "0" ] || \
    cg=$(awk -F: '$1=="0"{print $3; exit}' "/proc/${pid}/cgroup" 2>/dev/null || true)
  mem_bytes=$([ -n "$cg" ] && [ -r "/sys/fs/cgroup${cg}/memory.stat" ] && \
    awk '$1=="anon"||$1=="shmem"||$1=="slab_unreclaimable"||$1=="kernel_stack"||$1=="pagetables"||$1=="sock"{s+=$2} END{if (NR) print s; else print "-"}' "/sys/fs/cgroup${cg}/memory.stat" || echo "-")

  # Writable layer size (.Size.rwSize)
  podman ps --all --size --format json --filter name=^<container>$

  # Automatic restarts and OOM kills since <prev_epoch>:
  # - Quadlet-managed containers (recognised by ~/.config/containers/systemd/<container>.container;
  #   do NOT use podman ps {{index .Labels "…"}}, which fails on podman 6.2):
  #   read from the user manager's journal by standard MESSAGE_ID, exact-matched on USER_UNIT.
  journalctl --user --since "@<prev_epoch>" MESSAGE_ID=5eb03494b6584870a536b337290809b3 --no-pager -q -o cat --output-fields=USER_UNIT \
    | awk -v u="<unit>" '$0==u{n++} END{print n+0}'
  journalctl --user --since "@<prev_epoch>" MESSAGE_ID=fe6faa94e7774663a0da52717891d8ef --no-pager -q -o cat --output-fields=USER_UNIT \
    | awk -v u="<unit>" '$0==u{n++} END{print n+0}'
  # - Unitless containers (no ~/.config/containers/systemd/<container>.container):
  #   podman restarts them itself, so podman inspect carries the counters.
  podman inspect --format '{{.RestartCount}}|{{.State.OOMKilled}}' <container>

  # Warning and error line counts (counted and discarded — never stored)
  journalctl --user -u <unit> --since "@<prev_epoch>" -p warning --output=cat --quiet | wc -l
  journalctl --user -u <unit> --since "@<prev_epoch>" -p err     --output=cat --quiet | wc -l
  ```

  The top-level `{{.MemUsage}}` and `{{.CPUPerc}}` template fields are
  formatted for people (`30.43MB / 33.56GB`, `0.73%`); the
  `{{.ContainerStats.…}}` fields are the raw numbers. `{{.ContainerStats.MemUsage}}`
  is **not** used for `mem_bytes` because it is the cgroup total including
  reclaimable file-backed page cache (`file` / `file_mapped`), which settles
  on a different plateau after every restart. `wlayer_bytes` is `.Size.rwSize`
  from the `ps` JSON.

  For quadlet containers, quadlet units run `podman run --rm --replace` and
  systemd performs the restarting, so `podman inspect`'s `RestartCount` is
  always `0` and `OOMKilled` disappears with the removed container. Fields 7
  and 8 therefore record the **per-interval counts** of user-journal events
  since `<prev_epoch>` (`MESSAGE_ID=5eb03494b6584870a536b337290809b3` for
  scheduled automatic restarts; `MESSAGE_ID=fe6faa94e7774663a0da52717891d8ef`
  for OOM kills in the unit), exact-matched on `USER_UNIT=<unit>` — exact
  matching is mandatory because OOM events are also logged for parent slices.
  A manual stop or restart logs neither event, so `consistency: stop` backups
  and manual restarts produce `0`. If `journalctl --user` exits non-zero,
  emit `-` for fields 7 and 8 (never `0`). For containers without a
  `.container` quadlet file, fields 7 and 8 carry `podman inspect`'s
  cumulative `RestartCount` and `OOMKilled` (`1`/`0`).

  `-p warning` includes everything more severe, so `warn_n` is the first
  count minus the second. `<unit>` is the container's quadlet-generated
  service. The `wc -l` is the whole point: **lines are counted and dropped,
  never stored**, because log content can carry secrets and these numbers end
  up in git.

- **Service unit** — `~/.config/systemd/user/drydocc-telemetry.service`,
  `Type=oneshot`, `ExecStart=` the script.
- **Timer unit** — `~/.config/systemd/user/drydocc-telemetry.timer`,
  `OnCalendar=` derived from the shortest `telemetry.sample_every` among the
  node's use-cases (`15min` → `*:0/15`), `AccuracySec=1min`. **Not**
  `Persistent=true`: a sample missed while the node was down is simply absent,
  and firing a catch-up sample at boot would record boot load as normal.

  At the end of a successful run, `dd_hb_arm telemetry <interval-seconds>` (helper
  sourced as in § "Rendering the automation"). The helper throttles re-arming,
  so a 15-minute sampler does not spend the notification budget.

```bash
systemctl --user daemon-reload
systemctl --user enable --now drydocc-telemetry.timer
```

Purge (both telemetry items `off`, or no active use-case with containers):

```bash
systemctl --user disable --now drydocc-telemetry.timer drydocc-telemetry.service
rm -f ~/.config/systemd/user/drydocc-telemetry.{service,timer} ~/.config/drydocc/telemetry.sh
systemctl --user daemon-reload
```

then `dd_hb_disarm telemetry`. Samples files are left in place; they are data,
and `logs-bounded` bounds them.

**Verification.** Run both checks on first render (or after a render-contract
upgrade):

1. **Non-reclaimable `mem_bytes` and cache invariance.** Run
   `systemctl --user start drydocc-telemetry.service` once by hand. Confirm
   the appended line's `mem_bytes` is a bare integer matching the container's
   `memory.stat` non-reclaimable sum (`anon + shmem + slab_unreclaimable +
   kernel_stack + pagetables + sock` — **not** `podman stats` MemUsage) and
   `cpu_pct` is a bare number. Then shift reclaimable file cache (read files
   inside a running container, restart a quiet container, or drop caches on a
   quiet box) and re-sample: `mem_bytes` stays within a few percent of the
   `memory.stat` non-reclaimable sum while `podman stats` MemUsage moves with
   `file` page cache. If a template field yields a unit-suffixed string on
   this podman, fix the format before enabling the timer.
2. **Real crash and OOM detection (never synthetic sample lines alone).**
   Verify `restart-or-oom` against real events: a throwaway quadlet container
   (`Restart=always`) that exits non-zero and one that exceeds a tight
   `MemoryMax` (e.g. `32M`) are both reported as critical findings by the
   journal query / sweep, while a healthy container restarted by hand
   (`systemctl --user restart <unit>`) is not. Clean up the throwaway
   quadlets afterwards. Synthetic sample lines do not prove detection,
   because they carry values podman never produces for `--rm` quadlets.

**Record.** Journal the render and verification; when a new podman, cgroup, or
systemd version is verified, append what worked to Observed dialects below.

### Observed dialects — evidence, not the supported list

| component / version | verified reading | notes | verified on | date |
|---|---|---|---|---|
| podman 5.8.4 (rootless) | `.ContainerStats.CPU` (float percent), `.ContainerStats.MemLimit` (integer bytes); **not** `.MemUsage`/`.CPUPerc` (human-formatted) and **not** `.ContainerStats.MemUsage` (includes reclaimable file cache) | — | commissioning client (WSL2) | 2026-09-13 |
| podman 5.7 / 5.8 / 6.2 + cgroup v2 (`memory.stat`) | `podman inspect --format '{{.State.CgroupPath}}'` → `/sys/fs/cgroup<path>/memory.stat` (`anon`, `shmem`, `slab_unreclaimable`, `kernel_stack`, `pagetables`, `sock`) | on podman 6.2, `podman ps` template `{{index .Labels "…"}}` fails; identify quadlet containers by `~/.config/containers/systemd/<container>.container` instead | rootless nodes (x86_64 and aarch64) | 2026-12 |
| systemd 259 / 262 (user journal) | `journalctl --user --since "@<epoch>" MESSAGE_ID=<id> --no-pager -q -o cat --output-fields=USER_UNIT` for `5eb03494b6584870a536b337290809b3` (automatic restart) and `fe6faa94e7774663a0da52717891d8ef` (OOM kill) | exact match on `USER_UNIT` required (OOM also logs parent slices); manual stop/restart logs neither | five rootless nodes (real crash & OOM tests) | 2026-12 |

---

## Baselines and anomalies

Both telemetry items judge a use-case against **its own** past, never against
a fleet norm or a fixed number. Everything here is statistics over the samples
file; nothing reads log content.

### Which samples count

1. Take lines for the container newer than `now − telemetry.window`
   (default `7d`) and with numeric fields.
2. Drop samples inside an **exclusion window**:
   - the use-case's backup windows — each scheduled start from
     `<slug>.backup.yaml:schedule` (`systemd-analyze calendar
     --iterations=<n> '<schedule>'` lists them) until the first backup run-log
     line after it, plus one sample interval; two hours when there is no such
     line;
   - each authored `telemetry.exclude_windows[]` entry, expanded the same way
     from `on` for `for`.
3. What remains is the **retained** set.

### Establishing a baseline

A baseline is established when there is none, or the current one is stale,
and the retained set spans **at least three days** and holds **at least 200
samples**. Otherwise the items report `N/A` with the date the window will be
full — "not enough history" is not a pass.

Per container, compute over the retained set:

- `mem_bytes` and `cpu_pct` — p50, p95, max;
- `warn_per_day` and `err_per_day` — sum `warn_n` / `err_n` per UTC day, then
  p50 and p95 over the days.

Percentile of one column (field 4 is `mem_bytes`):

```bash
awk -F'|' -v c="<container>" -v from="<epoch>" '$2==c && $1>=from && $4!="-" {print $4}' <slug>.samples \
  | sort -n | awk '{v[NR]=$1} END {if (NR) {i=int(NR*0.95+0.5); if (i<1) i=1; print v[i]}}'
```

Record `commit` (short `HEAD`), `metric_version: 2`, the window bounds, the
retained count, and each container's current image digest (`podman inspect
--format '{{.ImageDigest}}'`). Write them to `telemetry.baseline` —
statistics only.

**Verification.** Recompute one container's `mem_bytes` p95 with the snippet
above over the recorded window and confirm it equals the value about to be
written. A baseline written from a different window than the one recorded is
worse than none.

### When a baseline is stale

Any of these makes a baseline stale. A stale baseline is **never compared
against**: the item reports "re-baselining since <reason>" and establishes a
new one once enough post-change history exists.

- `<slug>.md:last_applied_commit` is newer than `baseline.commit` — the
  declaration changed; last month's normal described a different service.
- `baseline.metric_version` is absent or differs from the current sampler
  metric version (`2`) — the sampler metric changed (e.g. non-reclaimable
  memory replacing cgroup total); report *"re-baselining since sampler metric
  changed"* and build a fresh baseline from post-change samples rather than
  comparing incompatible metrics.
- A container's image digest differs from `baseline.image_digests`.
- `<slug>.backup.yaml:last_restore` (a live restore) is newer than
  `baseline.established`.

An admin's `[r] rebase` replaces a baseline with one computed from the most
recent full window. **Nothing else replaces one** — above all, not an anomaly.
Re-basing automatically on a deviation would teach the baseline that a leak is
normal.

### Anomaly rules

Each rule compares the **last 24 hours** of retained samples against a fresh,
non-stale baseline. A deviation must be sustained to count; a single spike
never is.

| rule | fires when | severity |
|---|---|---|
| `mem-over-baseline` | last-24h p95 of non-reclaimable `mem_bytes` > baseline p95 × `mem_factor`, **and** ≥ 25% of last-24h samples exceed that line | warn |
| `mem-growth` | daily-p50 non-reclaimable `mem_bytes` trend ≥ `min_pct_per_day` of the window mean, fit R² ≥ `min_r2`, over ≥ 3 days, with no restart or OOM event in between (for quadlet containers, field 7 `> 0` or field 8 `> 0` on any sample in the trend window; for unitless containers, field 7 rose or field 8 is `1`) | warn; **critical** when the trend reaches `mem_limit_bytes` within 7 days |
| `cpu-sustained` | last-24h **p50** of `cpu_pct` > baseline p95 × `cpu_factor` | warn |
| `log-errors` | last-24h `err_n` sum > max(baseline `err_per_day` p95 × `log_factor`, `log_floor`) | warn |
| `restart-or-oom` | **quadlet containers:** ≥ 1 automatic restart (`MESSAGE_ID=5eb03494b6584870a536b337290809b3`) or ≥ 1 OOM kill (`MESSAGE_ID=fe6faa94e7774663a0da52717891d8ef`) in the user journal exact-matched on `USER_UNIT=<container>.service` since the last sweep, **or** a declared non-oneshot container's unit is `failed`, `inactive`, or absent (`oneshot: true` containers are excluded from the dead-unit check); **unitless containers** (no `~/.config/containers/systemd/<container>.container`): `RestartCount` rose or `OOMKilled` is `true` since the last sweep | critical — needs no baseline |
| `wlayer-growth` | `wlayer_bytes` trend is positive with R² ≥ `min_r2` over the window | reported and handed to `/audit-use-case <slug>` |

**Unreadable source is a finding, never `OK`.** When active use-cases declare
containers, if `journalctl --user` fails or returns an empty user journal, or
if zero declared quadlet units are found on the node,
`resources-within-baseline` reports `DRIFT` naming the unreadable or empty
source (and writes an evidence tail in unattended runs) — never `OK`. A manual
`systemctl --user stop` or `restart` (including backups with
`consistency: stop`) logs neither `MESSAGE_ID` and causes no `restart-or-oom`
finding, provided the unit is back `active` by sweep time.

`resources-within-baseline` owns the memory, CPU, restart, and writable-layer
rules; `logs-within-baseline` owns `log-errors`. Defaults for every factor are
in `conventions/references/audit-manifest.md` § "Telemetry block".

The memory-growth trend, from `<day index>|<daily p50>` pairs:

```bash
awk -F'|' '{n++; x+=$1; y+=$2; xx+=$1*$1; yy+=$2*$2; xy+=$1*$2}
  END { if (n<3) exit 1
        b=(n*xy-x*y)/(n*xx-x*x); a=(y-b*x)/n
        r2=((n*xy-x*y)^2)/((n*xx-x*x)*(n*yy-y*y))
        printf "slope_pct_per_day=%.2f r2=%.3f intercept=%d\n", 100*b/(y/n), r2, a }'
```

Every finding states the numbers it was decided on — baseline figure,
current figure, factor (and, when a memory finding fires during an interactive
run, the container's live `memory.stat` `anon`/`shmem`/`file` split where
readable) — so the admin can check the judgement rather than trust it:

```
nextcloud-app  mem-growth  +9.1%/day (R² 0.93, 4 days)  412 MB → 560 MB; limit 2 GB reached in ~9 days
```

When the unattended sweep raises, escalates, or clears a finding, it publishes
`telemetry-anomaly` with the use-case, container, rule id, and severity — never
a figure that could identify data and never a log line.

---

## Resource drain

`resource-drain-current` answers "how full is this box?" — one integer
percent, the **tightest-resource headroom**: the max of the memory, CPU and
disk axis percentages. Telemetry (§ "Baselines and anomalies") judges each
container against its own past; this item judges the node against its
capacity (`node.yaml:hardware`). A node can pass every anomaly rule and
still be full — this is the item that says so, and the number it writes is
the same KPI the use-case commands project at declaration time.

**Goal.** `node.yaml:resource_drain` describes the box's drain as of this
sweep — `kpi_percent`, `axes`, `binding_axis`, per-use-case contributions —
or the item reports why it cannot: `hardware` absent (`n/a`, naming
`/bootstrap-node <node>`), node unreachable (`UNKNOWN`, block not rewritten).

**Fact.** No dialect selects here: the inputs are the bundled probe's
capacity keys (`mem_total_kb`, `mem_available_kb`, `loadavg1`, `cpu_threads`,
`podman_root`, `fs:<mount>`), `node.yaml:hardware`, the use-cases' declared
`resources:` and the telemetry baselines. Two computations, one block:

**Declared projection** (`basis: declared`) — pure repo math, no node access;
the same computation `/create-use-case`, `/modify-use-case` and
`/remove-use-case` write at declaration time. Every non-retired doc counts —
a `planned` doc's commitment exists at declaration. Per slug, the best
available evidence decides the contribution:

1. a **fresh** telemetry baseline (§ "When a baseline is stale"): its
   `mem_bytes` p95 and `cpu_pct` p95;
2. else the declared `resources:`: `memory_max` (fallback `memory_high`)
   and `cpus`;
3. else **unbounded**: contributes zero, is marked `basis: unbounded`, and
   is counted against `coverage` — never assumed small.

```
memory_percent = 100 × Σ memory contributions ÷ (hardware.memory_mb × 1048576)
cpu_percent    = 100 × Σ CPU contributions ÷ (hardware.cpu.threads × 100)
```

A baseline's `cpu_pct` and a declared `cpus` share one unit: 100% = one
logical CPU (`CPUQuota` semantics), so both divide by `threads`. The disk
axis carries the last observed `disk_percent` (data growth is not
declarable), else `null`. `coverage` records containers with limits over
containers total — a projection with low coverage is a floor, not an
estimate of the whole box.

**Observed** (`basis: observed`) — written once at least one fresh baseline
exists; until then the sweep refreshes the declared projection and reports
"observed pending baselines", the re-baselining analogue, never a pass:

```
memory_percent = 100 × (mem_total_kb − mem_available_kb) ÷ mem_total_kb
cpu_percent    = min(100, 100 × loadavg1 ÷ cpu_threads)
disk_percent   = max over fs:<mount> of 100 × used_kb ÷ total_kb
```

The memory and CPU readings are node-wide: they include the host, the
container engine and the framework's own timers — honest drain, not just the
sum of containers. The disk axis is the fullest local filesystem holding the
podman store or a declared volume root (tmpfs excluded). Per-use-case
attribution uses the same evidence order as the projection; the gap between
Σ attribution and a node axis is **host and unattributed drain** — report
it, never hide it.

**The KPI.** `kpi_percent` = the max of the non-null axes, rounded to an
integer; `binding_axis` names the winner, ties breaking memory > cpu > disk.
An axis that could not be read is `null` and never enters the max. Catalog
thresholds: **KPI ≥ 85 → DRIFT (warn); ≥ 95 → DRIFT (critical finding)**.
Every finding states the numbers it was decided on — the KPI, the binding
axis, the coverage — so the admin can check the judgement. An axis above
100% is reported loudly but is **never a refusal**: limits are ceilings, not
reservations, and overcommit is legitimate. The remedy for a genuinely full
node is the admin's — a bigger box, fewer workloads, or tighter limits via
`/modify-use-case`.

**Verification.** Recompute one axis from the raw probe output (or, for the
declared basis, from the docs and baselines) and confirm it equals the value
about to be written. Re-read the written block: `kpi_percent` must equal the
max of its own axes and `binding_axis` must name it. A KPI written from
different numbers than the ones recorded beside it is worse than none.

**Record.** `node.yaml:resource_drain` — that block and no other — with
`evaluated: <now>`, in the same commit as the run's journal entry, whose
subsection carries the KPI, the axes and the binding constraint (statistics
only). The rendered unattended sweep computes the KPI from the probe keys
and the `hardware` block in the node's working copy and logs the verdict
with its numbers to the run log; the block write belongs to an agent-present
run — nothing commits from the node without an agent.

---

## Risk and cost classification

Every finding carries both, and they are shown before the admin accepts
anything. Risk is about what could break; cost is about how long the node is
degraded.

| Risk | Meaning | Items |
|---|---|---|
| `none` | read-only, or writes only repo state | ban review, backup coverage, credential windows, tailnet, writable-layer growth, telemetry evaluation, baseline re-base, every security-audit review and its re-base |
| `low` | changes node state, no service interruption | image pull without restart, log vacuum, run-log and samples rotation, fact write-back, rendering the telemetry sampler, file-integrity re-base |
| `restart` | one or more units restart; that use-case is briefly unavailable | image refresh with restart, certificate renewal with reload |
| `reboot` | the node goes down and comes back | package updates that set the reboot signal |

| Cost | Meaning |
|---|---|
| `none` | no interruption |
| `seconds` | a unit restart |
| `minutes` | a package transaction, a large image pull |
| `downtime` | a reboot, with everything on the node unavailable until it returns |

Two rules bind these to behaviour:

- **`reboot` is never unattended.** Regardless of `mode`, an item that would
  reboot the node reports and stops. The unattended half may apply updates; it
  may never act on the reboot they request. An admin decides when a box goes
  down.
- **`restart` unattended requires the promotion gate**, like every `auto` item,
  and the report says which use-cases would be interrupted before the admin
  promotes it.

---

## The findings report

Rendered before anything is accepted. Summary line first, then one row per
posture item, then the deviations, then the menu.

```
Maintenance posture for <node> — last sweep <date> (<N> days ago)

| item                              | mode   | verdict | finding                                | risk    | cost     |
|-----------------------------------|--------|---------|----------------------------------------|---------|----------|
| container-images-current          | report | DRIFT   | 2 of 5 images behind their pinned tag  | restart | seconds  |
| os-packages-current               | report | DRIFT   | 14 pending, reboot required            | reboot  | downtime |
| logs-bounded                      | auto   | OK      | user journal 180 MB, within limit      | low     | none     |
| node-facts-fresh                  | report | DRIFT   | facts last probed 118 days ago         | low     | none     |
| tls-material-valid                | off    | SKIPPED | disabled on this node: upstream-only   | —       | —        |
| intrusion-prevention-reviewed     | report | OK      | 3 jails, 41 bans, none anomalous       | none    | none     |
| tailnet-healthy                   | report | OK      | online as <hostname>                   | none    | none     |
| data-recoverable                  | report | DRIFT   | 1 use-case unproven, 1 unprotected     | none    | none     |
| credentials-within-rotation-window| report | UNKNOWN | node unreachable; repo-only assessment | none    | none     |
| resources-within-baseline         | report | DRIFT   | nextcloud-app mem-growth +9%/day       | none    | none     |
| logs-within-baseline              | report | N/A     | matrix: baseline possible 2026-09-17   | none    | none     |
| resource-drain-current            | report | OK      | KPI 62%, memory-bound; 3/5 containers bounded | none | none    |
| node-hardening-holds              | report | DRIFT   | fail2ban inactive; profile says enabled | none   | none     |
| access-reviewed                   | report | DRIFT   | 1 sudo rule NOPASSWD in sudoers.d/backup | none  | none     |
| privileged-files-within-baseline  | report | OK      | 31 setuid/setgid, 0 world-writable new | none    | none     |
| persistence-reviewed              | report | DRIFT   | 1 crontab entry for 'deploy' not seen before | none | none   |
| exposure-matches-declaration      | report | OK      | 4 listeners, all declared              | none    | none     |
| auth-events-reviewed              | report | OK      | 212 failures, 0 burst-then-success     | none    | none     |
| file-integrity-verified           | report | DRIFT   | 14 changed: 13 package-explained, 1 not | low    | none     |
| build-toolchain-absent            | off    | SKIPPED | disabled here: CI runner builds images | —       | —        |

Posture deviations from the fork-wide bar:
  logs-bounded            auto  (promoted here; fork-wide is report)
  tls-material-valid      off   ("upstream-only; edge proxy terminates TLS")
  build-toolchain-absent  off   ("CI runner builds images")
  data-recoverable        report  exclude: oauth-gateway ("client registry is disposable; loss forces re-registration")

Delegated — these are not this command's to fix:
  /restore-use-case nextcloud --test   backup never proven restorable
  /backup-use-case matrix              active use-case, no backup strategy
  /bootstrap-node <node>               hardening says fail2ban enabled; service is not running

Security review — the admin's to judge, on the node:
  access-reviewed           /etc/sudoers.d/backup:1  NOPASSWD rule
  persistence-reviewed      crontab:deploy:sha256:3f1c…  first seen this run
  file-integrity-verified   /etc/hosts  changed, not explained by a package or a journaled command
```

Verdicts are `OK`, `DRIFT`, `UNKNOWN` (probe failed or node unreachable),
`SKIPPED` (`mode: off`), and `N/A` (the inventory makes it inapplicable).
`UNKNOWN` is never rendered as `OK`.

### Menu copy

```
Act on which findings?

  [a] all acting items          — everything marked risk none/low
  [i] images                    — pull and restart 2 containers   (restart, seconds)
  [p] packages                  — apply 14 updates                (reboot requested, minutes)
  [l] logs                      — vacuum journal, rotate run logs (low, none)
  [f] facts                     — re-probe and write system_facts (low, none)
  [r] rebase <slug>             — accept current behaviour as normal (none, none)
  [s] accept <id>               — accept a security item's current state as its baseline (none; low for integrity)
  [n] none                      — report only, change nothing
  [v] view                      — show the exact commands for an item first

Delegated findings are not in this list; run the commands above yourself.
```

### Branch semantics

- **`a`** — every item whose risk is `none` or `low`. Never includes `restart`
  or `reboot`; those are always chosen explicitly by their own key.
- **`r`** — re-base one use-case's telemetry. Show its baseline statistics
  beside the current window's first, then write a new baseline from the most
  recent full window per § "Baselines and anomalies". Never part of `a`, and
  never offered for more than one use-case per keypress: accepting a new normal
  is a judgement about one service.
- **`s`** — re-base one security-audit item (§ "Security audit"). List every
  change it would accept first, and the critical ones first of all. Never
  part of `a`, and one item per keypress. A **critical** finding (an extra
  UID 0, an empty password, a world-writable setuid file, a rewritten
  integrity database, a burst-then-success) cannot be accepted this way. The
  admin fixes it on the node, and the next sweep sees it gone.
- **`i`/`p`/`l`/`f`** — one item. Offered only when that item produced a
  finding and its `mode` is not `off`.
- **`p`** applies updates and then **reports** the reboot request. It never
  reboots. Rebooting is a separate, explicit confirmation after the updates
  have been verified.
- **`n`** — the run still journals and still writes `last_maintenance`. A sweep
  that found things and changed nothing is a real, useful outcome and the
  journal should say it happened.
- **`v`** — print the composed commands for an item, then re-present this menu.
  Nothing is executed.

After a successful interactive execution of an item, offer to promote it to
`mode: auto` — and only then, since that success is exactly the evidence the
promotion gate asks for.

---

## Rendering the automation

Rendered on-node only, never committed — the same treatment quadlets and the
backup automation get.

**Bring-up (before every render or refresh):** `/var/lib/drydocc` is
`root:root 0755` on a fresh node — it comes into existence as the parent of the
volume, backup and job directories `sudo install -d` creates, and nothing makes
it writable by the admin account. The rendered scripts run as `doccap` and
cannot create their own state under it, so the first run exits 1 with
`Permission denied`. Bring the state up first, as root, owned by `doccap`:

```bash
sudo install -d -o doccap -g doccap -m 0750 \
  /var/lib/drydocc/telemetry /var/lib/drydocc/evidence
for f in telemetry.lock maintenance.lock maintenance.runlog \
         maintenance.drift.state maintenance.fail; do
  [ -e "/var/lib/drydocc/$f" ] || \
    sudo install -o doccap -g doccap -m 0640 /dev/null "/var/lib/drydocc/$f"
done
```

The same `sudo install -d` idiom `/apply-use-case` step 7 and the backup
automation's bring-up use. Idempotent — a no-op for anything that already
exists — and the state files are created **only when absent, never truncated**:
the run log is history the journal catch-up reads. This runs before every
render or refresh, not only the first, because it is also what repairs an
already-rendered node whose state was never brought up. The sampler
(§ "Telemetry sampling") shares `telemetry/` and `telemetry.lock` and cites this
bring-up rather than restating it.

Verify: `stat -c '%U:%G:%a'` on the created paths shows `doccap:doccap`, and the
first manual `systemctl --user start drydocc-maintenance.service` exits 0 and
appends its run-log line (§ "Run log").

- **Script** — `~/.config/drydocc/maintenance.sh`: runs the assessment probe,
  appends its findings to the run log, and executes **only** the items the
  merged manifest marks `auto`. Its header carries the render-contract
  marker `# drydocc-contract: 3` — bump the number whenever this render
  contract changes; a script whose marker differs, or is absent, is stale.
  It takes a lock so two sweeps cannot overlap:

  ```bash
  exec 9>"/var/lib/drydocc/maintenance.lock"
  flock -n 9 || { echo "maintenance already running"; exit 1; }
  ```

  The script contains no interactive prompt and no reboot path. Items whose
  risk is `reboot` are assessed and logged, never applied, regardless of mode —
  the script cannot be configured into rebooting the node.

  It evaluates the telemetry items against thresholds **frozen into the
  script at render time** — each container's baseline p95 multiplied by its
  factor — using the same computations as § "Baselines and anomalies". For
  `restart-or-oom`, it captures `sweep_start=$(date +%s)` before querying,
  reads the previous sweep epoch from `/var/lib/drydocc/telemetry/last-sweep`
  (inside `/var/lib/drydocc/telemetry/`, already `doccap`-owned from bring-up;
  fallback `sweep_start - max(86400, sweep_interval_seconds)` on first run),
  queries `journalctl --user --since "@<last_sweep>"` for both standard
  `MESSAGE_ID`s exact-matched on each declared quadlet's `USER_UNIT`, checks
  live unit state (`failed`/`inactive`/absent) for every declared non-oneshot
  container, falls back to `podman inspect` only for unitless containers (no
  `.container` file), treats an unreadable/empty user journal or zero found
  quadlet units as a `DRIFT` finding with an evidence tail (never `OK`), and
  writes `sweep_start` back to `/var/lib/drydocc/telemetry/last-sweep` at the
  end of the check. It keeps the set of open telemetry findings in
  `/var/lib/drydocc/telemetry/findings.state` and publishes only when that set
  changes. Because the thresholds are frozen, a re-based or newly established
  baseline makes the automation stale exactly as a manifest change does.

  It computes the resource-drain KPI from the probe's capacity keys and the
  `hardware` block in the node's working copy, and logs the verdict with the
  numbers (§ "Resource drain"). The `resource_drain` block itself is written
  only by an agent-present run — the unattended sweep reads the repo, never
  commits to it.

  For every item whose verdict is DRIFT — or whose probe failed — the script
  writes a bounded **evidence tail** to
  `/var/lib/drydocc/evidence/<ts-compact>-<item-id>.log` (creating the
  directory, mode 0750, on first use): the last 40 lines of the raw output of
  the probe that decided the verdict, re-run read-only where the bundled
  probe only emitted a key. For a repo-derived item (`data-recoverable`,
  `credentials-within-rotation-window`) the evidence is the finding's
  derivation — which use-case, which manifest state decided it. That
  derivation is frozen at render time from the merged posture, so an
  excluded slug is absent from it. Adding or removing an exclusion changes
  the manifest, which makes the automation stale and gets it re-rendered. The store is
  node-local only: never committed, never journaled verbatim, never
  published. § "Log hygiene" rotates it and audits its retention.

  Notification is optional and never fails the script. Source the helper if
  it exists and stub it if not:

  ```bash
  if [ -r "$HOME/.config/drydocc/notify.sh" ]; then
    . "$HOME/.config/drydocc/notify.sh"
  else
    dd_notify() { :; }; dd_hb_arm() { :; }; dd_hb_disarm() { :; }; dd_check_overdue() { :; }
  fi
  ```

  At the end of a run: on success, `dd_hb_arm maintenance <interval-seconds>`
  and reset the failure counter; on a non-zero exit, increment
  `/var/lib/drydocc/maintenance.fail` and publish `run-failed` carrying
  `rc=<rc>`, `failures=<n>` and the run's evidence path, where one was
  written — and, after 3
  consecutive failures and every 7 thereafter, an `admin-attention`
  escalation as well, per `node-notify/references/notify-recipes.md`
  § "Repeat damping and escalation".

  Drift publishes **at most one coalesced event per run**, from the drift
  state the script keeps in `/var/lib/drydocc/maintenance.drift.state` —
  rewritten every run, one line per currently-drifting item:
  `<item-id>|<severity>|<consecutive-runs>|<first-seen-iso>`. Severity is the
  merged posture's: the catalog default, overridden by either manifest layer.

  - The DRIFT set **changed** — onset, membership change, or clearance →
    publish one event carrying every drifting item's id, severity,
    consecutive-run count and sanitized one-line summary (the run log's
    summary field, same content rules). Any `gating` item in the set →
    `admin-attention`; otherwise `maintenance-drift`. A set clearing to
    empty publishes verdict `cleared` to the audience class the previous set
    used, so the admin sees resolution.
  - The set is **unchanged** and contains a gating item → a reminder
    `admin-attention` every 7 consecutive runs, carrying the counts. An
    unchanged note-only set publishes nothing — the run log catch-up
    journals it.

  For every job whose alarm cannot be armed because its interval is too
  long, call `dd_check_overdue` — see
  `node-notify/references/notify-recipes.md` § "Jobs too long to arm". The
  maintenance job's own alarm is what makes that check trustworthy.

- **Service unit** — `~/.config/systemd/user/drydocc-maintenance.service`:
  `Type=oneshot`, `ExecStart=` the rendered script.

- **Timer unit** — `~/.config/systemd/user/drydocc-maintenance.timer`:
  `OnCalendar=` from the merged `schedule` — the same expression the
  missed-run alarm's `<interval-seconds>` is computed from at render time
  (`node-notify/references/notify-recipes.md` § "Arming a missed-run alarm") —
  plus

  ```
  Persistent=true
  RandomizedDelaySec=900
  ```

  `Persistent=true` fires a missed run once the node is back rather than
  skipping a cycle. `RandomizedDelaySec` keeps every node in a fork from
  hitting the same registry and package sources at the same minute — a fleet
  that shares one posture shares one schedule, and that is worth smearing.

```bash
systemctl --user daemon-reload
systemctl --user enable --now drydocc-maintenance.timer
```

Purge (`--setup`, or when the posture turns every item `off`):

```bash
systemctl --user disable --now drydocc-maintenance.timer drydocc-maintenance.service
rm -f ~/.config/systemd/user/drydocc-maintenance.{service,timer} ~/.config/drydocc/maintenance.sh
systemctl --user daemon-reload
```

Then disarm the job's missed-run alarm (`dd_hb_disarm maintenance`, per
`node-notify/references/notify-recipes.md` § "Disarming a missed-run alarm") —
a purged job that stays armed pages the admin about a timer that was removed on
purpose.

"Stale" for this automation means the merged manifest has changed since
`automation_rendered_commit`, any active use-case's `telemetry.baseline` has
changed since then, or either `maintenance.sh`'s or `telemetry.sh`'s
`# drydocc-contract:` marker differs from this file's current contract
version. The marker is what delivers a changed render contract to a node
whose manifest never changed.

The timer is rendered during an interactive run and **enabled** when
`verified_auto` is non-empty **or** notification is set up and at least one
applicable gating item is not `off`. An assess-only sweep that can page a
human when the node loses a capability it depends on is not noise; one that
can only write a run log nobody reads still is — without notification and
without promoted items, the timer stays rendered but disabled.

---

## Run log

Every automation run appends one line per posture item to
`/var/lib/drydocc/maintenance.runlog` on the node:

```
<ts-iso-utc>|<item-id>|<verdict>|<acted:yes|no>|<rc>|<one-line summary>
```

This is what lets an unattended run be journaled **after the fact**. The next
interactive run reads every line newer than the manifest's `last_maintenance`
and turns them into that run's journal narrative, without an agent having been
present when the timer fired — the mechanism `/backup-use-case` established for
its own run log.

The summary field is single-line and carries no secret values, no ban source
addresses, and no certificate contents. It is written to a node-local file that
later becomes git data via the journal, and the rule that secrets are not git
data holds all the way through.

Raw probe output never enters this file: it lives in the evidence store
(§ "Rendering the automation"), node-local and rotated, while this file
becomes git data through the journal. An alert names its evidence file by
path; the journal records the finding, never the tail.

This file is itself rotated by `logs-bounded`, which is as it should be: the
sweep that bounds every other log bounds its own.

---

## What this file does NOT do

- **Re-implement another command's remedy.** Hardening repair, backup setup,
  restore proof, and credential rotation are all delegated with an emitted
  invocation. A remedy implemented in two places drifts, and the copy nobody
  looks at is the one that rots.
- **Reboot a node unattended**, or configure a path that could. The reboot
  decision is an admin's, every time.
- **Keep log content in git or in a push.** The sampler counts lines by
  priority and discards them. The evidence store (§ "Rendering the
  automation") keeps bounded raw probe tails **on the node only** — never
  committed, never journaled verbatim, never published. A finding says *how
  many* errors, never *what* they said.
- **Alert in real time.** Samples are taken on an interval and judged at sweep
  time; a spike that comes and goes between samples is not seen, by design.
- **Probe or write sibling nodes.** A run reads the fork-wide posture to know
  whether this node is the exception; it touches nothing under another node's
  directory.
- **Extend the posture catalog per fork.** The catalog is closed. An outcome
  without a derivation and a verification is a promise nothing can keep.
- **Remove what a security review finds.** No account is locked, no
  privilege bit cleared, no scheduled job deleted and no package removed.
  Those are judgements about the box's purpose, and the admin makes them.
- **Run a rootkit scanner or score the node with a third-party audit tool.**
  The security items are outcomes this file derives and verifies. A
  scanner's signatures and a tool's score are neither.
- **Prune undeclared data.** Writable-layer growth and undeclared volumes are
  reported and handed to `/audit-use-case`; deleting data no declaration
  describes is not a maintenance task.
