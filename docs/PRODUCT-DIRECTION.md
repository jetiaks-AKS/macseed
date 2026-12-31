# Macseed — Product Direction

<a id="macseed--product-direction-and-delivery-sequence"></a>

- **Decision date:** 2026-10-29
- **Revision:** 2026-11-25 — everyday Shell, SSH and Git recovery and their integration approved as priorities before Stage 3C
- **Status:** Native UI baseline visually accepted; later refinements and release qualification retain their own gates
- **Repository:** `jetiaks-AKS/macseed`
- **Working branch:** `develop`
- **Historical baseline at the 2026-11-02 documentation review:** `fa464c48ef1fd42a4e7c79c7856729d516e4cdf7`
- **Published baseline for GUI realignment:** `ed521e7`; CI #127 successful

**Scope of this document:** Approved product positioning, priorities and deferrals. [Vision](VISION.md) owns enduring product principles; [Roadmap](../ROADMAP.md) owns current stage status and execution order; [TODO](../TODO.md) owns open actions. [Desktop](DESKTOP.md), [Capture / Restore](CAPTURE-RESTORE.md), [Core](core/APPLICATION-INTERFACE.md) and [Configuration](toolkit/CONFIGURATION.md) retain their implementation contracts. This dated decision record does not replace those owners.

> **Interpretation rule:** An approved product direction is not an implemented feature, a passed automated test, a real-Mac qualification, or release readiness. Preserve those distinctions in every document and UI claim.

## 1. Product promise

Macseed is a **Mac setup reconstruction and verification utility**. Users save a
reusable description of supported environment state, rebuild it on a new or
existing Mac, and check what matches. The native Desktop makes these workflows
approachable while the official CLI remains supported.

The approved 1.0 scope combines **applications and tools, supported macOS and
VS Code settings, and reusable Saved Environments** with optional advanced Git,
Workspace, SSH and Shell capabilities. Advanced describes user needs and scope;
it carries the same safety and verification standards as Standard Setup.

**Tagline:** A smarter way to capture, rebuild, and check your Mac setup.

Macseed is not a replacement for Migration Assistant, Time Machine, a filesystem backup, a complete Mac clone or a universal third-party application configuration migrator. Avoid stale caches, logs, sessions, unqualified preferences and broad copying of application data. Do not claim that an entire machine or application health is verified merely because supported requirements matched.

Prioritize state that is difficult to reconstruct by hand, requires recovery across
several tools, or depends on relationships such as a Git checkout using an SSH
profile. Shell, SSH and Git serve everyday Mac recovery within this broader product.
Specialized management of shells, repositories, SSH connections or credentials falls
outside its purpose. Preserve accepted capabilities as the baseline for expansion.

Before each bounded checkpoint, compare the proposed recovery with native
export/import, cloud sync, remote repositories and specialized backups. Give
straight duplication low priority. Even where recovery already exists, combining
separate steps or restoring a lost dependency can justify the work. Weigh gains in
portability, usability and integration alongside
user demand and Core reuse against security, compatibility, implementation effort,
ongoing maintenance and release readiness. Decide what 1.0 needs and what can
wait for user feedback. Deferring an approved priority or advancing to another
major stage requires a product-owner decision. Keep the overall scope maintainable
for a small development team.

Distinguish portable configuration and activation from application data, caches,
credentials, repository contents and accumulated history. Before saving a Bundle,
Capture must explain what can be recovered and which observed forms are unsupported
or could not be assessed. Every selectable requirement needs a working Restore,
Verify and independent Check path. Preview must identify conflicts, unsafe placement
and missing prerequisites. Verification and Check must describe the scope actually
assessed so that a partial match cannot imply complete migration of a domain.

## 2. Three equally important everyday workflows

