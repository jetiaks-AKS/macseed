# AGENTS.md — Macseed

## Working model

Macseed reconstructs supported environment state: **Capture → Rebuild → Verify**.
Core owns Discovery, Generated Configuration, Selection / Blueprint, Preview,
Bootstrap, Verification, Comparison, Bundle and Secure Migration. The official CLI
is implemented; native SwiftUI Desktop consumes the same Core. Core/CLI 3.4.0
includes completed Stage 15 Protocol V1. **Stage 16 functional implementation is
complete. Qualification remains open.** The next implementation checkpoint,
when authorized, is [Stage 17 autonomous distribution](docs/DISTRIBUTION.md#delivery-boundary).
Start with a managed private writable Core workspace, checkout-independent
Core, bundled Python/runtime and secure tools. Keep signed resources read-only.
Signing, nested integrity, notarization, stapling and DMG delivery follow.

Supported 16B–16G flows, final Restore Result/Visual Unification and Stage 16J diagnostics are
implemented; Result UI and controlled Graceful Stop cases are manually accepted.
Performance optimization/opt-in trace is implemented through `c06e530`. Assisted
App Store Restore is an accepted development milestone: capture requirements,
select/preview, install manually in Apple App Store, then refresh and verify.
Confirmed identity overlap uses Cask-first precedence; unresolved evidence retains
both requirements. Automatic MAS is retired from active development;
`archive/mas-automatic-restore-v4` preserves historical evidence. Future research
using that archive requires a separate explicit decision. Do not reactivate its
install, helper, authorization or deployment paths in the current workflow.
Homebrew Setup is implemented; real standard Installer qualification remains open.
Stage 16H SSH Identities is completed with accepted automatic/manual external
Capture → Rebuild → Verification, byte matching, permissions/fingerprints and
repeat/no-op. Identity migration remains opt-in/default-off, encrypted in
`secure.age`, restoring into `~/.ssh` by default or explicitly selected safe existing
custom directories. Required bundled age
v1.4.0 removes the Desktop age/Homebrew prerequisite; CLI consent is unchanged.
SSH Configuration, IdentityFile handling, independent Configuration / SSH Keys
selection, custom identity destinations and SSH → Git dependencies are implemented.
Configuration corrections require explicit authorization; Preview remains read-only.
Unified Developer UI is visually accepted. Keep configuration-only reference coverage separate from
authenticated saved-key comparison. The latter requires same-operation path and pair
correspondence. Both leave private-key usability and remote authentication unassessed.
Core keeps one aggregate SSH Configuration requirement.
Check and Preview item statistics replace its contribution with qualified Host evidence
when available, without double counting or changing execution/Result accounting.
Other qualified requirement identities remain independent in the same hierarchy.
Rebuild Preview retains ordinary visibility and authoritative plan gates.
Homebrew, 16I/16K edge cases, real interruption recovery and packaged
distribution still require qualification. Existing
durable journals, Stop and safety fences remain implemented. Unified UI Scenario
Catalog is deferred tooling. B4 Custom Commands, B5 Variables & PATH and B6A Shell Settings have
controlled real-Mac functional acceptance. The final B6A Native UI is visually
accepted. Packaged clean-Mac qualification remains open.
B6B.1 Completion declaration recovery is functionally accepted with qualified
installed dependencies. Hosted CI #187 passed on attempt 3. Automatic user-owned completion
file transfer is deferred until external user feedback justifies it.
B6B.2 Starship passed controlled mixed Native acceptance and guarded cleanup.
Hosted CI #190 passed on attempt 1 at `3f326ac`. B6B.3 passed controlled mixed Native recovery and guarded cleanup.
Hosted CI #192 passed on attempt 5 at `282c542`, closing planned Shell functional
development and its hosted qualification. SSH Configuration v3–v5 implementation and audit are complete. Literal Host recovery includes
host-scoped defaults, bounded static preferences, Include graphs and single-hop
ProxyJump dependencies. Forwarding and multiplexing are configuration data.
Preserve the independent Git transport gate and keep sockets and listeners
outside recovery. Operator Native Capture and read-only Check are accepted. Hosted CI #195 passed all nine jobs at
`90db4ed` for the accumulated SSH patch. Mixed Native SSH recovery is deferred to
comprehensive Final Qualification before Alpha / Early Access.
Git Configuration Completion and bundled age v1.4.0 passed all nine jobs in CI #198
on attempt 2 at `b0850d7`. Developer Environment Integration passed all nine hosted
jobs in CI #200, attempt 2, at `1a359ec`. Stage 3C.1 covers ordinary-Cask
resources. Stage 3C.2 implements evidence-bound fresh Rebuild and predecessor
disposition. CI #202 passed all nine jobs on attempt 1 at `c7191ca`, closing
Stage 3C hosted qualification. Functional scope is frozen until Alpha / Early Access.
The December 16 Logging & Diagnostics Audit is accepted. [CI #216](docs/qualification/README.md#hosted-ci-216)
passed all nine jobs at `bd94b8c`, qualifying Corrective A Core safety, Corrective B
Native and Recovery and the completed Logging & Diagnostics work. Keep Operation
Logs and History development closed. The [final Stage 16 record](docs/qualification/README.md#stage-16-final-implementation)
separates the owner-confirmed hosted baseline at `e54e6f1` from local A1/A2
validation. Preserve preparation ID consistency, unique Verification predicates
and independent effect evidence. Preserve manual Native, real-Mac interruption and
recovery, independent security and packaged clean-Mac gates.
Obtain the product owner's decision before deferring an approved
priority or advancing to another major stage. Fast/Full CI separation is deferred; retain all
mandatory coverage. Follow the current
[execution order](ROADMAP.md#current-practical-execution-order), one checkpoint
at a time without unrelated task hopping; historical slice IDs are unchanged.
Final Comprehensive Qualification follows distribution implementation.
Keep Alpha / Early Access, Commercialization and Licensing, Release Security
Qualification and public 1.0 in that order.

The D1–D4/R5 repair queue is accepted within documented implementation and
automated integration boundaries; Roadmap records the baseline and successful CI.
Do not reopen its completed general Restore audit. CI weight tuning is maintenance;
native lifecycle, progress/recovery and remaining real gates stay open. Desktop CI
validation and Workspace Phase 6 comparison are completed milestones within their
recorded scopes. Roadmap owns the remaining native Workspace E2E, supported-domain,
recovery and integration qualification order.

Read existing code and consumers before proposing changes. Prefer minimal safe
changes and existing helpers over replacements or new abstractions. Follow
**Check → Apply → Verify** and do not expand task scope to adjacent findings.
Audit/review is read-only unless implementation is explicitly requested.

## Product scope and capability qualification

The product tagline is **A smarter way to capture, rebuild, and check your Mac setup.**
The engineering lifecycle remains **Capture → Rebuild → Verify**. Follow [Vision](docs/VISION.md): prefer
complete, reliable end-to-end value over breadth or checklist coverage. Reconstruct
safely reacquirable state; transfer unique portable state only under a bounded safe
contract; exclude caches, logs, temporary/derived state and obsolete artifacts from
migration. This does not authorize deleting target state. Macseed is not a full
clone, backup or Migration Assistant replacement.

Complexity, security risk and maintenance cost can justify narrowing, deferring or
rejecting low-value capabilities. Investigate bounded safe implementations for
high-value outcomes before reducing them. For substantial external-tool,
privileged, migration or user-data work, follow **Research/Inspection → capability
matrix → product contract → architecture → implementation → representative real
gates → independent verification → repeat/no-op convergence**, where applicable.
Scale research to risk and complexity; keep simple changes lightweight. Prefer
generic capability-based behavior over application-name/version special cases
where practical, and fail closed without required evidence. Contributor guidance
is in [Contributing](CONTRIBUTING.md#capability-qualification).

Applications remain important: continue Homebrew and supported Restore qualification;
current App Store restoration uses the assisted flow. Direct/vendor restoration is not
current work. Current Workspace Folders restores structure only; any future bounded
unique-data transfer requires an explicit contract, never silent expansion into a
general backup/file-migration engine. Post-1.0 ideas stay compactly in Roadmap.

Official editions share one Core, one Native application and the existing recovery
implementations. Route future edition decisions through a centralized capability
and entitlement policy. Preserve Bundle compatibility, saved-environment
inspection, user-data ownership and all security, verification, publication,
recovery and cancellation guarantees. Approve entitlement-transition and recovery
rules before enforcing edition limits. See the [edition policy](docs/PRODUCT-DIRECTION.md#official-free-and-pro-editions).

## Repository and entry points

Run Macseed commands from the repository root because `bootstrap.sh` sources
relative paths. `bin/bs` is an optional launcher; `bootstrap.sh` remains the
canonical production CLI entrypoint. See [CLI](docs/toolkit/CLI.md) for modes.

- `modules/core/`: shared infrastructure and application Protocol adapter.
- `modules/discovery/`: observation/exporters.
- `modules/blueprint/`: selection/parser/selector.
- `modules/bootstrap/`: Workspace consumers.
- `modules/apps/`, `modules/vscode/`, `modules/settings/macos/`: domain consumers.
- `modules/verification/`: production Verification/Comparison projections.
- `modules/bundle/`, `modules/migration/`: Bundle and separate secure identity paths.
- `config/`: static configuration; `config/generated/`: private local derived state.
- `settings/`: source settings; `scripts/`: canonical runners and focused harnesses.

Do not move domain logic into shared Core utilities. Use `config_sections` and
`config_get` for sectional Workspace data; use native Git readers for `git.conf`.
Desktop consumes structured Protocol V1 JSON/JSONL, never terminal/log parsing,
interactive terminal emulation or a second Swift implementation of Core behavior.
The adapter must reuse authoritative production paths.

## Discovery and local state

Discovery observes only its own domain, without installs, system writes, branch
switches or user-file migration. Its domain side effect is publishing local
`config/generated/`; infrastructure can write logs and run relevant preflight.

Collect, validate and serialize before publication. Handled failure preserves
previous valid state. Connect exporters to `modules/discovery/discovery.sh` and
use existing logging helpers. Workspace `folders.conf`, `repositories.conf`,
`vscode-workspaces.conf`, `inventory.conf` publish as one grouped snapshot;
`workspace.conf` remains independent.

Generated Configuration is derived input, not trusted executable configuration
or a credential vault. Never `source`/`eval` generated data or hard-code user values
that belong there. Native `git.conf` is read with
`git config --file ... --no-includes`. Keep generated data and private Blueprint
ignored by Git and separate from static config. Preserve producer/consumer formats.

Blueprint selects without overwriting observed values. Malformed input returns
`2` and blocks Apply; stale selection warns with `1`. Save is atomic; `q`/`Q`
cancellation preserves the original. No Blueprint retains compatible all-inclusive
behavior; old missing categories retain their established disabled semantics.

## Mutation and verification

Validate all required selected inputs before the first mutation. Missing,
unreadable or malformed required input returns `2`; optional warning/skip is
allowed only by its existing domain contract. Observe before Apply; observation
error is not absence or a reason to mutate. Skip matching state, verify observable
results and never report success after a failed mutation or required local Verify.

Set `MODULE_CHANGED=true` only after real successful change. Use `run_module` /
`run_configuration` when appropriate. Ordinary module exits are `0` success,
`1` warning, `2` error; structured application exits have their own reference.
Global Verification reports selected conformity separately from operation exits.
Unsupported is a subset of unverified; unresolved scope remains distinct.

Preserve Bootstrap dependency order. Restore's selected SSH configuration and
secure identity import must precede dependent Workspace clones. Ordinary Bootstrap
does not import identities. Do not reorder existing steps without demonstrated need.

Preview validates selected input and uses read-only preflight/inspection without
Apply, `sudo -v`, Homebrew installation or `MODULE_CHANGED`. Startup failures stop;
Core/domain inspection errors remain counted while later inspections continue.
Planned actions alone return `0`, warning `1`, error `2`. Summary counts inspection
calls, not items. Comparison is explicit/read-only and never auto-runs or plans
removal. Extras require complete digest-bound source provenance and valid enumeration.

### Protect user state

Workspace reconstructs folders and repositories, not contents. Never delete or
replace existing directories, silently change remotes, switch dirty tracked/staged
state, remove conflicting untracked files, reset, clean, force-push or force checkout.
Warn/stop unsafe actions; Git may refuse checkout due to untracked conflicts.
Selected `.code-workspace` folder relationships are restored through Core topology
Execute without overwriting descriptors or copying arbitrary source content.

Real Apply can install apps/packages, write global Git/macOS settings, clone
repositories, copy VS Code settings with backup and restart affected processes.
New mutations require current-state checks, idempotency, input validation,
conflict protection and post-apply verification. Add paired Discovery when the
domain should travel between Macs; explain noticeable side effects to users.

### Bundle, secure input and re-entry

Capture/Restore use the production `.mbt` / `MBT-BUNDLE-1` format. Normal Bundle
configuration is private but unencrypted; checksums are not source authentication.
Private identities use separate encrypted Secure Migration and no-clobber import.
Secrets never enter ordinary JSONL, argv, environment, generated config or logs.
Use disposable fixtures for secure tests rather than real `~/.ssh` mutation.

Prepare is not Apply. Execute recomputes authoritative preparation and rejects
stale plans before publication; prepared IDs are not authorization or transactions.
Distinguish pre-publication failure, publication and possible target mutation.
Recovery protects local configuration publication, not installs/settings/imports.
Retry means fresh inspection/Preview and idempotency, not persistent transaction resume.
Never infer verified identities from exit `0` without valid importer evidence.

## Documentation ownership and anti-drift

English is canonical for product, architecture, developer and reference documents.
Russian documents under `docs/ru/` are optional convenience copies that may lag;
do not create parallel Russian copies of new technical contracts.

Identify the owner before editing, update it first, and touch other documents only
when necessary for accuracy. The [documentation index](docs/README.md) maps owners:
README introduces the product; Vision owns principles; Architecture owns stable
boundaries; Capture / Restore owns the workflow; CLI owns terminal behavior;
Core reference owns Protocol/execution; Configuration owns data/domain contracts;
Desktop owns native client integration; Distribution owns planned packaging boundaries.

For bundled age and parser changes, follow the authoritative
[bundled dependency maintenance policy](docs/DISTRIBUTION.md#bundled-dependency-maintenance).

Roadmap contains major outcomes/status, not an implementation log. Architecture
is not a changelog or API dump. TODO contains unfinished actionable work only;
remove completed entries. CHANGELOG records completed release-visible changes.
During development, consider significant completed user-visible or architectural
changes for CHANGELOG's `[Unreleased]` section; do not wait for release preparation.
Keep entries release-oriented and proportional; tiny fixes need no separate entry.
Never rewrite released history for current branding or language. Keep detailed
contracts with one owner; link instead of duplicating them. Feature work does not
require updating every major document. Prefer concise direct English and do not
expand Roadmap/Architecture because implementation was complicated.

Keep significant, sanitized E2E/qualification evidence in
[docs/qualification/](docs/qualification/README.md), not loose in `docs/`.
Routine test logs and intermediate runs do not become tracked Markdown reports.
Preserve historical evidence and update links when moving a report.

## Logging and validation

Use `action`, `success`, `warning`, `error`, `info`, `detail` from
`modules/core/common/common.sh`. Keep default output compact; diagnostic detail
uses `detail`. Normal lifecycle runs finish with the existing Summary. Local logs
under `logs/` must not enter Git.

Validate proportionally. Documentation-only changes use diff/link review and
`git diff --check`; do not run regression/syntax checks, macOS preference/PID
inspection or workflows merely for documentation. Local qualification defaults to
focused cases for the changed behavior and its affected consumers. Running a
complete suite locally requires explicit product-owner approval. Full regression
runs in hosted CI. Use `scripts/test.sh` for repository tests and
`scripts/lint.sh` for ShellCheck. Do not replace canonical runners.
Use `scripts/test.sh --quick`, `--suite` and `--case` for focused feedback;
[Contributing](CONTRIBUTING.md#focused-feedback-and-ci) owns runner options,
partition completeness, timings and diagnostic privacy. Quick is not full acceptance.
Canonical repository regression and Desktop validation must run sequentially
unless temporary-state isolation has explicitly been proven.

### Mandatory test synchronization

Keep tests synchronized for every implementation change. Test execution follows
[risk-based local validation](CONTRIBUTING.md#risk-based-local-validation), not a
mandatory full-suite cycle after every correction or checkpoint.

- **Before changing production code:** identify affected contracts, including
  function signatures, command arguments, environment variables, capabilities,
  expected behavior, UI strings, state and file structure. Search the entire test
  inventory for consumers of those contracts. Trace indirect callers, shared
  fixtures, mock executables and tests that extract production functions.
- **During implementation:** review existing positive and negative expectations
  for each affected contract. Synchronize obsolete fixtures and assertions in
  the same checkpoint as the production change. Preserve valid rejection cases
  when a newly supported input becomes a positive case. Prefer
  behavioral and semantic assertions over fragile source-text matching for
  non-contractual UI presentation.
- **For incremental changes:** choose focused cases for the changed behavior and
  affected consumers. Desktop changes use relevant feature and/or presentation
  cases.
  A successful Debug build alone does not prove behavioral correctness.
  Extend existing Native hierarchies with their shared category components and
  selection rules. Preserve sibling alignment, icons, disclosures, counters and
  parent/child consent behavior. Parent selection includes all eligible children.
  Request separate authorization only for operations that require it. Validate the affected
  hierarchy in the rebuilt app before handoff. See [Native category guidance](docs/DESKTOP.md#capture-review--implemented-structure-and-geometry).
  Use Info only for a demonstrated user benefit, at the relevant category or subgroup.
  Ordinary requirements and files must not receive routine Info. Avoid explanations
  that repeat a status. Present genuine problems through existing attention states
  with specific causes. Explain a proven shared cause once for the affected group
  and preserve independent issues. New presentation patterns require product-owner approval.
  Preserve mandatory consent and accurate diagnostics. New visible statuses,
  labels, indicators, controls or layouts require explicit operator approval.
  If approved components cannot convey required information, request a product decision.
  Preserve the published Rebuild confirmation, including the standard Preview
  sentence and the conditional warning for genuinely blocked selected work.
  Keep provider-specific explanations out of the sheet. For standard Shell Integrations, requirement selection, the
  prepared Preview and final Rebuild confirmation authorize the exact planned
  initializers for qualified target-local providers. Apply this boundary to
  Starship, fzf and zoxide. Recheck scope and provider
  evidence at Execute. Keep Scripts and SSH approvals independent. Keep routine
  explanations out of Preview rows and reserve Needs Attention for specific problems.
- **Reuse prior PASS evidence:** record its command, scope, revision/patch context
  and relevant environment assumptions. Retain it when diff review confirms the
  tested code, dependencies, fixtures and contracts are unchanged. Revalidate only
  demonstrated gaps; do not rerun completed suites for adjacent or docs-only edits.
- **Before any broad test suite:** explain the concrete risk or substantive
  integration/release checkpoint, why focused cases and prior evidence are
  insufficient, and the exact command, scope and expected cost. Checkpoint closure
  alone is not a reason. Respect explicit task limits and stop rules.
- **Security and CI:** at every substantial functional checkpoint, review the
  affected trust boundaries and security implications. Verify authorization,
  selection and execution with focused positive and adversarial negative
  regression cases. Correct confirmed material security defects in the checkpoint.
  Follow the [mandatory security and privacy qualification policy](docs/PRODUCT-DIRECTION.md#mandatory-security-and-privacy-qualification)
  for Final Qualification and public release. Preserve authentication, consent, privacy, path/link/
  ownership, freshness, no-clobber and cancellation assertions. Mandatory CI gates
  and their configured coverage remain required; local evidence reuse cannot replace them.
- **When a test fails:** determine whether it exposes a real product defect or an
  obsolete assertion before changing code. Never delete, disable, skip or weaken
  valid safety tests merely to obtain PASS.
- **Before declaring the checkpoint complete and before publication:** check the
  final diff against the affected tests and fixtures. Follow up on changes added
  during implementation with the same inventory search and focused validation.
  Running complete local suites cannot substitute for this impact check.
- **At handoff:** map each changed contract to its affected existing tests,
  required corrections and focused validation result. Distinguish new PASS,
  reused prior PASS, FAIL/ERROR, SKIP and NOT RUN. Explain why relevant cases
  and suites were left unexecuted and disclose unresolved gaps.
  Never claim a run that did not occur or infer hosted/visual/
  real-Mac qualification from local evidence.

Documentation-only changes retain the lightweight validation rules above.

For Bash changes, include syntax verification:

```bash
find modules scripts -type f -name '*.sh' -print0 | xargs -0 -n1 bash -n
bash -n bootstrap.sh
```

`--help`/`--version` do not run workflows. Do not run Bootstrap without explicit
request; do not run Discovery for read-only analysis because it replaces generated
state. Check also creates logs, requests administrator authentication and may offer
Homebrew installation. Real workflows require authorization for their side effects.

Finish substantial changes with scope/contracts/security review, appropriate
focused validation, `git diff --check`, status and documentation ownership review.
Report validation, limitations and publication state precisely.

## Temporary Artifacts and Automatic Cleanup

These rules are mandatory for every future Macseed Codex task:

- Create a unique task-owned directory under `$TMPDIR` for disposable work;
  prefer temporary locations outside the repository.
- Each Native QA session must start from its own verified baseline, manifest and rollback data. Reuse the documented guard implementation without depending on an earlier session's temporary files.
- Run Native rendering suites through `scripts/desktop_test_runner.py` so a parent owns their disposable output through exit or cancellation. Use a task-owned `MACSEED_UI_ARTIFACTS` directory for renders that need retention. Preserve existing case deadlines.
- Automatically remove task-owned disposable files on completion. Use ordinary
  lifecycle cleanup (`defer` or exit/signal traps) for failures and interruptions;
  preserve necessary unfinished evidence and report anything that remains.
- Do not accumulate generated snapshots, fixtures or test reports under
  `build/Debug`. Retain screenshots only when necessary for user review and prefer
  concise text evidence over large or duplicated collections.
- Preserve the most recent usable Debug app and its required runtime files.
  Never delete unrelated files, development files or uncommitted source changes.
- Establish ownership and purpose before removing artifacts. Never delete unknown
  files solely because of their location or ignored status. Do not use destructive
  Git cleanup commands, including `git clean -fdx` or `git reset --hard`.
- Report generated artifacts, cleanup actions and remaining disk usage at handoff.

Use task lifecycle cleanup, not a daemon, scheduled cleaner or maintenance framework.

## Git process

Follow [Git Workflow](docs/git/GIT-WORKFLOW.md) for branch roles and worktree safety.
Check the directory, branch and HEAD before edits. Use `develop` by default;
`feat/*` worktrees require task authorization. `main` changes require separately
agreed stabilization or release work. If the context differs from the authorized
task, report and wait; never switch branches automatically over local changes.
Preserve unrelated work.

Do not commit/push unless authorized. Never push, merge, tag, rebase, force-push
or modify remote state without explicit request. Before authorized commits review
status and diff/stat, stage explicit target files, and exclude generated state,
logs, exports, `.env` and temporary files. One logical task per commit, with short
English `type: lowercase description`; types: `feat`, `fix`, `refactor`, `docs`,
`style`, `chore`, `release`. No broad rename, formatting or refactor without scope.
