# Qualification evidence

Store significant, reusable, sanitized E2E and integration qualification reports here.
Use dated file names (`TOPIC-YYYY-MM-DD.md`) and distinguish actual PASS, FAIL,
BLOCKED and NOT RUN evidence. Record isolation, tested revision, boundaries and
remaining gates; do not commit credentials, personal inventories, raw logs or
routine test output. Add focused follow-ups to an existing report when appropriate.

[ROADMAP](../../ROADMAP.md) owns current status and execution order;
[TODO](../../TODO.md) owns unfinished work. Link to evidence instead of repeating
test logs in either document. Preserve historical observations and repair links
when reports are moved.

Configured [Full CI #161](https://github.com/jetiaks-AKS/macseed/actions/runs/42836491162)
completed successfully at `a289442ffe032c8e5477d2c7cdb84aaf6d7c1f5a` across two attempts.
Attempt 1 passed lint, Desktop and regression shards 1 and 4; shards 2 and 3 were
cancelled. Attempt 2 reran shards 2 and 3 and the aggregate validation, retaining
the other successful jobs. This qualifies the configured inventory, not the
standalone coverage and release gates tracked in [TODO](../../TODO.md#cancellation-recovery-and-runtime-reliability).
[Secure Restore case partitioning](FULL-CI-PHASE1-2026-11-10.md#core-scheduling-and-timing)
replaced the single suite budget that expired in [CI #153](https://github.com/jetiaks-AKS/macseed/actions/runs/42480406327).
CI #161 covered the split inventory. The [subsequent admission checkpoint](TEST-SUITE-AUDIT-2026-11-10.md#mandatory-admission-follow-up--11-november-2026)
passed Full CI #163 at `7709d56`. Performance targets require separate measurements.

## Security and privacy audit evidence

The [product policy](../PRODUCT-DIRECTION.md#mandatory-security-and-privacy-qualification)
sets the three qualification levels, severity criteria and release blockers.
For Final Qualification, prepare a risk-based plan that identifies assets,
trust boundaries, realistic attacker capabilities and the security invariants
each review or test will verify. Cover every area below.

| Area | What to qualify |
| --- | --- |
| Bundle and Capture | Treat externally supplied Bundles as untrusted. Check archive extraction, path traversal, resource limits, malformed input and schema validation. Trace unselected data, sensitive metadata and diagnostic logs through Capture and export. |
| Secure Migration | Review encrypted SSH identities, cryptographic assumptions, secret handling, temporary data and cleanup across success, failure and cancellation. |
| Filesystem and recovery | Check ownership, permissions, symlinks, hardlinks, races, atomic publication and unintended modification. Verify recovery, cancellation, process ownership and protection of retained rollback data. |
| Execution and consent | Check command and argument injection, executable resolution, PATH and environment manipulation. Verify Native/Core Protocol V1 request validation, request ownership, selection and consent enforcement. |
| Shell, SSH, Git and Workspace | Trace the authorization for recovering executable Shell scripts and configuration separately from any authorization to execute them. Arbitrary restored content can execute with the user's privileges. Check SSH configuration, forwarding, multiplexing and transport boundaries, Git aliases, hooks, helpers and external processes, and preservation of repositories, worktrees and user files. |
| Supply chain and distribution | Verify third-party dependency provenance and integrity, bundled runtimes, signing, notarization, packaged application integrity and update trust against the artifacts intended for distribution. |

Use independent source-code review sessions, appropriate static analysis,
dependency vulnerability scanning, fuzz testing of high-risk parsers and input
boundaries, and controlled adversarial testing in disposable environments.
Exercise positive and negative regression cases through production entry points
and inspect the actual packaged artifacts. Keep destructive testing off the
operator's real environment. For each remediation, independently verify that
the root cause is addressed and related guarantees still hold.

For the [mandatory professional human review](../PRODUCT-DIRECTION.md#mandatory-security-and-privacy-qualification),
record the independent reviewer's findings against the actual source revision,
critical trust boundaries, relevant tests and packaged application. Seek review
before external Early Access where practical and retain its disposition with
the public commercial 1.0 qualification evidence.

For each boundary or finding, record the exact source revision, packaged
artifact identifier and digest, configuration or edition tested, expected
invariant, method, result, reviewer and limitations. Tie severity and
disposition to that evidence. Link fixes or capability removal to an independent
retest on the corrected candidate. At the 1.0 gate, identify which earlier
results still apply and which required fresh evidence.

Before external testing begins, establish and document a monitored private
security-reporting channel and a response procedure covering intake, triage,
severity, remediation, independent verification, communication with the
reporter and coordinated disclosure. Keep exploitable details of open findings
out of public GitHub Issues. Keep sensitive audit evidence, credentials,
personal configuration and exploit fixtures out of public repository history.
Publish only sanitized scope, disposition and qualification evidence.

## Git identity profiles — local functional qualification

The unpublished G2 working tree on `90db4ed` passed disposable Capture,
Restore Prepare/Execute and independent Check cases. The mixed Restore fixture
selected one profile first, then both profiles with global defaults, a static
alias and global ignore rules. Apple Git 2.54.0 reported the expected values,
global scope and physical origins inside Personal, inside Work and outside
both. A linked checkout under Personal inherited Work from its main repository's
Git directory. A repeat preserved file inodes and modification times.

Focused adversarial cases covered ambiguous origins, shared or redirected
files, nested and executable fragment settings, stale preparation, competing
locks and a concurrent edit after the first fragment was created. The concurrent
edit and inactive fragment survived. Fresh preparation completed recovery.
Workspace continued to block clone when the live global file contained a
conditional include. A historical Bundle created by the published `90db4ed`
packer passed current validation, inspection and unpacking with exact identity
values. Desktop feature negotiation and the existing Git selection hierarchy
passed in the Debug fixtures.

Hosted CI #195 qualified the published SSH baseline. CI #198 subsequently qualified Git.
Mixed Native recovery and the independent release security gates remain open.
[Profile contract and platform limits](../toolkit/CONFIGURATION.md#personal-and-work-git-identity-profiles)

## Practical Git configuration — local functional qualification

The unpublished G3 working tree on `90db4ed` qualified the existing Git
Configuration hierarchy and Bundle V1 feature negotiation on arm64 macOS.
Disposable Capture produced both a full Bundle and a Unicode alias-only Bundle.
Mixed Restore recovered three named profiles, a global default, historical and
subsection aliases, exact ignore and attributes bytes, editor, pager, diff,
merge, signing and ordered credential settings. Independent Check matched the
selected requirements. A repeat preserved the configuration and data file inodes
and modification times. A changed target invalidated Prepare. Narrowing Restore
to an alias succeeded with an unavailable, unselected credential provider.

Focused qualification covered 25 distinct Python cases through `scripts/test.sh`,
the Git generated-state, Blueprint selector, configuration Preview, Preview
integration and Workspace Bootstrap Shell suites, and two supervised Swift
fixture runs. Canonical lint and whitespace checks passed.

The functional security review covered native Git parsing with includes disabled,
selection and origin binding, conflicting and indirect files, missing and
replaced prerequisites, declaration order, exclusive publication and transport
isolation. Disposable worktrees exercised Git's metadata-directory matching.
The Desktop fixtures exercised feature negotiation and narrowed selection. The
Debug runtime descriptor pointed to this working tree and the embedded arm64 age
helper reported `v1.4.0`.

Native Apple Git 2.54.0 resolved the Keychain helper supplied by Xcode. A
separate isolated publication verified a GitHub-scoped reset and the installed
Homebrew GitHub CLI launcher. Neither helper was invoked. Public SSH blob and
OpenPGP v4 public-keybox fixtures covered correspondence, altered evidence and
unsupported stores. GnuPG and Git Credential Manager were absent from the host.
Their installed-provider positive paths, real signing, remote authentication
and Keychain access have no local execution evidence here.

The published packer and the preserved pre-G3 packer produced historical Git
payloads with no feature declaration, version 2 and version 3. Current
inspection and unpacking preserved their selected values. Both earlier readers
rejected a version 4 Bundle. CI #198 subsequently qualified Git. Mixed Native recovery,
Stage 17 packaging and independent professional security review remain open.
[Capability and exclusion matrix](../toolkit/CONFIGURATION.md#practical-git-recovery-matrix)

### Consolidated Git engineering audit

The review followed the unpublished G1–G3 changes on `90db4ed` through native
Git observation, Capture projection, Bundle V1 admission, Prepare/Execute,
Verification and independent Check. Core remains the owner of the Git grammar,
physical origins, requirement identities and selection. Desktop consumes the
existing Protocol V1 hierarchy. Compound settings contribute one requirement each.

| Severity | Finding and disposition |
| --- | --- |
| P0 | A repository macro could expand a bare global `text` or `export-ignore`; an unspecified merge attribute could select `merge.default`. Attribute parsing also treated Unicode whitespace as a Git separator. The parser now follows Git line and field boundaries. Capture and recovery exclude rules with these context-dependent effects. Native `check-attr` verified the distinction using inert attribute names. Prior v4 records with ordinary bare attributes remain readable. |
| P0 | The ordinary non-SSH CLI clone used separate launch arguments. Historical index inspection and checkout could consume existing filters or hooks. CLI clone now shares the bounded clone command and retains the SSH prohibition on its non-SSH route. Legacy worktree operations isolate global configuration, suppress hooks and filesystem monitors, and check local configuration before touching the index or worktree. |
| P0 | A competing scalar edit could turn native Git fixed-value replacement into a successful append. Core now checks the unique source and ordered candidate, holds the Git lock and uses guarded exchange or exclusive creation. A competing create or replacement preserves the competing value. |
| P1 | Capture silently omitted unsupported preference groups. Supported siblings now retain their separate identities and Capture reports partial coverage. Recognizable credential strings in identity, branch and path fields are excluded. Target values and excluded declarations stay out of diagnostics. |
| P1 | Boolean comparison disagreed with Discovery on equivalent spellings and on explicitly empty values. The shared predicate distinguishes bare true from explicitly empty false. Equivalent target spelling survives repeat Execute. A selected `push.default=matching` now uses v4 admission; no Macseed command invokes push. |
| P1 | An existing root lock could survive Preview for a new preference; a native scalar writer could replace a file with unqualified metadata. Preview checks locks, physical origins and metadata before the write, and Execute rechecks. Conflicting files, ACLs and locks remain user-owned. |
| P1 | The full PresentationTests executable could exhaust AppKit's shared worker pool while ordering transient test windows. Its synthetic windows disable ordering animations and detach transient content during cleanup. Production views, user input paths, assertions and runner deadlines are preserved. |

On 2026-12-11 the canonical runners passed 51 distinct Python cases and five
complete Shell suites covering Git generated state, configuration Preview,
integrated Preview, Workspace Bootstrap and global Verification. The Python
cases included full and narrowed Restore, independent Check, stale plans,
concurrent edits, transport refusal, historical admission and secure restore
prerequisites. A historical selection fixture now supplies valid private Git
values. All three of its consumers passed with the privacy assertions intact.
Canonical lint with ShellCheck 0.12.0, Bash syntax and whitespace checks passed.

The complete supervised PresentationTests executable reached its final completion
marker in 174.07 seconds. The runner confirmed cleanup within the existing
600-second deadline. SettingsTests inspected the embedded arm64 age v1.4.0
through the Debug app. All nine BundledAgeTests passed. The consolidated review
reuses the recorded bidirectional secure.age passphrase recovery evidence for
the unchanged helper and Secure Migration implementation.

Apple Git independently resolved a GitHub-scoped helper reset and the ordinary
Keychain fallback in a disposable HOME after recovery. Helper order, qualification
and Check were observed without invoking either helper. OpenPGP and GCM retain
their installed-provider gates. Public-key conformity establishes public
correspondence only. No signing or remote authentication was attempted.

All nine jobs passed in [CI #198, attempt 2](https://github.com/jetiaks-AKS/macseed/actions/runs/48766253649/attempts/2) at `b0850d7`.
This closes hosted qualification for Git Configuration Completion and bundled age
v1.4.0. [Attempt 1](https://github.com/jetiaks-AKS/macseed/actions/runs/48766253649/attempts/1) hit an intermittent
`HomebrewLaunchTests` deadline. Its cause remains unresolved. Final Qualification retains this reliability issue, mixed Native
recovery, packaged-platform verification, the mandatory Security and Privacy
Audit and independent professional human review. Developer Environment Integration
and Stage 3C remain separate roadmap checkpoints.

### Developer Environment Integration

Disposable Restore fixtures evaluated direct SSH routes with native OpenSSH
configuration-dump mode. The local Git transport fixture then cloned a local
repository under the same prepared scope. Checks covered URI precedence, a
numeric loopback route, a changed Include, encrypted import cancellation and
receipt-bound import before clone. Independent Check matched the checkout and
repeat Preview converged. These exercises did not contact an SSH server.

An ordinary clone checked out a file marked with `filter=lfs` while a sentinel
proved that the installed filter command never ran. A joint Restore created a
project directory and recovered its selected Git identity fragment. Native Git
resolved the intended identity in the checkout. Replacement of a receipted
directory, an unreceipted descendant and a changed management boundary were
rejected. The remaining real SSH transport, installed-provider, mixed Native,
platform and security gates retain their existing owners. All nine jobs passed at
`1a359ec` in [CI #200, attempt 2](https://github.com/jetiaks-AKS/macseed/actions/runs/48848774586/attempts/2), closing hosted qualification for Developer Environment Integration.

### Stage 3C.1 ordinary-Cask resource reconciliation

Disposable macOS fixtures interrupted the owning supervisor after durable preparation,
launch intent and terminal collection. Read-only inspection distinguished each phase.
Core Restore rejected a stale plan and preserved a retained file before publication.
A fresh plan could proceed after the fixture owner resolved the resource. Independent
operation uncertainty continued to block Execute. Tests also covered partial Caskroom
registration, foreign replacement, a missing active record, a mismatched receipt
and changed disk topology. A denied authorization retained the predecessor. A
subsequent admitted operation took the lock under its own ID and preserved the
predecessor record and terminal receipt.

The install and reinstall watchdog cases checked termination of a separate process
group and successful independent work after a confirmed stop. Focused Formula,
VS Code and Git cases exercised their own admission fences. Disk inventory parsing
used synthetic mounted-image records and a read-only observation of the local macOS
disk interfaces. Actual DMG interruption, privileged installer quiescence, power
loss and mixed Native recovery remain qualification gates. The canonical runner passed 28 distinct
individual cases across six suites for this checkpoint.
[Core resource contract](../core/APPLICATION-INTERFACE.md#stage-3c-reconciliation-boundary)

### Stage 3C.2 recovery lifecycle

Disposable production Restore cases interrupted an ordinary Cask after its
terminal receipt and interrupted Bootstrap finalization after process collection.
Retained content blocked publication. A fresh bound Preview and explicit
Rebuild succeeded after reconciliation. Independent Check preserved the
journal and a repeat Preview found no payload changes. An earlier crash without
collection, a changed owner, overlapping admission and unselected Git or VS Code
uncertainty kept their fences. Cancellation before recovered publication
preserved the predecessor. Replacing the private operation directory preserved
both directories and kept the operation fenced.

Shell and Git share the file publisher. Focused cases distinguish verified,
empty creation workspaces from displaced originals, changed targets, unknown
metadata and incomplete Shell coverage. Native model and presentation checks
cover the existing Rebuild and Needs Attention route and bounded log reasons.
The canonical runner passed 23 distinct individual cases across nine suites.
The supervised Native Restore topology subset passed with confirmed cleanup.
Canonical lint and whitespace checks passed.
Real mixed Native interruption, detached services, power loss, installed and
packaged recovery remain open. CI #200 applies to Developer Environment
Integration. CI #202 closed Stage 3C hosted qualification on attempt 1.
All nine jobs passed at `c7191ca587529e1d750c7b144a05acb759237f57`.

### Consolidated Stage 3C engineering audit

The audit reviewed the unpublished recovery changes on `1a359ec`, including
the private journals, process collectors, both Cask lifecycles, Shell/Git file
publication and Native admission and log consumers. Focused corrections covered
these material findings.

| Changed contract | Cases synchronized and exercised |
| --- | --- |
| Ordinary Execute previously published before taking the external lock. Restore now owns a durable admission before Bundle publication and Secure Import, checks the completed owner observed during recomputation, and hands the same admission to Bootstrap. | External process reliability, Restore Prepare and Graceful Stop cover admission write failure, an intervening owner, cancellation, stale plans, Check and repeat no-op. |
| A borrowed traversal marker or conflicting archive could appear eligible. A byte-identical historical or replaced receipt could be deleted. | External process reliability and Homebrew capabilities cover invalid traversal files, missing journals, changed owners, concurrent replacements, metadata changes and preservation of historical copies. |
| Native exit 132 could retire privileged evidence. Normal Cask collection could remove an empty workspace carrying additional metadata. | Homebrew capability, Graceful Stop, Formula and Restore cases cover a pre-launch Stop, native failure, surviving descendants, changed resource metadata and a successful reconciled Rebuild. |
| A deny-only ACL could pass the Shell/Git workspace disposal check. | Environment Comparison and Git Restore exercise preserved ACLs, changed targets, displaced originals, unrelated content and repeat no-op. |
| First admission could invalidate an authenticated comparison solely by initializing Library. A recovery-only Rebuild could also reject an all-matching secure selection. | Secure Restore covers selected directory and key freshness, consent, first use, all-match recovery, interrupted publication and blocked retry. Each interruption fixture now begins with its own clean HOME. |

The canonical runner passed 39 distinct individual cases across nine suites
on this working tree, including the corrected Secure Restore fixtures. Canonical
lint, Bash syntax and diff whitespace checks passed. Previously qualified disk
inventory parsing, selected-domain protections and the supervised Native Restore
topology case remain applicable within their
recorded scopes. The audit added no Native controls or diagnostic fields.
Real mounted-DMG interruption, unobserved detached or privileged services, power
loss, packaged recovery and independent professional security review remain open.
The [subsequent diagnostics checkpoint](#logging-and-diagnostics-corrective-a)
has separate evidence.

### Corrective A Core safety

Focused disposable cases reproduced five failure mechanisms on the Stage 3C
baseline. The local corrections have separate evidence from CI #202.

| Contract | Focused evidence |
| --- | --- |
| Shared admission | CLI recovery during active publication, competing Execute during CLI selection, a changed published pair, interrupted publication and fresh re-entry |
| VS Code Settings | Unsafe backup at Preview, stale target, concurrent save at exchange, retained displaced bytes, metadata and matching link |
| Publication outcome | Failure removing the temporary Bundle link or retiring the committed Restore pair preserves the publication flag and stops the operation |
| Capture validation | A signal-terminated validator stops before secure packaging and Bundle creation |
| Bundle inputs | Size rejection before reading, bounded growth detection, link and identity checks, malformed archives and changed references |

The canonical runner passed 75 distinct individual cases across 14 suites
during this local checkpoint, including selection, consent, cancellation,
re-entry and CI partition checks. Bash syntax, canonical lint and whitespace
checks passed. The cases use fixture homes and injected failures.
[CI #216](#hosted-ci-216) subsequently qualified the integrated baseline.
Representative real-Mac recovery and independent security qualification remain open.

### Corrective B Native and Recovery

Local work started at `976418f` with Corrective A hosted qualification still
pending in CI #204. CI #202 covers Stage 3C only.

| Finding | Focused evidence |
| --- | --- |
| P1-05 mixed requests | Reproduced overflow in the repeated Shell selection. Checked both copies against the same bounded manifest, rejected changed scope and tested the pre-confirmation size check and a confirmed failure before process launch. |
| P1-06 blocked Preview | A missing operation collection receipt previously became a generic Secure Compare error. The validated Preview retains the specific reason, makes no secret request and keeps Rebuild disabled. |
| P1-07 Result | Exercised missing, inconsistent, truncated and invalid evidence, independent Launcher failure and verified requirements, and distinct predicate and item counts. |
| P2-01 Homebrew | Native exits 124 through 132 cannot impersonate supervisor decisions. Collected Formula and Cask metadata failures with exit 129 leave installation blocked without creating a false recovery journal. Separate cases cover stalls, Stop, cancellation and authorization denial. |
| P2-02 Secure-only | Exercised successful final Verification and a deliberately shortened deadline in a disposable copy. The timeout preserves imported key bytes and leaves an unknown-consequences fence when collection is unconfirmed. |
| P2-04 Assisted App Store | A collected predecessor previously allowed manual-only Execute. Preview retains the receipt. Execute refuses publication and mutation. Selecting automatic work preserves the existing recovery path. |

The canonical runner passed 28 distinct focused Core and test-inventory cases
across nine suites. The supervised Native runner passed 14 individual scenarios
in RestoreTests and PresentationTests. Both secure passphrase and request-budget
fixtures compare the full target HOME at Preview. Cancelled or rejected Execute
permits only the checked admission directories, owner lock, corresponding
quiescent receipt and direct parent metadata changes. Post-import Stop and
injected failure preserve verified keys and block re-entry without collection.

The maximum mixed request used 512 declarations (one function and 511 variables),
128 authorized Scripts and 32 selected SSH Keys. Execute used 1,012 of 4,096
wire bytes and 121,773 of 262,144 private manifest bytes in this fixture.
It reached the first Bundle unlock and was cancelled before import. This checks
request admission only. A separate 512-function fixture exceeded the existing
180-second Preview test deadline. See the [Stage 16 follow-up](#large-shell-preview).

Canonical lint, Bash syntax and whitespace checks passed. These are disposable
local fixtures. [CI #216](#hosted-ci-216) subsequently qualified the integrated
baseline. Representative real-Mac recovery, independent security review and
packaged clean-Mac gates remain open.

## Logging and Diagnostics Corrective A

The December 16, 2026 audit is accepted. This checkpoint covers groups 1 and 2
on the working tree based on `92bcbd8`. The sanitized audit stays in private
development storage. The [technical logger](../toolkit/CLI.md#output-logging-and-exit-status),
[Core evidence](../core/APPLICATION-INTERFACE.md#operation-local-diagnostic-evidence)
and [Desktop projections](../DESKTOP.md#local-logs-and-diagnostic-report) have
separate owners.

| Local boundary | Focused evidence |
|---|---|
| Technical log | Real logger in isolated roots, concurrent and same-second runs, permissions, links, displaced files, interrupted writes, sync/close faults, restricted content, Summary and independent exit/JSONL |
| Ownership and Verification | Secure package and ordinary records, contradictory summaries, missing or duplicated owners, incomplete evidence, valid independent outcomes and retained predecessor |
| Causes and effects | Capture and Restore freshness, Shell transition, PKG predicates, VS Code backup and target, macOS restart and directory, SSH and Git, observation damage and limits, cancellation and cleanup |
| Native | Production Core projectors with synthetic inputs, non-contiguous V1 sequence, two same-domain failures, legacy fields, reopened journal, Important/All, independent report projection and exact copy/save bytes |

**LOCAL PASS** for 68 distinct Python cases across 11 suites through
`scripts/test.sh`, the dedicated Discovery Summary harness, and four supervised
Native selections in OperationLogTests, DiagnosticReportTests and
OperationLogViewTests. Canonical lint, Bash and changed Python syntax checks
passed. The mixed report fixture uses synthetic importer evidence and does
not perform a real mixed recovery.

**NOT RUN at this checkpoint** for full local regression, hosted CI, manual UI, real-Mac
interruption and packaged qualification. Automatic technical-log pruning is
disabled. The next checkpoint covers completion integrity and support.

## Logging and Diagnostics Corrective B

Groups 3 and 4 continued the same working tree based on `92bcbd8`.
[Protocol V1](../core/APPLICATION-INTERFACE.md#events-completion-and-mutation)
retains increasing sequences with gaps. [Desktop diagnostics](../DESKTOP.md#local-logs-and-diagnostic-report)
own the dual journal reader, schema 2 finish proof, bounded Quit and schema 2
report. The private implementation record includes seven synthetic incident and
success reports. No historical outcome was reconstructed from a fixture.

| Local boundary | Focused evidence |
|---|---|
| Supervised OperationLogTests | Explicit, missing and malformed Verification, late independent causes under queue, byte, depth, node, record, file and total limits, damaged records, failed finish sync, active partial lines, legacy and future schemas |
| Supervised CoreRuntimeTests and Restore Refresh cancellation | Every operation's result contract, independent effects on failure, immediate Quit with slow, failed and overlapping finalization, read-only guidance, Graceful Stop and secure context |
| Focused Presentation and Restore request budget | Local history entry points, 93 selected items, disposable Secure Compare, cancellation before import, prelaunch rejection, stale inputs, launched interruption and privacy |
| Supervised OperationLogViewTests and DiagnosticReportTests | Important and All, independent causes, continuation, summary units, overload, privacy, exact snapshot bytes, Capture and Shell freshness, changed Homebrew completion, VS Code staging and recovery refusal, failed and successful mixed Rebuild projections |
| Canonical shell harnesses | Blueprint selector, dry-run CLI and Preview integration close the three outstanding Corrective A harnesses |

**LOCAL PASS** within these boundaries. Production projectors used isolated
inputs. No installation, external handoff or real interruption is certified.
**NOT RUN at this checkpoint** for full local regression, hosted CI, manual Native acceptance,
real-Mac recovery, distribution and final Security & Privacy qualification.
Technical-log retention remains a separate decision.

## Logging and Diagnostics Corrective C

The integrated review found six blocking cases on the local A+B tree at
`92bcbd8`. All six reproduced before correction and passed focused local
checks afterwards. [Core](../core/APPLICATION-INTERFACE.md#completion-and-publication)
rejects conflicting requirement evidence before verified Recovery disposition,
distinguishes interrupted Verification from a skip, checks Comparison against
its own rows and waits for Capture cleanup before announcing success.
[Desktop](../DESKTOP.md#viewer-and-history) withholds conflicting summaries
and unchecked outcomes. Scoped publication evidence survives conflicting
claims and legal sequence gaps. Reopened reports, Copy and Save used the
same snapshot. The seven earlier synthetic examples retained their meaning.

This evidence covers disposable fixtures. The remaining six findings at
that checkpoint are covered by Corrective D below.

## Logging and Diagnostics Corrective D

Focused local fixtures cover directory displacement, SSH Review completion
and cancellation, Secure Compare conflict visibility, and independent failures
under queue, storage and report limits. The [Core evidence contract](../core/APPLICATION-INTERFACE.md#completion-and-publication)
keeps Check observations local to a dispatch and separates Restore actions,
receipts, postchecks and final conformity. Only proven Preview differences
receive component flags in [Desktop diagnostics](../DESKTOP.md#storage-and-completeness).

The mixed Restore simulation uses generated V1 input with a failed Shell
recheck, a later matching predicate and a separate Settings staging failure.
It checks the same operation across Result, reopened history, Important, All
and immutable export, with high-volume, success and missing-evidence controls.
These fixtures establish no historical incident facts or production loss rate.

## Hosted CI 216

[CI #216](https://github.com/jetiaks-AKS/macseed/actions/runs/51013673155)
passed all nine configured jobs at `bd94b8cfbe45a2102a3c89eb1d05052d74fe4cc5`.
This closes hosted qualification for Corrective A (Core safety), Corrective B
(Native and Recovery) and Logging & Diagnostics A through D, including
the subsequent Operation Logs changes. Manual Native checks, real interruption
and recovery, independent security review and packaged clean-Mac qualification
remain open. The separate 512-function Preview case falls outside this run.

## Stage 16 final implementation

The product owner confirmed a successful hosted run for `e54e6f1`. This
baseline includes [large Shell Preview](#large-shell-preview), [VS Code Settings
recovery](#vs-code-settings-recovery) and the [History](../DESKTOP.md#viewer-and-history)
scrolling corrections through native table row positioning. The hosted result
does not cover the subsequent A1/A2 patch.

On macOS 27.3 arm64, Swift Debug fixtures reproduced both failures against
the unchanged production sources at `e54e6f1`. Focused local checks passed
after the corrections.

| Contract | Local evidence |
| --- | --- |
| A1 — Protocol V1 | `CoreRuntimeTests --diagnostic-completion-only` rejected conflicting preparation IDs, accepted equal plan IDs and an empty completion, and retained publication and possible mutation evidence. |
| A2 — Rebuild Verification | Supervised `PresentationTests --verification-evidence-only` rejected repeated predicates with distinct record IDs, accepted different Git predicates, excluded the SSH package receipt from counts and retained partial evidence independently of process completion. |
| Core controls | Three `RestorePrepareTests.test_verification_summary_*` cases passed under the repository runner, covering contradictory evidence, resolved scopes and predicate sets, and preservation of operation and predecessor evidence. |

Hosted verification of A1/A2 remains separate. These checks do not qualify
manual Native interaction, real interruptions, packaged recovery or release security.

## Large Shell Preview

On macOS 27.3 arm64, supervised Debug `RestoreTests --secure-functions-preview-only`
reproduced the 180-second timeout on `bd94b8c` during Restore Prepare. Secure
Compare did not start. An isolated Shell plan reached its 60-second limit
after starting 415 individual parses. The opt-in trace measured 59.32 s in
parser calls, including 51.63 s in 1,254 process-table reads.

The [saved-function checks](../toolkit/CONFIGURATION.md#functions-restore-verify--check-b3)
now share protected launches. The target candidate is still parsed separately.
Both local runs used 128 authorized Scripts, 32 selected SSH Keys and the
unchanged 180-second deadline. Timings use the Native runtime's launch and
completion events. Preview includes client validation and excludes fixture
setup and initial key inventory.

| Local PASS on the patch | Restore Prepare | Secure Compare | Native Preview |
| --- | ---: | ---: | ---: |
| 512 functions | 30.69 s | 31.61 s | 62.37 s |
| One function and 511 variables (`--secure-mixed-budget-only`) | 10.27 s | 11.05 s | 21.39 s |

Both Previews preserved the recursive target HOME snapshot. The 512-function
case verified all 640 planned Shell rows, the bound comparison and the import
requirement, then stopped before Execute. The original control cancelled Execute
at the first unlock. These local fixtures do not qualify real import, packaged
performance or hosted CI for this change.

## VS Code Settings recovery

On `0ea3d14`, a metadata copy failure left only `observed` in the pending
directory and blocked Preview. The local patch passed focused
`RestorePrepareTests` in disposable HOME directories. In the same HOME,
[explicit recovery](../toolkit/CONFIGURATION.md#recovery-before-vs-code-settings-exchange)
preserved the original, backup and diagnostic evidence. The old plan was
rejected. Fresh Preview, Rebuild and file-content Verification passed.
Repeating Rebuild verified the selection without changing the saved files.

The fixtures also terminated the writer immediately after saving `observed`
during backup and target replacement. Missing owner evidence, changed files,
unsafe links, conflicting publication evidence and concurrent edits blocked
recovery. These checks cover collected writer failures. Loss of the supervisor,
real power loss, Native and packaged qualification remain separate.

## Reports

- [Mixed Native Rebuild acceptance, December 15, 2026](NATIVE-REBUILD-2026-12-15.md) records the verified formula and VS Code settings changes, Shell conformity, final Check and repeat Preview.
- [Mixed Native SSH Configuration procedure](SSH-CONFIGURATION-NATIVE-PROCEDURE.md) covers the v3–v5 recovery deferred to Final Qualification and records the accepted operator Capture and read-only Check.

- [B6B.3 fzf and zoxide](SHELL-INTEGRATIONS-B6B3-NATIVE-PROCEDURE.md) records real-provider qualification, accepted full mixed Native recovery, guarded cleanup and ordinary Capture.

- [B6B.2 Starship](SHELL-STARSHIP-B6B2-2026-12-04.md) records mixed Native acceptance, the Screenshots Result follow-up and verified cleanup.

- [B6B.1 Zsh Completion](SHELL-COMPLETION-B6B1-2026-11-30.md) records the accepted mixed Native run, exact restoration and cleanup, the subsequent accounting replay and the completion-file transfer decision.

- [Shell Settings B6A](SHELL-SETTINGS-B6A-2026-11-25.md) records both accepted Native Restore cycles, independent Check, no-op Preview and cleanup.

- [Variables & PATH Native lifecycle](SHELL-VARIABLES-PATH-2026-11-20.md#controlled-real-mac-acceptance) records the accepted mixed B4+B5 real-Mac run, independent Check, repeat Preview and cleanup.

- [Unified Shell B4 — 2026-11-17](SHELL-UNIFIED-B4-2026-11-17.md) — disposable mixed
  Core and real Native → Core Capture/Restore/Verify/Check; visual, real-Mac and
  hosted/release qualification remain separate.

- [Shell alias recoverability — 2026-11-12](SHELL-RECOVERABILITY-2026-11-12.md) —
  historical read-only 12-alias gap assessment and the **2026-11-15 accepted real
  GUI A/B/C workflow**, independent integrity postflight and final fixture cleanup;
  broader dynamic/managed-source coverage remains partial.

- [Test suite audit and optimization — 2026-11-10](TEST-SUITE-AUDIT-2026-11-10.md) —
  complete source inventory, CI #161 timing evidence, bounded optimizations and
  focused local validation and subsequent mandatory admission. The hosted
  performance target remains unverified.

- [Full CI Phase 1 — 2026-11-10](FULL-CI-PHASE1-2026-11-10.md) — focused fixes,
  bounded Desktop diagnostics, native mouse-tracking correction and case scheduling;
  the configured hosted follow-up completed successfully in CI #161 as recorded above.
- [SSH Core E2E — 2026-11-10](SSH-E2E-2026-11-10.md) — partial
  qualification, focused convergence and Capture privacy follow-ups;
  real Git-over-SSH and mixed Native qualification remain open. See
  [Roadmap](../../ROADMAP.md#current-practical-execution-order) for subsequent hosted checkpoints.
