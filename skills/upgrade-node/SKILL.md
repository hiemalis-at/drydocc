---
name: upgrade-node
description: Move a healthy node in place from its running OS release to a newer one its configured sources offer. Asserts the prerequisites first (within-release updates applied, every active use-case's data backed up and proven restorable, disk headroom), resolves and confirms the target release from the box itself, downloads and stages the transaction non-interactively and resumably, reboots into it only on a separate explicit confirmation, then verifies the running release, re-probes system_facts, rewrites distro_version, checks every use-case came back, and re-initialises the file-integrity database so the next maintenance sweep records a fresh security baseline. Journals the staged state before the reboot and the verified state after it. Use when a node should move to a newer OS release.
compatibility: Runs inside a drydocc fork; needs a shell and file edits.
metadata:
  skillset: drydocc
  requires: conventions node-context node-exec bootstrap-node node-maintenance backup-use-case restore-use-case audit-use-case node-notify continue-last-command
---

# /upgrade-node

Answers "this node runs an older OS release: what does it take to move it to a
newer one without losing track of what the box now is?"

A release upgrade done by hand leaves three records wrong at once:
- `node.yaml` still names the old release and the old tool dialects;
- the integrity database describes files that no longer exist;
- the security audit compares the new box with the old one.

This command performs the upgrade as one journaled process. It reuses what
already owns each piece:
- `/node-maintenance`'s within-release update check and its backup-coverage
  reasoning, as prerequisites;
- `/bootstrap-node`'s fact probes and integrity initialisation, afterwards;
- `/node-maintenance` again, to record the new security baseline.

What it adds is the crossing itself: resolving the target, staging it, the
reboot, and proving the box came back as the target release.

## Contract

- **Args:**
  - On the commissioning client (preferred): `<node> [--to <release>]
    [--report-only]`. The node is the **positional first argument**.
  - On the node: `[--to <release>] [--report-only]`.
  - `--to <release>` picks a target among the offered releases. Without it,
    the newest offered release is proposed.
  - `--report-only` runs Phases 0–2 (prerequisites, release and pre-flight),
    prints the plan, then stops. It writes nothing, changes nothing on the
    node, and journals nothing.
- **Surface:** either, resolved by `node-context`. Every on-node command
  routes through `node-exec`. The client surface is preferred: there the run
  waits for the node to come back and finishes in one go. On the node itself,
  the reboot ends the agent's own session. The admin reconnects and runs the
  command again, and it resumes from its journal.
- **Reads:**
  - `nodes/<self>/node.yaml`;
  - `nodes/<self>/use-cases/*.md` (never `_retired/`) and their
    `*.backup.yaml` siblings;
  - the merged maintenance posture, for an `exclude` on `data-recoverable`;
  - `nodes/<self>/journal/*.md`.
- **Writes (in-repo):** in `node.yaml`, `distro_version` and `system_facts`
  and nothing else in that file; its own two journal entries.
- **On-node side effects:**
  - a staged release transaction, and the reboot that applies it;
  - a re-initialised file-integrity database;
  - a signing key the new release's base sources ship, when the transaction
    asks for it.
- **Journal scope:** `node`. Two entries per completed upgrade, staged and
  verified, per `references/upgrade-recipes.md` § "The staged and verified
  journal entries".

## Refusals

Each refusal names the failing check, never what the box calls itself.

1. **No node profile.** `<self> has no node.yaml — there is nothing to
   upgrade. A new box is /bootstrap-node <self>; an existing, unmanaged one is
   /onboard-node <self>.`
2. **Wrong box.** The box identifies as another node (`/etc/drydocc/node-name`
   present and not `<self>`): `The box answering as <tailscale_hostname>
   identifies as <other>. Refusing to upgrade <self> on it.`
3. **Missing capability.** `Refusing: release upgrades are applied at boot by
   the service manager; system_facts.service_manager is '<value>'.` Or, when
   the package manager offers no staged release upgrade or no way to list
   offered releases: `Refusing: the package manager '<value>' offers no
   <staged release upgrade | offered-releases query> that could be verified
   on <self>.`
4. **A prerequisite is unmet.** `<self> is not ready to change release:
   <check>.` The ready-to-paste remedy follows:
   - pending within-release updates or a pending reboot →
     `/node-maintenance <self> --only os-packages-current`;
   - an unprotected use-case → `/backup-use-case <self> <slug>`;
   - an unproven or stale backup → `/restore-use-case <self> <slug> --test`;
   - a restore owed → `/restore-use-case <self> <slug>`;
   - disk headroom short → the figures, and what to free.
5. **Nothing newer.** `<self> runs <release>, and its configured sources
   offer nothing newer.` This is not a failure, and the run journals nothing.
   A rolling release is reported the same way.
6. **Unknown target.** `--to <release>` is not among the offered releases:
   name the offered ones.

## Procedure

As each phase starts, set its number as `phase` in the resume pointer
(`continue-last-command` § "Resume pointer"), so an interrupted run shows where
it stopped.

### Phase 0 — Bind and resume

1. **Bind `<self>` + surface** via `node-context`. Every node command below
   routes through `node-exec`; the snippets in `references/upgrade-recipes.md`
   are the `on_node` form. Apply refusal 1.

2. **Look for an unfinished upgrade.** Find the newest `/upgrade-node` entry
   in the node's journal. If it is a staged entry with no later
   `/upgrade-node` entry, this run resumes it. The decision is taken on
   evidence, after the probe in step 3:
   - the box runs the staged target → Phase 5;
   - the box runs the old release and the transaction is still staged →
     Phase 4, step 12 (the reboot decision);
   - the box runs the old release and nothing is staged → report that the
     stage was lost, and continue as a fresh run from Phase 1.

### Phase 1 — Prerequisites (read-only)

3. **Run the bundled upgrade probe**, one round trip, per
   `references/upgrade-recipes.md` § "The bundled upgrade probe". Leave every
   unverified substitution empty, so it reports `no-probe`. Apply refusal 2
   on its `node_name=` line.

4. **Capability gates.** Check `system_facts.service_manager` is systemd. When
   `system_facts.package_manager` is absent or `unknown`, run its detection
   first, per `bootstrap-node/references/hardening-recipes.md` § "Package
   installation". Apply refusal 3.

5. **Within-release updates are applied.** Judge `packages=` and
   `reboot_required=` exactly as `node-maintenance/references/maintenance-recipes.md`
   § "Outstanding OS package updates are applied" defines them. Anything
   pending, `reboot_required` other than `no`, or a `no-probe` on either key
   fails the gate. Crossing a release from a half-updated one multiplies what
   can conflict.

6. **Data is recoverable.** For every active use-case declaring volumes, apply
   findings 0–3 of `node-maintenance/references/maintenance-recipes.md`
   § "Backup coverage and proof": restore owed, unprotected, unproven, stale
   proof. A node-layer `exclude` on `data-recoverable` takes a use-case out of
   this gate as it does there, and the plan names it with its note. Any
   finding fails the gate.

   Apply refusal 4, listing every failed gate at once, not only the first.

### Phase 2 — Release, pre-flight, plan

7. **Resolve the release** per `references/upgrade-recipes.md` § "Current and
   offered releases". Verify the idiom first. Apply refusals 3, 5 and 6.

8. **Pre-flight** per `references/upgrade-recipes.md` § "Upgrade pre-flight":
   - disk headroom (refusal 4 when it is short);
   - every third-party source that does not serve the target, by identifier;
   - `release_running` against `node.yaml:distro_version`.

9. **Print the plan**:
   - node, current → target;
   - download size and headroom;
   - third-party sources that will not follow, and what the admin chose for
     each;
   - every active use-case, which will be down from the reboot until its units
     come back;
   - expected downtime ("the reboot plus applying the release offline: tens of
     minutes, longer on a slow disk");
   - the hand-off afterwards.

   Stop here under `--report-only`.

   Confirm the target `[decision: upgrade-node.target]`. Declining ends the
   run with nothing changed and nothing journaled. Choosing a different
   offered release goes back to step 8 for that release.

### Phase 3 — Download and stage

10. **Stage** per `references/upgrade-recipes.md` § "The release is downloaded
    and staged", under `node-exec`'s lingering contract as
    `dd-upgrade-stage`.
    - A live session of that name means an earlier run is still staging:
      re-attach and poll, never launch a second one.
    - A failed stage journals `outcome: failed`, with the exit code and the
      tail of the log, and stops. Nothing installed changed, and a re-run
      starts again at Phase 1.

### Phase 4 — Journal, then reboot

11. **Journal the staged entry** per `references/upgrade-recipes.md` § "The
    staged and verified journal entries", then commit and push it per
    `conventions/references/journal.md` § "Committing". The box is about to
    go down, so the record has to be off it first. Do not ask step 12 until
    the push has succeeded.

12. **Ask** `[decision: upgrade-node.reboot]`. It is asked separately from the
    target, never folded into it, and never answered unattended.
    - While it waits, publish `admin-attention` per
      `node-notify/references/notify-recipes.md` § "Publishing an event", if
      the node has notification set up.
    - Declining ends the run here. The transaction stays staged, and a re-run
      of `/upgrade-node` comes back to this question.

13. **Reboot into the upgrade** per `references/upgrade-recipes.md`
    § "Rebooting into the upgrade". Record `boot_id` first.
    - **`on_node`**: tell the admin, before issuing it, that this session will
      end. They reconnect once the node answers and run `/upgrade-node`
      again; Phase 0 resumes at Phase 5.
    - **`on_client`**: wait per `references/upgrade-recipes.md` § "Waiting
      for the node to return". If the node is not back within the bound, stop
      with that section's message. The staged entry already says where the
      run is.

### Phase 5 — Verify the node runs the target release

14. **Verify and re-record** per `references/upgrade-recipes.md` § "The node
    runs the target release":
    - the release;
    - nothing pending;
    - the re-probed `system_facts` and `distro_version` written to
      `node.yaml`;
    - every active use-case's units active;
    - the integrity database re-initialised and hashed.

    Each check runs even when an earlier one failed. A failure is reported,
    never retried with another reboot.

### Phase 6 — Journal and hand off

15. **Journal the verified entry** per `references/upgrade-recipes.md` § "The
    staged and verified journal entries", in the same commit as the
    `node.yaml` change, then push. After an `on_client` run, remind the admin
    to `git pull` on the node's working copy.

16. **Report and hand off.** Print the report (see the example below), then
    the hand-offs:
    - **`/node-maintenance <self>`**, always. Its next sweep sees this run's
      new integrity database and records a fresh security baseline. It also
      checks that hardening still holds on the new release, and re-renders
      its automation against the new facts. Those are its jobs, not this
      command's.
    - `/audit-use-case <self> <slug>` for each use-case whose units did not
      come back.
    - `/bootstrap-node <self>` when a re-probed fact shows the hardening no
      longer holds, for example a firewall tool that changed with the
      release.

## Failure handling

- **Interrupted during Phases 1–3.** Nothing has changed on the node beyond a
  partly filled download cache. `/continue-last-command` re-invokes the
  command. It re-attaches to a still-running `dd-upgrade-stage`, or starts
  the stage again, which re-uses the cache.
- **The node does not come back.** The staged entry is already in git. Do not
  power-cycle. The admin looks at the console, where an offline upgrade shows
  its progress. Once the node answers, `/upgrade-node` resumes at Phase 5.
- **The node comes back on the old release.** The reboot did not apply the
  stage. Report it, read the staged-state query, and stop. Another reboot is
  a new decision on a new run.
- **The node does not boot at all.** That is not something this command can
  repair. Recovery is the admin's, from the console, then `/rebuild-node
  <self>` if the box is lost. The prerequisite in step 6 exists so that this
  case loses no data.

## Example output

```
Release upgrade of vps-fra-01 — 43 → 44: success

| check                      | result                                   |
|----------------------------|------------------------------------------|
| running release            | 44 (staged 44, boot id changed)          |
| within-release updates     | none pending, no reboot requested        |
| system_facts               | 1 changed: package_manager (re-probed)   |
| distro_version             | "43" → "44"                              |
| use-cases                  | 3/3 active: postgres, nextcloud, blog    |
| integrity database         | re-initialised, sha256:4be1…c07a, clean  |

Downtime: 23 min from reboot to all units active.
Journal: 2026-12-11-0914-upgrade-staged.md, 2026-12-11-0941-upgrade-verified.md

Next:
  /node-maintenance vps-fra-01      records the new security baseline
```

## What this command does NOT do

- **Upgrade within a release.** That is `/node-maintenance`'s
  `os-packages-current` item, and it is a prerequisite here.
- **Reboot unattended**, or render automation that could. The reboot is a
  separate, explicit confirmation on every run.
- **Upgrade a running system in place.** Only a staged transaction applied at
  boot is in scope. A manager that cannot stage is refused.
- **Downgrade, roll back, or skip a release its sources refuse.**
- **Disable a third-party source** or edit configuration the release ships.
  It reports, and the admin decides.
- **Repair hardening or re-base the security audit.** It reports what the
  re-probed facts show and hands off to `/bootstrap-node` and
  `/node-maintenance`, which own those.
- **Update container images or re-render quadlets.** A use-case that did not
  come back goes to `/audit-use-case`, then `/modify-use-case`.
- **Report a release past its support window.** That is not part of the
  maintenance posture.
- **Touch sibling nodes.**

## See also

- `references/upgrade-recipes.md`: the probe, the outcome contracts per step,
  the wait routine, and the journal entry shapes.
- `node-maintenance`: the within-release update and backup-coverage
  reasoning this command gates on, and the sweep that records the new
  security baseline afterwards.
- `bootstrap-node`: the fact probes and the integrity initialisation reused
  after the reboot.
