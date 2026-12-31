# Changelog

All significant changes to **Macseed** are documented
in this file.

The format is based on the principles of **Keep a Changelog**.

---

## [Unreleased]

### Added

* Rebuild Preview can inspect an interrupted operation and permit a fresh,
  confirmed Rebuild when Core can verify process collection and resource
  ownership. Rebuild preserves original files and uncertain recovery evidence.

* Workspace can clone ordinary repositories with standard Git LFS settings or
  supported Git identity profiles installed. A direct SSH clone can use a qualified
  Include profile and a numeric loopback endpoint while offline.

* Git Configuration can recover named identity profiles, ordinary Git aliases,
  global attributes and ignore files in supported HOME locations, and selected
  editor, pager, diff, merge, signing and credential-helper preferences. Rebuild
  checks local providers and preserves conflicting configuration and files.

* Git Configuration can capture, rebuild and check independently selected personal
  and work identities for nonoverlapping project directories. Rebuild preserves
  the global default identity and conflicting target fragments.

* Git Configuration can recover 12 everyday Git settings, five individually
  selectable static aliases and portable global ignore rules. Check verifies
  the ignore file and its binding. Rebuild preserves conflicting files and aliases.

* SSH Configuration can recover a selected Host with its inherited static
  preferences and ordered identity references, including profiles that omit
  `HostName`. It can capture effective settings from user-owned Include fragments and restore a
  single-hop ProxyJump destination with its selected or already matching jump Host.
  Selected Hosts can also recover bounded TCP forwarding and connection-sharing
  preferences, with checks for unsafe or occupied control paths.
  Rebuild preserves existing Include files, shared rules and unrelated target profiles.
  Workspace Git-over-SSH clones in the CLI and Desktop use an isolated SSH configuration.

* Shell Integrations can recover qualified fzf and zoxide Zsh initialization, including
  static zoxide command and hook options. Variables & PATH carries supported finder
  preferences. Check verifies each selected declaration independently.

* Shell Integrations discovers the standard Starship Zsh initializer and supported
  prompt configuration at the default or a qualified custom path. Rebuild can
  restore exact TOML bytes for presentation settings across 102 standard modules
  and bind initialization to the qualified local provider across compatible
  upgrades. The selected initializer uses the ordinary Rebuild confirmation.

* Shell Settings can capture and rebuild selected static Zsh options, history
  parameters and the interactive keymap. Capture and Rebuild offer compact group
  selection. Check compares each saved declaration independently.
  The Completion subgroup also restores qualified native initialization, search
  directory references and selected static styles. Completion files and generated
  caches stay on their respective Macs.

* Variables & PATH recovery for qualified Zsh declarations, ordered PATH changes
  and supported environment initializers. Rebuild preserves target customizations,
  and Check reports each selected declaration independently. The native app shows
  these requirements separately from Custom Commands in Selection, Preview and Result.
  New Homebrew selections restore qualified, target-local Zsh environment
  declarations. Compatible Homebrew and formula upgrades can supply the required
  completion directory without a release-specific profile.

* A pinned native Zsh structural parser foundation with exact source spans,
  bounded resource use and isolated process supervision. The helper is bundled
  for development; platform and release qualification remain open.

* A private typed Shell state codec with stable identities, exact definition bytes,
  source/load and dependency evidence, strict limits and explicit selection pruning.
  Legacy Bundle and Shell formats remain supported.

* An isolated read-only Zsh Functions observer with guarded startup/static-source
  reads, exact definition bytes, explicit load uncertainty and bounded native parser
  transport.

* Explicit Functions Capture through production Core, preserving selected definition
  bytes in Bundle V1 `shell-state:1` with fresh source/parser evidence and validated
  read-only inspection.

* Bounded Zsh Functions Restore, Verify and Bundle Check with individual selection,
  exact definition bytes, qualified existing source chains, fresh approval, conflict
  refusal and repeat/no-op. Protected parser enforcement remains required; Match
  verifies reconstructed definition/source state, not runtime activation or execution.

* Unified Aliases & Functions Capture, Bundle, Restore, Verify and Check, including
  mixed subsets and one coherent publication per shared source. Native Select All
  preserves explicit definition IDs; Scripts retain separate v5 transfer and Restore
  consent, mode and quarantine. Check uses validated Function labels without exposing
  source contents; unavailable Functions remain explicit.
  Independently qualified declarations can be saved beside unrelated initialization;
  portable Restore can use a controlled definitions file with a verified startup
  connection. Qualified equivalent Function occurrences share one transferable item;
  conflicting bindings and targets remain excluded. Real-Mac GUI acceptance on
  2026-11-18 restored three complex Aliases, three Functions and two Scripts after
  removal. All eight verified and matched, and repeat Rebuild made no changes.

* Git Rebuild can use an existing encrypted destination SSH key through a verified
  SSH agent, including Git-only Bundles. Fresh signature checks bind the expected
  public key and agent endpoint to Prepare/Execute without reading private-key
  contents or claiming remote authentication.

* Shell Capture discovers supported static aliases through qualified startup files,
  ZDOTDIR and bounded HOME-relative source relationships. Selection, Check and
  Rebuild preserve per-alias identity, portable source provenance and accurate counts.
  Rebuild can add missing independent aliases to qualified existing source files or
  reconstruct selected static source files, directories and required relationships.
  Optional bounded script wrappers require explicit per-file Capture/Restore consent;
  recovery verification includes qualified dependencies and existing HOME-relative
  directory operands. Independent standard aliases can be recovered into a new
  default startup file without copying excluded initialization. Conflicting definitions and
  managed sources are preserved. Atomic publication retains predecessor evidence; uncertain work stays
  blocked. Historical whole-file and first-generation alias snapshots remain readable.
  Native Capture/Rebuild Selection groups Aliases & Functions and explicitly selected
  Scripts under Custom Commands. Confirmation is read-only; Preview, Progress,
  Result and Check retain their workflow-specific layouts and counts.
  Scripts v5 uses a bounded manifest and separate byte members inside Bundle V1:
  128 files, 1 MiB each and 16 MiB total, retaining legacy v4 readers. A narrow macOS
  metadata policy permits ordinary annotations and preserves quarantine through
  atomic restoration and Check. The expanded
  Scripts Add Script picker supports multiple standalone executable/non-executable
  Shell/Python files and supported extensionless scripts, with explicit consent,
  original modes, safe missing parents and independent Check. Capture counts
  Aliases & Functions and Scripts independently without splitting Shell Core.
  Real GUI A/B/C acceptance confirms two aliases and two scripts restored after
  controlled removal, four final Match results and a no-op Preview; partial Shell
  coverage and broader hosted/release qualification remain separate.
  Historical files appear under Shell Settings. Partial coverage explanations
  distinguish matching aliases from unhandled Shell state.

* SSH Configuration in Check and Rebuild Preview shows qualified saved Host details
  directly inside the existing category. Check and Preview badges and summary cards
  count qualified Host outcomes once, alongside independent SSH Keys and coverage
  warnings; Core execution and Result counts remain aggregate. Preview hides
  matches and distinguishes permitted additions from preserved conflicts and shared
  blockers. Older results retain the aggregate fallback. Configuration matches do
  not prove SSH authentication or key usability.

* **Check This Mac** includes authenticated read-only comparison of saved SSH keys
  at default/custom locations using only the Bundle passphrase, with contextual
  retry inside SSH Keys and no local actions after full matches. Exact saved-file matches,
  missing, different and unverified targets remain distinct; partial coverage cannot
  report complete success. Ordinary results survive protected-check cancellation;
  cancelling location edits also preserves the previous key results and mapping.
  Check groups evidence under Standard Setup and For Experienced Users, with
  disclosure-aware status labels and unchanged counts.
  Saved-file equality does not prove fresh private/public correspondence, remote
  authentication or import consent. Complete, unambiguous same-operation correspondence
  between configured IdentityFile paths and authenticated matching pairs can clear
  the reference warning, including for locked keys. SSH Configuration keeps one
  aggregate `config` result; legacy partial coverage remains Needs Attention.

