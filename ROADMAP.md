# Roadmap

Strategic outcomes and stage status. [Product Direction](docs/PRODUCT-DIRECTION.md)
records the approved product decisions; this Roadmap owns their current execution
order. [Desktop](docs/DESKTOP.md) owns interaction
contracts, [TODO](TODO.md) owns concrete unfinished actions, and
[Changelog](CHANGELOG.md) owns completed release-visible history.

## Current project status

- **Completed:** Core/CLI 3.4.0 and Stages 1–15, supported native Capture/Rebuild/Check
  flows, accepted Native UI Alignment, Stage 16J diagnostics and Stage 16H SSH
  identity migration. These are bounded milestones, not a finished Desktop release.
- **Implemented — Qualification Open:** development-runtime execution, completion
  and integration, native Workspace E2E, Homebrew Setup Installer handoff and the
  remaining supported-domain, lifecycle, security and accessibility gates.
- **SSH v3–v5 functional development is hosted-qualified.** CI #195 passed all nine jobs at `90db4ed`. Shell functional development and hosted qualification closed with B6B.3. B4 Custom Commands passed real-Mac
  GUI acceptance on 2026-11-18. B5 Variables & PATH passed its
  [controlled real-Mac mixed Capture, Restore and Check](docs/qualification/SHELL-VARIABLES-PATH-2026-11-20.md#controlled-real-mac-acceptance).
  [Provider qualification](docs/toolkit/CONFIGURATION.md#variables--path-recovery-b5c),
  packaged clean-Mac and full-product E2E remain open.
  B6A Shell Settings passed [controlled functional and visual acceptance](docs/qualification/SHELL-SETTINGS-B6A-2026-11-25.md).
  Two real Native Restore cycles verified all five selected settings.
  **B6B.1 is functionally accepted.** The [November 30 mixed Native run](docs/qualification/SHELL-COMPLETION-B6B1-2026-11-30.md)
  restored initialization and style declarations with the user function already
  installed. The [Homebrew contract](docs/toolkit/CONFIGURATION.md#homebrew-installation-and-shellenv-qualification)
  qualifies the installed environment and completion directory across compatible
  upgrades. Automatic completion-file transfer is deferred pending external user
  feedback. Hosted CI #187 passed all nine jobs on attempt 3 at `33e867e`.
  **B6B.2 Starship is functionally accepted.** The [December 4 mixed Native run](docs/qualification/SHELL-STARSHIP-B6B2-2026-12-04.md)
  verified both Starship requirements and completed guarded cleanup. Hosted [CI #190](https://github.com/jetiaks-AKS/macseed/actions/runs/47420609546) passed on attempt 1 at `3f326ac`.
- **Aliases & Scripts v5 — Implemented / Real GUI E2E Accepted (2026-11-15):** independent Add Script
  selection and alias-linked discovery, executable/non-executable Shell/Python
  transfer in Bundle V1, bounded resources, quarantine preservation, protected parent creation and file-level
  Check. Aliases & Functions and Scripts count as separate Capture functional
  domains without splitting Shell Core. The accepted A/B/C workflow captured,
  deliberately removed and restored two aliases and two scripts, ending with
  four Match and a no-op Preview. Independent integrity and final fixture-cleanup
  checks passed. [Evidence and limits](docs/qualification/SHELL-RECOVERABILITY-2026-11-12.md#real-gui-abc-acceptance--2026-11-15)
  retain partial Shell coverage; hosted/release qualification remains separate.
- **Retained qualification evidence:** [Full CI #163](https://github.com/jetiaks-AKS/macseed/actions/runs/42974858672)
  passed at `7709d56`, including the 52 admitted Python methods. The SSH presentation
  checkpoint at `7cf6c402` has its own [CI #164](https://github.com/jetiaks-AKS/macseed/actions/runs/43005030411);
  its initial in-progress state is not hosted qualification. Historical isolated SSH
  evidence, Git-over-SSH sandbox/readiness limits, native Workspace and other open
  gates remain recorded below and in TODO.
- **Typed Shell Functions — Implemented, release qualification open:** B1 strict state/selection and
  [B2A read-only Functions observation](docs/toolkit/CONFIGURATION.md#read-only-functions-observation-b2a)
  reuse the bundled parser and existing source guards. [B2B](docs/toolkit/CONFIGURATION.md#functions-capture--bundle-b2b)
  adds explicit Functions Capture and typed Bundle inspection.
  [B3](docs/toolkit/CONFIGURATION.md#functions-restore-verify--check-b3) adds bounded
  exact-definition Restore/Verify/Check with target freshness, conflict refusal and
  no-op repeat. [B4](docs/toolkit/CONFIGURATION.md#unified-aliases--functions-b4) unifies
  mixed Alias/Function transfer and Native selection, with independent v5 Scripts consent.
  Independent declaration admission and a bounded portable Restore destination are
  implemented; qualified equivalent Function occurrences share one item. Real-source
  14-item Capture → disposable-target Restore/Verify/Check and no-op are locally qualified.
  The [real-Mac GUI acceptance](docs/qualification/SHELL-UNIFIED-B4-2026-11-17.md#real-mac-gui-acceptance-2026-11-18)
  restored three Aliases, three Functions and two Scripts after controlled removal.
  All eight verified and matched, the restored commands ran, and repeat Rebuild was a no-op.
  Dynamic startup, broader prerequisites, other platforms and packaged-release qualification remain open.

Follow the [Current Execution Order](#current-practical-execution-order); a listed
priority is not authorization to start another checkpoint. Implementation, local
validation, manual/visual acceptance, hosted CI and release qualification remain
separate evidence levels.

## Completed milestones — chronological history

### Foundation and stable CLI milestones

| Stage | Status | Outcome |
|---|---|---|
| 1 — Core | Completed | Modular utilities, logging, preflight and Configuration Engine |
| 2 — Discovery Engine | Completed | Observation of supported environment state with safe publication |
| 3 — Generated Configuration | Completed | Private derived state connecting observation to restoration |
| 4 — Bootstrap Engine | Completed | Idempotent restoration with local Check → Apply → Verify |
| 5 — Blueprint Engine | Completed | Category/item selection, validation and safe interactive saving |
| 6 — Reliability & Release Hardening | Completed | Input, publication, observation and lifecycle contracts hardened |
| 7 — Release 3.0.0 | Completed | Stable Discovery → Generated Configuration → Blueprint → Bootstrap |
| 8 — Dry-run / Preview and Release 3.1.0 | Completed | Read-only Preview and guided Workflow |
| 9 — macOS Coverage Expansion | Completed; release 3.2.0 | Supported Finder, Dock, Window Management, Keyboard, Trackpad and Screenshots settings |
| 10 — Shell & Developer Environment | Completed; release 3.2.0 | Restricted standalone Zsh, direct global Git settings and SSH Host profiles |
| 11 — Application Configuration Modules | Completed assessment; adapters deferred | No additional adapters justified by the assessed portability, privacy and value |
| 12 — Secure Migration Engine | Completed v1; release 3.3.0 | Explicit encrypted SSH identity transfer and one-Bundle Capture / Restore |
| 13 — Reporting & Global Verification | Completed | Selected conformity and coverage gaps, separate from operation outcomes |
| 14 — Environment Comparison | Completed | Explicit read-only comparison; extras require completeness evidence, never authorize removal |
| 15 — Core Application Interface | Completed | Protocol V1 over production Core: capabilities, inspect, Prepare/Execute, progress and Verification |

Stage 11's assessment deferred new adapters; existing VS Code support remains.
Additional tool managers and generic PATH/binary restoration are outside the
completed scope. Historical Core/CLI releases and tags retain their meaning;
current Core/CLI is 3.4.0. The [Core reference](docs/core/APPLICATION-INTERFACE.md)
owns the implemented application contract.

### Desktop acceptance history

The records below preserve the development sequence and their original scope.
Commit references and past green CI establish historical baselines, not validation
of current HEAD or completion of outstanding native and packaged gates.

#### Homebrew and Restore resilience

The historical Homebrew baseline is `778b816`, with subsequent real-Mac
qualification (2026-10-17). Assisted App Store Restore is completed and integrated
into `develop`; later product gates remain open.

**D1–D4/R5 is accepted within its implementation and automated integration scope**
at [03198a2](https://github.com/jetiaks-AKS/macseed/commit/03198a2010d554c5f87f73c3260ef2f34af0fc89),
with successful [CI #96](https://github.com/jetiaks-AKS/macseed/actions/runs/40069974279).
Its general Restore resilience audit is closed. Native lifecycle, universal progress
qualification and recovery remain open under the [Core process contract](docs/core/APPLICATION-INTERFACE.md#external-process-waiting-and-git-clone-r5).
CI tuning is maintenance; [Contributing](CONTRIBUTING.md#focused-feedback-and-ci)
owns canonical test execution and timing evidence.

#### Desktop CI validation

**COMPLETE — [CI #108](https://github.com/jetiaks-AKS/macseed/actions/runs/40287367098),
published commit `411cd712`.** The hosted Debug build, all eight Desktop suites,
both Restore subsets and native assertions passed with lint, all four Core shards
and `validate`. This closes hosted Desktop validation, not distribution or remaining
Stage 16 qualification. CI #109 subsequently confirmed Desktop after lint running
alongside Core with the same mandatory gate. [Contributing](CONTRIBUTING.md#focused-feedback-and-ci)
owns the run links, Desktop duration and measured serial/parallel comparison.

#### Workspace implementation and bounded Core acceptance

Phase 1 contracts are reviewed and published. Phase 2 implements
bounded Discovery, explicit Capture selection and Bundle inspection; the Capture
role-overlap fix is published and its real-Mac Capture gate accepted. Phase 3
Restore Preview is published and includes an accepted matching real-Mac Preview.
Phase 4 Core Execute/Global Verification and Desktop integration are published in
`12beaa6`; Phase 5 selected descriptor Capture/Restore and relationship verification
are published in `7ac0408`. Disposable fixtures cover these implementations.
**Phase 6 — topology-aware Environment Status is complete within its validated
comparison scope.** Focused Core/Desktop validation passed; the user confirmed
four Git repositories and six Workspace Folders as Already Matches on a real Mac
after rebuilding the current Desktop. It compares supported topology and
selected descriptor relationships without target mutation or configuration publication,
preserving legacy Comparison and the Bundle-only Restore handoff.

**Bounded Workspace Core E2E accepted — 2026-10-30, `ed521e7`.** The recorded real-Mac
acceptance and disposable fixtures cover the following on Apple Silicon/macOS 27.2
with the development runtime. The comprehensive audit did not locate the raw report;
this preserves the owner-recorded acceptance without claiming a new run or artifact path:

- Core Capture → Preview → Execute, **6/6 Global Verification** and **6/6 Core
  Environment Comparison** against the same saved Bundle: base, linked and nested
  repositories, two folders and one selected `.code-workspace` descriptor.
  Independent Git/filesystem checks confirm topology and descriptor relationships.
- Tracked/staged/untracked/ignored preservation, conflict safeguards and repeat/no-op.
  Protection passes in conflict cases do not imply successful restoration.
- Controlled Graceful Stop and safe fresh Preview/Execute re-entry, followed by
  repeat/no-op. The **SIGTERM fail-closed interruption fence** is accepted separately:
  retained uncertainty blocks retry before new publication; it does not establish
  completed reconciliation or recovery.

#### Product direction, Native UI Alignment and later CI baselines

Documentation Checkpoint 0 records the [approved product direction](docs/PRODUCT-DIRECTION.md#5-delivery-sequence-and-gates);
the current execution order below supersedes historical next-action notes.
[CI #127](https://github.com/jetiaks-AKS/macseed/actions/runs/40914838447) passed at
`ed521e7`: lint, all four Core regression shards, Desktop and `validate`.
Earlier CI #123/#124 assertion failures are not active blockers at this baseline.
The consolidated CI evidence assessment and revised Product Scope audit are accepted;
CI #127 remains historical evidence, not validation of later changes.
Native UI Alignment is implemented and explicitly visually accepted on 2026-11-02.
It and the subsequent Homebrew Setup implementation are published on `develop`
through `ac6c5bd`. At that baseline, [CI #135](https://github.com/jetiaks-AKS/macseed/actions/runs/41678025367)
passed lint and all four regression shards, but Desktop compilation failed before
tests ran. Subsequent compilation/assertion repairs passed
[CI #137](https://github.com/jetiaks-AKS/macseed/actions/runs/41773961712) at `716dbfed`.
These are historical baselines, not current-HEAD validation. Visual acceptance,
local tests, hosted CI and release qualification remain distinct.

The approved [hierarchy/defaults](docs/PRODUCT-DIRECTION.md#4-native-desktop-presentation-direction--planned-not-implemented)
and [Desktop UI](docs/DESKTOP.md#macseed-native-ui--design--interaction-contract)
remain closed visual milestones. Their acceptance does not close later refinement
or capability qualification. Functional Restore Result/Visual Unification is
implemented and manually accepted; controlled real-Mac Early Cancelled/Partial
Stopped checks retain their accepted scope.
The accepted alignment covers Home/workflow naming, native Sidebar/Settings/About,
Capture's accordion and publication Result, Restore Selection/Preview and flat
outcome-specific Progress/Result, and static Status diagnostic sections with
adaptive count columns.

Stage 16J is complete. It preserves two independent
levels: Core/CLI technical logs and private Desktop operation records. Reports are
privacy-safe projections of Desktop evidence, not complete Core logs or recovery
journals. Local validation and manually accepted Operation Logs UX are documented
in [Desktop](docs/DESKTOP.md#local-logs-and-diagnostic-report); report-panel manual
checks and signed/clean-Mac qualification remain separate.

#### Stage 16H SSH Identities — accepted 2026-11-05

Automatic and manual external SSH Capture → Rebuild → Verification are accepted,
including byte matching, permissions/fingerprints and repeated Preview/no-op.
At this accepted milestone, migration was opt-in/default-off, encrypted in
`secure.age`, used bundled age and restored all identities to `~/.ssh`.
Subsequent configuration/destination integration is tracked under
[SSH Environment Completion](#ssh-environment-completion--developer-environment-closure);
it does not expand this historical acceptance. Stage 17 remains separate.

## Stage 16 — Native Macseed Desktop

**In Development.** Slice IDs 16A–16K are historical identifiers, not execution
order. Completed slices retain their supported scope; the entire stage remains open.

Statuses are **Completed**, **Implemented — Qualification Open**, **In Development**,
**Next**, and **Planned / Deferred**. Implementation completion does not imply all
manual, security, accessibility, runtime or release gates have passed.

| Slice | Status | Outcome / remaining boundary |
|---|---|---|
| 16A — Product / UX contract | Completed | Defined native Protocol V1 client contract; Core remains authoritative |
| 16B — Native shell and design | Completed | Approved Minimal Premium, navigation, shared components and Debug fixtures |
| 16C — Runtime and capabilities | Implemented — Qualification Open | Owned Core processes and validated development transport; hardening remains. Checkout-independent packaged writable runtime is planned under Stage 17 |
| 16D — Environment Status | Completed | Read-only comparison; Saved Environment reference and Restore handoff accepted |
| 16E — Capture | Completed | Supported inventory/selection, preparation and publication; secure identities completed under 16H |
| 16F — Restore preparation | Completed | Supported inspection, selection, prerequisites and fresh Preview |
| 16G — Restore execution | Implemented — Qualification Open | Core Rebuild/Verification and Assisted App Store Restore; continuing Cask and interruption/re-entry qualification |
| 16H — Secure SSH Identities | Completed | Accepted 2026-11-05; [identity migration evidence and fixed destinations](#stage-16h-ssh-identities--accepted-2026-11-05) |
| 16I — Verification and completion | Implemented — Qualification Open | Manually accepted final category/item Result, disjoint confirmed cards and Process/Verification separation; completion edge cases remain |
| 16J — Logging & Diagnostics | Completed | Typed persistent logs, history, Important/All and immutable Diagnostic Report preview/copy/save; report-panel manual checks and packaged qualification stay separate |
| 16K — Desktop integration hardening | In Development | Bundle-backed Status completed; runtime, transport, security, accessibility and packaged-state hardening remain |

### Cross-cutting Desktop milestones and remaining gates

These retain their established names without adding stage numbers.

| Milestone | Status | Qualification boundary |
|---|---|---|
| Native UI Alignment / Visual Unification | Completed | Visually accepted 2026-11-02; [historical scope and subsequent baselines](#product-direction-native-ui-alignment-and-later-ci-baselines) |
| Restore Cancellation Safety | Implemented — Qualification Open | Operation-wide checkpoint Graceful Stop and separate Force Stop, automated tests and controlled real-Mac checks; real interruption and broader installer quiescence remain open |
| Homebrew Setup | Implemented — Qualification Open | Real standard Installer handoff and installation qualification remain open separately from Cask Restore |
| Settings Tools & Dependencies | Implemented — Qualification Open | Existing Homebrew controls moved out of General; read-only diagnostics reuse the bundled age validator; General and Operation Logs retain behavior. Native visual acceptance is pending |
| Unified UI Scenario Catalog | Planned / Deferred | Existing Debug fixtures retained; optional Lite tooling after functional priorities |

[Desktop qualification](docs/DESKTOP.md#recent-restore-qualification-and-performance)
owns representative real-Mac results and their limits; [Configuration](docs/toolkit/CONFIGURATION.md)
owns domain capabilities. Remaining qualification does not reopen accepted UI
implementations or the closed general D1–D4/R5 Restore audit.

<a id="current-practical-execution-order"></a>

## Current Execution Order

The [Shell contract](docs/toolkit/CONFIGURATION.md#shell--zsh-configuration)
defines the implemented recovery behavior. Retain its [qualification tasks](TODO.md#shell-qualification)
alongside the following sequence. Remaining functional checkpoints use focused qualification and hosted CI.

1. **Shell functional completion.** Full mixed Native recovery and guarded cleanup passed.
   [B6B.3 hosted CI #192](docs/qualification/SHELL-INTEGRATIONS-B6B3-NATIVE-PROCEDURE.md) passed on attempt 5 at `282c542`. Packaged clean-Mac qualification belongs to Stage 17.
2. **SSH Configuration Completion.** Selected literal Hosts support inherited
   preferences, bounded Include graphs, single-hop ProxyJump and
   [declarative forwarding and multiplexing](docs/toolkit/CONFIGURATION.md#forwarding-and-control-sockets).
   The consolidated audit is complete. The operator accepted Native Capture and
   read-only Check. Hosted CI #195 passed. Mixed Native recovery remains a Final Qualification gate.
3. **Git Configuration Completion.** G1 implements selected everyday settings,
   static aliases and portable global ignore rules. G2 implements locally qualified
   personal/work identities with bounded conditional fragments. G3 extends profiles,
   global rules, aliases and local tool relationships. The consolidated engineering
   review and corrections are recorded in the [qualification evidence](docs/qualification/README.md#consolidated-git-engineering-audit). Git Configuration Completion and bundled age v1.4.0 passed all nine hosted jobs in [CI #198, attempt 2](https://github.com/jetiaks-AKS/macseed/actions/runs/48766253649/attempts/2) at `b0850d7`.
   [Git completion scope](docs/PRODUCT-DIRECTION.md#git-configuration-completion)
4. **Developer Environment Integration.** Core binds direct SSH clone readiness to the effective endpoint.
   Workspace admits qualified identity fragments and isolates installed LFS filters.
   [Hosted CI #200, attempt 2](https://github.com/jetiaks-AKS/macseed/actions/runs/48848774586/attempts/2) passed all nine jobs at `1a359ec`, closing Developer Environment Integration hosted qualification.
   [Transport boundaries](docs/toolkit/CONFIGURATION.md#ssh-dependencies-of-planned-clones)
   and the real transport and Native E2E gates remain explicit.
5. **Stage 3C Recovery.** Stage 3C.1 implements ordinary-Cask workspace and DMG
   resource reconciliation under the [Core contract](docs/core/APPLICATION-INTERFACE.md#stage-3c-reconciliation-boundary).
   Stage 3C.2 implements receipt-bound fresh Preview/Rebuild and predecessor disposition.
   [CI #202, attempt 1](docs/qualification/README.md#stage-3c2-recovery-lifecycle)
   passed all nine jobs at `c7191ca`, closing Stage 3C hosted qualification.
   Functional scope is frozen until Alpha / Early Access. Track
   [Corrective A Core safety fixes](docs/qualification/README.md#corrective-a-core-safety)
   and [Corrective B Native and Recovery](docs/qualification/README.md#corrective-b-native-and-recovery)
   separately from that run. Hosted qualification of both corrections remains
   open. The December 16 Logging & Diagnostics Audit is accepted.
   [Logging & Diagnostics Corrective A](docs/qualification/README.md#logging-and-diagnostics-corrective-a)
   covers local evidence and causal facts.
   [Logging & Diagnostics Corrective B](docs/qualification/README.md#logging-and-diagnostics-corrective-b)
   covers completion integrity and support locally.
   [Corrective C](docs/qualification/README.md#logging-and-diagnostics-corrective-c)
   addresses the six blocking integrated review findings locally.
   [Corrective D](docs/qualification/README.md#logging-and-diagnostics-corrective-d)
   covers the remaining six findings in focused local checks. Publication, hosted and
   manual acceptance, real-Mac interruption, recovery and independent security
   qualification remain open.
6. **Remaining Stage 16 functional completion.** Close outstanding implementation
   gaps in existing supported capabilities, including remaining 16I/16K work, without
   reopening accepted UI, Assisted Restore or completed D1–D4/R5 behavior. Preserve
   Homebrew Setup, Workspace, SSH, security, lifecycle and accessibility qualification
   requirements separately from implementation status.
7. **[Stage 17 — autonomous distribution](#stage-17--distribution--clean-mac-e2e).**
   Implement checkout-independent bundled Core/Python/runtime, a managed writable
   workspace, signing, notarization and DMG delivery. Packaging implementation does
   not itself establish clean-Mac or release qualification.
8. **Final comprehensive qualification.** Complete full application-wide Native
   Desktop Capture → Rebuild → Verify → Check → no-op in an isolated macOS account,
   packaged clean-Mac E2E, supported-platform/interoperability matrices, real
   Restore/Check, security, interruption/recovery and accessibility release gates.
   Complete the mandatory product-wide [Comprehensive Security and Privacy Audit](docs/PRODUCT-DIRECTION.md#mandatory-security-and-privacy-qualification)
   on the packaged candidate and close its release blockers before external testing.
   Final Qualification also includes the deferred [mixed Native SSH recovery](docs/qualification/SSH-CONFIGURATION-NATIVE-PROCEDURE.md), Native Workspace E2E, isolated Git-over-SSH,
   Homebrew Setup Installer qualification and all retained supported-domain gates.
   Establish native HOME/Core/journal/preferences isolation and backup protection
   before those workflows. Separate standalone native integration and controlled
   real-GUI gates under [Issue #1](https://github.com/jetiaks-AKS/macseed/issues/1)
   remain open despite the Python admission PASS; no issue is automatically closed.
9. **[Alpha / Early Access](#early-access--alpha).** Validate with external
   technical users with unrestricted functionality and refine recovery and usability from their feedback.
10. **[Commercialization and Licensing](#commercialization-and-licensing).**
    Qualify the official Free and Pro distribution before public release.
11. **[Macseed 1.0](#macseed-10).** Complete release preparation after mandatory
    gates are satisfied, feedback is addressed and supported limits are documented.
    After Early Access and Commercialization and Licensing, complete Release
    Security Qualification for the public 1.0 candidate and its packaged editions.

Apply the [product scope criteria](docs/PRODUCT-DIRECTION.md#1-product-promise)
at each bounded checkpoint. Obtain the product owner's decision before deferring
an approved priority or moving to another major stage.

**Fast CI / Full CI separation is deferred.** Preserve the existing mandatory Full
CI, every registered test and current optimization/scheduling. Functional checkpoints
use focused regression, security and integration checks; they do not trigger full
application-wide E2E. Hosted, visual, real-Mac and release qualification are distinct.
Historical milestones and all later proposals below retain their recorded scope.

## SSH Environment Completion — Developer Environment Closure

**Implemented; joint qualification open.** `5afa889`
publishes independent SSH Configuration, explicit IdentityFile corrections, optional
identity destinations and the unified selection UI. SSH-dependent topology clones
have bounded local dependency qualification in `093be20`, reusing the existing
import → configuration → clone order. Unified Developer UI (`fd68284`) is visually
accepted. Secure Check compares authenticated
saved files and proves configured-reference correspondence without claiming key
usability or remote authentication. Check keeps one aggregate `config` result.
[Real-Mac isolated Core qualification at `821ba853`](docs/qualification/SSH-E2E-2026-11-10.md)
passed Capture through Check and repeated no-op for default and saved custom paths,
plus selected-key import and essential security cases. The approved IdentityFile
correction repeat defect is [locally fixed and requalified](docs/qualification/SSH-E2E-2026-11-10.md#14-approved-correction-no-op-follow-up)
against baseline `821ba853`; the original failure record is retained.

**Retained SSH gate (final qualification phase):** successful isolated Core Git-over-SSH qualification, including
import → configuration → clone ordering, Verification and repeat/no-op. The
[bounded follow-up](docs/qualification/SSH-E2E-2026-11-10.md#15-remaining-core-git-over-ssh-qualification)
confirmed native `sshd` nested-sandbox denial and an Internet prerequisite applied
to local clones; no readiness bypass was introduced. The
[Capture privacy audit and correction](docs/qualification/SSH-E2E-2026-11-10.md#16-capture-unselected-inventory-privacy-review)
are locally verified: new Bundles omit inventories for entirely unselected application
categories while preserving partial-selection comparison baselines and V1 readers.
Disclosure of retained partial-selection inventories remains a product decision.
Native Desktop SSH E2E, including Secure Check presentation and Change Location
cancellation, is deferred to the existing full application-wide Native Desktop E2E
in [final comprehensive qualification](#current-practical-execution-order), after functional development
and using an isolated macOS test account. Configured CI PASS remains distinct from
these native and release gates.
[Capture / Restore](docs/CAPTURE-RESTORE.md#ssh-environment-completion--developer-environment-closure)
owns the contract; [TODO](TODO.md#ssh-environment-completion--developer-environment-closure)
owns unfinished actions. Stage 17 and the other remaining gates are unchanged.

## Complete Workspace & Git Worktree Restoration

**Implemented — Qualification Open.** [Completed phases and bounded Core E2E evidence](#workspace-implementation-and-bounded-core-acceptance)
remain accepted; the following gates qualify that existing capability.

**Still open:** native Desktop E2E with this selected Bundle (**NOT RUN** because
safe native HOME/journal isolation was not established), full SIGTERM
reconciliation/recovery, and [packaged/clean-Mac qualification](#stage-17--distribution--clean-mac-e2e).
Prior native Status/handoff acceptance remains valid within its independent scope;
it does not replace the missing same-Bundle GUI gate. Workspace and Stage 16/17
are not complete. CI #127 supplies successful hosted validation, not these real gates.
[Configuration](docs/toolkit/CONFIGURATION.md#linked-git-worktree-capability-limits)
owns the contracts and compatibility limits. Independent-clone fallback is forbidden.

- Discover repositories and linked worktrees, identify common Git directories
  and capture their topology and checkout relationships.
- Restore base repositories and linked worktrees in a safe dependency order;
  validate remotes, branches and paths, including occupied branches and conflicting
  worktree destinations.
- Preserve existing tracked, staged, untracked and ignored files. Cover Workspace
  folder structure and VS Code workspace relationships through Selection, Preview,
  explicit conflict handling and Global Verification.
- Establish idempotency, fresh-inspection retry and representative real-world
  gates, including repeat/no-op convergence.

The [clone contract](docs/toolkit/CONFIGURATION.md#ssh-dependencies-of-planned-clones)
defines which recovered SSH settings participate in transport. Executable filters,
LFS object hydration and LFS migration remain outside recovery.

Any transfer of unique Workspace data requires a separate bounded secure migration
contract; preserving existing files does not implement that transfer. Current
Folders restores structure only; unrestricted project-content copying and general
backup remain outside scope.

## Stage 17 — Distribution & Clean-Mac E2E

**Planned.** Deliver a private writable Core workspace while signed resources stay
read-only; implement and qualify checkout-independent bundled Core/Python and
secure tools required by the selected release scope. Sign the app and nested
runtime with Developer ID / Hardened Runtime, notarize/staple, produce a DMG and
validate downloaded-app Gatekeeper behavior. Prove Capture → Restore → Verify on
clean Apple Silicon and read-only Status against the same Saved Environment;
qualify Intel separately before claiming support. Validate
operation logs, interruption evidence and exact report preview/export/privacy in
the packaged application. [Distribution](docs/DISTRIBUTION.md) owns these gates.

## Early Access / Alpha

**Entry requires comprehensive Final Qualification**, including Native recovery,
the product-wide security and privacy audit, and a documented private reporting
channel and vulnerability response procedure. Approximately 10–20 technical external users exercise real
Capture/Restore/Status workflows and voluntarily share privacy-safe reports/issues.
Resolve observed compatibility and UX failures before public launch; local
fixtures and development builds do not replace this product validation.

## Commercialization and Licensing

**Planned before public 1.0.** Finalize the [Free and Pro edition boundaries](docs/PRODUCT-DIRECTION.md#official-free-and-pro-editions)
and approve the licensing architecture. Coordinate official distribution with Stage 17 packaging
and use unrestricted Alpha / Early Access feedback for commercial release
qualification. Cover offline activation options and required operation after
activation without network access, payment processing,
license management and recovery across entitlement changes.

## Macseed 1.0

**Planned.** The first complete native Desktop release builds on the mature CLI
Core. Close mandatory Restore capability, reliability/security and distribution
gaps, document supported scope and remaining limitations, and complete Early
Access feedback qualification. Apply the [release security criteria](docs/PRODUCT-DIRECTION.md#mandatory-security-and-privacy-qualification)
to changes since the comprehensive audit and to the final Free and Pro artifacts.
No release date or current CI/release success is
implied by completed Stage 16J.

<a id="environment-manager--post-10--future-direction"></a>

## Post-1.0 / Future Direction

Workspace file-content transfer, additional application adapters, Environment
Manager capabilities and automatic updates are not prerequisites for Macseed 1.0.
General backup and unrestricted file migration remain outside product scope.

### Scripts improvements (post-1.0)

**Deferred; not implemented.** Evaluate Scan Folder with bounded recursive candidate
discovery, preview and explicit individual selection. Deduplicate with automatic
alias-linked and manually added files. Selecting a folder must never automatically
include its contents or turn it into a Workspace/file-backup payload. Persistent
scan locations or profiles are optional only if later use justifies them.

### Automation / LaunchAgents (future evaluation)

**Separate future module; not a commitment for v1.0.** Evaluate Capture/Restore of
selected user jobs from `~/Library/LaunchAgents`: preserve and validate plists,
resolve supported HOME-relative paths and identify dependencies on captured
Scripts. Enabling/activating restored jobs requires explicit user authorization;
restoration must not run them automatically. Initial scope excludes system
LaunchDaemons. Evaluate cron and other automation mechanisms separately later.
These proposals remain outside the [current execution order](#current-practical-execution-order).

**Possible, demand-driven Environment Manager capabilities:** independent Profiles,
Saved Environment History, Semantic Comparison, Drift Detection and explicit
Selective Apply followed by Verification. These are not requirements for 1.0.
Build on Saved Environments and the existing Core; no parallel configuration,
Restore or Verification engine, database or versioning subsystem without a proven
need. No background monitoring is planned. Allow multiple Saved Environment
references rather than one permanent Bundle. Current Bundle-backed Status/handoff
does not implement these capabilities.
Future Apply must follow Prepare → Preview → Confirm → Execute → Verify;
comparison remains read-only and absence never authorizes deletion.

Investigate bounded Workspace/local unique-data transfer only through a separate
value, provenance and safety contract; current Folders reconstructs structure only.
Direct/vendor restoration, additional secure migration and application adapters
require independent value/security/maintenance assessment. No plugin framework is
planned. Full cloning, general backup, arbitrary user-data migration, automatic
removal and unconditional whole-Mac rollback remain outside scope. Remaining
macOS 27 visual/cross-version qualification is tracked in TODO, not the next
functional checkpoint.

### Future whole-application updates

**Approved future direction; not implemented.** After Stage 17 signing/distribution,
qualify a separate Settings Updates tab with manual and explicitly configured
automatic modes. Signed, verified atomic replacement updates all bundled components
together and defers during owned operations. Framework selection remains separate;
[Distribution](docs/DISTRIBUTION.md#future-whole-application-updates) owns the contract.
This does not start implementation or change the current checkpoint order.