1. **Capture:** Observe the supported current environment, let the user explicitly select meaningful items and categories, and save a private `.mbt` Saved Environment.
2. **Rebuild (Restore):** On either a clean or an already-used Mac, inspect a selected `.mbt`, narrow its captured requirements, show a fresh non-mutating Preview, obtain confirmation, apply only safely actionable changes and verify the supported result. Matching state must be a no-op. An unsafe or ambiguous reinstall/repair must be declined, not forced.
3. **Check (Environment Status):** Compare a selected Saved Environment with the current Mac read-only. Explain confirmed matches, differences, missing items, unsupported coverage and observation uncertainty. Offer the already implemented **Review in Rebuild** handoff; the user must still inspect, select, preview and confirm. Reusing the *same* Saved Environment at a later date is a first-class workflow.

**Current implementation boundary:** Bundle-backed Status supports the bounded Workspace Topology comparison contract. [Roadmap](../ROADMAP.md#complete-workspace--git-worktree-restoration) records Phase 6 and accepted bounded Core E2E evidence, with same-Bundle native GUI, full SIGTERM recovery and packaged qualification still open. The [implemented handoff](DESKTOP.md#bundle-handoff) passes only the Bundle reference, without selecting differences or starting Prepare/Preview/Execute. Restore owns inspection, selection, Preview and confirmation; the same Bundle preserves its existing session. Status compares the complete saved reference, independently of Restore's local selection.

`.mbt` is a requirements/reference artifact, not an image of installed binaries, an offline installer collection or an archive of arbitrary working files. Restoring an older reference may use available current application versions and may expose macOS incompatibilities; those are coverage/compatibility outcomes, not reasons for destructive cleanup. Normal Bundle configuration is **not encrypted**. Only explicitly selected SSH identity payloads use the separate `age` encryption contract.

## 3. Product capabilities and visibility

| Area | Product decision | Implementation / qualification boundary |
| --- | --- | --- |
| Homebrew Casks | **Primary:** safe automatic fresh install and qualified repair | Use native Homebrew/qualified adapter behavior; no generic force reinstall or user-data removal. |
| Homebrew Formulae | **Primary:** restore selected tools/packages | Reuse existing Core and verification contracts. |
| App Store apps | **Primary:** Assisted Restore | User installs through App Store; Core observes and verifies. Do not revive automatic MASHelper/XPC work. |
| macOS Settings | **Primary:** maximize useful **reliably supported** settings | Extend by evidence, with honest stored-value vs effective-behavior Verification and cross-version compatibility. No undocumented/destructive shortcuts. |
| Saved Environment / Status | **Primary:** reusable reference, explicit comparison and manual reapplication | Preserve the existing Bundle V1 and Core pipeline. No auto cleanup, background drift daemon or separate comparison engine. |
| VS Code Settings / Extensions | **Application Extras → VS Code:** Extensions and Settings only | Independent item/category selection. New application support requires confirmed demand, a separate product decision, qualified Core support and tests; no placeholders or universal adapter framework. |
| Git configuration, repositories, linked worktrees | **For Experienced Users → Git** | Preserve supported topology and SSH clone dependencies. Practical expansion of local Git configuration is planned. |
| SSH configuration / selected SSH identities | **For Experienced Users → SSH → Configuration / SSH Keys** | Independent selection; separately encrypted, opt-in/default-off identities. Configuration restoration, explicit IdentityFile corrections, authenticated per-identity selection and safe custom destinations are implemented; `~/.ssh` remains the default. Stage 16H manual acceptance retains its original scope; joint SSH E2E stays open. |
| Zsh / Shell | **For Experienced Users → Shell** | B4 Custom Commands, B5 Variables & PATH, B6A Shell Settings, B6B.1 Completion declarations and B6B.2 Starship are accepted within their recorded scopes. Existing Bundles retain their recovery contracts, including eligible historical Saved Zsh files. |
| `.code-workspace` descriptors | **For Experienced Users → Workspace, default OFF; scope frozen for 1.0** | Preserve Core, tests, Bundle V1, legacy selected-descriptor Restore, Verification and Status. No feature expansion or dependency auto-selection; only supported names/folder relationships. |
| Workspace Folders (structure only) | **For Experienced Users → Workspace, default OFF; no ordinary promotion** | Preserve the Core domain, explicit folder-only Capture, descriptor dependencies and folder-only Bundle Restore selectors. Both accepted selection screens expose folders. No general file-content migration. |
| Workspace file content transfer | **Deferred possible optional capability**, not required for 1.0 | Only after value, safety, provenance, conflict, permissions, privacy, and transport/storage contract assessment. No general folder migrator/backup. |
| Universal secrets / passwords / Keychain copy | **Out of scope** | Use existing Apple/third-party mechanisms. SSH identity transfer is a bounded separate exception, not a general vault. |
| Universal vendor app installers/config adapters | **Out of scope for 1.0** | Existing Stage 11 adapter decision remains deferred; avoid high-maintenance integration catalogs. |

### Official Free and Pro editions

Alpha / Early Access retains unrestricted functionality. The approved model for
official Macseed 1.0 distribution is freemium. The existing **Standard Setup**
and **For Experienced Users** groups define the edition boundary.

| Workflow | Macseed Free | Macseed Pro |
| --- | --- | --- |
| Discovery and Check | Full supported environment discovery and read-only Check of supported requirements across both groups | Everything in Free |
| Standard Setup | Complete Capture, Rebuild and Check for Applications & Tools, Application Extras and macOS Settings | Everything in Free |
| For Experienced Users | Inspect saved environments and check supported advanced requirements | Also capture and rebuild Shell, SSH Configuration, Secure SSH Keys, Git Configuration, Workspace and Worktrees, and Developer Environment Integration within their supported scope |

Profiles, configuration history, synchronization, advanced comparison and
automation are possible later Pro extensions. Initial commercialization can
proceed without them.

**Commercial policy.** The preferred model is a one-time perpetual Pro license
with no mandatory subscription. Indicative prices are USD 29 at introduction
and USD 39 regularly. Final prices, device limits, upgrade policy and payment
providers remain open. Macseed must work offline after activation. Voluntary
donations remain an additional support channel.

**Source and distribution rights.** The edition policy applies to official
Macseed distributions. The repository remains public. Paid CI infrastructure is not planned at this stage. All rights already granted under its
[MIT license](../LICENSE) continue to apply to published code, including independent
builds, modification and redistribution under its terms. Official Pro distribution
confers no exclusive rights to previously published functionality. Before
implementation, an explicit commercial architecture decision must address any
future proprietary components, repository structure, official distribution
licensing and third-party license obligations.

**Entitlements and saved environments.** Both editions share one Core, one Native
application and the same production recovery implementations. A centralized
capability and entitlement policy must govern edition-dependent operations.
Preserve Bundle compatibility, user-data ownership, privacy, security,
independent verification, safe publication, recovery and cancellation.
Previously saved environments remain accessible for inspection across edition
changes. Define which recovery operations remain available when entitlements
change before introducing restrictions.

<a id="4-native-desktop-presentation-direction--planned-not-implemented"></a>

## 4. Native Desktop presentation direction

The accepted native navigation is **Home**, **Capture**, **Rebuild**
and **Check**. Home, Sidebar and workflow headers share the approved
names/descriptions; the tagline is **A smarter way to capture, rebuild, and check your Mac setup.**
Compact General Settings and standard About are available from native application menus,
with Settings also at the bottom of the sidebar and About in General. Settings now
has General, Tools & Dependencies, and Operation Logs tabs; Tools & Dependencies
reuses Homebrew controls and adds read-only bundled age diagnostics. This Settings
checkpoint is implemented locally; its native visual acceptance remains pending.
A separate Updates tab is approved future functionality: manual check/review and
confirmed installation, configurable background checking, and automatic installation
only with an explicit approved preference and safe lifecycle. Whole-app replacement,
operation deferral and Stage 17 dependencies belong to the
[distribution contract](DISTRIBUTION.md#future-whole-application-updates); no updater
or placeholder tab is implemented. The
[Desktop UI contract](DESKTOP.md#macseed-native-ui--design--interaction-contract)
owns the implemented copy, measurements and interaction rules.

**Native UI Alignment is implemented and visually accepted on 2026-11-02.** The
accepted Minimal Premium foundation, Core V1 protocol, single-operation ownership
and Preview/Verification boundaries remain unchanged.

Capture and Restore Selection use one ordinary accordion:

- **Applications & Tools:** App Store, Homebrew Applications (Casks), Homebrew Packages (Formulae).
- **macOS Settings:** the existing supported domains.
- **Application Extras → VS Code:** Extensions retain item selection; Settings retains category selection.

A separate **For Experienced Users** container exposes sibling Git, SSH, Workspace
and Shell groups. The accepted Unified Developer UI keeps Configuration and SSH Keys
independently selectable under SSH, with explicit default-off identity selection.
Rebuild supports whole-package or authenticated per-identity selection and optional
safe custom destinations. Descriptors/folders remain
explicitly selectable under the frozen compatibility contract, without ordinary
promotion or dependency auto-selection.

**Selection policy — implemented in Capture and Restore:** eligible ordinary
requirements default ON; developer and unknown domains default OFF. Fresh Scan or
Bundle inspection starts disclosures collapsed. Eligible group headers
have scoped tri-state masters, with separate Standard Setup/For Experienced Users Expand/Collapse
controls. Checkbox and disclosure actions are independent. Back/Refresh preserve
explicit choices; selection changes require fresh preparation. Workspace Folders
is directly reachable under Workspace, including folder-only scope. Core owns dependency
validation; empty developer-only drafts do not automatically enable Preview.

The inspected Bundle is Restore's strict scope ceiling. Absent/excluded requirements
and empty groups are hidden; selected limitations remain explainable. Rebuild Preview
retains detailed planned/matching/attention evidence and prerequisites, with automatic
tasks grouped separately from manual App Store installation. It is read-only. Progress
and Result use flat ordered domain lists. Completed Result shows visible planned-and-
verified requirements and actual problems, omitting pre-existing matches; stopped
Result retains reported work and uncertainty without inventing unchecked failures.

**Check remains read-only:** Standard Setup and For Experienced Users group diagnostic
rows with the established category order, icons, summary cards and numeric badges.
It compares the saved reference, including developer/descriptors, retaining matching
requirements, differences, attention and item-level details. SSH Configuration uses
one aggregate `config` requirement, with Core-qualified saved Host detail directly
under its existing collapsed category. Preview uses current selected Host detail,
ordinary matching suppression and only genuinely authorized planned changes. These
details add no Core requirements, categories or result-success claims. Check item
statistics count qualified Hosts in place of their owning aggregate, consistently
across category, SSH parent and summary cards. Preview counts qualified Host outcomes
the same way; execution/Result accounting stays aggregate. Independent future SSH
requirements can use the same hierarchy with their own Core-qualified identities.
Configuration-only Check can qualify local public reference metadata. Authenticated
Check binds selected saved keys to their intended paths in the same operation.
Both leave private-key usability and remote authentication unassessed. Legacy partial coverage stays visible. Empty groups are hidden and
numeric rails preserve actual counts; no matching records are invented.

VS Code and Advanced are presentation groups, never new Core domains. Core GROUPS,
Bundle ceilings, IDs, item/category modes, evidence and native accessibility semantics
remain intact. No new adapter, dependency engine, automatic Apply or extra wizard
follows from visual acceptance. Remaining capability/runtime/packaging qualification
is tracked separately in Roadmap and TODO.

<a id="5-delivery-sequence-and-gates"></a>

## 5. Historical checkpoints and qualification boundaries

The checkpoint IDs below preserve the approved historical slices. [Roadmap's current
execution order](../ROADMAP.md#current-practical-execution-order) owns the remaining
Macseed 1.0 sequence; completed checkpoints are not new implementation or rerun tasks.

### Checkpoint 0 — Documentation first

The approved product direction is recorded in the authoritative repository docs.
Keep [Vision](VISION.md), [Roadmap](../ROADMAP.md), [TODO](../TODO.md), [Desktop](DESKTOP.md)
and the [documentation index](README.md) aligned while preserving historical
completed stages and current implementation/qualification boundaries.

### Checkpoint 1 — Workspace Phase 6: topology-aware Environment Status

**Complete within the validated comparison scope.** Read-only comparison covers
supported Workspace Topology V1 relationships and selected VS Code descriptors,
reusing Core facts and preserving legacy Bundle Status and explicit Status → Restore
handoff. Unsupported coverage remains honest; no target mutation, auto-selection,
automatic Restore or general file transfer is introduced. [Roadmap](../ROADMAP.md#complete-workspace--git-worktree-restoration)
records the accepted evidence and remaining native qualification.

### Checkpoint 2 — Workspace closure and real-world qualification

**Bounded Core E2E accepted:** Capture → Preview → Execute → Global Verification →
Status, including **6/6 Verification and 6/6 Comparison**, selected descriptors,
file preservation, conflicts, repeat/no-op, controlled Stop/re-entry and the SIGTERM
fence. Native same-Bundle Desktop E2E, full reconciliation/recovery and packaged
qualification remain open. This is qualification of existing Workspace capability,
not authorization for content migration or expanded SSH/filter/LFS support.

### Checkpoint 3 — Consolidated test/CI stabilization

The consolidated evidence assessment is accepted at `ed521e7` / [CI #127](https://github.com/jetiaks-AKS/macseed/actions/runs/40914838447): lint, four regression shards, Desktop and validate succeeded. Historical CI #123/#124 assertions were repaired; Capture inventory correspondence replaced the fixed event count in `a1fa2a5`. No active regression debt is established by those historical failures. Additional runs or repairs require current evidence or implementation changes; green CI does not close native/packaged qualification gates or prove future GUI behavior.

### Checkpoint 4 — Product Scope Revision / read-only impact audit

The revised read-only audit and 13-column impact matrix are approved. The accepted inventory, dependencies and compatibility analysis underpin section 4. The former ordinary VS Code descriptor placement and retain-all-defaults recommendation are superseded. Default-policy changes require bounded Desktop model work, with no Core/Bundle format change. Historical Stage 10/11/12 completion labels remain unchanged.

### Checkpoint 5 — Native UI Alignment: implemented and visually accepted

Home/Sidebar/Settings/About, Capture Selection/Confirmation/Result, Restore
Selection/Preview/Progress/completed and stopped Result, and Environment Status
have explicit user visual approval. Final naming is consistent throughout the native
application. The historical slice IDs are retained; no visual work remains in those
slices. The UI and subsequent Homebrew Setup implementation are published through
`ac6c5bd`; visual acceptance, retained local validation and hosted qualification
remain separate. This does not close remaining native lifecycle, capability or
packaged qualification, and adds no Core feature or parallel Restore model.

### Checkpoint 6 — Finish remaining Stage 16 qualification

The 2026-11-04 product decision includes Secure SSH Desktop (16H) in Macseed 1.0.
Stage 16H SSH Identities is now completed with accepted automatic/manual external
Capture → Rebuild → Verification, byte matching, permissions/fingerprints and no-op.
[SSH Environment Completion — Developer Environment Closure](CAPTURE-RESTORE.md#ssh-environment-completion--developer-environment-closure)
implements configuration restoration, optional safe custom destinations, independent
selection and bounded SSH → Git dependencies; joint real-Mac qualification remains open.
Bundled age is required for 1.0 and pinned v1.4.0 is implemented: Desktop Secure Transfer needs
no separate age/Homebrew installation. CLI installation consent is unchanged; age
updates arrive with Macseed releases, without a runtime updater. Core Secure
Migration remains the engine; migration defaults off. Broader release qualification
remains open; signing/notarization and clean-Mac proof belong to
[Stage 17](DISTRIBUTION.md).

Follow [Roadmap's current execution order](../ROADMAP.md#current-practical-execution-order)
for the remaining qualification gates. Stage 3C implements receipt-bound recovery
through fresh Preview and explicit Rebuild. [CI #202](qualification/README.md#stage-3c2-recovery-lifecycle)
closed hosted qualification for Stage 3C. Functional scope is frozen until
Alpha / Early Access. The cross-domain Logging & Diagnostics Audit is accepted.
[CI #216](qualification/README.md#hosted-ci-216) qualified Logging & Diagnostics
A–D and the Core safety and Native recovery corrections. Manual Native,
real-Mac recovery, packaged and independent security gates remain open.

### Checkpoint 7 — Stage 17, Early Access and Macseed 1.0

Produce a correctly bundled, writable-runtime-safe, signed/notarized app; prove clean-Mac Capture/Restore/Status on supported Apple Silicon and qualify Intel independently before claiming support. Conduct a small external Early Access (Roadmap proposes approximately 10–20 technical users), fix validated UX/compatibility problems and release only against documented scope.

### After 1.0 — optional, demand-driven

Possible Saved Environment history/profiles, confirmed-difference preselection for Restore, semantic drift workflows and bounded selected folder-content transfer. These should reuse Core and the existing **Prepare → Preview → Confirm → Execute → Verify** path, not introduce a parallel configuration engine. No background monitoring, extra database or universal migration capability without a demonstrated need.

## 6. Working and release discipline

- **One bounded checkpoint at a time:** read/audit contracts → address the selected scope → focused tests → inspect diffs → record accepted evidence → move to next checkpoint.
- **CI strategy:** follow [risk-based local validation](../CONTRIBUTING.md#risk-based-local-validation): focused cases for incremental changes, reusable unchanged PASS evidence and explicitly justified broader runs for substantive integration/release checkpoints or demonstrated risks. Mandatory CI gates retain their complete configured coverage. CI #127 is a historical baseline, not validation of subsequent changes; preserve changed-behavior tests and do not treat historical failures as active debt without evidence.
- **Documentation truth:** [Roadmap](../ROADMAP.md) records outcomes/stage status, [TODO](../TODO.md) concrete open actions, [Desktop](DESKTOP.md) as-implemented UX and planned changes clearly separated, [Changelog](../CHANGELOG.md) only completed release-visible work. This document records product decisions; Roadmap alone owns the current execution sequence.
- **Git:** work on `develop`; preserve `main`, released history and all local commits. Avoid force-push, destructive reset and unreviewed cross-cutting changes. A documentation-only local commit may be kept unpushed and later published with validated implementation to avoid unnecessary hosted CI cycles.
- **Privacy and safety:** no implicit deletions; Bundle ordinary metadata is private but not encrypted; SSH private identity migration requires explicit consent and its separate encrypted contract. Do not weaken idempotency, failure-state honesty or conflict preservation for UI convenience.

### Mandatory security and privacy qualification

On 2026-12-10 the product owner made security, privacy and protection of user
data non-negotiable release criteria. The owner authorizes substantial
engineering time and additional qualification effort, including delaying a
release until its security criteria are met.

| Level | When required | Acceptance decision |
| --- | --- | --- |
| Functional development | Every substantial functional checkpoint | Review affected trust boundaries, selection, authorization and execution. Exercise positive, negative and adversarial cases. Correct confirmed material defects in the checkpoint and preserve existing safety and verification guarantees. |
| Comprehensive Security and Privacy Audit | Within Final Qualification, after functional completion and Stage 17 distribution implementation, before external Alpha / Early Access | Independently assess the product and its packaged production paths. Functional tests, hosted CI and Native acceptance supply supporting evidence. The audit requires its own findings, verification and disposition. |
| Release Security Qualification | After Early Access and Commercialization and Licensing, before public Macseed 1.0 | Review all changes since the comprehensive audit, including licensing, activation, distribution, updates and packaged Free/Pro variants. Repeat broader qualification wherever a change invalidates prior evidence. |

Public commercial Macseed 1.0 requires independent professional human security
review of the critical components. Seek this review before external Early
Access where practical. The reviewer must examine actual source code, critical
trust boundaries, relevant tests and the packaged application. AI-generated
implementation and AI-only review cannot satisfy this gate. Commissioning paid
services requires separate product-owner approval.

Classify findings by demonstrated impact on users and their data, the attacker's
required access and the reach of the affected production path. Apply these
criteria at both external release gates.

| Severity | Classification | Required disposition |
| --- | --- | --- |
| Critical | A reachable boundary failure permits severe, broad compromise, such as unauthorized execution or disclosure of private identities from ordinary use. | Blocks release until independently verified closed. |
| High | A reachable failure can cause serious unauthorized disclosure, execution, modification or loss, even with narrower exposure or additional prerequisites. | Blocks release until independently verified closed. |
| Medium | A security or privacy failure has bounded impact or requires restrictive conditions. | Document remediation or explicit product-owner risk acceptance, with the rationale and affected scope. |
| Low / Informational | Limited hardening weakness or an observation with no demonstrated adverse impact. | Record the disposition and any follow-up proportionate to the finding. |

For material findings, correct the root cause and independently verify the fix
and its regression coverage, or remove the affected capability and independently
prove that the vulnerable path is unavailable in the candidate. A confirmed
open Critical or High finding blocks both external Early Access and public
release. An unqualified high-risk boundary stays open. A passing result applies
only to the reviewed scope, revision and artifacts. Successful CI, static
analysis or an audit cannot establish the absence of all vulnerabilities.
The [qualification guide](qualification/README.md#security-and-privacy-audit-evidence)
defines audit coverage, methods, evidence and private reporting.

### Shell scope for 1.0

The Shell taxonomy is **Custom Commands**, **Variables & PATH**, **Shell Settings**
and **Shell Integrations**. Show Shell Settings only for actual supported requirements. B6A adds qualified static options, history parameters and interactive keymap selection
through the [typed Shell contract](toolkit/CONFIGURATION.md#shell-settings-b6a).
B6B.1 covers native Zsh Completion declarations with qualified installed functions.
Automatic transfer of user-owned completion files is deferred until external user
feedback justifies implementation. Shell Integrations includes qualified Starship
initialization and prompt configuration, plus [fzf and zoxide initialization](toolkit/CONFIGURATION.md#fzf-and-zoxide-recovery-b6b3).
Variables & PATH owns the supported provider preferences. All three integrations
use the shared startup placement, selection and publication contracts.

Custom Commands contains **Aliases & Functions** and optional **Scripts** in
Capture/Rebuild Selection.
Aliases & Functions and Scripts are independent user-facing Capture domains while
sharing the existing physical Shell Core module. Scripts v5 transfers explicitly
selected Shell/Python files, including supported non-executable files; Add Script
is a native multi-file picker and never scans or backs up a folder. It preserves
bytes/modes, explicit consent and destination protection. Aliases & Scripts v5 has
[real GUI A/B/C acceptance](qualification/SHELL-RECOVERABILITY-2026-11-12.md#real-gui-abc-acceptance--2026-11-15)
within the saved-definition/file scope; partial Shell coverage remains. Technical
diagnostics stay in existing details/logs with concise actionable main-screen
messages. No script editor, launcher or dependency manager is planned for this slice.
[Roadmap](../ROADMAP.md#post-10--future-direction) retains deferred Scan Folder and
separate Automation/LaunchAgents evaluation; neither is current implementation.

Exact transfer of selected Shell configuration files is technically feasible.
Reconsider it only with real user feedback on unmet migration needs. Generic
dotfiles management, arbitrary dynamic startup execution, deep framework or
plugin-manager migration, broad Plugins & Themes and transfer of accumulated
history or application data remain deferred pending separate approval.

Startup files, ZDOTDIR, source paths, dependencies and Homebrew initialization are
provenance/prerequisites within functional items, not permanent extra categories.
Do not retain a Zsh Configuration wrapper or show empty future categories. Historical
whole-file requirements use Shell Settings → Saved Zsh file without changing Core identity.

The approved bounded integration reuses existing native Selection groups and keeps
individual alias rows and checkboxes. Executable files require default-off per-file
Capture and independent Restore consent; parent selection cannot grant it. Preserve
workflow differences: read-only compact Capture Confirmation, minimal Capture Result,
action-focused Preview, flat Rebuild Progress, grouped Shell results and direct diagnostic Check.
The [Desktop contract](DESKTOP.md#check-environment-status) owns exact presentation.
No source-file grouping, search, Show More or new selection mode is approved.
Detecting more aliases does not authorize further layout changes.

Prioritize Discovery correctness within the existing source-aware Core: distinguish
detected definitions from supported/capturable requirements, preserve qualified
portable provenance and definition order, and explain exclusions through existing
coverage diagnostics. Runtime command-type evidence alone proves neither source
provenance nor Capture eligibility.

### SSH Configuration Completion

The [literal Host profile contract](toolkit/CONFIGURATION.md#ssh-configuration)
covers static preferences, applicable global defaults, optional `HostName`,
bounded Include and single-hop ProxyJump. Selected Hosts can also recover
loopback TCP forwarding and bounded connection multiplexing.
Rebuild publishes declarations and qualified private directories.
Check observes configuration and local prerequisites. Opening a future SSH session
can start a listener, expose a local SOCKS proxy or reuse an authenticated master.
Remote listening also depends on server policy. Active connections and socket
contents stay outside Capture and Rebuild. Git transport requires its own
qualification. See the [admitted forms and limits](toolkit/CONFIGURATION.md#forwarding-and-control-sockets).

Unrestricted global policy remains deferred. SSH Keys and Secure Transfer keep
independent consent. The [mixed Native recovery procedure](qualification/SSH-CONFIGURATION-NATIVE-PROCEDURE.md) belongs to Final Qualification before Alpha / Early Access.

### Git Configuration Completion

G1 extends [direct global Git recovery](toolkit/CONFIGURATION.md#git-generated-state)
with everyday settings, individually selected static aliases and a coupled global
ignore file and binding. Repository checkout and transport qualification remain independent.

G2 implements independently selectable personal and work identities for disjoint
literal HOME-relative Git directory scopes. Rebuild preserves direct defaults and
unrelated configuration, and Check verifies each selected relationship with native
Git origin evidence. Linked worktrees match their Git metadata location.
[Qualified profile forms and publication limits](toolkit/CONFIGURATION.md#personal-and-work-git-identity-profiles)

G3 extends this engine to custom profile names and paths, ordinary Git aliases,
global attributes, editors, pagers, comparison tools, public signing references
and ordered credential-helper declarations. Target-local provider qualification
and user-data preservation apply to each selection. The [consolidated Git engineering review](qualification/README.md#consolidated-git-engineering-audit)
records the corrections and qualification. [CI #198, attempt 2](https://github.com/jetiaks-AKS/macseed/actions/runs/48766253649/attempts/2) closed hosted Git qualification.
[Practical Git recovery matrix](toolkit/CONFIGURATION.md#practical-git-recovery-matrix)

Remote repositories supply published history. Macseed reconstructs local settings,
checkout locations, branches, topology and dependencies. Recovery of unpushed
commits, arbitrary working-tree contents, complex hooks, filters, Git LFS and
general repository backup stay outside this expansion pending separate evaluation.

### Developer Environment Integration

Resolve missing relationships across Shell, SSH, Git and Workspace where they
affect recovery of a selected requirement. For SSH-dependent Git recovery, build
on the [existing clone dependencies](toolkit/CONFIGURATION.md#ssh-dependencies-of-planned-clones)
and qualify readiness for the effective endpoint. Preserve explicit selection,
dependency order and the distinction between saved configuration, local identity
evidence and successful remote authentication. Workspace isolates standard installed LFS declarations and qualified Git identity
fragments during clone. Direct SSH readiness uses the selected route, including
qualified live Include data. Delegated jump transport remains outside execution.
Shell dependencies continue to use selected packages and independently verified
local prerequisites. CI #200, attempt 2, closed hosted integration qualification.
Final Qualification owns the real transport and mixed Native gates.

## 7. Next action

Stage 16 functional implementation is complete. [Stage 17](DISTRIBUTION.md#delivery-boundary)
starts with the private writable workspace and checkout-independent bundled
runtime. [Roadmap](../ROADMAP.md#current-practical-execution-order) owns the
sequence through Final Comprehensive Qualification, Alpha / Early Access,
Commercialization and Licensing, Release Security Qualification and Macseed 1.0.

Fast CI / Full CI separation is deferred. Keep mandatory Full CI, its registered
coverage and existing scheduling unchanged. Use focused regression, security and
integration checks during functional work; full application-wide Native Desktop,
packaged clean-Mac, interoperability, interruption and accessibility qualification
follow functional development and distribution implementation. Existing open gates
and future proposals are retained. Implementation completion alone does not
establish release readiness or close any GitHub issue.