* SSH dependency qualification for planned topology Git clones: Preview distinguishes
  local readiness, conditional restoration and blocked requirements without testing
  remote authentication. Execute rechecks private evidence after identity import and
  SSH configuration publication; HTTPS and local Git operations remain independent.

* Independent safe SSH Configuration restoration: unchanged IdentityFile references
  can be preserved with a separate key advisory, while explicitly approved path
  corrections retain qualified-evidence requirements. Capture and Rebuild share
  an SSH group with independent Configuration and default-off SSH Keys selection.
  Selected keys support explicit safe existing custom destination directories;
  defaults remain `~/.ssh`, and destinations never implicitly rewrite IdentityFile.

* Core read-only qualification of selected SSH Host IdentityFile dependencies,
  with safe local pair evidence and authenticated Secure Compare destinations.
  Findings remain separate from configuration conformity; corrections require
  explicit approval and qualified evidence, while identity import requires its
  independent selection, cryptographic validation and consent.

* Completed Stage 16H SSH Identities: accepted automatic and manual external
  Capture → Rebuild → Verification, exact bytes, permissions/fingerprints and
  repeated Preview/no-op. Verified bundled age v1.3.2 removes the Desktop
  age/Homebrew prerequisite. Optional custom destinations extend this accepted
  milestone under the independent restoration contract above.
* Native **Add SSH Identity…** for explicitly chosen safe SSH pairs outside `~/.ssh`.
  Candidates start unchecked and use the existing encrypted Capture/Restore flow,
  restoring under `~/.ssh` with validated names and unchanged v1 package compatibility.
  Source paths stay private; source freshness and destination no-clobber checks remain required.

* Native Settings **Tools & Dependencies** tab, reusing Homebrew controls and
  startup reminders with read-only status/rechecks for the bundled age runtime.

* Native Secure SSH Capture with explicit, default-off identity selection in
  For Experienced Users → SSH → SSH Keys, public fingerprints and native passphrase fields.
  The existing Core engine validates selected pairs and exports `secure.age` through
  a separate secret FD; stale preparation, cancellation and publication evidence
  retain their safety boundaries.
* Native Secure SSH Restore with independent, default-off whole-package or authenticated per-identity selection,
  existing Rebuild Preview/Result counts, FD-only unlock and explicit import consent.
  Validated import evidence survives the following Stop boundary; conflicts preserve
  existing identities. The existing Preview button authenticates and compares the
  package without importing: matching, missing and conflicting identities count as
  one requirement, with secure-only no-op gating and fresh Execute target checks.
  Complete 1.0 qualification remains open.
* Optional native Homebrew setup guidance, shared by first launch, Settings Tools & Dependencies
  and Rebuild prerequisites. Read-only checks distinguish missing, usable and
  uncertain/broken installations. Supported Macs can download the official package
  with progress/cancellation and required checksum, pinned publisher and Apple
  certificate trust checks before handing it to macOS Installer, or use the manual
  Terminal command. Enabled Gatekeeper must approve the package; disabled assessments
  use independent authenticity checks without claiming notarization or bypassing rejection.
  A dedicated startup window, persistent reminder preference and fresh rechecks keep installation external and never start Rebuild.
* Workspace Topology v1 discovery for ordinary Git repositories and base/linked
  worktrees, with stable checkout IDs and relationships preserved in Bundles.
* Topology-aware Capture selection validates explicit base/linked/parent dependencies
  and saves portable `.mbt` metadata.
* Read-only topology Rebuild Preview reports Already Match, Clone Planned, Add
  Worktree Planned and Switch Branch Planned, conflicts and Unsupported/Unverified,
  with stable prepared-plan identity for consistent repeated observations.
* Topology-aware Core Restore executes selected base Clone, native linked worktree
  creation and safe branch/exact detached HEAD changes through the existing owned
  lifecycle, with dependency checks, retained partials and Global Verification.
  Desktop enables confirmed Rebuild for executable plans and labels conditional
  dependencies; matching repeats require no changes.
* Selected VS Code workspace descriptors now travel through Capture and Restore:
  metadata-only Bundles, explicit folder/checkout dependencies, exclusive creation,
  relationship/name verification and matching repeat no-op. Existing descriptors
  are preserved; settings, tasks and other arbitrary source content are excluded.
* Environment Status compares supported Workspace Topology v1 Bundles read-only:
  base/linked/nested checkout relationships, origin, required HEAD, selected folder
  structure and VS Code workspace relationships. Confirmed Missing/Different stays
  distinct from unsupported or unverified evidence; legacy comparison and the
  explicit Bundle-only Review in Rebuild handoff are preserved.
* Native SwiftUI Desktop over Core Protocol V1: real Capture, Restore
  Prepare/Execute and read-only Saved Environment Status, with explicit selection,
  confirmation, structured progress, Verification-aware results and fresh-plan
  re-entry. The development runtime references a checkout; packaged distribution
  and clean-Mac qualification remain open.
* Desktop Capture scans/selects supported state, prepares the chosen destination,
  publishes a `.mbt` Saved Environment and offers Reveal in Finder. Confirmed
  replacement validates the new Bundle before atomic publication, preserving the
  old file on failure. Stale preparation requires a fresh Scan.
* Assisted App Store Restore: select/preview requirements, open apps in Apple App
  Store, install manually and refresh Core inspection. Manual missing/unverified
  requirements do not block independent automatic work. Automatic MAS and its
  privileged fallback are retired to `archive/mas-automatic-restore-v4`; existing
  Bundle application records remain compatible.
* Confirmed Cask/App Store identity overlap uses Cask-first precedence consistently
  in effective Capture scope, Rebuild Preview and Verification. Explicit App
  Store-only selection remains valid; unresolved identity retains both requirements.
  Private confirmed catalog bindings last 30 days; optional lookup failure never
  silently removes requirements. Protected App Store targets remain conflicts.
* External Tool Compatibility Layer with a domain-owned Homebrew provider and
  capability-based Install/Repair qualification. Nonempty typed app/link/package
  payloads, receipt-plus-filesystem evidence and captured requirements establish
  observed state independently of registration. Qualified generated completions
  participate in Capture, verification and protected native repair.
* Explicit consent-bound PKG installer preparation for older Bundles missing payload
  requirements; a fresh Preview and separate Rebuild confirmation follow inspection.
  Native Install/Repair uses Homebrew authorization and conservative ownership
  provenance. Rosetta remains an item-scoped manual prerequisite; Macseed does not
  install it. Unsafe Tailscale Repair remains unsupported, with no in-place Repair.
* Operation-wide Graceful Stop finishes active indivisible work/post-checks and
  stops subsequent admission at safe checkpoints. Desktop distinguishes request
  delivery, acceptance, refusal and handled stop; Force Stop is a separate confirmed
  emergency action. Controlled Early Cancelled/Partial Stopped cases are accepted;
  broader installer quiescence and real interruption qualification remain open.
* Private Desktop Operation Logs with bounded retention, restart history and
  safe inactive-log clearing. Collapsible days, daily failure counts and
  operation filters help locate past runs. Switching runs preserves each
  journal’s event filters and reading position.
  Settings can keep up to 100, 250 or 500 operations (default 500), subject
  to automatic cleanup after 90 days or above 256 MiB. Reductions that would
  remove older logs require confirmation. Open Operation Logs returns to the
  existing window. History stays visible when resizing unless explicitly hidden.
  Summary links a confirmed repeated module finding to both source events
  and describes recorded effects in plain language. Desktop tests use isolated
  history and retention settings. Diagnostic Report supplies
  an independent privacy allowlist and immutable UTF-8 preview/copy/save snapshot,
  explicit refresh and honest incomplete/unavailable evidence. Core logs stay separate.
* Windows wallpaper-click, edge/top tiling and tiled-window margins, plus Screenshot
  window shadow and floating thumbnail, through the existing typed settings contract.
  Absent boolean source keys stay unmanaged; older Bundle v1 files remain compatible.
* Screenshot default Desktop capture on the qualified legacy backend when native
  preference absence is confirmed, with portable HOME paths and shared effective
  destination/no-op checks. Unknown reads, non-file targets, mixed mechanisms and
  unqualified macOS 27 location handling fail closed; native output qualification
  remains open.

### Changed

* Desktop Secure Transfer now bundles age v1.4.0. Passphrase-encrypted SSH
  identities remain compatible in both directions with the previous v1.3.2 helper.

* Capture Confirmation hides empty Scripts, and Save Complete shows category
  detail only for affected selections. Check groups shared inspection failures
  while retaining individual diagnostics. Shell selection keeps decision-relevant
  help and consent without adding Info to ordinary requirements.

* Workspace Git inspection combines index and HEAD/object-format reads and shares
  successful branch syntax checks within each independent pass. Supervised Git
  completion avoids redundant scans after confirmed cleanup or already available
  stdout EOF, retaining freshness, data preservation, Stop and Verification.
  [Disposable-fixture measurements](docs/core/APPLICATION-INTERFACE.md#workspace-and-git-observation-efficiency)
  do not establish a full-Restore speedup.
* Completed native UI alignment with consistent **Capture**, **Rebuild** and
  **Check** names/descriptions across Home, sidebar and workflow headers, plus
  **A smarter way to capture, rebuild, and check your Mac setup.** branding. Settings is
  available from the sidebar and native menu; compact General and the standard
  About panel retain runtime-derived versions, project/issue links and Operation Logs.
* Desktop Restore Selection adopts the Capture accordion within the inspected Bundle
  scope, with ordinary requirements selected initially, Advanced opt-in, scoped
  tri-state masters and independent disclosure controls. Back and Refresh preserve
  explicit choices; dependencies remain explicitly selected.

* Desktop Capture groups VS Code Extensions and Settings under Application Extras
  and keeps developer/Workspace capabilities in explicit Advanced selection.
  Fresh scans select eligible ordinary requirements only; ordinary and Advanced
  selection/expansion controls live within one ordinary accordion and separate Advanced
  container, initially collapsed. Workspace Folders stays directly reachable in
  Advanced; long item labels wrap. Secure Transfer now has its own sibling group.
  Confirmation retains the selected scope. Capture Result now shows
  one Save Complete card with exact saved counts and Bundle location, plus an
  adjacent Needs Attention card and only affected selected categories when needed.
* Unified Desktop Capture/Restore/Status around shared domain rows, nested macOS
  settings, fixed information/actions, workflow-specific lists, recursive disclosure and
  aligned status/count columns. Selection, Preview and Result retain distinct scope
  and evidence semantics. Quiet native Light/Dark/System appearance and the finalized
  blue/lilac leaf identity replace intermediate branding; Home/sidebar/settings and
  the current functional UI are manually accepted.
* Restore Selection respects source presence and Blueprint exclusions while retaining
  selected limitations. Preview uses explicit Refresh, Already Match / Changes
  Planned / Need Attention metrics and consent-bound Fix Issues. Result consolidates
  manual/automatic issues and keeps technical details in operation-specific logs.
  Automatic Preview tasks use ordinary/Advanced groups with main-group badges and
  right-side disclosures; manual App Store work stays separate. Progress and Result
  use flat ordered category lists. Completed Result shows **Complete — N Verified**
  for visible planned-and-verified requirements, omits pre-existing matches and retains
  informative Needs Attention. Stopped Result uses neutral **Verification — Not Run**
  when appropriate, showing reported work and independent problems without counting
  unchecked App Store requirements or untouched selection as failures. Verification
  alone never proves a mutation; completed changes may remain after Stop.
* Environment Status uses explicit Bundle references and an inspection-only Review
  in Restore handoff. Differences Found combines Different/Missing without changing
  precise leaf evidence; repository category counts represent logical repositories.
  Static Applications & Tools, Settings, Application Extras and For Experienced Users
  headings retain full matching/difference/attention detail without parent accordions.
  Status/count columns adapt to three/four visible badges while preserving alignment.
  Extra applications stay in diagnostic evidence and never imply removal.
* Reduced Capture/Preview/readiness/Verification overhead with bounded category
  observations, per-pass Cask metadata and validated formula/VS Code noop inventories.
  Removed repeated input/Bundle validation within safe boundaries; fresh Apply,
  post-Apply and final Verification checks remain. Optional aggregate Performance
  Trace is off by default and outside Protocol V1/Diagnostic Report; timings are
  [bounded observations](docs/DESKTOP.md#recent-restore-qualification-and-performance).
* Balanced four Core regression shards using the complete canonical inventory;
  Quick and suite/case selectors provide focused feedback, safe timings/diagnostics
  and failure reproduction. Mandatory Desktop CI runs its canonical build/test
  entrypoint after lint alongside Core; `validate` requires every dependency.
  Native assertions remain mandatory and private Desktop artifacts are not uploaded.

### Fixed

* Native workflows reject conflicting preparation IDs in Core responses.
  Rebuild no longer reports full verification when a repeated check inflates
  the confirmed total.
* Operation History uses native table row positions to restore the visible
  day or operation after filtering and layout changes.

* VS Code Settings recovery can now archive an interrupted pre-exchange
  observation and allow a fresh Preview when the original settings and backup
  are provably unchanged.

* Rebuild Preview now checks large selections of Shell functions in batches
  to avoid timing out when SSH Keys are also selected.

* Mixed Rebuilds recognize a verified formula's new completion when all Shell
  requirements already match. VS Code settings updates preserve system-assigned
  provenance and report retained recovery files separately from settings conflicts.

* Rebuild counts macOS settings and the Screenshots folder separately. Process
  restarts no longer inflate totals, and restart failures remain visible. Each
  Preview task section can now expand and collapse independently.

* Editing working files in a Git repository no longer interrupts Capture when
  the repository details needed for Rebuild stay the same. Failed and cancelled
  captures explain whether the environment was saved and when to inspect the file.

* Rebuild supports large mixed Shell and SSH Keys selections within the existing
  request limits. Secure Preview preserves recovery blockers without asking for
  secrets. Result distinguishes failure to start, incomplete Verification and
  individually confirmed changes.
* Homebrew failures retain their native meaning. Secure-only Rebuild observes
  the final Verification deadline. Recovery keeps App Store-only work manual.

* CLI and Desktop coordinate configuration publication and recovery. Rebuild
  preserves concurrent VS Code settings edits for review. Capture and Rebuild
  report committed files even if cleanup fails. Capture stops on interrupted
  validation, and Core enforces Bundle size limits before reading archive data.

* Check can verify a configured reference to a passphrase-protected SSH key when
  SSH Keys were excluded from Capture. The public envelope and adjacent public file
  must match. Check summary cards show only status and count, with diagnostics in
  Details by Category.

* Rebuild Preview counts the screenshot destination directory and the macOS
  save-location preference independently, including when either already matches.
  Its satisfied count now agrees with Check for the same selected requirements.
  Rebuild Result now recognizes verified directory evidence when unrelated changes
  were restored, while retaining separate verification of the location preference.

* Rebuild can restore missing Aliases and Functions to a qualified startup file
  that also loads unrelated Git-managed sources. Preview checks the proposed
  declarations and their load order before offering the append.

* Typed Shell Capture and Rebuild preserve quoted Zsh Aliases containing
  pipelines, escapes, multiple commands and deferred variables. Capture Selection
  places exclusion reasons beside the affected Alias or above the affected list.

* Capture Confirmation keeps counts in the included-item hierarchy. Check explains
  informational Shell coverage in category help. Rebuild Selection gives definition
  and Script counts the same primary contrast. The compact Rebuild confirmation
  refers to Preview and preserves per-file consent and separate secure import approval.
  Rebuild Result clears a superseded coverage warning when final Shell evidence
  resolves it, while keeping genuine failures visible.

* Typed Shell Check and Rebuild Preview recognize qualified unchanged declarations
  on the source Mac, including equivalent Function occurrences, independently of
  destination write eligibility. Runtime activation uncertainty is informational
  when every selected Shell requirement matches, preserving genuine warnings.
  Clean Capture results omit redundant saved Shell
  details while retaining actionable warnings.

* Explicitly selected Scripts can be restored from a managed source to a safe
  missing destination. Actual target ownership, independent consent, exact metadata,
  freshness and no-clobber protections remain enforced.

* Bundle inspection preserves portable Workspace evidence when typed Shell state
  is also selected, preventing a Core failure after publishing a valid mixed
  Bundle. Capture failures retain error semantics even after reported publication;
  Script counts and local path help use consistent contrast and prompt hover feedback.

* Native Capture now validates typed Shell files separately from legacy
  alias-associated Script requirements, avoiding false failure after a valid
  publication. Invalid published receipts preserve the Bundle and report the
  correct failure phase. Qualified Shell scope limitations remain informational;
  Script labels use concise filenames with full-path help.

* Non-Shell Capture inventories no longer require a Shell row. Legacy-only Alias
  selection retains whole-category compatibility, while typed selections keep
  exact IDs. Capture diagnostic logs retain known observation reasons and treat
  absent Restore/Check verification as expected.

* Operation Logs and Diagnostic Reports retain safe Shell/Check failure reasons,
  predicates and mutation-status evidence, prioritize failures over ordinary
  bounded records, and preserve qualified diagnostic domains without exporting
  private identifiers or source content.

* Capture omits comparison inventories for entirely unselected application
  categories. Partial selections retain full comparison provenance, and existing
  Bundle v1 files remain readable.
* Desktop Rebuild hides an empty Needs Attention summary while preserving real
  issues, unknown outcomes and Verification Not Run. Capture Review and Rebuild
  Preview omit empty numeric metric rows without changing selection or evidence.
* Recognize macOS 27.2 missing optional preferences without masking observation
  errors. Screenshots retains portable Bundle v1 destination semantics across
  macOS 15/26 legacy and macOS 27 screenshot-specific keys. Unknown backends and
  non-file targets retain explicit blocked diagnostics without losing independent
  Preview results. Native macOS 27.2 location Restore is accepted; real cross-platform
  screenshot-output qualification remains open.

* Capture accepts a Workspace Folder and Git checkout at the same validated
  destination, preserving both selected roles and their dependencies.
* Matching repositories with tracked symlinks or large ignored files no longer
  report false Unsupported; bounded safety checks remain for planned Git changes.
* Privacy-safe typed Workspace diagnostics retain specific causes. Successful
  topology Preview no longer generates a false Workspace category warning or
  treats unavailable Execute as a Preview failure.
* Restore Git clone now preserves bounded local SSH identity configuration and
  reports typed clone causes/native exit codes. Preview correlates repository Bundle
  identities with target paths even when ordering differs. Checkout preserves
  conflicting ignored/untracked files. Selected differing scalar Git settings in
  Bundle Restore are written, verified and converge to no-op without changing
  ordinary Bootstrap conflict behavior.
* Independent Restore retains failures/partial changes while continuing only where
  safe evidence permits: local Workspace folder failures, proven unchanged checkout
  refusals in disjoint ordinary repositories, confirmed terminated partial clones,
  macOS category failures and item-local unsupported/conflicting Casks. Folder errors
  still block repositories; unknown state and Stop still block further mutation.
* VS Code extension failures retain typed diagnostics without raw command output.
  Independent installs continue only for confirmed `network_reset` with fresh,
  unchanged inventory and the failed requirement still absent. Unknown errors and
  Verify failures stop; installed-ID evidence does not prove Extension Pack closure.
* Capture confirmation/publication use the same effective Cask-first scope and reject
  changed decisions. Malformed optional identity metadata remains unresolved without
  aborting unrelated work. Workspace observations remain selectable, filenames get
  exactly one `.mbt` suffix and result counts require publication evidence.
* Environment Status Cancel retains its reference; internal reporting/staging I/O
  failures no longer masquerade as an unavailable Bundle. Returning Appearance to
  System removes conflicting overrides. Native row/disclosure/checkbox geometry
  and result wrapping retain their assertions and accessibility semantics.
* SSH readiness catches selected configuration conflicts/observation failures before
  publication. Cask state classification no longer downloads PKG installers to infer
  payloads: insufficient local evidence stays unsupported/unverified.
* Homebrew application reads disable analytics/auto-update per process, avoiding
  detached telemetry without changing global preferences. Module-relative observers
  preserve configuration-path behavior; complete fixture dependencies and deterministic
  cancellation checks retain the production contracts.

### Security / Reliability

* Core technical logs use private per-invocation files, checked latest snapshots
  and restricted message content. Logging failures preserve workflow outcomes.
  Desktop diagnostics retain independent causes and scoped publication evidence.
  Core rejects contradictory Verification and Check summaries. Interrupted
  Verification stays distinct from a skipped check. Capture reports a cleanup
  failure after publication without first announcing success.
* Operation Logs detect missing and conflicting records in new histories.
  Quit gives pending logs time to finish. Diagnostic Reports put causes,
  recovery restrictions and separate activity and Verification counts before
  the timeline and flag missing evidence. They retain independent causes
  under repeated failures, distinguish Settings backup and replacement
  from later checks, and count a single SSH import once across both receipts.
  SSH Review reports accepted cancellation consistently. Check retains the
  underlying inventory failure when available.
* Durable owner-bound external-process admission is persisted before mutating
  Bootstrap launch. Parent crashes, interrupted mutations and unconfirmed completion
  retain the global re-entry fence, checked before stale-plan recomputation. Owned
  child termination alone cannot clear unknown consequences or report cancellation
  as safe success. Read-only paths neither create mutation journals nor clear them.
* Application clone, VS Code CLI and read-only observations use bounded owned-process
  waits/output cleanup. Clone numeric phase progress and Homebrew's three-minute
  no-progress watchdog retain distinct policies; absolute deadlines are not universal
  stall detection. Partial clone destinations are preserved and fenced, never cleaned.
* Formula/Cask lifecycle uncertainty remains durable across nested executors and
  failed observations. Privileged overlap protection, fresh ownership/admission and
  final Verification stay mandatory. The optional trace helper is reaped before
  Bootstrap exit and cannot manufacture a successful Restore outcome.
* The D1–D4/R5 implementation/integration queue is accepted. Representative
  Homebrew Repair → Verify → no-op and Tailscale 1.104.1 Clean Install gates passed;
  controlled macOS 27 Restore matched 37/37 saved values. These do not qualify
  universal Repair, visual effects, detached/privileged quiescence or recovery.
  [Qualification boundaries](docs/DESKTOP.md#recent-restore-qualification-and-performance)
  and [open tasks](TODO.md) remain explicit.

### Safety / Limitations

* Topology Restore requires Core's qualified execution path; ordinary CLI unpack
  remains unsupported. Read-only Status does not establish Restore eligibility or
  real-Mac Execute/E2E acceptance. Descriptor restoration is bounded to
  selected folder relationships; see the [Workspace contract](docs/toolkit/CONFIGURATION.md#vs-code-workspace-descriptor-restoration--phase-5).

## [3.4.0] - 2026-10-02

Completes the Core/CLI foundation before Stage 16 native Desktop development.
Stages 13–15 are complete; Desktop and distribution remain planned. Macseed 1.0
remains reserved for the first complete native Desktop product release.

### Added

* Global Verification with structured coverage, conformity and operation reporting,
  scope-aware readiness verdicts and verification of restored SSH identities.
* Explicit read-only Environment Comparison through `bs compare` and
  `./bootstrap.sh --compare`, plus Protocol V1 `environment_compare` for Environment
  Status. Informational extras require proven source completeness; no removal.
* Protocol V1 application interface for capabilities, Bundle inspection and
  structured Capture preparation/execution with inventory, selection and
  stale-input protection.
* Structured Restore preparation/execution with selected-item plans, plan-sensitive
  prerequisites, stale-plan rejection, progress/events, cancellation and production
  Verification projection. Operation outcomes remain separate from conformity.
* Application-mode Restore for Homebrew formulae, supported app-only casks,
  VS Code extensions, Git repositories and Mac App Store apps, using existing
  consumers and conflict protection.
* Secure SSH application Restore bridge with separate secret input, no-clobber
  identity import and verification before dependent repository clones.

### Changed

* Rebuilt canonical English documentation around Core, CLI and planned Desktop,
  consolidating Protocol V1 contracts and preserving historical releases.
* Added canonical regression/lint runners and macOS GitHub Actions validation,
  with isolated fixtures and a 35-suite regression baseline.

### Fixed

* Stabilized SSH passphrase handling and verified supported partial SSH profiles
  without weakening configuration conflict protection.
* Hardened Restore prerequisite handling, clean-Mac SSH preparation, Homebrew PATH
  activation and optional launcher handling.
* Corrected App Store comparison inventory handling and prevented Spotlight
  auto-indexing during comparison.
* Prevented Python bytecode pollution across regression suites and subprocesses,
  fixing the CI Environment Compare fixture failure.

## [3.3.0] - 2026-09-26

Macseed: Capture. Rebuild. Continue. Stage 12 / Bootstrap Bundle Capture &
Restore and secure SSH identity migration are released in this version.

### Added

* Added private Bootstrap Bundle v1 Capture/Restore orchestration over staged
  Discovery, Blueprint, Preview and Bootstrap, with optional encrypted SSH
  identities, narrow HOME path normalization, and recoverable local publication.
* Added Stage 12 v1 secure SSH identity list, encrypted export and validated
  no-clobber import as a separate CLI.
* Accepted integer and float representations of supported Dock size preferences
  in Discovery, Preview and Bootstrap after real Capture compatibility testing.

## [3.2.0] - 2026-09-24

Minor release completing the supported macOS settings expansion, adding
restricted Zsh, global Git and SSH client configuration restoration, and
strengthening Guided Workflow, launcher, Generated Configuration and Workspace
security contracts. Stage 11 was closed as Audited / Deferred; Secure Migration
remains planned future work and is not part of this release.

### Added

* Stage 10 is complete. Limited Zsh, global Git and SSH restoration are
  implemented; Apple Terminal remains deferred after the Stage 11 audit.
  Existing Homebrew restoration covers the core CLI scope. Additional tool
  managers remain deferred, and generic PATH/binary restoration is rejected.

* SSH configuration restoration now supports a private snapshot of simple,
  independent Host profiles. Blueprint, Preview and Bootstrap preserve existing
  target configuration, while clean-target Apply verifies a `0700` directory
  and `0600` config. Keys, credentials and learned trust are excluded.

* Global Git configuration now supports seven selected scalar settings,
  including `user.useConfigOnly` and `pull.ff`. Direct global provenance,
  conservative include/XDG ownership, unmanaged absent keys, conflict
  preservation, editor dependency checks, and precise Check → Apply → Verify
  keep unrelated target settings intact.

* Stage 10A: added a limited `.zshrc` snapshot with conservative Discovery
  exclusions, one Blueprint category, read-only Preview, and restore only when
  the target is absent. Generated shell data remains private and is never
  executed during inspection or verification.

* Stage 9E.6: completed Stage 9 macOS settings expansion by adding the stored
  `HideDesktop` bool preference to `macos-windows`. Preview describes whether
  Desktop items would be hidden or shown; Apply uses the existing typed Windows
  lifecycle without a process restart or a claim of visual-state verification.
* Stage 9 is complete. Natural Scrolling, wallpaper-click behavior, Dock Items,
  Menu Bar / Control Center and other private or version-sensitive candidates
  remain deferred to a future explicit compatibility or feature project.

* Stage 9E.3: narrowed `macos-trackpad` to the two reliable primary stored bool
  preferences `Clicking` and `TrackpadRightClick`. Trackpad Apply now performs a
  final stored-state Check without process restart or external-device writes.
* Removed unreliable tracking-speed restoration from the supported Trackpad
  contract. Stale generated `com.apple.trackpad.scaling` records are rejected
  before inspection or mutation and can be refreshed through Discovery.

* Stage 9E.1: expanded `macos-dock` from nine to eleven settings with
  `launchanim` and `mru-spaces`, retaining one Dock restart only after writes.
* Added `macos-windows` with four typed `NSGlobalDomain` preferences, strict
  title-bar/tab enums, stored-value Preview/Verify, and no process restart.
  Legacy Blueprints keep the new category disabled until explicitly migrated.

* Stage 9D: expanded `macos-keyboard` from two to nine supported settings with
  press-and-hold, keyboard UI mode, automatic capitalization/spelling/period
  substitution, and smart quote/dash substitution. `AppleKeyboardUIMode` uses
  the existing integer contract without a new range; six new keys use bool.
* Keyboard Apply performs a final Check of all managed preferences after typed
  writes/read-back. Preview and Bootstrap require no process restart; repeated
  identical runs perform no writes.

* Stage 9C: expanded `macos-dock` from five to nine supported settings with
  `orientation` (`left/bottom/right`), `mineffect` (`genie/scale`),
  `minimize-to-application`, and `show-process-indicators`. Discovery omits
  unsupported scalar enums with a warning; consumers reject invalid generated values.
* Dock Apply restarts Dock only after actual preference writes, then performs a
  final managed-state Check. No-op and repeated identical runs do not restart Dock.

* Stage 9B: added six Finder preferences, bringing support to 13 settings in the
  existing `macos-finder` category: hidden files, new-window target, Desktop hard
  disks/external disks/servers, and filename-extension change warnings.
  `NewWindowTarget` accepts only `PfCm/PfVo/PfHm/PfDe/PfDo/PfAF`; Discovery omits
  unsupported scalar targets with a warning, while consumers reject them.
* Finder Apply restarts Finder only after actual writes and performs a final
  managed-state Check after restart; no-op Apply does not restart Finder.

* Added the repository-owned `bs` launcher with `workflow`, `discover`,
  `blueprint`, `preview`, `bootstrap`, and `check` commands, plus an idempotent
  PATH symlink installer that refuses conflicting existing `bs` entries.
  Bootstrap now runs that installer through a `Check → Apply → Verify`
  self-setup lifecycle; the installer remains available for manual repair.
* Added `--workflow`: Generated Configuration readiness check, optional or
  required Discovery, required Blueprint Save, automatic Preview, and explicit
  Bootstrap confirmation when planned changes exist.
* Added immediate `q` / `Q` cancellation at every Blueprint prompt, including
  nested Edit prompts. Cancellation preserves the saved Blueprint and stops a
  Guided Workflow before Preview and Bootstrap.
* Guided Workflow now finishes without a Bootstrap prompt when Preview reports
  zero planned changes, while preserving Preview warning and error semantics.

### Fixed

* Stage 9A: validate current macOS category/domain/key/type records and reject
  duplicates, unsafe scalar bytes and malformed candidate files before Discovery
  publication or Bootstrap mutation. Preserve final records without a newline.
* Retain macOS Changed accounting after successful writes followed by failed
  Verify or restart, without reporting false success.
* Prepare and verify the generated Screenshot destination instead of creating
  an unrelated hard-coded directory. Detect directory-only changes in Check,
  Preview and Guided Workflow; restart SystemUIServer only for preference writes.
* Validate Screenshot paths before Bootstrap startup mutations; preserve existing
  directories, reject unsafe paths, and never create a missing outside-HOME tree.

### Changed

* Removed unused static `SCREENSHOTS_DIR`; generated location is the sole source.
* Prioritized Stage 9 macOS Coverage Expansion. Global Verification is
  Future / Optional. Trackpad
  float support remains deferred; Stage 9A retains the existing integer contract.

## [3.1.0] - 07.09.2026

Minor release adding a complete read-only Preview of the selected Bootstrap
scope and strengthening the lifecycle guarantees that Preview relies on.

### Added

* Added `--dry-run` as an exclusive execution mode with read-only startup,
  Blueprint-aware selection, status `0 / 1 / 2`, and a Preview Summary using
  Modules Inspected, Warnings, Errors, and Duration.
* Added planned actions for Homebrew formulae and casks, App Store applications,
  VS Code extensions and settings, Git configuration, Workspace folders,
  repository clones and branch switches, and typed macOS settings.
* Added macOS plans for the existing Screenshots directory action and required
  Finder, Dock, and SystemUIServer restarts.

### Changed

* Preview reuses production validation, selection, and inspection helpers.
  Planned changes remain successful observations rather than warnings and do
  not affect Bootstrap Changed-state accounting.
* Bootstrap startup validates Blueprint and selected required generated input
  before prerequisite or target-state mutation.
* Discovery Summary now uses Discovery-specific Modules Processed, Warnings,
  and Errors labels while Check and Bootstrap summaries retain their contracts.

### Fixed

* Corrected generic `Check -> Apply -> Verify` propagation so Apply failures
  cannot be hidden by a later Check.
* Hardened formula, cask, App Store, VS Code extension, VS Code settings, and
  Workspace consumers against malformed input, observation failures, false
  success, partial inspection, and missing post-Apply verification.
* App Store presence checks now use exact numeric IDs; cask verification checks
  every supported artifact target.
* Workspace folder, clone, and branch restoration now verify retained mutations
  and preserve accurate Changed state across later failures.

### Safety / Reliability

* Preview performs no target-state mutation: it skips `sudo` authentication,
  installers, configuration writes, filesystem restoration, macOS defaults
  writes, and process restarts. Internal Toolkit logging and temporary
  validation files remain allowed.
* Homebrew prerequisite inspection distinguishes confirmed absence from an
  observation error, preventing inspection failures from entering the installer
  path.

### Tests / Documentation

* Added focused lifecycle coverage across Applications, VS Code, Workspace,
  macOS, startup, and Blueprint behavior.
* Added real-entrypoint Preview integration coverage with mutation spies,
  target-state snapshots, mixed-domain plans, stable output, warning/error
  propagation, and terminal/logger Summary parity.
* Updated CLI, configuration, architecture, agent, roadmap, and user guidance
  for the completed Preview contract. Global Verification remains planned.

## [3.0.0] - 18.08.2026

Major release introducing **Blueprint** as the selection layer between
Generated Configuration and Bootstrap, together with reliability hardening
across Discovery, Bootstrap, Workspace, Git, Applications, and macOS Settings.

The current Toolkit workflow is:

```text
Discovery
    ↓
Generated Configuration
    ↓
Blueprint
    ↓
Bootstrap
````

Blueprint is optional. Without a local Blueprint, Bootstrap preserves the
legacy all-inclusive behavior.

### Added

#### Blueprint

* Added Blueprint as a separate selection layer between Generated Configuration
  and Bootstrap.
* Added local `config/blueprint.conf`.
* Added Blueprint parser and validation.
* Added item-level selection for:

  * Homebrew Packages;
  * Homebrew Casks;
  * App Store applications;
  * VS Code Extensions;
  * Workspace Folders;
  * Git Repositories.
* Added category-level selection for:

  * Git Configuration;
  * VS Code Settings;
  * Finder;
  * Dock;
  * Keyboard;
  * Trackpad;
  * Screenshots.
* Added interactive Blueprint creation and editing through `--blueprint`.
* Added All, None, and Edit modes for discovered item groups.
* Added numeric, comma-separated, space-separated, range, and mixed-range
  selection.
* Added pagination for larger item groups.
* Blueprint selector pages now display up to 20 items.
* Added loading and editing of an existing Blueprint.
* Added safe cancellation without modifying the existing Blueprint.
* Added `config/blueprint.example.conf`.
* Blueprint remains local and is excluded from Git.

#### Regression Testing

* Added focused regression harnesses for Blueprint parser and validation.
* Added focused regression harnesses for the interactive Blueprint selector.
* Added Blueprint-aware Bootstrap regression coverage.
* Added focused Application Discovery and Bootstrap consumer regression tests.
* Added Homebrew Discovery regression coverage.
* Added Git Generated State regression coverage.
* Added macOS Discovery and Bootstrap regression coverage.
* Added Workspace Discovery regression coverage.
* Added Workspace Bootstrap regression coverage.
* Added Workspace Folders regression coverage.

---

### Changed

#### Architecture

* The implemented Toolkit workflow is now:

```text
Discovery
    ↓
Generated Configuration
    ↓
Blueprint
    ↓
Bootstrap
```

* Generated Configuration remains the owner of machine-specific observed
  values.
* Blueprint owns Desired Selection and restoration scope.
* Blueprint does not copy, own, or rewrite discovered values.
* Bootstrap combines Blueprint selection with Generated Configuration values.
* Without Blueprint, Bootstrap preserves legacy all-inclusive processing.
* The existing module-level lifecycle remains `Check → Apply → Verify`.
* Global Verification remains a planned future capability.
* Dry-run / Preview remains planned and is not part of the 3.0.0 release.

#### Discovery

* Discovery exporters now use safe publication for Generated Configuration.
* New generated state is published only after successful observation,
  validation, and serialization.
* A handled observation, serialization, or publication failure preserves the
  previous valid generated file.
* Most generated files are published independently.
* Workspace derived files:

  * `folders.conf`;
  * `repositories.conf`;
  * `vscode-workspaces.conf`;
  * `inventory.conf`
    are published as one grouped snapshot.
* Observation failures are no longer automatically interpreted as component
  absence.

#### Git Configuration

* `config/generated/git.conf` now uses native Git config format.
* Supported generated Git values are read through
  `git config --file ... --no-includes`.
* Generated Git configuration is never executed through `source` or `eval`.
* Generated Git state is limited to supported global Git configuration keys.
* Git Generated State validation has been hardened.

#### Bootstrap

* Bootstrap now supports Blueprint-aware item and category filtering.
* Required generated input is validated before the first mutation where
  required by the selected scope.
* Observation semantics were hardened to distinguish:

  * present state;
  * absent state;
  * observation failure.
* Application consumers no longer interpret failed state checks as missing
  applications.
* Workspace Bootstrap validates required generated input before mutation.
* Existing Git repositories are validated before branch restoration.
* Repository remote URLs are verified against Generated Configuration.
* Branch restoration is performed only for clean repositories with matching
  remotes.
* Existing repository data and Git remotes are not rewritten when validation
  fails.
* macOS Bootstrap consumers now validate supported generated values by type.
* Added post-write verification for supported macOS Settings.
* Status propagation for `0 / 1 / 2` has been hardened.
* Bootstrap Summary now reflects Blueprint selection.
* Warning and error states no longer produce false success in the final
  lifecycle result.

#### Blueprint Selector

* Increased Blueprint selector page size from 10 to 20 items.
* Global item numbering is preserved across pages.
* Next and Previous navigation remains available for larger lists.
* Existing checkbox state is preserved when editing a Blueprint.

---

### Fixed

#### Discovery

* Fixed loss of previous valid Generated Configuration after handled Discovery
  failures.
* Fixed unsafe publication paths where incomplete observed state could replace
  previously valid generated state.
* Fixed handling of observation failures that could otherwise be interpreted
  as empty state.

#### Applications

* Fixed Application consumers treating failed installed-state checks as
  application absence.
* Fixed unsafe apply decisions caused by ambiguous observation results.

#### Git Configuration

* Fixed validation of malformed or unsupported Git Generated State.
* Fixed Git configuration read and apply error handling.
* Fixed unsafe interpretation of generated Git configuration.

#### Workspace

* Fixed Workspace Bootstrap validation so missing, unreadable, or malformed
  required generated input fails before the first mutation.
* Fixed repository validation and branch restoration warning propagation.
* Existing repositories with mismatching remotes are left unchanged.
* Repositories with uncommitted changes are not switched to another branch.
* Processing continues for remaining repositories when an individual
  repository requires manual attention.

#### macOS Settings

* Fixed validation of generated macOS values before apply.
* Fixed handling of unsupported or malformed typed values.
* Added verification of supported settings after write.
* Fixed cases where an apply operation could report success without confirming
  the resulting state.

#### Lifecycle and Summary

* Fixed propagation of warning and error statuses through Bootstrap lifecycle.
* Fixed false-success final Bootstrap results.
* Fixed Summary behavior so warning and error conditions are reflected
  correctly.

---

### Documentation

* Architecture documentation was aligned with the implemented
  Discovery → Generated Configuration → Blueprint → Bootstrap model.
* Configuration documentation was aligned with Observed State, Desired
  Selection, Generated Configuration, and Blueprint ownership.
* The distinction between local module Verify and planned global Verification
  was clarified.
* CLI Output and Logging documentation was consolidated.
* Quick Start was updated to the current supported workflow.
* Project documentation was simplified by removing obsolete and duplicated
  documents.
* Vision was updated while preserving the long-term project direction.
* Roadmap and TODO were aligned with the implemented 3.0.0 state.
* Module-level documentation was aligned with current production behavior.
* VS Code Workspace metadata Discovery remains implemented, while
  `.code-workspace` restoration remains outside production Bootstrap
  orchestration.

---

## [2.0.1] - 13.08.2026

Stabilization release after **2.0.0 Stable**.

### Added

#### Logging

* Added support for separate history log files for each Toolkit mode.
* Logs now automatically receive a prefix depending on the mode:

  * `bootstrap-YYYY-MM-DD_HH-MM-SS.log`
  * `check-YYYY-MM-DD_HH-MM-SS.log`
  * `discover-YYYY-MM-DD_HH-MM-SS.log`
* Added a unified `logs/latest.log` containing the latest Toolkit run.
* Added a timestamp to each log-file entry.
* Added handling of Toolkit interruption through `INT` and `TERM`.
* When Toolkit is interrupted, the log is correctly closed with the
  `Interrupted` status.
* Added protection against closing Logger more than once.

#### Module Lifecycle Logging

* Added logging for the start of each module execution.
* Added logging for each module execution result.
* Added logging of the `MODULE_CHANGED` state.
* Added recording of the following results:

  * `SUCCESS`
  * `WARNING`
  * `ERROR`
  * `UNKNOWN`
* Added equivalent logging for configuration modules.

#### Configuration

* Added a policy excluding `config/generated/` from Git.
* Generated Configuration is now treated as machine-specific configuration.
* Generated Configuration continues to be used locally for
  Discovery → Bootstrap, but must not be included in the public repository.

---

### Changed

#### Logging

* Logger is now initialized before the first informational Toolkit message.
* Mode is determined centrally for all supported modes:

  * `Check`
  * `Bootstrap`
  * `Discovery`
* Improved separation between Compact and Verbose Output.
* Detailed output continues to be controlled through `detail()`.
* Logger shutdown is centralized through `close_logger()`.
* Summary and final execution parameters are written to both history-log and
  `latest.log`.

#### Module Lifecycle

* `run_module()` is now centrally responsible for:

  * running the module;
  * counting checked modules;
  * determining state changes;
  * counting Installed / Skipped;
  * handling Warning / Error;
  * logging the result.
* `run_configuration()` now follows the same module lifecycle principle.
* Module Lifecycle logging no longer depends on an individual module.

#### Configuration

* Local machine-specific Generated Configuration is no longer part of the
  public Git state of the project.
* Git configuration was cleaned of personal user values:

  * `GIT_USER_NAME`
  * `GIT_USER_EMAIL`
* The public version of `config/git.conf` no longer contains personal Git
  identity settings.

---

### Fixed

#### Logging

* Fixed history-log creation for `--check`.
* Fixed history-log creation for `--discover`.
* Fixed history-log creation for `--bootstrap`.
* Fixed updating `logs/latest.log` after Toolkit completion.
* Fixed logging shutdown when the process is interrupted.
* Fixed the absence of a unified completion status in an interrupted log.
* Fixed Logger initialization before the first `info()` call.

#### Module Lifecycle

* Fixed the absence of unified result logging in `run_module()`.
* Fixed missing `MODULE_CHANGED` logging for modules.
* Fixed handling of an unknown module return code.
* Fixed result logging in `run_configuration()`.
* Fixed consistency of Installed / Skipped / Warnings / Errors statistics.

#### Workspace

* Fixed a situation where Bootstrap displayed Git branch mismatch warnings
  after switching the working project from `feature/mac-blueprint` to
  `develop`.
* Generated Workspace Configuration now correctly reflects the current working
  branch after running Discovery.
* Bootstrap continues processing remaining repositories when an individual
  repository requires manual attention and finishes Workspace with a warning.
* Missing or unreadable Workspace configuration now correctly returns a
  warning.
* Failure to create a Workspace folder now returns an error.

#### Exit Codes

* CLI now returns the final execution status:

  * `0` — success;
  * `1` — warning;
  * `2` — error.
* Error has priority over warning in the final Toolkit status.
* A preflight error now terminates Toolkit with exit code `2`.

#### Bootstrap Apply

* Git configuration now checks apply errors and the result of final
  configuration verification.
* Applying VS Code Settings now reports errors when creating the directory,
  backing up settings, or copying settings.

---

### Documentation

* Project documentation was aligned with the current architecture after the
  2.0.0 release.
* Documented that `config/generated/` contains machine-specific data and must
  not be included in the public repository.
* Documented the current model:
  **Discovery → Generated Configuration → Bootstrap**.
* Documented the separation between the current Toolkit implementation and
  future architectural stages.
* Added the implementation plan for a separate **Dry-run Mode**.
* Dry-run is considered the next stage before further development of the
  Blueprint approach.
* Documented the need for further Summary improvements for `--discover` mode.

---

## [2.0.0] - 09.08.2026

First stable Toolkit version based on the
**Discovery → Generated Configuration → Bootstrap** architecture.

### Added

#### Discovery Engine

* Added a complete Discovery Engine.
* Added automatic analysis of the current macOS working environment.
* Added discovery of Homebrew Packages and Casks.
* Added discovery of App Store applications.
* Added Git Configuration export.
* Added discovery of VS Code Extensions and Settings.
* Added Workspace structure discovery.
* Added discovery of Git Repositories and their metadata.
* Added Workspace Inventory.
* Added automatic configuration generation in `config/generated/`.

#### Workspace Bootstrap

* Added Workspace Bootstrap.
* Added Workspace structure restoration.
* Added Git Repository restoration.
* Added Remote URL verification.
* Added current Git branch verification.
* Added working Git branch restoration.
* Added Workspace Bootstrap integration with Generated Configuration.

#### Configuration

* Added a unified Configuration Engine.
* Bootstrap was migrated to use Generated Configuration.
* Removed duplication of user settings between Discovery and Bootstrap.
* Established the principle:

```text
Discovery
    ↓
Generated Configuration
    ↓
Bootstrap
```

#### CLI & Output

* Added a complete `--verbose` mode.
* Added compact output mode by default.
* Added a unified detailed-output mechanism through `detail()`.
* Discovery displays discovered objects in Verbose Mode.
* Added information about generated configuration files being created.
* Summary was adapted to the Toolkit execution mode.

---

### Changed

#### Architecture

* Toolkit moved from primarily manual configuration to the
  **Discovery → Generated Configuration → Bootstrap** model.
* Generated Configuration became the primary data source for Bootstrap.
* Workspace was separated into dedicated Discovery and Bootstrap areas.
* macOS Settings configuration was migrated to Generated Configuration.
* Documentation was revised to reflect the target project architecture.

#### Output

* Unified Compact and Verbose Mode behavior.
* Discovery modules use a unified informational message format.
* Removed unnecessary output duplication.
* Summary now correctly reflects the execution mode:
  Discovery, Bootstrap, or Check.

---

### Fixed

* Fixed App Store Discovery format in Generated Configuration.
* Fixed App Store application display in Verbose Mode.
* Fixed Verbose Output for VS Code Discovery.
* Fixed Verbose Output for Workspace Discovery.
* Fixed repeated Dock Discovery import.
* Fixed minor Workspace Discovery issues.
* Fixed general Summary text for different Toolkit modes.
* Fixed Generated Configuration compatibility with the format used by
  Bootstrap.

---

### Documentation

* Reworked the main project README.
* Updated architecture documentation.
* Updated ROADMAP.
* Updated TODO.
* Documentation was separated by purpose.
* Documented the target Toolkit development model.
* Documented the separation between the current implementation and future
  architectural stages.

---

## [1.1.0] - 04.08.2026

### Added

#### Core

* Added modular Toolkit architecture.
* Added unified logging system (`INFO`, `OK`, `WARN`, `ERROR`).
* Added check mode (`--check`).
* Added Bootstrap mode (`--bootstrap`).
* Added `--help`.
* Added `--version`.
* Added Toolkit startup screen displaying version and operating mode.

#### Homebrew

* Automatic Homebrew installation.
* Installed Homebrew verification.
* Automatic installation of CLI packages from the configuration file.
* Automatic installation of GUI applications (Casks) from the configuration
  file.
* Support for `brew install --cask --adopt` for existing applications.
* Added automatic Homebrew Cask restoration.
* Added result verification after installation (Verify After Apply).

#### Git

* Git installation verification.
* Automatic Git configuration.

#### SSH

* SSH configuration verification.

#### Terminal

* Terminal readiness verification.

#### App Store

* Added Mac App Store support through `mas`.
* Automatic application installation from `config/appstore.conf`.
* Verification of already installed applications before installation.

#### VS Code

* VS Code CLI (`code`) availability verification.
* Automatic extension installation from `config/vscode-extensions.conf`.
* Verification of already installed extensions.
* Automatic installation of missing extensions only.
* Automatic application of `settings.json`.
* Backup of existing VS Code settings.
* Verification that settings are current before applying them.

#### macOS

* Added modular Finder configuration.
* Added modular Dock configuration.
* Added modular Keyboard configuration.
* Added modular Trackpad configuration.
* Added modular Screenshots configuration.
* Added idempotent verification of current settings before applying changes.

#### Configuration

* Added configuration files:

  * `brew-packages.conf`
  * `brew-casks.conf`
  * `appstore.conf`
  * `vscode-extensions.conf`
* Added `settings/` directory.
* Added VS Code settings templates.

#### Project

* Added unified project structure.
* Added support for separate modules.
* Added separation into:

  * `modules`
  * `config`
  * `settings`
* Added `TODO.md`.
* Added `macos.sh` module.
* Added macOS settings export scripts.
* Added macOS settings analysis scripts.

#### Output

* Added `--verbose` mode.
* Added compact output mode by default.
* Added detailed output support (`detail()`).
* Added Quiet Mode for installation operations.
* Added final Summary with extended statistics.

---

### Changed

* Completely reworked the Toolkit command-line interface.
* Unified the style of all Toolkit modules.
* Unified function naming.
* Unified the `MODULE_CHANGED` principle.
* Significantly reduced Toolkit output volume.
* Implemented Compact / Verbose modes.
* All install modules were migrated to Quiet Mode.
* Improved project structure.
* Improved code readability.
* Updated project documentation.
* Toolkit moved to stable version `1.1.0`.

---

### Fixed

* Fixed Summary statistics calculation.
* Fixed changed-module detection logic.
* Fixed Homebrew Cask handling after manually removing applications.
* Fixed automatic restoration of missing Homebrew Casks.
* Fixed Homebrew Cask installation result verification.
* Fixed App Store application installation logic.
* Fixed VS Code extension verification logic.
* Fixed VS Code settings application logic.
* Fixed Finder checks.
* Fixed Dock checks.
* Fixed minor Bootstrap issues.

---

## [1.0.0] - 03.08.2026

First stable release of Mac Bootstrap Toolkit.

### Added

#### Core

- Added the initial modular Toolkit architecture.
- Added a unified status system using `INFO`, `OK`, `WARN`, and `ERROR`.
- Added system check mode (`--check`).
- Added full Bootstrap mode (`--bootstrap`).
- Added `--help`.
- Added `--version`.

#### Preflight

- Added Internet connectivity checks.
- Added Xcode Command Line Tools checks.
- Added macOS version compatibility checks.
- Added administrator privilege checks.

#### Homebrew

- Added Homebrew availability checks.
- Added automatic Homebrew installation.
- Added Homebrew package installation.
- Added Homebrew Cask installation.

#### Git

- Added Git installation checks.
- Added Git configuration checks.
- Added automatic Git configuration.

#### SSH

- Added SSH configuration checks.

#### Terminal

- Added Terminal readiness checks.

#### App Store

- Added App Store application installation through `mas`.
- Added checks for already installed App Store applications.

#### VS Code

- Added VS Code extension installation.
- Added `settings.json` application.
- Added backup of existing VS Code settings.
- Added checks for already current VS Code settings.

#### macOS

- Added Finder configuration.
- Added Dock configuration.
- Added Keyboard configuration.
- Added Trackpad configuration.
- Added Screenshots configuration.
- Added idempotent application of supported macOS settings.

### Changed

- Finalized the initial Bootstrap framework.
- Standardized the Bootstrap modules in English.
- Established the first stable modular project structure.
- Established idempotent configuration as a core Toolkit principle.

### Documentation

- Finalized the Roadmap for the first stable release.
- Updated Quick Start requirements for supported macOS, Internet access, and
  administrator privileges.
- Marked version 1.0.0 as the first stable Mac Bootstrap Toolkit release.
