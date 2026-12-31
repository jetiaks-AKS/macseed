# Macseed Desktop

Native SwiftUI Desktop is a development client of the same **Core/CLI 3.4.0** as
`bs`: **Capture → Rebuild → Verify**. Real Capture, Restore Prepare/Execute,
Bundle-backed Environment Status and its Restore handoff are implemented. Visually
accepted Home, Capture, Restore, Environment Status, Settings/About and Stage 16J
diagnostics are the current foundation. Native UI Alignment is **Visually Accepted**
by explicit user approval on **2026-11-02**. Stage 16 functional implementation
is complete. Remaining Native, lifecycle, security and packaged clean-Mac
qualification stays open. Stage 16H identity acceptance is recorded under
[Secure interactions](#secure-interactions).

This document owns native presentation, interaction and runtime boundaries.
[Protocol V1](core/APPLICATION-INTERFACE.md) owns operations, selection, prerequisites,
records and secret input. Desktop consumes structured facts, never CLI/log text or
a second Swift implementation of Core behavior. Normal launch checks real Core
capabilities; samples exist only in explicit DEBUG design-preview mode.

Assisted App Store Restore is current: select requirements, install manually in
Apple App Store, then refresh Core verification. Confirmed Cask/App Store identity
overlap uses Cask-first precedence; unresolved evidence retains both requirements.
Automatic MAS install/helper paths are retired; `archive/mas-automatic-restore-v4`
is historical research material requiring a separate explicit decision.

**Desktop CI validation is COMPLETE** at `411cd712` / [CI #108](https://github.com/jetiaks-AKS/macseed/actions/runs/40287367098),
including all eight suites, both Restore subsets and native PresentationTests.
[Contributing](../CONTRIBUTING.md#focused-feedback-and-ci) owns mandatory Core +
Desktop + `validate` gates and measured CI timings. [Roadmap](../ROADMAP.md#current-practical-execution-order)
owns stage status/order and Workspace Phase 6 acceptance. The historical CI milestone
does not assert current HEAD success; [TODO](../TODO.md#consolidated-testci-stabilization)
tracks known test debt.
[Desktop development](../desktop/Macseed/README.md) owns build, launch and test commands.

## Implemented runtime boundary

Desktop resolves an explicit development runtime descriptor or future relative
bundled resources, launches one owned Core process group per request and consumes
validated JSONL separately from stderr. It preserves V1 identifiers, sequence,
phase and additive metadata. Missing runtime/protocol failure is typed and never
falls back to samples. Development descriptors bind absolute Core/Python paths;
future bundled paths remain within resources after symlink resolution. HOME is the
real user's home; PATH/environment are controlled, optional Homebrew locations do
not require installation. Private operation directories are removed after owned
process termination. See [runtime preparation](../desktop/Macseed/README.md#runtime-preparation).

Transport validates envelopes/version, operation ID, increasing sequence, framing,
lifecycle and terminal/exit consistency. Unknown fields/events are preserved, never
interpreted as completion. Stdout JSONL and stderr drain separately; stderr retains
only byte count/read error, never raw persisted/rendered text. Runtime retains at
most 256 history events with explicit truncation and keeps the latest result;
validated records reach the independent log before eviction. JSONL limits are
64 MiB per event and 256 MiB per operation, distinct from Core's per-record limits.
Cancellation signals the owned root group with bounded TERM/KILL escalation;
Core owns its tool groups, so forced root termination cannot prove all effects settled.
The native outcome records whether a process actually launched. A client encoder
rejection (`request_too_large`) is Failed Before Launch, with no Core terminal or
Verification, in the existing Operation Log/Diagnostic Report presentation. Older
logs with this client-only code are also identifiable; missing events or a generic
interruption alone never prove that launch did not occur.

This boundary is implemented, not packaged clean-Mac proof. Core's root-relative
logs/config require a private writable workflow workspace before signed-resource
workflow qualification; current bundled resolution rejects those writes. Selected
Secure Capture, selected Secure Restore Execute and authenticated secure Preview
comparison open the same 16H socket bridge. `restore_prepare` and ordinary
operations do not open a secret channel.
Handled cancellation retains Core evidence; forced termination without a terminal
event is interruption with unknown effects, never rollback or item-boundary stop.
Diagnostic persistence and Result presentation are implemented; broader completion
and native lifecycle qualification remain open.

## Window and navigation

Use one main window with **Home**, **Capture**, **Rebuild** and
**Check** in the sidebar. These are the user-facing names for the
Capture, Restore and Environment Status workflows; operational terminology and
internal identifiers retain their meaning. An operation detail view belongs to
the active flow. In Settings → Operation Logs, **Open Operation Logs** brings
the shared viewer forward. Results and terminal failures/cancellations offer
View Log for their own operation when its journal exists.
Ordinary Capture Review/confirmation and Restore
Selection/Preview omit the local link. A failed Prepare retained on an intermediate
screen may expose only its matching operation's journal; Settings history remains available.
Use native file dialogs, accessible controls, text plus icons for status, and
keyboard navigation. Never rely on color alone.

Startup reads Homebrew availability. When the
[Homebrew reminder gate](#homebrew-setup--implemented-visually-accepted) applies,
the dedicated setup window precedes Home; continuing or dismissing it starts no
workflow. Installation requires explicit initiation and hands a verified package
to standard macOS Installer, or opens the manual Terminal route. Home exposes
Capture, Rebuild and Check, a short explanation of supported environment state,
and **Ready** when its Core/runtime capability check succeeds. Launch does not
automatically scan, rebuild, compare, install Homebrew or request administrator
authentication.
Capability failure shows **Needs Attention**, with launch/runtime guidance and
**Check Again**. Capability availability is not readiness for a selected Restore.

Each destination uses one stable content area whose state changes, with one
primary action, inline status blocks, expandable rows and disclosure groups.
Logical Core phases are not separate screens. Review, selection, Preview and
prerequisites share that area; short focused interactions use sheets, and alerts
are reserved for justified explicit decisions. If the user can safely complete the
task without another screen or dialog, do not add one.
Keep only one Core operation active per application instance; disable competing
starts and offer return to the active operation. Navigating away must not silently
cancel or detach it. Closing during work offers Keep Working or the applicable
Cancel / Stop Rebuild action; wait for owned-process termination before closing. No background daemon or
persistent resumable job is introduced.

## Shared design system — approved foundation and functional consistency

Macseed Minimal Premium is the accepted foundation. Shared domain/item rows,
status vocabulary, spacing, disclosures and accessibility use the same presentation
model across **Preview → Rebuild → Verification → Result**. Remaining 16I/16K
accessibility and edge-case qualification does not reopen accepted functional UI.

Restore's reference hierarchy is **Domain → Items**. The top attention summary
owns only affected areas and counts, with warning icons; it has no item-detail
disclosure. [Prerequisites](#prerequisites-and-consent) separately explain execution
requirements through compact actionable rows; satisfied sections are omitted.
The lower domain sections own concrete items and short user-facing reasons. Technical
diagnostics belong in the existing Operation Log, without workflow disclosures or copy
fallbacks. Across Capture, Restore and Environment Status, keep one short explanation
(and a second sentence only for a necessary action or blocking consequence). Group shared
prerequisites only by compatible domain, scope, reason and action; preserve independent
item problems and item counters. Repeated records are not separate user actions.
Retain truthful Needs Attention versus Unverified evidence in all phases.

<a id="planned-product-grouping--not-implemented"></a>

## Product grouping — native UI alignment accepted

The approved [Product Direction](PRODUCT-DIRECTION.md#4-native-desktop-presentation-direction--planned-not-implemented)
and revised impact audit retain the three destinations and accepted native foundation.
GUI realignment uses the shared Desktop-only `WorkspacePresentationTaxonomy`.
Capture and Restore were explicitly approved on **2026-11-01**; the full native
interface is **Visually Accepted** on **2026-11-02**, including Home, Sidebar,
Settings/About and Environment Status. Restore includes Selection, Preview,
Progress and the outcome-specific Result;
the [native UI contract](#macseed-native-ui--design--interaction-contract) records
the current implementation and its approval boundaries.
The approved target grouping is:

- **Applications & Tools:** App Store, Homebrew Applications and Homebrew Packages.
- **macOS Settings:** existing supported domains and only subsequently qualified additions.
- **Application Extras → VS Code:** collapsible application group; Extensions retain
  item selection and Settings retains whole-category selection.
- **For Experienced Users (Selection only, awaiting visual review):** four equal
  sibling groups: **Git** (Configuration, Repositories / Worktrees), **SSH**
  (Configuration, SSH Keys), **Workspace** (Folders, VS Code Workspace), and
  **Shell** (Aliases & Functions; legacy snapshots under Shell Settings). Each has an orange title, leading disclosure and
  native aggregate checkbox/status. Child categories remain independent. This
  projection does not change the shared taxonomy or any read-only screen.

Descriptors are **HIDE / FREEZE** from ordinary UX, with explicit developer Capture
and Restore selection, default OFF. Preserve Core/tests/Bundle V1 and legacy
Restore/Verification/Status; never select dependencies automatically. Workspace
Folders retains its Core domain and explicit selection contract, OFF. Capture Review
keeps **Folders** directly reachable in Workspace, including folder-only Capture.
Restore exposes captured folders in Workspace, including folder-only Bundles.
Neither feature introduces general content transfer.

Selection defaults, scoped masters and independent disclosure are defined once in
the [Capture](#capture-review--selection-and-disclosure) and
[Restore Selection](#restore-selection--visually-accepted) contracts below.
Status compares the complete saved reference, including developer requirements.

**Workflow boundary:** canonical developer names and category icon colors apply
across workflows. Four developer headings are used in Selection, Capture Confirmation
and Rebuild Preview; only Selection has group checkboxes and contextual help.
Capture Result retains its publication summary; Rebuild Progress/Result retain flat
ordered category rows under **Standard Setup** and **For Experienced Users** section
headings. Environment Status retains static section headings and expandable
diagnostic categories, without Selection parent accordions. Grouping adds no requirements
or counts. Core IDs, Bundle ceilings, default selection and cancellation baselines are
unchanged; edits still require fresh preparation.
No new application adapter, placeholder or separate engine is introduced.
[Roadmap](../ROADMAP.md#current-practical-execution-order) owns sequence.

## Macseed Native UI — Design & Interaction Contract

This section owns the reusable visual and interaction contract, checked against
the **local implementation on 2026-11-06**. Local source, successful builds and
fixture screenshots establish implementation evidence, not visual acceptance or
packaged qualification. Product grouping remains governed by the decisions above;
this contract does not authorize another workflow's redesign. The workflow sections
below own preparation, consent, execution and re-entry; they link here for UI rules.

### Approval boundaries

| Status | Scope |
|---|---|
| **Implemented — Visually Accepted** | The Capture baseline, explicitly approved by the user on **2026-11-01**: Unified Accordion, scoped native masters/disclosures, shared hierarchy, read-only Confirmation and minimal Result. Existing native foundation and scoped selection contracts remain accepted. |
| **Implemented — Visually Accepted** | Restore Selection, Preview, Progress and Result, explicitly approved by the user on **2026-11-01**. Acceptance includes the Bundle-scoped accordion and defaults, detailed read-only Preview, flat Progress/Result lists, completed Result labels/filtering and the corrected Stopped Result described below. |
| **Implemented — Visually Accepted** | Environment Status: static section headings, expandable diagnostic categories, full matching/difference/attention visibility and adaptive numeric-badge columns. Explicit final approval: **2026-11-02**. |
| **Implemented — Visually Accepted** | Home, Sidebar, compact General Settings, native About and consistent workflow naming/descriptions throughout the native UI. Explicit final approval: **2026-11-02**. |

Native UI visual acceptance does not imply completion of future integration,
end-to-end or release qualification, including packaging and clean-Mac validation.
Remaining Stage 16/17 gates retain their separately documented status. Later
Capture Confirmation alignment, action-focused Preview cleanup and Tools &
Dependencies changes are implemented locally and still await their own visual
acceptance; the historical approvals do not automatically cover those refinements.

### Home and native navigation — Visually Accepted

Home displays **Macseed** and **A smarter way to capture, rebuild, and check your Mac setup.**
The three cards, sidebar destinations and workflow headers use the same `ProductTask.title` /
`subtitle` copy, including Home accessibility labels and DEBUG workflow headers:

| Workflow | Display title | Introductory description |
|---|---|---|
| Capture | Capture | Capture apps, settings, and workspace. |
| Restore | Rebuild | Rebuild from a saved environment. |
| Environment Status | Check | Check a saved environment. |

`ProductTask.rawValue` and the `All Tasks` tag remain internal navigation keys;
they are not displayed as workflow titles. Rebuild Preview, Capture Again,
Review in Rebuild, Verification and other action/state labels remain distinct.
Workflow-facing progress, errors and footers use Check/Rebuild; item-level restore
verbs and structured Core operation/diagnostic identifiers retain their meaning.

The main window retains a **1000 × 700 pt content minimum**. Home uses a centered
hero and three equal-height action cards; narrower contexts stack the cards.
Wrapped titles/descriptions retain shared origins and usable navigation controls.
Exact sizes and breakpoints belong to `WorkspaceActionLayout` and focused tests.

The sidebar keeps Home's house and the existing blue/green/violet workflow icons.
Settings remains below the navigation list, separated by a divider and using the
neutral gear. Its `SettingsLink` and **Macseed → Settings… (`⌘,`)** open the same
Settings scene. General's **About Macseed…** and **Macseed → About Macseed** use
the same standard About presentation; neither introduces a sidebar destination.
See [native appearance and Settings](#native-appearance-and-settings) for controls
and metadata boundaries.

### Contextual capability guidance

Use Info only when the explanation changes what a user can decide or safely
conclude. Prefer the relevant category or subgroup. Ordinary requirements and
files have no routine Info button. Keep mandatory disclosures and explicit
consent at their existing decision points. Status labels stand on their own
unless a specific cause or recovery action adds information. Show a proven shared
inspection problem once for its affected group and retain independent item issues.
New presentation patterns require product-owner approval.

Capture Review and Rebuild Selection use optional native `info.circle.fill` buttons beside
categories with specific capability guidance. No description means no button; macOS
preferences and unknown categories have none. Native popovers explain the flow's saved/restored scope, portability
and exclusions. Help and disclosure have separate buttons, keyboard/VoiceOver labels
and view-local presentation state. Only one help popover is open in a Selection list.
Scrolling that list, clipping its trigger or removing the source category dismisses help;
native popover anchoring and Escape remain in effect. Filled neutral icons have 24 pt
hit targets. No help is added to other workflow screens.
Errors, required actions/approvals, authentication controls, destination summaries,
counts and essential encryption/no-clobber warnings remain visible. An unverified
SSH-key advisory stays informational: Selection offers its detail in contextual help,
without changing Core evidence, Needs Attention counts or Everything Already Matches.

### Capture Review — implemented structure and geometry

The prior Capture section disclosure is visually accepted; the four developer groups
and contextual help await visual acceptance. Review's **For Experienced Users** heading
has a leading disclosure; clicking it expands or collapses the entire developer
container without changing selection. It starts collapsed, with hidden
selected categories and identities summarized below the heading. Expansion is
workflow-local, survives Back/Next and resets for a new scan; it is neither a
saved preference nor Secure Transfer consent.

Both Review and Confirmation use **Standard Setup** and **For Experienced Users**
as sibling category section names. `CaptureGroupedContent` renders one ordinary
bordered accordion containing
**Applications & Tools**, **macOS Settings** and **Application Extras**. Application
Extras contains the **VS Code** subgroup, then **Extensions** and **Settings**.
**For Experienced Users** uses the Git/SSH/Workspace/Shell display
projection, reusing the existing group-header geometry and one bordered surface.
In Selection each group has a master checkbox and aggregate status. SSH remains collapsed by
default and uses the key icon; Configuration and SSH Keys retain their independent
Host/identity controls and protected transport. Confirmation uses the same headings over prepared scope, with Ready to Save statuses
and without selection controls.

Extend an existing hierarchy through its shared category header, disclosure style,
native checkbox and selection owner. Sibling rows share the icon, typography,
indentation, spacing and status/count columns of their level. Keep each child in
that hierarchy and derive parent state from its eligible descendants and existing
consent rules. Before handoff, open the rebuilt Native app and check the affected
rows, disclosures, counters and independent selections together.

Visual group headers retain leading disclosure chevrons. Selectable categories,
including Configuration and SSH Keys, reuse the native trailing disclosure layout:
the status/count rail precedes the common right-hand chevron column. Collapsed
chevrons point right; expanded chevrons point down. Checkbox actions remain
independent of disclosure actions. All four developer headers use the same native
checkbox, icon and title columns.

Rebuild shows individual identity checkboxes under SSH Keys after the existing
explicit unlock/Customize operation provides the private inventory. Inline and
Customize controls share the same subset and Preview invalidation path; custom
folders remain in Customize. Unlocking while transfer is off selects no keys and
does not enable transfer. A prior explicit whole-package opt-in is materialized
when the inventory arrives. Editing a subset while transfer is off keeps it off
until the SSH Keys parent is explicitly selected. Expanding a disclosure never
unlocks a Bundle; no additional cache or persistence is introduced.

Within SSH, Configuration uses the existing parent checkbox and native
disclosure for Core-provided supported Host profiles in both Capture and Rebuild.
Each Host has one checkbox and retains its complete directives; the parent selects
all available profiles and the category shows `N of M selected`. Capture global developer
remains off initially. Rebuild lists only saved profiles; selecting the category
includes all of them. Clearing its last Host excludes SSH Configuration while
preserving other categories and Secure Transfer. A Host selection change clears
prepared confirmation/Preview and requires fresh preparation. Snapshot coverage,
versioned Bundle admission, per-Host defaults, Include observations, jump Host
dependencies, control-path prerequisites and IdentityFile gates remain Core-owned.
Desktop admits SSH Bundle capabilities 2–5 through the existing Host hierarchy. Configuration
conformity makes no authentication or connectivity claim.

Rebuild uses **For Experienced Users → SSH → Configuration → Host** for compact inline IdentityFile
corrections. Core returns only selected references needing attention; healthy, implicit,
`none` and protected-but-unverified references have no path correction controls.
An optional inline correction action reveals the original reference; Choose Local
Key or Selected Secure Key asks the protected review operation to qualify a proposal before showing
**Approve this path change**. The original reference remains the default. Inapplicable
controls are absent; approval counts stay separate from unresolved dependencies.
Ordinary Host disclosure does not unlock or enable Secure Transfer. Explicitly choosing
a selected secure identity reuses the existing Bundle unlock/Compare boundary; it
neither imports a key nor tests SSH authentication. A changed proposal requires fresh
consent. Changing the Bundle, selected secure identities or destinations clears
approvals. Parent Host checkboxes do not approve paths. Refresh Preview checks effective
references; Rebuild requires Core's safe configuration result and qualified approved
replacements. Original missing/unverified references remain advisory. Paths remain out of
requests, JSONL, operation logs and diagnostics through the protected transport in the
[Core contract](core/APPLICATION-INTERFACE.md#ssh-identity-dependency-assessment).

Review sends only compact SSH selection, using the existing whole-category wire form
when all Hosts are selected. Unrelated category changes do not repeat the operation;
successful empty results need no warning. Review failure belongs to the SSH category's
status and expanded details, with explicit read-only retry when the request is valid.
The private response accepts the current per-reference `reason` and legacy rows
without it; unknown and duplicate fields remain rejected.
Changing SSH selection clears the previous scope's review error; successful review
also clears earlier errors. Unverified keys do not set Selection's Needs Attention;
Bundle/category limitations remain separate from review errors.
Preview presents original key dependencies as one compact contextual advisory when
the category has visible work, without another requirement row or Need Attention
count. An advisory alone does not show a category: if all selected requirements
match and readiness is satisfied, Preview shows **Everything Already Matches**.
Advisory evidence remains in the model. Configuration can be
Already Matches or Changes Planned while a key remains missing/unverified.
Authenticated `selected_expected` means expected availability after Secure Transfer,
not authentication success. Selected Host conflicts, unsafe configuration targets
and unqualified approved replacements remain blocking. A selected secure import
still requires its own successful Compare and explicit consent.

Review and Restore Selection share the 0/12/24/36 pt hierarchy offsets defined by
`CaptureReviewPresentation.hierarchyStep`. Indentation applies once to leading
content, never to the status or disclosure columns. Group/subgroup chevrons are
leading; domain disclosures are trailing; leaves have no disclosure without an
action. Native checkbox slots remain independent of chevrons. Long labels wrap
without clipping statuses or moving the trailing controls. Source components and
focused tests own individual paddings, slot sizes, row heights and surface radii.

Group titles use `.headline`; VS Code and domain titles use `.body.weight(.medium)`;
item labels use `.body`. Status text is `.callout`, secondary counts/explanations
use `.caption` where implemented, and chevrons use semibold `.caption`. Preserve
system typography, SF Symbols, blue standard icons, warm-orange developer icons
and native accent-based checkboxes; native inactive appearance remains system-controlled. Use secondary
neutral styling for unsupported/unavailable state, orange for attention and green
for confirmed completion. Status text/icons accompany color. Developer group
headers share the warm title/icon accent; surfaces remain neutral.
The Review summary orders Selected Domains (with selected-items text), Selected SSH
Identities when nonzero, then Needs Attention only
when its count is positive.

### Capture Review — selection and disclosure

Capture Review shows selectable requirements, existing manual-add actions and actionable
observation failures, together with their parents. Empty branches are hidden.
Add Script keeps Custom Commands available with an empty inventory. Definition
coverage follows the selected Alias or Function IDs. Completion and other Shell
declarations retain their own selection. Applicable Shell coverage is available at group level. Review counts each
affected category once, independently of disclosure, and shows the cause in the
affected branch. Saved requirements remain visible in Rebuild and Check.

The ordinary group headers, Git, SSH, Workspace, Shell, Custom Commands, SSH Keys and VS Code have native tri-state masters:
**checked** means all eligible descendants, **unchecked** none, and **mixed** a
partial selection. Clicking an unchecked master selects its eligible scope and clicking
a checked master clears it. A mixed Shell, Custom Commands or Variables & PATH
master clears its scope. The other group masters retain their mixed-click behavior. SSH preserves an existing identity
subset: its group can remain mixed until the user explicitly changes SSH Keys.
Shell and Custom Commands include eligible files but require an explicit native
confirmation before adding executable-file consent. Scripts has an exact-scope
master and individual checkboxes; Capture automatically checks files after explicit authorization.
`DeveloperSelectionGroup` derives state from the existing model maps and invokes
existing category/key selection methods; ordinary `CaptureGroupControls` is unchanged.
`NativeSelectionCheckbox` retains native checkbox/accessibility
semantics and a separate hit target from disclosure. A manual-add branch with no eligible items keeps its action available and its master disabled. Secure Transfer reuses its existing
`selectAllSecureIdentities` / `selectSecureIdentity` callbacks and shared selected-ID set.

Application Extras and its VS Code subgroup currently cover the same two Core
domains, `vscode-extensions` and `vscode-settings`; their states stay synchronized
without duplicating requirements. Extensions retains individual item selection;
Settings retains whole-category selection. macOS keeps six independent domain
selectors with read-only preference details. Other domain/item controls use the
existing `selectCategory` / `selectItem` operations and stable Core IDs. Standalone
Selected / Not Selected text is omitted where a row checkbox already expresses
that fact; meaningful item counts, aggregate summaries and diagnostics remain.

Every fresh Scan selects eligible ordinary requirements and leaves developer groups,
SSH Keys and unknown domains OFF; all section and nested disclosures start collapsed.
Unsupported, unavailable and observation-error domains are never selected. Each
master affects only its eligible children. Explicit SSH group selection may opt into
keys; global/ordinary selection never does. A nonempty identity subset is preserved.
Ordinary
actions and disclosures never select dependencies; Core still validates explicitly
selected workspace/descriptor dependencies. No additional selection engine or
request fields are introduced.

Review and Confirmation each have **two section-level Expand All / Collapse All
controls** when both sections are present. The ordinary control sits beside
**Standard Setup** on both screens and affects only Applications & Tools, macOS
Settings, Application Extras and their applicable nested disclosures.
The **For Experienced Users** Expand/Collapse control affects the four developer
groups in both Review and Confirmation, including
applicable nested disclosures. Both headers and controls live inside
`WorkflowList` and scroll with their content. Review shows that control while the
experienced section is expanded. Section controls retain the 42 pt trailing inset.
There are no pinned, floating or per-category bulk disclosure controls.

**Review and select** and **Included in this capture** remain plain informational
headings in their general workflow header areas, outside the category scroll view.
Neither owns a disclosure control; each appears once above the category sections.

Each category keeps its own chevron. `CaptureExpandButton`,
`CaptureHierarchy.disclosureIDs`, `DeveloperSelectionGroup.disclosureIDs`
and `WorkflowExpansion` show Collapse All only when
every applicable disclosure in that section is open; a mixed state shows Expand
All. Collapse All clears the section's child expansion, preserving the other
section. Disclosure never changes selection, counters or preparation, starts secure
input or calls Core. The bottom action bar stays fixed outside the scrolling list.

Implementation locations: [CaptureView.swift](../desktop/Macseed/Sources/CaptureView.swift)
owns `CaptureView`, `CaptureGroupControls` and `CaptureMacOSSettingsView`;
[CapturePresentation.swift](../desktop/Macseed/Sources/CapturePresentation.swift)
owns `CaptureGroupedContent`, `CaptureGroupHeader`, `CaptureCategorySelectionView`,
`CaptureItemSelectionRow`, `CaptureSettingsSubcategoryView` and `CaptureReviewMetrics`;
[ContentView.swift](../desktop/Macseed/Sources/ContentView.swift) owns native
checkboxes, category icons/titles and surfaces;
[TaskComponents.swift](../desktop/Macseed/Sources/TaskComponents.swift) owns the
status dimensions, domain disclosure style and workflow viewport.

### Capture Confirmation — separate read-only presentation

`CaptureTaskPresentation` projects the authoritative prepared selection into
`TaskDomainList` with `captureHierarchy`, `CaptureConfirmationItems` and macOS
settings details. **Included in this capture** preserves compact wrapping names
for applications/extensions and compact macOS preference labels, with Ready to Save
summaries and separate independent warnings. There are **no selection checkboxes**.
Every domain, including Secure Transfer, uses the same status/count column and
trailing disclosure column. Secure Transfer shows the prepared SSH identity count
and retains its expandable identity list.
When SSH identities are selected, Confirmation explains their separate encryption,
the plaintext settings boundary and how to safeguard the Bundle passphrase.
Selected Shell declarations retain their plaintext disclosure before publication.
Selected Scripts retain their plaintext disclosure inside the hierarchy.
Destination/path correction guidance stays in context.
Only groups included in the effective prepared selection appear. Ordinary categories
share one container; included Git, SSH, Workspace and Shell groups share the second. Empty
sections and their controls are omitted, including the ordinary section for a
secure-only Capture. Both section headers and controls scroll with their content,
using the same disclosure scopes as Review; Back and Create Saved Environment stay
fixed below the viewport.

Preserve the compact wrapping labels supplied by `CaptureIncludedSettingsList`,
`CaptureCompactLabel` and `SettingsFlowLayout`. Review indentation must not turn
Confirmation into a vertical item list or change its statuses. Source membership
and warnings remain distinct from selection UI; individual chip geometry belongs
to source and focused tests.

### Capture Result — minimal publication outcome

The visually accepted minimal design is specific to Capture. Clean validated publication shows
one green **Save Complete** card with authoritative saved domains/items counts,
then the Bundle filename, actual destination and **Reveal in Finder**.

Publication with selected-scope limitations retains Save Complete and adds a
separate amber **Needs Attention** card counting distinct affected Core domains,
followed only by affected selected categories using the existing Rebuild Result
disclosure headers and item rows. Expansion reveals the actual requirement or
coverage explanation; View Log retains technical evidence. Independent
issues remain separate; duplicate evidence does not create extra issues.
Unselected SSH observations and unsupported/unavailable inventory are not failed
saved requirements. Missing selected evidence remains unverified, not an all-clear
claim. Failed, interrupted or uncertain publication must not render success.
An invalid receipt after reported publication preserves the destination and
publication evidence, reports a post-publication validation failure and offers
Reveal Saved Bundle. It never describes that failure as an incomplete Scan or
automatically retries, overwrites or deletes the published file.
Core terminal failures display **Capture Failed** with error styling; cancellation
displays **Capture Cancelled**. Reported publication does not turn a failed Core
operation into a warning: any remaining Bundle must be validated separately.
After a save attempt, confirmed non-publication hides the path. A confirmed save
or an unknown outcome keeps a labeled destination for inspection. Only a confirmed
save offers Reveal Saved Bundle. The fixed footer keeps View Log at the leading
edge when available and Scan Again at the trailing edge.

`CaptureModel.resultPresentation` gates the result on validated publication;
`CaptureResultPresentation`, `CaptureResultOutcomes` and `CaptureResultContent`
render it, using `CaptureBundleLocationView` and the existing fixed footer actions
View Log, Capture Again and Done. Publication proves the saved Bundle, not
application health or target verification. See [Capture](#capture-this-mac)
for the publication and re-entry contract. The operator accepted the corrected
Save Complete presentation and the subsequent information-density corrections.
The [November 30 record](qualification/SHELL-COMPLETION-B6B1-2026-11-30.md)
identifies the Native and disposable evidence for each.

Successful Capture results show the summary and saved Bundle information. Detailed category projections are displayed only for relevant problems or partial outcomes. Successfully saved categories are not displayed merely to enumerate saved contents.

### Canonical developer presentation

`DeveloperSelectionGroup` owns display names, parent membership and the existing warm-orange
accent only. Git → Configuration / Repositories / Worktrees; SSH → Configuration / SSH Keys;
Workspace → Folders / VS Code Workspace appear under **For Experienced Users**.
Shell uses Custom Commands → Aliases & Functions / Scripts in Selection and read-only
Capture Confirmation; Rebuild Preview retains Shell → Aliases & Functions with compact
context for actual planned file writes. This is not a universal workflow hierarchy.
Standalone categories use qualified names (Git Configuration, SSH Configuration,
Workspace Folders); there is no visible generic Advanced heading. Legacy taxonomy IDs
remain internal for selection eligibility and operation ordering.

Developer parent and category icons share one accent token; child text stays primary.
Standard category icons remain blue and semantic operation/status colors are unchanged.
Check keeps its read-only hierarchy and default expansion; Progress/Result retain their
ordering, counters and task identity. These screens reuse names and category colors,
not Selection controls. Secure Transfer remains the technical operation name.

Native category help is optional: repositories/worktrees, SSH Configuration, SSH Keys,
Workspace Folders, VS Code Workspace, Shell and App Store have specific text.
Other categories, including macOS preferences and unknown IDs, have no info button.
Shell help explains qualified definition writes and the
possible managed definitions file/startup connection before approval. Qualified
declarations beside excluded initialization retain one coverage warning; they are
not labeled Functions unavailable. Runtime dependencies and execution remain unverified.
Required warnings, approvals, destinations and security actions remain outside popovers.
Unified Developer UI is visually accepted within this presentation scope. It does
not close joint SSH E2E, hosted CI or Stage 16/17 qualification.

### Restore Selection — Visually Accepted

`RestoreSelectionContent` reuses `CaptureGroupedContent`, `CaptureGroupHeader`,
`CaptureRowColumns`, native checkboxes and the accepted Capture Unified Accordion.
One ordinary container holds Applications & Tools (App Store Applications, Homebrew
Applications, Homebrew Packages), macOS Settings and Application Extras → VS Code →
Extensions / Settings under **Standard Setup**. Below **For Experienced Users**,
Git, SSH, Workspace and Shell are equal siblings with the accepted membership and group-header geometry of Capture;
workflow-specific interaction and execution ordering are preserved.
SSH Keys is present when the Bundle includes `secure.age`. Its default-off checkbox selects the whole
package unless an authenticated private subset was chosen. The prior ordinary Selection visual acceptance is retained; Stage 16H
identity workflows have the accepted manual E2E evidence below.

The inspected Bundle is the strict scope ceiling. Absent/Capture-excluded domains
and empty groups are hidden; captured unavailable/unsupported evidence remains
explainable. Unknown captured domains retain Other Findings. Fresh inspection selects
eligible ordinary requirements; developer groups and unknown domains default OFF.
All disclosures start collapsed. Developer-only/folder-only Bundles require explicit
selection, without automatically selecting dependencies or expanding Bundle scope.

`RestoreGroupControls` applies group and VS Code masters only to eligible captured
descendants: all checked, none unchecked, partial mixed. Clicking mixed selects the
eligible scope. VS Code Extensions retains item selection and Settings category
selection. Developer masters derive tri-state status from existing category and
Secure Transfer state. Explicit SSH group opt-in may select the encrypted package;
Unlock alone never creates consent, and a known identity subset/custom destinations
survive group off/on. Authentication and import confirmation remain separate.
Checkbox, help and disclosure targets are independent. Standard Setup and For
Experienced Users Expand All / Collapse All controls affect their own trees only. Back, Refresh Preview
and Result re-entry preserve explicit selection; new inspection establishes defaults.
Selection changes invalidate preparation; cancellation compares with those defaults.
Inspection supplies aggregate macOS domains, not an invented per-setting inventory.

### Rebuild Preview

The established layout remains accepted; the local action-focused filtering and
prerequisite/manual-section cleanup await visual acceptance.
`RestorePreviewContent` retains **Rebuild Preview**, its read-only notice and the
**Automatic Rebuild** summary caption. The existing cards appear when their count
is nonzero: green **Already Match**, blue **Changes Planned**, amber **Need Attention**.
There is no additional inline matching summary or zero-count card.
`RestorePreviewMetrics` counts automatic requirements from the effective selection.
Manual App Store requirements have separate metrics. Preview, Progress and Result
omit auxiliary `restart_process` actions from requirement rows, counts and badges
at every depth. The Core plan retains the actions and their execution order.

The scrolling content orders attention-requiring **Prerequisites**, required
**Manual Installation**, then nonempty **Automatic Rebuild Tasks** and
**For Experienced Users**. Satisfied/empty sections reserve no space.
[Prerequisites and consent](#prerequisites-and-consent) owns readiness, Fix Issues
and approval guidance; [Assisted App Store Restore](#assisted-app-store-restore)
owns manual visibility and the separate review screen.

`TaskDomainList` with `restorePreviewHierarchy` uses one ordinary accordion for
Applications & Tools (Homebrew Applications / Packages), macOS Settings with its
existing preference details, and Application Extras → VS Code → Extensions / Settings.
Git, SSH, Workspace and Shell use the canonical developer names in the
experienced container; SSH Keys stays one actual package requirement under SSH. Only the effective selected plan supplies the display;
matching-only leaves, subcategories and groups are hidden without changing that plan.
Empty groups are hidden and unknown rows retain Other Findings. No dependency is
added for visual symmetry. App Store stays solely
in Manual Installation when installation/review is required, even when no automatic
tasks are visible, linking to the separate [manual screen](#assisted-app-store-restore).
Confirmed **All Installed** inventories remain in the model but are hidden in Preview.

One full-width green **Everything Already Matches** summary card uses the existing
positive card styling, a dynamic item count and “All selected items already match
this Mac. No changes needed.” It requires completed Preview evidence, a nonzero
evaluated selection, no pending actions/problems and confirmed manual requirements.
Its count includes the evaluated automatic and manual items. The existing no-op
Rebuild gate remains unchanged; empty, failed and incomplete Preview cannot show it.

Nonzero **Planned** and **Attention** badges appear on the first two category
levels, including developer parents and their functional categories. Deeper categories
and item leaves have no numeric badges. Green Match badges are omitted; matching
totals remain in the summary. Expanded containers suppress redundant aggregate status
text when visible children explain it; final functional categories keep their status
through disclosure. Independent warnings remain visible. Planned/Attention leaves
use the existing accessible status icon without repeated generic text; specific
Missing, Different, Unverified and Failed statuses and explanations remain explicit.
Group totals count each displayed requirement once, including matching requirements
in the summary. All expandable automatic rows have far-right chevrons.
**Automatic Rebuild Tasks** and **For Experienced Users** each have an independent
Expand All / Collapse All control. Each affects only its own groups and nested
disclosures, including macOS and VS Code in the first section and Shell in the
second. Prerequisites and Manual Installation remain separate.
Detailed planned actions and unsupported/unavailable findings,
diagnostic explanations and item checks keep their existing renderers.

Preview has no selection or master checkboxes and no Capture-specific Ready to Save /
Saved labels. Changes use **Back → Restore Selection → fresh Preview**. Refresh
performs Core Prepare; Rebuild requires current prepared scope, readiness and explicit
confirmation, with Core revalidation before mutation. Disclosure never prepares or
executes work. The native scrollbar has reserved space without shifting the
content grid; see [workflow layout](#workflow-layout-and-disclosure).

### Restore Progress — Visually Accepted

`RestoreRebuildProgressContent` and `RestoreExecutionCategories` render flat
automatic domain rows under static **Standard Setup** and **For Experienced Users**
headings, without Selection's nested parent tree. Standard Setup orders Homebrew
Applications, Homebrew Packages, macOS Settings, VS Code Extensions and VS Code
Settings. For Experienced Users orders Git Configuration, Git Repositories / Worktrees,
Workspace Folders, VS Code Workspace, SSH Configuration and Shell / Zsh.
Missing domains are not invented;
unknown selected domains follow the known rows. Stable Core IDs and existing row
names remain unchanged. Manual App Store work is not an executing automatic row.

Rows remain compact, without accordions or selection controls. Real phase/activity
records drive Waiting, Working, Working · Needs Attention, Awaiting Verification
and supported terminal states. The activity indicator is indeterminate; no synthetic
completion percentage is shown. **Stop Rebuild** and **Force Stop** stay in the fixed
footer with separate confirmations. Graceful Stop finishes admitted indivisible work
and stops new admission where supported; Force Stop does not prove quiescence or
rollback. Handled stop, failed and unknown outcomes remain distinct under the
[cancellation contract](#restore-cancellation-safety).

### Restore Result — Visually Accepted

`RestoreResultContent` keeps the operation outcome heading, a Rebuild Summary
completion/Verification card and conditional Needs Attention card, one flat
**Details by Category** container with the same two static section headings,
legend and fixed Done / Refresh
Preview / View Log actions. Refresh Preview remains outcome-dependent. Domain order
matches Progress, with App Store Applications first when supported manual work is
outstanding. Categories start collapsed; nested macOS categories, item explanations
and Expand All / Collapse All retain their existing behavior.

For completed execution, the first card is **Complete — N Verified**. It counts
unique selected requirements that needed restoration in Preview and have a visible,
successfully verified Result item, excluding pre-existing Already Matches and manual
App Store work. It is a conformity count, not a mutation count. **Needs Attention**
uses `RestoreResultSummary.attentionCaption`: evidenced restore issues, apps to install
or apps to check, with correct plurals; incomplete issue counts use **Rebuild work
needs review** rather than an invented number. Needs Attention appears only for
confirmed attention items, a real uncounted issue or an unknown attention count;
a clean zero-issue result omits it. Unknown counts stay unnumbered. The completion/
Verification card always remains; there is no separate Skipped summary card or
Verification-details panel.
Confirmed Stopped with Verification not run retains neutral **Not Run** presentation.
When a complete authoritative Verification reports unresolved scope and the ordinary
attention summary has no exact count, the card can show **N Unresolved**. It does
not replace known issue/manual-work counts or infer a number from incomplete evidence.
The accepted Result case retains **8 Verified / 1 Unresolved**; this is separate
from Capture's saved-item totals and Check's conformity totals.

`RestoreResultDetails` omits pre-existing matches and empty categories, retaining
planned-and-verified requirements, confirmed changes and actual problems or uncertain
work. A successful category says **Complete**; a successful item shows one green
**Verified**. Installed, Cloned, Created and Applied are not duplicate visible labels.
Planned settings can be Verified without mutation receipts; verification alone never
creates an Applied claim. Failed, Needs Attention, Unverified, relevant Skipped,
Not Run, Partial and Outcome Unknown remain evidence-dependent. Independent category
diagnostics survive an empty item list; original execution evidence stays in the model
and diagnostics. A clean no-change result says no changes were needed, without a
matching inventory. Manual-only outstanding work keeps **Rebuild Completed**; actual
execution problems retain their distinct outcome heading.

The App Store Result row contains only its category, Needs Attention, outstanding
count and **Review App Store Apps**. Names, installation buttons and installation
instructions belong only to the separate manual screen; opening it does not change
selection or evidence.

For a confirmed stopped outcome with `unknown_consequences=false` and final
`verification.status=not_run`, the first card is neutral **Verification — Not Run**,
never a green verified-success card. **Rebuild Stopped**, operation-bound **Stopped
by User** and the warning that completed changes remain are preserved; stopping
before target mutation retains **Rebuild Cancelled**. The Result-only stopped filter
keeps reported completed/attempted work, genuine interruptions, independent problems
and genuinely uncertain consequences of attempted work. It omits untouched selection
and harmless no-ops instead of enumerating the Bundle as Outcome Unknown. Unchecked
App Store requirements do not become confirmed problems. No item becomes Verified
without final Verification. Retry requires **Refresh Preview**, not Resume or rollback.

This narrow stopped projection does not apply to failed, interrupted or unknown-
consequence outcomes. Those retain their existing evidence and uncertainty; partial
completion is not full success. Non-completed outcomes use the first-card title
**Verification**, not Complete. The authoritative [result contract](#restore-result-contract)
and Core terminal evidence remain unchanged.

### Restore geometry — shared primitives and intentional differences

<a id="restore-result-columns"></a>

Selection shares Capture's hierarchy, native controls and 200 pt status rail.
Preview and Result retain the same status measurement reference; main Preview
groups can use natural status width beside their badges. They use
`RestorePreviewRow`, `RestoreResultColumns`, `RestoreTrailingControls` and
`RestoreTrailingReference` for measured **Status | Count | Chevron** alignment.
Manual Installation shares Preview's status origin. Category, nested and leaf rows
retain that origin through expansion; indentation affects titles only. Missing
counts/chevrons retain reserved space. Counts occupy a separate rail, wrapping
below the status when needed; narrow rows can place trailing controls below the
title. Status text/icons remain readable and long names or larger text must not
clip or overlap controls. Progress retains its compact non-expandable rows.

System typography, semantic colors, native checkboxes, SF Symbols and surfaces
remain shared. Restore keeps detailed prerequisites, execution and independent
Verification evidence; it does not adopt Capture's compact Confirmation or minimal
Result. Exact geometry belongs to [RestoreView.swift](../desktop/Macseed/Sources/RestoreView.swift),
[TaskComponents.swift](../desktop/Macseed/Sources/TaskComponents.swift), the shared
Capture components and focused [PresentationTests](../desktop/Macseed/Tests/PresentationTests.swift).
Visual acceptance changes no Core, Bundle or Protocol contract.

### Environment Status — Visually Accepted

The **Check** workflow retains full read-only diagnostics and the
existing Match / Differences Found / Needs Attention cards. It compares the
complete selected Bundle reference, independently of Restore defaults or selection.
Matching requirements remain visible; there is no Issues Only filter.

The accepted header, summary cards, badges and footer remain unchanged. The current
Check-specific category projection uses **Standard Setup** and **For Experienced
Users**, with the exact category order and disclosure rules documented in
[Status presentation and counts](#status-presentation-and-counts). This projection
is accepted within the [Aliases & Scripts A/B/C scope](qualification/SHELL-RECOVERABILITY-2026-11-12.md#real-gui-abc-acceptance--2026-11-15);
broader supported-domain qualification remains separate. It does not change Capture
or Rebuild Selection.

Only existing scoped rows appear beneath static `WorkspaceSectionHeader` text/dividers.
Empty headings are hidden. Section headers have no checkbox or disclosure; logical
categories retain their status/count columns and independently collapsed children.
The fixed Details by Category heading sits above the list. Standard Setup and
For Experienced Users use Rebuild Selection’s inline Expand All / Collapse All
action at the right of each scrolling section header. Each action covers only
its own categories and descendants, including nested Shell groups. A partially expanded scope offers Expand All. Check Again
starts the new result with collapsed categories. These controls never run comparison
or change the reference. Extras, excluded/no-requirement
rows and extra-only categories retain their existing main-window visibility rules
and remain in underlying evidence; independent problems are not filtered out.

The Status-only `EnvironmentComparisonRowLayout` shares the widest visible badge
combination across sibling categories and children. Longer numbers expand the
measured rail rather than clipping. Indentation affects names only; leaves reserve
the same trailing disclosure space. Pinned content reserves room for the native
scrollbar without a second scroll view. Source/tests own the numeric geometry.

The [Status evidence/count contract](#status-presentation-and-counts), fixed footer,
explicit Check Again and Bundle-only Review in Rebuild handoff are unchanged.

### Shared language and intentional workflow differences

Reuse typography, semantic colors, icons, container styling, consistent spacing,
appropriate hierarchy indentation, status alignment, disclosure conventions and
the experienced section's visual separation. **Visual consistency does not mean identical screen
layouts.** Do not impose the same card count, tree depth, disclosure structure or
level of detail on all three workflows.

| Workflow | Accepted presentation responsibility |
|---|---|
| **Capture** | Select supported state and create a saved environment; a minimal publication Result is appropriate. |
| **Restore** | Selection, Preview, Progress and outcome-specific Result retain their accepted baseline and separately noted pending refinements. Preserve their detailed execution, prerequisite and Verification presentation; do not replace them with Capture's simplified Result. |
| **Environment Status** | Visually accepted static sections and full read-only diagnostics: matching state, differences, unsupported/unavailable observations and independent problems remain distinguishable. It has no selection checkboxes and is not reduced to a single success card. |

The accepted baselines retain distinct selection, execution, prerequisite,
publication and Verification responsibilities; visual acceptance
does not extend Core capabilities or close remaining qualification gates.

## Native appearance and Settings

Use native SwiftUI controls, standard checkboxes/toggles, SF Symbols, system
typography, semantic colors and native light/dark appearance. Keep keyboard and
accessibility behavior, text plus icons, quiet hierarchy and restrained surfaces;
avoid terminal styling, excessive cards, decorative gradients and unnecessary modals.
The shell uses an inset/material sidebar, neutral workspace and rounded header.
Blue denotes interaction/selection; Light and Dark share the same spatial hierarchy.

General Settings owns one persistent Appearance enum: System (default), Light,
Dark. System removes the override; Light/Dark set application appearance as the
single owner. Windows, SwiftUI content, Settings and native dialogs inherit it,
without separate color-scheme overrides. This has no Core/Blueprint/Bundle meaning.
Settings has three native tabs: **General**, **Tools & Dependencies**, and
**Operation Logs**. General retains Appearance and **About Macseed…**. The existing
window stays **440 pt** wide and vertically content-sized. Selecting **Operation
Logs** keeps that tab open. **Keep History** offers 100, 250 or 500 operations.
The default is 500. **Open Operation Logs** opens the shared viewer or brings
it forward. Use **View Log** on a result, then **Report** to save or copy the
diagnostic report for that operation.

**Tools & Dependencies — implemented locally; native visual acceptance pending.**
External Dependencies contains the existing Homebrew section, with the same model,
Setup…/Install…/Details… action, Check Again, messages and persisted startup-reminder
preference. Placement does not change startup, installation, repair or consent.
Built-in Tools contains age and its read-only Check Again action. A successful
check shows **Bundled · verified version · architecture** and **Available**; failures
are **Missing**, **Invalid**, or **Unable to Verify**, with concise guidance.

The age check resolves the app through `CoreLocationResolver` and invokes the
existing Core `age_runtime.py --inspect-bundle` through the bounded native reader.
It projects the same path/ownership/mode/link/architecture/integrity decision used
by secure execution; the authenticated bytes bind the displayed release version.
It does not launch age, download/install/update anything, change the app or fall
back to external PATH/Homebrew. Invalid/missing runtime inspection yields Unable
to Verify, never assumed availability. One check runs on first opening the tools
content; further checks require Check Again. Checks run off the main actor, are
bounded, coalesce while busy, and never run from SwiftUI body recomputation.
No hash/version policy is duplicated in Swift. Current development-bundle trust
and future signed-code qualification remain owned by
[Distribution](DISTRIBUTION.md#bundled-age--required-for-desktop-10).

A separate **Updates** tab is approved future functionality, not an implemented
control or placeholder. It will offer manual release checking/review and confirmed
installation, configurable background checking, and automatic installation only
under an explicit approved preference and safe lifecycle. The
[whole-app update contract](DISTRIBUTION.md#future-whole-application-updates)
owns signing, atomic replacement, component scope and operation deferral.

### Homebrew setup — implemented, visually accepted

Homebrew setup is a single native SwiftUI window shared by first launch, Settings'
**Tools & Dependencies** tab, and selected Rebuild prerequisites. The approved Home and
workflow contents remain unchanged. A synchronous main-thread entry pumps its run
loop while a bounded read-only check runs asynchronously, then starts the regular
SwiftUI app outside any suspended concurrency job. This avoids holding MainActor
inside `App.main`. The startup gate has a six-second fallback to Home/Unknown; a
late result cannot reopen setup over Home. Disabled reminders open Home immediately
and check availability afterward.

On macOS 15+, only confirmed absence on a supported platform presents setup first;
Home is suppressed and not created behind it. Healthy, broken, unknown and
unsupported configurations open normal Home without flashing setup. macOS 14 keeps
normal Home launch and manual dependency guidance. Public scene launch/restoration
controls prevent restoration from bypassing the initial gate. Setup becomes key;
Not Now, native close, or a successful fresh Check Again opens Home. Tools & Dependencies offers
**Setup…** when Available, **Install…** for supported absence, and **Details…** for
diagnostic states. Setup opened from Settings stays open after Check Again, keeps Home available,
and returns focus to Settings on Done or native close. Available shows a positive
status with no missing warning or installation choices. Completing or dismissing setup
updates scene launch policy, so closing Home and reopening the app during the same
launch does not repeat the reminder.

**Show Homebrew setup reminders on startup** defaults on. The setup checkbox is an
inverse draft of that preference at automatic startup: Not Now commits it; the native close control
never commits it. A previously explicit deferral is migrated. Settings can always
open setup and re-enable reminders. Manual setup omits the startup checkbox and
never changes the preference on opening or closing. Suppression never alters actual prerequisites.
The compact warning uses a semantic yellow icon, dark gold text in Light Mode and
system yellow text in Dark Mode; no large warning surface is added.
The 700 pt setup content uses native content sizing, with no repeated window-title
heading. Two full-width native buttons offer **Install with macOS Installer** and
**Install via Terminal**. Initially neither method is expanded. Installer starts
the download immediately; Terminal replaces its content with manual instructions.
Switching to Terminal, Check Again, Not Now or closing setup cancels pending
acquisition/verification. Verification uses **Cancel**. Cancellation immediately
invalidates progress updates and the handoff intent; another attempt waits until
the cancelled worker finishes. Late results/errors cannot open Installer.

The app-local Swift probe requires no source checkout, Python, shell profile or
developer tools. It checks canonical `/opt/homebrew` and legacy
`/usr/local/Homebrew` layouts, rejecting unexpected symlinks, ownership and
world-writable files or non-administrator group-writable files rather than executing
arbitrary PATH candidates. A noncanonical PATH candidate blocks an absence claim. `brew
--version` and `brew --prefix` must succeed with consistent output. Each read has a
two-second deadline, 64 KiB output ceiling, an isolated process group, EOF and a
fresh process-group check before success; the root is held unreaped during cleanup
to avoid signaling a recycled PID. The environment disables updates, analytics and
sudo and excludes inherited shell/Ruby/Homebrew overrides. Partial installations,
permissions failures, unexpected locations and incomplete observations fail closed.
This is basic availability, not selected Rebuild capability or cryptographic
attestation of user-owned Homebrew. Noncanonical installations are not automatically
executed or repaired. Core installation, supervision, Protocol V1 and Bundle
contracts remain unchanged; the former private Python setup worker is retired.

**Upstream policy reviewed 2026-11-03:** [installation guidance](https://docs.brew.sh/Installation)
and the [current official shell installer](https://github.com/Homebrew/install/blob/HEAD/install.sh)
restrict new installation to Apple Silicon; the installer defines macOS 15 as its
oldest supported version and 28 as the next unsupported version. Macseed therefore
offers automatic pkg acquisition and the Terminal command for macOS 15–27 on Apple Silicon. Intel,
older systems, unknown architecture and unqualified future versions receive no
installer action. Existing Intel Homebrew can still be observed as usable. This
policy is independent of Macseed's macOS 14 deployment target and must be reviewed
when upstream support changes.

`HomebrewPackage.swift` owns acquisition, independent of Core and Rebuild. It resolves
the [official latest release API](https://api.github.com/repos/Homebrew/brew/releases/latest),
rejects drafts/prereleases and inconsistent metadata, and selects exactly one
`Homebrew.pkg`. An immutable plan binds release/asset IDs, stable version, exact
official asset URL, size and SHA-256. Metadata is limited to 2 MiB/30 seconds;
packages to the advertised size, at most 512 MiB/15 minutes. The ephemeral
URLSession streams to an exclusive mode-0600 partial file. Redirects are limited
to the planned URL and the Homebrew/brew repository's path on GitHub's release
asset CDN; HTTPS, normal TLS validation and bounded redirect counts are mandatory.

Before opening the system Installer, Macseed requires the official release plan,
size/SHA-256, a valid `pkgutil --check-signature` result and the exact pinned
publisher **Developer ID Installer: Patrick Linnane (927JGANW46)**. The pin follows
Homebrew maintainer/signer confirmation in [discussion #5557](https://github.com/orgs/Homebrew/discussions/5557),
reviewed 2026-11-03; rotation requires another explicit review. Generic Apple signing
is insufficient. Bounded, cancellable `xar --dump-toc` reads only certificate metadata,
never payloads. All three DER certificate fingerprints must match pkgutil's signing
chain, and the leaf common name must match the pin. Certificate dates must be current
both before and after trust evaluation; a historical timestamp does not extend them.

`security verify-cert` independently evaluates that chain with Apple's specific
Developer ID Installer policy, OID `1.2.840.113635.100.1.103`, and requires a positive
OCSP revocation response (a still-valid cached response is allowed). The result
must be implicit system trust with revocation checked; user-explicit trust and
unknown result formats are refused. Apple's
[policy definition](https://github.com/apple-oss-distributions/Security/blob/main/OSX/sec/Security/SecPolicy.c)
and [identifier list](https://github.com/apple-oss-distributions/Security/blob/main/OSX/sec/Security/SecPolicy.list)
define Apple anchors, three certificates, Developer ID intermediate/Installer leaf
markers, the Installer EKU and strong keys. Unknown/unsupported policy, unavailable
revocation evidence, invalid dates or uncertain chain trust blocks handoff. Temporary
DER files are private, exclusive, removed after evaluation and covered by abandoned
staging cleanup; no certificate is imported into a keychain.

| Observed system assessment state | Required policy before handoff |
| --- | --- |
| Enabled | Complete, accepted, non-overridden structured assessment with the pinned origin and `Notarized Developer ID`, plus every authenticity check above. |
| Disabled | Exact `spctl --status` disabled result and a complete structured `security disabled` override; these are **not Gatekeeper approval**. Every independent authenticity check above must pass. |
| Unknown, inconsistent or rejected | Fail closed, including a negative original verdict hidden under an override, any assessment error, unexpected override or changed mode. |

System status and raw assessment are checked again after certificate evaluation;
SHA-256 and actual Homebrew absence are rechecked before external handoff. The
disabled path authenticates the expected Homebrew release bytes and Apple-issued
signing identity. It does **not** establish independent notarization, a malware scan,
Gatekeeper approval or safety of every action in the publisher's installer. Missing
stapling alone is not failed notarization. Both paths require the user's explicit
**Install with macOS Installer** action; macOS Installer retains its ordinary prompts
and authorization. Macseed never silently installs, changes security settings,
removes quarantine or overrides an explicit rejection. **Open Official Download
Page** remains the fallback for failed or uncertain identity/trust.

Private mode-0700 staging lives under the app's HomebrewPackages cache. Failed or
cancelled acquisition/verification removes its directory after the worker returns.
A process-held file lock protects active work from other instances and cleanup;
abandoned acquisitions are swept at model creation and before another download.
Before the non-cancellable external handoff, Macseed records the kernel boot-session
UUID. The read-only package then survives setup/app closure and uncertain launch
failures. A different boot session proves its old Installer/installerd readers
cannot remain active; the next Macseed launch or download safely removes it.
Installer exit, elapsed time and PID reuse are not deletion evidence. Legacy files
without a marker are conservatively adopted for the current boot. Unknown ownership,
unsafe paths or unavailable boot identity fail closed. At most four staged packages
(up to 2 GiB of package data) are admitted; a full cache blocks further downloads
with restart/reopen guidance and the official-page fallback. No in-use package is
deleted to make room. Opening Installer does not imply installation or readiness;
macOS handles authorization, and only **Check Again** can establish availability.
No shell installer, `sudo installer`, password collection or automatic Rebuild is used.

**Install via Terminal** displays the command
from [brew.sh](https://brew.sh/), with Copy Command and Open Terminal. Macseed never
executes that command, injects keystrokes, handles passwords or changes shell files.
The user runs the installer and handles authorization externally. Page/Terminal
opening is not installation evidence; failure/cancellation remains absent, broken
or unknown until a fresh check establishes usability.

From Prerequisites, Check Again also requests fresh Core Prepare and regenerates
Preview, retaining selection and never starting Rebuild. The native setup window
and reminder control are visually accepted; this is separate from installer qualification. Injected platform checks do not qualify
real macOS 15/26/27 or Intel hardware, and neither fixtures nor a development build
qualify clean-Mac installation. Native checks on an Apple Silicon development Mac running macOS 27.2 covered the
actual Debug app's initial scene, focus, both external-action intents, reminders
across launches, Settings entry, native close, fresh checks, delayed/unknown startup,
and healthy real Homebrew. Native Tab/Return passed with Keyboard Navigation
explicitly enabled for the check and restored afterward; Escape passed in the
ordinary session. Browser/Terminal/clipboard effects were injected in the UI matrix;
no installation was attempted. The real RestoreModel plus its isolated Core fixture
verified fresh Prepare/Preview and no Execute. These boundaries are distinct from
real installer/clean-Mac qualification. See the
[focused native startup runner](../desktop/Macseed/README.md) for acceptance scope.

**Package qualification:** on 2026-11-03 the official 7.0.12 asset (release
431225594, asset 701066861, 152451269 bytes) matched its release SHA-256 and pinned
signer. `pkgutil` reported the Apple chain and trusted notarization. This host's
Gatekeeper result was `accepted` with `override=security disabled`; the raw result
contained no negative original verdict. [Apple's assessment implementation](https://github.com/apple-oss-distributions/Security/blob/main/OSX/libsecurity_codesigning/lib/SecAssessment.cpp)
explains why the override is not approval. `stapler validate` exited 65 because the
asset has no stapled ticket; independent notarization remains **unconfirmed**.
`stapler` is only a developer diagnostic, not a runtime requirement or an admission
gate in the disabled-authenticity policy.

The complete production verifier passed read-only on those same release bytes with
the disabled policy: signing-chain binding, the specific Apple Developer ID Installer
policy, current certificate dates and positive revocation evidence passed. This
qualifies local package authentication, **not real Installer launch or installation**.
Injected tests cover enabled acceptance/rejection, disabled authenticated/invalid
signer/checksum cases, unknown status, cancellation and healthy-Homebrew protection;
additional cases reject invalid signatures, overridden original denials, certificate
substitution, uncertain trust and validity/mode changes during verification. Real
Homebrew remained usable with unchanged brew bytes and Cellar/Caskroom versions.

Focused tests cover all requested Download/Verification cancellation and dismissal
paths, rapid repeated clicks, late success/error/progress, manual-window close and
uncertain handoff failure. Network/trust/Installer dependencies are injected; native
window close and the cancellable process reader are exercised directly. Cache tests
simulate boot changes and abandoned owners; no reboot or installation is performed.
Light/Dark presentation checks retain approved geometry and render the verification
**Cancel** label. Real Installer launch/installation remains **unqualified** and was
not attempted; macOS 15/26, clean Macs and other hardware require their own real gates.

The standard About panel shows the existing icon/name, tagline, version and build
from `CFBundleShortVersionString` / `CFBundleVersion`, and the Core capability
`productVersion` only when available. It includes MIT License,
[GitHub Project](https://github.com/jetiaks-AKS/macseed) and
[Report an Issue](https://github.com/jetiaks-AKS/macseed/issues). No versions are
hardcoded, no Core operation is started by About, and both entry points use
`MacseedAbout.show`. Default Bundle location, confirmation
preferences, Open Logs Folder and an updater are not implemented controls.
Preferences must never bypass fresh-plan confirmation or secure import consent.

The approved blue/lilac leaf is shared by Sidebar, Home and AppIcon. Home's hero
and three action tiles share a centered 1080 pt maximum-width container; three
columns remain at supported main-window widths, stacking only in narrower contexts.
Text spacing stays stable and Settings is pinned below sidebar navigation.
Capture, Restore and Status use blue, green and violet task icons/action cards;
Settings keeps a neutral gear. Only explicit actions start work.

Both build paths use static `Macseed.icns` through `CFBundleIconFile`, also applied
to the running app. Asset variants come from the same mark; system-icon scale is
22% larger without changing Hero/sidebar scale. See [asset generation](../desktop/Macseed/README.md#branding-assets).
Native sidebar checks measure usable detail width after safe-area insets; raw
frame width alone is not sidebar occupancy. Retain native assertions and investigate
new failures without reopening the accepted design merely from historical incidents.

<a id="capture-this-mac"></a>

## Capture

**Scan → Review / Select → Destination / fresh preparation → Confirm → Result**
uses content states in one workspace, not mandatory wizard pages.

1. Scan calls `capture_prepare` with `selection: null`. Indeterminate progress uses
   real Core phase messages, without numeric domain progress. Private staging does
   not replace ordinary Generated Configuration/Blueprint or rebuild the source Mac.
2. Review follows the [selection/disclosure contract](#capture-review--selection-and-disclosure).
   Core inventory owns status, eligibility, `selection_mode` and stable IDs. Scan
   observes the complete inventory even though developer categories/SSH Keys default off.
   Whole-category and subset selection never overlap: fully selected item domains
   use V1 category shorthand; partial selections send exact IDs. Empty scope disables
   saving with **Choose supported state to capture**. Oversized partial requests
   fail visibly under the existing V1 limit and require a fresh scan/narrower scope.
   Unknown domains remain outside bulk selection. Desktop infers no dependency graph;
   Core validates explicitly selected folder/base/parent dependencies.

   Unselected optional limitations are not selection warnings. Selected limitations
   and all real observation errors remain visible; the latter are **Scan Incomplete**.
   Global metrics count selected limitations and all observation errors; failed Scan
   retains its failure route. Secure IDs and counts stay separate from ordinary scope.
3. A native save dialog chooses the destination; Desktop normalizes exactly one
   `.mbt` suffix, then prepares the chosen selection again. Inline confirmation
   shows destination and **Included in this capture**, without repeated aggregate
   counts. Wrapping neutral labels retain independent item/category warnings;
   preparation diagnostics stay in Operation Logs. Back edits Review without resetting
   explicit developer choices. Eligible pre-publication dependency failures retain the
   same choices through Review Selection. Edits discard old preparation; defaults are
   reapplied only by a new Scan. Whole domains
   remain whole; macOS details name selected subdomains, and VS Code Settings
   describes `settings.json` only. Fresh confirmation reflects newly observed scope.
4. **Create Saved Environment** sends that preparation's ID. Execute rescans;
   changed inventory requires fresh Review/confirmation, never a silent retry.
   Existing output requires explicit Replace in the Save Panel. Replacement is
   digest-bound; Core validates the new Bundle before atomic publication, preserving
   the old Bundle if replacement fails before commit. If Core cannot confirm
   freshness, **A New Scan Is Required** directs the user to **Scan Again**.
   Operation Logs and Diagnostic Reports retain `stale_prepared_capture` and the
   [available comparison evidence](core/APPLICATION-INTERFACE.md). Failed or
   interrupted attempts also require a fresh scan.
5. The [publication Result](#capture-result--minimal-publication-outcome) requires
   validated inclusion and consistent published domain/item counts. Core supplies no
   omitted-item inventory/count. Failure/cancellation after publication retains the
   reported location and publication fact without success, cleanup or rollback claims.

Scan, Checking Your Environment and Saving Your Environment use real compact phases,
spinner and cancellation; no per-item publication progress is invented. A clean
Result fits the minimum window; longer attention lists use the existing viewport.
View Log, Capture Again and Done remain fixed. Capture Again scans fresh; Done
returns to initial Capture without scanning or switching tasks.

Accepted real-Mac cases cover full/category/item capture, publication with and
without warnings, Reveal in Finder, cancellation, stale preparation after source
drift and a successful fresh Scan. This does not qualify macOS visual effects:
[Configuration](toolkit/CONFIGURATION.md#macos-settings) owns exact observed keys,
compatibility and stored-value semantics; [TODO](../TODO.md#macos-settings-manual-qualification)
retains native settings gates.

Secure SSH remains within Capture, not a Credentials area/password vault. The
[16H Capture interaction](#secure-interactions) uses optional, default-off SSH identity
selection and safe names/types/public fingerprints; identities are encrypted separately.
Ordinary SSH configuration stays independent; ordinary Bundle data is private but
unencrypted. Prepare neither unlocks nor proves key pairs. Missing/damaged bundled age
requires rebuild/reinstall guidance, or continuing without identities; selecting none permits an
ordinary Bundle. Passphrases use a focused native secure sheet.

## Workflow layout and disclosure

Capture, Rebuild and Check retain fixed information, one scrolling content region
when needed and a fixed action footer. Headers/progress remain live while the list
scrolls. Screens without a list retain ordinary content layout. The supported
minimum window is 1000 × 700 pt. Capture section headers and bulk disclosure
controls scroll with their content; Review's experienced control is visible only
while its container is open.

Manual Installation and Automatic Rebuild Tasks share Preview's viewport, following
conditional Prerequisites. Fix Issues and its approval guidance stay in that section;
operation availability remains independently visible. Preview's native scrollbar
has reserved space without moving the content grid. Its read-only notice appears
once beside the heading; Selection has no such notice.

Count pills share the existing oval shape (minimum 32 × 23 pt) and monospaced digits. Each tree reserves
a common count rail and independent rightmost disclosure position, with wrapping
as defined by the [shared geometry contract](#restore-geometry--shared-primitives-and-intentional-differences).
Zero counts stay hidden; textual Capture summaries remain text. Check's matching
leaves retain the accessible Already Matches checkmark, distinct from a checkbox.

Expand All / Collapse All uses stable IDs, including macOS children before their
views are created. A partially open tree offers Expand All; Collapse All clears
child expansion. Scope is defined by each workflow's interaction contract above.
Disclosure never changes selection, prepares work, starts secure input or calls Core.

<a id="restore-a-mac"></a>

## Rebuild (Restore)

**Choose Bundle → Selection → Preview → Rebuild → Result**.
**Selection = configure; Preview = read-only validation; Rebuild = execute.**
Inspection and Verification occur within these states; prerequisites do not add
wizard pages.

### Selection and fresh Preview

A native `.mbt` picker starts Core `bundle_inspect`, which owns validation,
categories/counts and encrypted-component presence. Invalid/unavailable/unsupported
input shows **Can't Prepare Restore**, a typed reason and Choose Saved Environment. Inspection
neither proves readiness nor exposes private values. Restore requires the advertised
V1 fine-selection capability; older Core gets an explicit compatibility state.

The [Selection contract](#restore-selection--visually-accepted) owns defaults,
hierarchy and controls. Core inventory owns modes, eligibility and stable IDs.
Legacy inspection without presence flags requires affirmative captured-scope
evidence. Category-only domains remain whole; item domains permit whole/subset
scope. Fully/partially/not-selected counts describe selectable Core categories,
exclude unavailable categories and do not replace Preview item metrics.
Secure Transfer defaults to `include_secure: false`; explicit opt-in selects the
whole encrypted package by default; Customize can choose an authenticated subset
under [Secure interactions](#secure-interactions).

VS Code Workspace uses per-descriptor stable IDs and safe names. Missing
folder/base/parent dependencies require explicit selection correction; no automatic
inclusion expands the Bundle ceiling. See the
[descriptor contract](toolkit/CONFIGURATION.md#vs-code-workspace-descriptor-restoration--phase-5).

Selection status and Preview Rebuild stay in the fixed footer. Preparation shows
indeterminate **Preparing Rebuild Preview**, explaining that target state is unchanged.
`restore_prepare` returns prerequisites, plan and matching/changed scope. Bundle
changes invalidate preparation. The production UI changes selection through
**Back → Review → fresh Preview**; Preview has no selection checkboxes. The model's
draft-edit path retains immutable Preview evidence and disables Rebuild until explicit
**Refresh Preview**. Counts/readiness still describe the prepared scope. Excluded
domains remain available for reselection; excluding SSH removes its prerequisite
without weakening checks when selected. Back retains selection but requires fresh
Prepare. Failed/cancelled/interrupted refreshes clear old Preview evidence.

The [read-only Preview contract](#rebuild-preview) owns current grouping, filtering,
summary cards and disclosure. It renders the effective prepared scope without
changing selection; manual App Store work stays outside automatic metrics.

Preview exposes reported installs, settings writes, backups, clones/branch actions
and restarts. Unknown observation is never a planned mutation. No private values,
remote URLs or credentials are needed to explain actions. Homebrew Applications and
Packages stay separate through Preview, Rebuild and Result. Qualified repairs show
Will Repair / Ready to Repair and Repairing; finishing execution awaits Verification.

Desktop supports topology-aware Rebuild Preview and confirmed Rebuild through Core.
Clone, Add Worktree and HEAD changes use existing progress and Verification-aware
Result presentation. Dependent actions show Conditional until Core can inspect the
created base; conflicts and Unsupported/Unverified requirements stay visible.
Rebuild requires ready prerequisites and executable changes. A completed all-matching
Preview shows Everything Already Matches; it does not start Execute. Partial/unknown outcomes do
not become full Success. Graceful Stop and fresh-plan re-entry retain the existing
lifecycle. See the [Workspace contract](toolkit/CONFIGURATION.md#topology-restore-execute--phase-4).

### Prerequisites and consent

All-satisfied or unneeded prerequisites have no Preview section or reserved space.
Stale, pending and unknown evaluation never imply success. The execution-launch
secure bridge requirement is not a failed environment evaluation. Core-owned
operation availability retains its explanation independently of prerequisite issues.
Visible prerequisite rows keep category names, Action Required, specific reasons
and their own disclosures; no duplicate overall Action Required label is added.
Independent actionable/manual conditions remain visible. Group only compatible domain/scope/reason/action records,
without changing item counts or hiding independent problems. Core reports all cask
conditions and the first operation-wide blocker in other domains; resolving one
may reveal another. Do not imply exhaustive readiness.

**Fix Issues…** appears only for supported PKG preparation or Automation access.
Ordinary Preview never prompts for permission or downloads installers. Fix Issues
checks Automation first, prompting only if undetermined; denied/restricted access
needs System Settings or administrator recovery. Explain System Events access for
login-item inspection. A fresh Prepare clears only resolved warnings, retaining
independent issues and the same current selection.

PKG preparation lists concrete casks and requests separate consent to download and
inspect inert installers. Consent binds the displayed identities/current selection;
changed or expired identities need new consent. Refusing PKG-only preparation keeps
Preview; after an Automation check it rechecks without PKG consent. Inspection
produces a new Preview requiring separate Rebuild confirmation. Exact lifetime,
identity and execution rules belong to the [Core contract](core/APPLICATION-INTERFACE.md#explicit-pkg-installer-preparation).

Rosetta remains an item-scoped manual Terminal prerequisite with **Refresh Preview**;
Fix Issues never installs it. Distinguish a required installation from a failed
check. Missing Homebrew requires external installation. Explain Command Line Tools,
`mas`, VS Code CLI or network only when relevant. A missing/damaged bundled age
requires rebuilding/reinstalling Macseed, not installing an external tool. Administrator, Apple ID,
SSH agent/known-host and vendor authorization are external actions; native dialogs
may appear. Never invent Fix All or feed credentials into Core's closed stdin.
`safely_satisfiable` is a Core capability, not authorization for a client mutation.
Homebrew confirmation explains its separate masked administrator prompt.

Item-local unsupported casks/no-action conflicts remain visible while independent
executable work can proceed; global prerequisites still block Rebuild. Unsupported
is not promised to become executable after recheck. An all-unsupported or zero-change
plan enables Rebuild only with a qualified operation recovery receipt and satisfied
operation prerequisites. Privileged uncertainty blocks Homebrew re-entry even
if payload checks succeed. No force overwrite, reset, cleanup or removal is offered.
Unknown reasons get neutral guidance and their code in Operation Logs.

### Rebuild and Result navigation

Rebuild requires a ready, current prepared plan, unchanged selection and either
executable work or a qualified recovery receipt. Native confirmation sends the exact ID/selection; it never silently
prepares again. Core revalidates before mutation. A later network/account/tool
failure remains possible. **Restore Plan Is Outdated** directs `stale_plan` to
Refresh Preview; “no changes” is shown only with explicit no-mutation evidence.
Structured freshness evidence retains prepared/requested/recomputed IDs and available
component fingerprints; missing components remain unknown, and changed planning
facts do not prove target mutation. [Core](core/APPLICATION-INTERFACE.md#restore-plans-and-re-entry)
owns the fields. Workflow uses concise guidance and View Log; diagnostic export
uses the shared immutable report under its existing privacy allowlist.

Activity uses real phases/records, never synthetic percentages. Normal Execute
includes Core Verification; incomplete/failed/interrupted work retains only available
evidence. Result distinguishes completion, attention, failure, cancellation and unknown
effects under the [result contract](#restore-result-contract). **Refresh Preview /
Check Current State** retains Bundle/selection and prepares afresh; **Done** clears
the session. Re-entry is not Resume. Session ownership survives window closure;
close/reopen/quit behavior still needs remaining lifecycle qualification.

Stop Rebuild always confirms, with Continue Rebuild the default/Escape action.
Accepted Graceful Stop finishes indivisible work/post-checks and stops new admission;
Force Stop is a separately confirmed emergency action. Neither implies rollback or
universal native-installer interruption. See [cancellation](#restore-cancellation-safety).

### Assisted App Store Restore

App Store Applications comes first inside Applications & Tools in Selection,
followed by Homebrew Applications and Homebrew Packages. VS Code Extensions and
Settings appear under Application Extras → VS Code.
Selection counts retain requested Bundle IDs; Preview uses effective requirements
after confirmed Cask precedence. Refresh/back navigation preserves requested scope.
Unresolved overlap retains both requirements; App Store-only selection stays valid.
Identity, cache/provenance and protected App Store target rules are owned by
[Configuration](toolkit/CONFIGURATION.md#other-application-generated-inputs).

Preview puts one App Store card under **Manual Installation** only for missing or
unverified requirements, after applicable Prerequisites and before **Automatic
Rebuild Tasks**. A fully installed inventory and its review action are hidden here.
There is no general Tasks
heading. The [Preview controls](#rebuild-preview) leave Manual Installation unchanged.
Manual/automatic rows share status geometry;
width references contain distinct status/disclosure combinations, not copies of the
whole inventory per row. **Review App Store Apps** opens a dedicated screen without
reloading the Bundle or changing selection.

That screen shows **Installed — N of M selected**, or **All Installed**. Needs
Attention has no aggregate number; its text separates missing/unverified counts.
Hide zero metrics. All effective apps appear immediately in one surface, ordered
Missing, Unverified, Installed, without a repeated category header/disclosure.
Missing/Unverified rows retain **Open in App Store** via validated numeric IDs and
`NSWorkspace`. Opening a page changes no installation evidence. **Not in App Store**
means the provider requirement is unsatisfied, not physical absence.

**Refresh Status** performs existing Core preparation with the same selection.
From Result it starts a fresh Preview; returning without refresh preserves Result.
**Cancel Refresh** is available only during that screen's read-only Prepare and
uses CoreRuntime cancellation bound to its operation ID. Confirmed cancellation
shows **Refresh cancelled**, retains the Bundle and selection, and enables Back
and retry. A valid completion wins a cancellation race; missing terminal evidence
shows an interrupted refresh instead. Failed/cancelled refresh clears stale
installation claims; no Execute stop or confirmation is involved. App Store-only plans have no
executable Rebuild; manual issues do not block independent automatic work. Apple
App Store owns installation/account authorization. MASHelper/XPC and automatic MAS
installation remain retired, including deployment/registration paths.

Result uses the [outcome-specific presentation](#restore-result--visually-accepted):
its App Store row offers Review App Store Apps and outstanding counts; names and
installation actions remain on this manual screen. Manual IDs count once and never
as automatic verified successes. Unchecked manual requirements are not confirmed
problems in a stopped result.

<a id="environment-status"></a>

## Check (Environment Status)

Environment Status supports legacy Bundles and validated Workspace Topology v1
Bundles, including selected base/linked/nested checkouts, Workspace Folder structure
and VS Code descriptor relationships. [Configuration](toolkit/CONFIGURATION.md#topology-environment-status--phase-6)
owns the bounded comparison contract. [Roadmap](../ROADMAP.md#complete-workspace--git-worktree-restoration)
records Phase 6 and bounded real-Mac Core E2E acceptance; native Desktop E2E with
that selected Bundle, full SIGTERM recovery and packaged qualification remain open.
The existing layout and [Bundle-only handoff](#bundle-handoff) are preserved.

**Choose reference → Compare → Result** uses inline Domain → Items disclosures.
For a complete match the green Match card follows the saved environment name
directly. The Differences Found card also appears without a duplicate headline.
Incomplete checks, unavailable results and empty scopes retain their explanations.
The initial Choose Saved Environment card owns reference selection and its read-only
notice. Normal Desktop selects an explicit `.mbt` through a native picker, displays
the filename and clears old results without comparing automatically. Generated
Configuration/Blueprint controls are not exposed. Never substitute ambient state,
run Discovery or compare a new scan of this Mac with itself.

Core `environment_compare` validates/stages the Bundle privately, preserves its
Blueprint/provenance, compares read-only and removes staging without publication or
secure decryption. Older capability evidence gets an explicit compatibility state.
References are window-session-local. **Check This Mac**, **Check Again**, Cancel
and Choose a Different Environment are explicit; Restore never auto-runs Compare.

Only a completed validated result can show conformity. Failed/interrupted/malformed
or contradictory results and mutation/publication claims cannot retain a clean prior
conclusion. Empty comparable scope says **No comparable requirements**; invalid or
unavailable input asks for another reference, changed input needs a fresh check.
Confirmed Cancel returns to selection retaining the Bundle; missing terminal evidence
is interrupted/unknown. Internal staging/reporting I/O failure is not automatically
`bundle_unavailable`, which describes source availability.

### Protected SSH keys in Check

**Check This Mac** runs ordinary comparison, then checks all saved SSH identities
when the Bundle contains `secure.age`. It requests the Bundle passphrase through
the existing secure input. Successful inventory authentication continues directly
into comparison; no separate key-selection action is required. A Bundle without
protected keys has no authentication prompt. Default locations are `~/.ssh` unless
explicit custom locations were configured.

The existing two private Core operations remain separate. Desktop can hand the
Bundle passphrase once from inventory to comparison within the same read-only Check,
with the exact Bundle and operation context, for at most 120 seconds. The transient
handoff is cleared on use, cancellation, failure or completion; it is never reused
by another Check or Rebuild. Check does not request individual SSH-key passphrases:
it compares authenticated saved private/public bytes after public metadata validation.
This proves saved-file equality, not fresh cryptographic private/public correspondence
or SSH usability. Capture/Rebuild/Import validation remains unchanged. No decrypted
keys or durable credential cache is retained by Desktop.

Results use **For Experienced Users → SSH → SSH Configuration / SSH Keys** and the
existing read-only rows/counts. When every saved key matches, SSH Keys shows
**Already Matches** and its identity rows, without local buttons or a coverage notice.
For Missing, Different, Unverified or Not Checked, contextual **Check Again** and
optional **Change Location…** appear immediately below the message, leading aligned
inside SSH Keys. The status rail retains only status/counts/disclosure. Change Location
opens the authenticated inventory for existing custom directories or an explicitly
smaller scope; it only checks those locations and never moves/imports keys.
Opening and editing the dialog keeps the previous comparison intact. Selection and
locations remain a transient draft; **Cancel** discards it without a Core operation,
changed counts, or an unconfirmed mapping. **Check Selected Keys** commits the draft
and starts a fresh protected comparison, invalidating the old protected evidence.
The draft is bound to the current Bundle, Check, authenticated inventory and prior
selection/mapping; changing that context invalidates the draft.
Protected names/fingerprints appear only there; result rows use “SSH key 1”, etc.
Each identity contributes once. Unchecked identities are never Matches: partial
coverage shows **Check Incomplete**, checked matches remain visible, and known
unchecked identities contribute Unverified counts. Before inventory is available,
coverage is unknown and no identity count is invented. Remote SSH authentication
is not tested.

Cancelled, failed, different or incomplete protected checking retains ordinary results and
offers **Check Again** inside SSH Keys. This retries only the protected operations;
it does not repeat ordinary domains or require the location dialog. Custom mappings
remain bound to the same Bundle/context. Full matching coverage hides all local actions.
A replaced Bundle or invalid private comparison context requires a fresh global
**Check Again**. Global Check always performs fresh ordinary and protected comparison.
No Check consent authorizes Secure Import or Rebuild.

**SSH key references** appears under Details by Category when Core cannot qualify
the configured references. Without a saved key component, a protected key can
satisfy reference coverage through its safely observed public envelope and adjacent
public file. With saved keys, the authenticated Check requires complete, same-operation
path and pair correspondence. Neither establishes private-key usability or remote
authentication. The [Core contract](core/APPLICATION-INTERFACE.md#optional-protected-ssh-check)
owns both evidence paths.

### Status presentation and counts

Results show Match, **Differences Found** and Needs Attention; Not Applicable appears
only for Core Coverage `no_requirement`. Zero metrics are hidden. Excluded,
unsupported, unverified and unresolved scope never becomes Match. Different/Missing
are red, Match green, attention/unsupported/unverified amber. Different + Missing
forms the red Differences Found count. Summary cards show the status and its available
count. Details by Category retains the individual outcomes and diagnostic explanations.

Needs Attention counts independent unverified/unresolved evidence, including
Unsupported once. Confirmed differences and dependent checks blocked by a proven
absent repository do not add attention counts. Uncountable independent diagnostics
show **Unsupported or incomplete checks** without a fabricated number. Overall
confirmed differences alone produce Differences Found; incomplete run integrity
prevents a clean conclusion. Category Needs Attention takes precedence when
independent warnings/gaps coexist with differences.

Details use two Check-specific read-only sections, with no selection controls:

- **Standard Setup:** App Store Applications, Homebrew Applications, Homebrew
  Packages, macOS Settings (included Finder/Dock/other settings), Application Extras
  (VS Code Extensions and VS Code Settings).
- **For Experienced Users:** Git (Git Configuration, Git Repositories / Worktrees),
  Workspace (Workspace Folders, VS Code Workspace), SSH (SSH Configuration, SSH Keys),
  Shell → Custom Commands (separate Aliases & Functions and Scripts categories;
  legacy snapshots under Shell Settings), in that order.

Only evidenced categories appear; empty parents are omitted. Unknown future domains
retain their original names/evidence at the end of Standard Setup. Section headers
do not disclose. Logical categories and their children start collapsed, and Expand
All / Collapse All includes exactly their visible disclosure IDs. Existing row
geometry, status columns, badges, summary cards and footer remain unchanged.
Expanded rows suppress an identical aggregate label only when the visible child/leaf
evidence fully represents it. Additional independent evidence keeps its warning.
Count badges remain visible; the suppressed status remains in the title's accessible
value. Standard icons stay blue; developer parents/children use the shared orange.

Matching categories show Already Matches plus applicable counts; matching leaves use an accessible checkmark without
generic subtitles. Problem rows retain short explanations and independent diagnostics
correlated by owner/domain/item ID; technical evidence stays in Operation Logs.
App Store names use validated Bundle labels; missing labels stay neutral, IDs remain
in Core/model evidence. Absent `stored_preference` means the saved preference is
not explicitly set, not that a feature is missing or a system default was inferred.

SSH Configuration keeps one logical aggregate `config` comparison. When Core supplies
validated Host evidence, its existing collapsed category shows saved Hosts directly
as children in canonical order, replacing the technical `config` leaf. No intermediate
row, subgroup or new disclosure level is added. Individual Matches require Core's
Host assessment; Swift never parses SSH or derives matches from aggregate equality.
Check statistics replace the single `config` contribution with each qualified Host
exactly once: SSH Configuration badges, SSH parent badges and summary cards use the
same outcomes, keeping Missing and Different separate. Core comparison/Verification
records and verdict remain aggregate. SSH Keys and independent unresolved coverage
retain their own counts; Unsupported counts once within Unverified/Needs Attention.
Absent or invalid optional Host detail keeps the valid aggregate fallback. Fresh
protected results and Check Again rebuild these statistics without accumulation.
The direct Host layout is visually accepted; this counting correction is separate.
An unresolved IdentityFile row
explains incomplete reference evidence. Complete Core-proven saved-state correspondence
removes that warning without adding a matching requirement or claiming key usability.
The underlying unresolved diagnostic remains available without a second generic
prerequisite sentence. Capture/Rebuild/Import predicates and approvals are unchanged.

A legacy partial snapshot may also have a separate opaque coverage record. Only an
unresolved SSH coverage owner with a partial source and its own scope-level
`partial_source_coverage` diagnostic is labelled **SSH configuration coverage**.
It retains Needs Attention and its original count. **SSH key references** remains
specific to IdentityFile dependency evidence; unrelated opaque records are not
renamed and aggregate config Matches do not imply full source coverage.
Rebuild Preview uses the same **SSH configuration coverage** label only for its typed
SSH `scope` warning with reason `partial_source_coverage`; behavior and counts are unchanged.

Rebuild Preview uses the same direct Host hierarchy for the current selected scope,
with existing Already Matches / Changes Planned / Needs Attention vocabulary.
`RestorePreviewVisibility` continues to hide matching rows. Planned Hosts require
the authoritative aggregate plan and operation readiness; conflicting Hosts and
missing Hosts under shared blockers never promise changes. Existing secondary item
text explains a confirmed conflict, while shared inspection/prerequisite problems
use the existing category/Prerequisites presentation and suppression rules. Matching
and planned rows remain compact. Selection controls and aggregate execution/Result
are unchanged; Preview evidence is not post-execution success. The optional
Host projection follows the final Core Secure Compare decision when SSH Keys are
selected, retaining the aggregate fallback for older responses. The
[Core metadata](core/APPLICATION-INTERFACE.md#ssh-host-presentation-evidence) is excluded
from persisted operation logs and Diagnostic Reports.

Check and Preview statistics replace only the requirement that owns qualified Host
detail. Check uses its comparison record's domain/item identity; Preview keeps
`TaskDomainPresentation.items` as the original operation projection and keys
`previewItemDetails` by source domain/item identity. `previewItems` replaces that
owner once and supplies category/parent badges, Preview metrics, attention summaries
and the all-matching total. Matching rows still follow ordinary visibility rules.
Two planned Hosts count as two user-facing items while remaining one Core operation.
Execution, receipts, Verification and Result continue using the original requirements.

The current Host metadata version qualifies the saved `config` requirement; it is
not a one-requirement limit on SSH Configuration. Other independently qualified
requirements retain their own rows and counts, even when display labels coincide.
Detail identities include their owner; labels never establish ownership. Future
Core capabilities must supply their own validated identity/evidence before using
this existing hierarchy. No additional SSH sources or grammar are implemented here.

Capture/Rebuild Selection uses **Shell → Custom Commands → Aliases & Functions /
Scripts**. Individual aliases and functions share the existing native rows and checkboxes.
Every named definition uses **Alias: name** or **Function: name**, including Capture
review/confirmation/results, Rebuild selection/Preview/progress/results/attention,
and Check outcomes/details. Native presentation lists Aliases before Functions and
sorts names within each kind by locale-independent UTF-8 byte order. Prefixes are
idempotent; source/load order, Core plan order, selected IDs and Bundle bytes are
unchanged. Historical whole-file rows keep their existing presentation. Scripts
display the filename, or the shortest unique parent-path suffix for duplicate
filenames; hover and accessibility help retain the validated HOME-relative path.
This display projection applies to Capture, Rebuild and Check without changing
identities, destination paths, consent or payloads.
In Rebuild Selection, Aliases & Functions and Scripts use the same primary callout
as Capture Selection for positive selected counts. A zero count stays blank.
The aggregate Shell and Custom Commands statuses retain secondary contrast. Compact Script chips show local path help after a 200 ms
hover delay, retain accessibility hints and cancel pending help on exit/disappearance;
they do not change the system tooltip preference.
Their parent selects/clears every eligible definition with None/Partial/All states.
Qualified typed observation and mixed inventories retain explicit
`shell-alias:`/`shell-function:` IDs even when all are selected. Legacy-only Alias
inventories retain supported whole-category selection; subsets retain exact IDs.
Other domains still use compact category selection and legacy whole-file Shell uses Shell Settings.
Capture Confirmation reports Alias/Function counts. Core's unavailable/unsupported
Function observation is shown in the existing Shell row and selected-scope confirmation.
**Functions unavailable** denotes missing observation capability; **Functions excluded**
denotes an unsupported or unsafe source context. One combined coverage explanation
uses fixed messages mapped from bounded Core reason codes, states the eligible Alias
count (selected count in confirmation, saved count in Result), and retains partial
Shell coverage. Unknown codes use neutral text, never raw diagnostics. A successful
fresh observation clears unavailable/excluded messages. No private source bytes or
paths are displayed; parser success alone does not qualify a dynamic startup context.
Custom Commands reuses the nested group header used by VS Code; Scripts reuses
native category disclosure and item selection. Scripts lists each detected
file candidate once, including shared dependencies. Capture initially exposes
metadata-only dependencies with available checkboxes after a related alias is
selected. A checkbox explicitly authorizes its exact file and immediately starts
Core preflight. The existing parent Include dialog authorizes its exact reviewed
file set and starts the same operation. **Checking…** appears in the existing row
and header; final Prepare is disabled while it is pending. There is no separate
inspection button or screen. Qualified files retain selection; rejected files
remain unselected with sanitized reasons. Ordinary alias selection survives a
script rejection. Cancel stops the pending check and permits retry without Scan.
Known rejected files remain explained and outside the eligible parent scope.

The operator accepted the Shell Settings presentation in the [controlled real-Mac workflow](qualification/SHELL-SETTINGS-B6A-2026-11-25.md).
Shell groups **Custom Commands**, **Variables & PATH**, **Shell Settings** and **Shell Integrations**. Capture
and Rebuild show Shell Settings when supported items exist. Its populated Shell Options,
History, Key Bindings and Completion groups share the existing selection and disclosure controls.
Completion is shown when the negotiated Core returns eligible initialization or
style items. The B6A acceptance record covers the first three subgroups.
The [B6B.1 mixed Native run](qualification/SHELL-COMPLETION-B6B1-2026-11-30.md)
accepted Completion with an existing user-owned function. Files in the qualified
search directory are prerequisites and have no separate selection or picker.
Clicking a mixed Settings subgroup selects all its eligible items. A setting counts
once in Preview, Result and Check. Shell selects all eligible children. Variables
& PATH selects only its listed declarations and initializers. The existing group
selection controls provide plaintext guidance and relevant limitations before
selection. The checkboxes authorize the exact selected IDs. Capture Confirmation
discloses plaintext storage before publication, including any capture-only limitation.
Existing native help retains declaration provenance and full paths where needed.
Adding executable Scripts requires a separate decision. Shell Integrations contains
populated Starship, fzf and zoxide subgroups. Starship has separate startup and configuration items,
accepted in the [B6B.2 mixed Native run](qualification/SHELL-STARSHIP-B6B2-2026-12-04.md).
For selected integrations, the destination panel discloses plaintext storage before publication.
Starship group Info retains this guidance in Capture Confirmation. Selecting a
recognized initializer, reviewing the prepared Preview and confirming Rebuild
authorize its qualified target-local provider. Native sends the planned activation
IDs with the confirmed plan. A change to selection or relevant provider evidence
requires a fresh Preview. Scripts and SSH retain their independent approvals.
Integration counts remain part of
the physical Shell plan. [Starship recovery](toolkit/CONFIGURATION.md#starship-prompt-recovery-b6b2)
defines the supported forms and provider trust boundary. When no declaration
is eligible, the existing Shell command category Info can carry scan coverage.
Qualified selections remain Ready to Save. Rebuild uses
its existing Shell selection controls for Variables & PATH alongside Custom Commands.
Preview reports Core's target qualifications, including conflicts. The universal
Rebuild confirmation and separate Scripts consent retain their established behavior.
Desktop binds the validated v2 Bundle inventory to the recovery capability of
the active Core. Selection and Preview show the saved startup context and
destination. Prepared item-local skips retain their own Result and Check outcomes.
After recovery is complete, a fresh Preview with no executable changes leaves Rebuild unavailable.
The [controlled mixed real-Mac workflow](qualification/SHELL-VARIABLES-PATH-2026-11-20.md#controlled-real-mac-acceptance) passed. Progress uses one flat Shell row for a mixed selection and the selected category name for a single qualified category. **Plugins & Themes** is conditional
on useful Core support and relevant items. Empty future categories are hidden.
Historical whole-file snapshots retain **Shell → Shell Settings → Saved Zsh file**, their
`shell-zsh` identity and behavior. Source files, ZDOTDIR and dependency directories
do not become disclosure levels. There is no extra Zsh Configuration wrapper.

Names are display metadata; Swift never decodes command bodies or resolves source
paths. Check/Preview count each Alias/Function once, with independent **Shell coverage**
evidence. Core's `shell_activation_unknown` informational record does not add an
attention badge or requirement. Check retains category-specific help for definitions
and scripts. Variables & PATH and Shell Settings omit routine activation Info.
Preview shows populated Shell subgroups in the same order as Capture, Rebuild Selection
and Check. It keeps matching rows in its counts and hides fully satisfied Shell child branches.
A blocked Variables & PATH prerequisite uses declaration or startup-order guidance.
File prerequisites retain the Scripts guidance. Runtime activation and dynamic startup remain unverified.
Other scope warnings and unresolved selected requirements retain Needs Attention.
Matching rows remain suppressed in Preview. Coverage text
explicitly distinguishes matching aliases from other unsupported/unincluded Shell
state. Core alone qualifies missing source structure/dependencies and additions to
original files; conflicts and unqualified prerequisites remain blocked. No source-file aggregate inflates
item counts. Invalid optional Check labels fall back to “Alias: Name unavailable” or “Function: Name unavailable”.
Function labels require validated names matching their SHA-256 identities and a
`function_definition` evidence owner. Mixed Bundle Restore uses existing individual
selection, read-only Preview, confirmation/cancellation and fresh approved Execute.
Match confirms saved-definition conformity, never runtime activation. See the
[Shell contract](toolkit/CONFIGURATION.md#shell--zsh-configuration).

Capability-3/4 executable transfer and v5 script-file inclusion are default off. Scripts has the same native
none/mixed/all checkbox as other selection groups, plus individual file checkboxes.
Its checkbox selects the exact currently eligible files; it never grants wildcard
permission. Shell and Custom Commands include eligible scripts in their selection
state: all aliases with scripts excluded is **Partially Selected**. Rebuild's footer
likewise reports **Some items excluded** while eligible scripts remain excluded.
In Capture, clicking an unchecked Shell or Custom Commands parent selects its eligible children.
If any new Script needs authorization, **Include executable scripts?** lists those files
and explains that executable code is saved unencrypted. **Include Scripts** requests
per-file qualification. **Continue Without Scripts** selects the ordinary children
in scope and excludes all Scripts. **Cancel** preserves the entire previous selection.
Clicking a checked or mixed parent clears its children immediately without a dialog. Selecting collapsed Scripts
uses the same decision for files alone. Individual alias deselection preserves independent
file choices. Variables & PATH shows one selected count, or **Not Selected** at zero.

Rebuild retains its existing parent behavior. A mixed or checked parent clears its
children. For a previously empty parent, **Aliases & Functions only** keeps existing
file choices, **Include N scripts** authorizes the listed identities, and **Cancel**
preserves selection. For collapsed Scripts, **Keep current selection** leaves all choices
unchanged. Both workflows recheck candidates and their observation identities.
Unchanged authorized files do not prompt again. Expanding/collapsing never
grants consent. Selecting an alias proposes associated files without selecting them.
Deselecting their last alias retains independently authorized file choices. The
existing Scripts checkbox can keep the file selected on its own under capabilities 4/5.
Capture/Rebuild then creates no unselected aliases or source relationships. Legacy
capability-3 files still require an associated alias. Back/Next preserves explicit choices; a fresh
Capture Scan or newly opened Bundle clears them. Both workflows bind selected files
to fresh Core evidence; changed or unconfirmed files invalidate authorization.
Rebuild offers only saved payloads and requires independent consent;
Capture authorization is never inherited. Core validates content, scope and freshness;
Swift never reads bodies. Each selected v5 script has its own Selection/Preview
identity, including an alias-linked file; repeated discoveries never add another
file item. An independently selected v4/v5 file without selected aliases has one
Core-qualified file identity in the same Shell module. Its Preview row stays under
Scripts. Rebuild Progress keeps a flat execution row. Rebuild Result groups visible
requirements under Shell, with Aliases & Functions and Scripts under Custom Commands,
Variables & PATH, the populated Shell Settings subgroups and populated providers under Shell
Integrations. Check reports file conformity.
Capture Scripts Info explains inspection, unencrypted saving, the limits of secret
checks, possible later execution and separate Restore consent. Rebuild retains
**Restore trusted scripts only. They may run later.** inside expanded Scripts. The consent dialog lists the reviewed files using their shortest unambiguous filename suffixes. Scripts' checkbox/count covers
currently eligible files; pending checks and disabled files explain checking, unsupported
content, failed observation or the need to select a related alias.
Capture's **Add Script…** action sits left aligned inside expanded Scripts, above
the candidates. The header retains its checkbox, icon,
title, selection status and disclosure chevron. Add Script remains reachable with
empty Discovery and accepts multiple files through the native macOS picker; repeat
picks can come from different folders. Core qualifies and deduplicates files; new
candidates remain unchecked. V5 includes recognized non-executable Shell/Python
files without changing their original modes. There is no Scan Folder button.

Capture Selection, Confirmation and Result count Aliases & Functions, Scripts,
Variables & PATH and Settings as independent functional domains when they contain selected items. They keep
one physical Shell module. Each selected definition, declaration, initializer and
unique script file contributes one Selected Item, including files referenced by aliases.
Manual/automatic discoveries of the same file count once. Result derives functional
counts from validated saved-file identities, while physical Bundle and Rebuild/Check
counts retain their own semantics. A selected file remains one item after its aliases
are deselected.
Publication receipt validation uses the negotiated typed Shell version to distinguish typed individual
Script requirements from legacy alias-associated files; counts, prepared identity,
destination and exact consented file identities must still agree.
The primary UI shows concise safety text, actionable rejection reasons and statuses.
It does not repeat generic inspection explanations for every unexamined candidate.
Existing details/logs retain sanitized diagnostics; no code contents enter logs.
V5 accepts the documented ordinary macOS xattrs and preserves quarantine; unsupported
metadata produces a concise rejection. Raw quarantine/origin values are not UI diagnostics.
Aliases & Scripts v5 is **Implemented / Real GUI E2E Accepted** within the
[four-object A/B/C scope](qualification/SHELL-RECOVERABILITY-2026-11-12.md#real-gui-abc-acceptance--2026-11-15):
final Check reports four Match, and fresh Preview reports four Already Match with
zero changes. The existing partial Shell coverage warning remains; this does not
qualify every dynamic startup configuration or unrelated visual/release gates.

The existing native information popover beside Scripts explains per-file consent,
qualification, unencrypted storage, limited sensitive-content detection, non-execution
and unresolved opaque-body dependencies; Rebuild help also explains
independent authorization, protected existing files and later startup execution.
Opening help never changes consent or disclosure state; keyboard and accessibility
actions use the same native control as other category help.
Capture Selection shows a shared inspection problem immediately below the category
header, before the list. A safely identified excluded Alias appears in name order
with its explanation directly beneath it. It has no checkbox and contributes
nothing to the selectable total. The existing Aliases & Functions help explains
runtime coverage. Collapsed parents retain the attention status for affected children.

Capture Confirmation keeps counts and **Ready to Save** in **Included in this capture**.
Selected Scripts carry their plaintext warning there. Selected SSH identities retain
the separate encryption and passphrase guidance. Capture Result retains Save Complete,
publication metrics, destination and attention. Affected categories reuse Rebuild
Result's expandable category headers, counts and item rows. Definition coverage appears
under Shell → Custom Commands → Aliases & Functions. A general Shell issue stays under Shell. For an observed, qualified
item inventory with only excluded initialization (`unsupported_context`),
`source_partial` is information in the category's existing scope help, not another
Needs Attention metric, parent warning or confirmation banner. It does not claim
runtime activation or complete startup transfer. Unsafe, changed, ambiguous or
unknown qualification evidence retains actionable attention. Other category
warnings and the existing collapsed/expanded propagation are unchanged.
Other supported categories retain their own requirement or coverage explanations.
Selected child warnings propagate as **Needs Attention** through Custom Commands
and Shell in Confirmation, including collapsed headers. Affected parents never use
Ready wording; clean siblings may remain Ready to Save. Result's separate attention
message identifies incomplete Shell coverage only from Core `source_partial` evidence,
without treating successful publication as a failure or naming an unproven missing file.
The Scripts confirmation list has one warning: **Selected script files will be
saved unencrypted.** It does not repeat the consent policy.
Prepared Scripts uses **Ready to Save / N items included**. Genuine selected-file
issues use **Needs Attention**; an unrelated alias-coverage warning does not change
Scripts readiness. Functional-category status remains visible through disclosure.
Rebuild Preview retains its existing action-focused developer hierarchy and hides
matching items. Shell has separate **Aliases & Functions** and **Scripts** children.
Associated dependency writes appear once per file in a compact subordinate list,
without logical-item counts or operation badges. That list disappears when matching
or blocked; a missing unselected dependency remains an actionable blocker under its
alias. Independently selected v4 files instead use their real Core file requirement
rows under Scripts, including blockers and ordinary counts. Matching rows remain
hidden. No synthetic task or duplicate Planned count is added.
Blockers keep short visible reasons and a next action. Per-alias Core reasons
distinguish missing commands, missing folders/files, unsafe observation and
unqualified operands. Check and Preview share those factual explanations;
uncertainty never becomes an installation instruction or a planned change. Missing versus unsafe files,
uncaptured scripts and declaration versus dependency conflicts are not distinguished
unless Core evidence supports the distinction. Planned-file lists omit repeated
non-execution explanations already available at selection.
Final confirmation shows **Rebuild this Mac?**, “Macseed will apply the changes
shown in Preview.” and **Cancel** / **Rebuild**. When selected work is blocked,
the sheet also shows “Some selected work is blocked and will remain unchanged.”
Keep specific blockers and their consequences in Preview. Ordinary planned
integration rows show the action once. Future qualified standard integrations
use the same selection, Preview and confirmation flow. Keep component-specific
paragraphs and separate integration consent controls out of that flow.

Progress and Result stay execution-oriented, with flat category rows under **Standard Setup**
and **For Experienced Users** and unchanged receipt/Verification
operation accounting. Result partitions physical `shell-zsh` rows by their existing
requirement identities into **Aliases & Functions** and **Scripts**. Verified
independent scripts remain visible when alias restoration fails. A resolved Shell
scope with the linked informational activation diagnostic and final per-item evidence
can supersede Preview’s coverage warning. Eight verified requirements then show
**8 Verified** with no coverage issue. Item mismatches and genuinely unresolved
coverage retain **Needs Attention**. View Log retains the underlying evidence.
A pending Shell publication is shown as recovery evidence requiring review, with its concrete reason in View Log;
Refresh Preview does not clear that evidence or enable unsafe retries.
Check uses Shell → Custom Commands with separate
**Aliases & Functions** and **Scripts** children, retaining matching rows and
independent coverage. Every saved capability-4/5 payload has one real Core file
requirement, even when associated with selected aliases; shared scripts are counted
once. File labels come from the qualified payload and predicate owner.
[Configuration](toolkit/CONFIGURATION.md#shell--zsh-configuration) owns file comparison and
the additional Verification/Check requirement accounting. File-only Capture
Confirmation omits the Scan's unselected alias-coverage notice; other warnings remain.
Check shows **Some Shell settings or dependencies are outside the saved scope.**
for qualified partial coverage, with the full explanation in the existing information
popover. Independent additional problems on the same row stay visible. Statuses,
coverage evidence and requirement states are preserved. Needs Attention counts
unverified requirements and incomplete coverage. Independent uncounted diagnostics retain a nonnumeric
summary. Selection keeps All/Partially/Not Selected and positive nested item counts;
selected parent warnings also visibly say **Needs Attention**, with existing help.
Known `partial_source_coverage` plus `dependency_unavailable` scope diagnostics
use the same concise coverage text; details retain both codes. Independent errors
remain visible. A rejected `script_transfer_unsupported` Prepare can return to
retained Selection without rescanning. No rejected prepared result is reused, and
subsequent Prepare rechecks eligibility, selected scope and freshness.
Capability 3 retains partial Shell coverage even when every selected alias and
qualified dependency matches. That no-op Preview hides matching aliases but keeps
the coverage warning; it cannot show the global **Everything Already Matches** card.
Successful recovery can therefore show a Verified alias alongside an overall
Needs Attention result. File bytes/mode and declaration/source conformity are
checked without running the script; neither proves its runtime behavior.

The Shell hierarchy, individual controls, Confirmation organization, action-focused
Preview, separate Check alias/script categories and Capture Result disclosures are
accepted within the real GUI A/B/C checkpoint. The accepted Rebuild Progress/Result
uses flat rows within the two static sections described above. Broader Zsh scenarios
and application-wide Native/packaged qualification remain open. No source-file grouping, search, Show
More or new selection mode is introduced. More discovered aliases alone does not
authorize further layout changes. Local renders do not establish user acceptance
or full Native Desktop/packaged release qualification.

Identical Git/Workspace display names never deduplicate requirements. A checkout and
a selected Workspace folder may share one canonical destination while retaining two
logical roles. Existing Core topology owns their dependency/no-duplicate-work behavior.

Category pills count visible logical items; Different/Missing combine once. Each
legacy repository gets one outcome from Worktree/Origin/Branch evidence: an absent
worktree with only dependent prerequisite failures is Missing; incomplete/unsupported or
independent failures retain attention. Core predicates/IDs remain unchanged.
Topology checkouts use one `topology` predicate; descriptors require
`folder_relationships`, not file presence. Technical facts correlate by exact
record/domain/item identity. Validated repository names and descriptor basenames
are display-only; missing or unsafe metadata uses neutral labels. A confirmed
relationship/HEAD/origin difference is Different even when Restore cannot safely
change it. Missing dependencies, conflicts and unsupported/failed observations
remain Needs Attention; they never become Match or implied Restore permission.
Excluded inventory, extras and extra-availability rows are hidden only in the main
window, including extra-only categories. Extras affect none of the main outcome
counts; logs/reports retain their existing projections. Unavailable evidence is not
zero. [Core comparison](core/APPLICATION-INTERFACE.md#verification-and-environment-status)
owns provenance and provider-specific App Store absence; no cleanup/removal is implied.

The [Status layout](#environment-status--visually-accepted) owns aligned category,
child and leaf rails. Result actions use the fixed footer; Choose/Failure controls
stay with content, and Cancel sits below the process card.

### Bundle handoff

Status and Restore keep independent session state. Entering Status without a
reference takes the current Restore Bundle, but still needs explicit fresh Compare.
A completed Bundle-based result with Core-confirmed Different/Missing offers
**Review in Rebuild** beside Check Again. Coverage warnings alone, development
references, failed/cancelled/active comparisons do not. Active operations and Rebuild
confirmation block handoff without stopping/replacing work.

Only the original `.mbt` URL is passed: no automatic difference selection, Prepare,
Preview or Execute. An empty Restore session performs its own read-only inspection
and ordinary Selection. The same Bundle preserves Selection/Preview and existing
error/refresh semantics. Replacing another session requires **Replace Current Restore
Session?**: Cancel leaves both sessions intact; Use Selected Environment inspects
fresh. Comparison never proves Restore eligibility. Inspection errors remain ordinary
Restore errors; the user explicitly selects, previews and confirms Rebuild.

Bundle-backed Status and this handoff have real-Mac GUI acceptance; runtime/packaging
hardening remains separate. [Future Environment Manager](../ROADMAP.md#environment-manager--post-10--future-direction)
may use multiple references but adds no current Profiles, History, Drift Detection
or Selective Apply. Any future confirmed Apply must reuse Restore Prepare → Preview
→ Confirm → Execute → Verify, with no second engine or deletion inferred from absence.

## Status vocabulary and evidence

Use this small shared vocabulary, with flow-specific titles such as Bundle Created,
Working, Cancelled, Stopped or Interrupted when appropriate. Presentation does
not change Core status, verdict precedence or operation exits.

| UI status | Evidence and meaning |
|---|---|
| Ready | Current step can proceed; not a whole-Mac health verdict |
| Needs Attention | Prerequisite, warning, mismatch, unresolved/unverified scope, partial evidence or interrupted work; show what remains |
| Can't Prepare Restore | Invalid/unsupported Bundle or preparation cannot complete under the current contract; explain scope and alternative |
| Verified | Core confirms selected requirements with sufficient complete evidence; never inferred from operation success alone |
| Already Matches | Preview `satisfied`, or Compare matching evidence; no change needed for that observed scope |
| Not Supported | Core explicitly marks unsupported coverage or execution; distinguish them in the explanation |

Keep operation outcome separate from environment conformity. A failed operation
can have verified items; successful execution can have unverified requirements.
Unsupported is included in unverified, not an additional total. Preserve unresolved
coverage and incomplete/partial/truncated/invalid/not-run details. Differences and
coverage gaps can coexist. Do not show a green overall success when run integrity
is incomplete. Proven empty scope is a no-op, not Verified.

No-change Preview shows **Already Matches** for observed satisfied rows and
“No changes planned”; unknown or pending secure work prevents an all-matching claim.
Zero-change plans require an eligible recovery receipt and automatic selection to
enable Rebuild. Assisted App Store alone stays manual even with a receipt.
When recovery blocks Secure Compare, Native retains the validated Preview and
its specific Needs Attention reason. It skips comparison, requests no secrets
and keeps Rebuild unavailable. Once the blocker clears, refresh Preview.
Native checks the [bounded request](core/APPLICATION-INTERFACE.md#authenticated-secure-preview-comparison)
with the proposed consent identifiers before opening confirmation. Confirmation
and all separate approval checks still apply. Clean Result
uses **Rebuild Completed** for the selected supported scope, with evidence-based
category details. Process completion never substitutes for conformity; a stalled
download needs fresh inspection after network/VPN recovery, not a hidden retry.
Counts never mix operation records with unique verified items or double-count
Unsupported. Technical evidence belongs in Operation Logs/Diagnostic Report.
No status proves application health, visual effects, remote SSH authentication,
agent/Keychain readiness or whole-Mac identity.

### Restore result contract

Restore presents Core evidence through dedicated Preview, Progress and Result views.
Progress uses fixed-height category rows and real structured activity. Active work
shows **Working** unless a known problem requires **Needs Attention**. Existing
problem evidence remains in the model without a redundant warning banner below the
running list. Completed/no-op execution items await Verification;
Preview and operation receipts alone never make category statuses green. Complete
category Verification evidence permits independent **Completed** / **Already Matches**
finalization without resetting confirmed categories merely because another phase starts.
Latest category operation, Verification and Coverage records remain in memory
for the current Restore even when the transport event window advances. This
projection is separate from persistent diagnostic logs and is not a Resume journal.

Process completion, the Verification verdict, record completeness and individual
results are separate. Overall success requires the current plan, successful
execution, consistent counts and complete positive Verification evidence.
Selected predicates must agree with their records. Native checks both unique
record IDs and unique `(domain, item_id, predicate)` combinations in the final
Verification records. Different predicates for one item count separately.
A repeated predicate cannot establish overall success, even with a new record ID
and matching totals. The additional SSH importer
receipt does not increase that total. Missing, invalid or truncated evidence
cannot establish overall success. Independently verified requirements remain
visible even when another step fails. A confirmed failure before process launch
shows neutral **Not Run**. A launched operation without a valid terminal outcome
retains the interruption warning.

Result finalizes categories independently from complete, plan-bound Verification
of their selected requirements. Missing operation receipts alone are not failures;
Verification confirms final state, not which client performed a mutation. Auxiliary
macOS process restarts are execution steps, not final-state requirements: complete
`stored_preference` evidence must cover every selected setting, without requiring
restart receipts. The Screenshots location preference and its destination directory
have distinct requirement identities. Result checks the directory against its
`directory` verification record. Other auxiliary actions require execution evidence.
Insufficient final evidence is **Unverified**. **Awaiting
Verification** is reserved for running work.
A structured `stale_plan` with `failed_before_mutation`, explicit no target mutation,
and `verification.status=not_run` shows neutral **Not Run** for categories with no
execution/Verification evidence. Other failures retain their evidence-based statuses;
unavailable Verification counts remain unavailable.
A supported item-local skip can produce **Partial Rebuild** only with
confirmed independent success, consistent Verification and no unexplained failure.
The original Core terminal failure remains available.

The [Result interaction contract](#restore-result--visually-accepted) owns visible
cards, labels and filtering. Stable requirement identities merge repeated operation
and Verification consequences. Linked launcher diagnostics describe one current-
operation issue; a destination conflict does not prove a foreign installation.
Independent category issues remain visible even without item rows; uncertain counts
stay unnumbered. Models, logs and reports preserve conformity and completeness
separately from execution outcomes.

Category/item counters still classify evidenced plan rows into disjoint Success,
Needs Attention and neutral Skipped. Applied/Already Matches without Verification
is explicitly not verified and never enters the top verified-success total.
Failure, mismatch, conflict or blocking unsupported evidence takes precedence;
neutral skips need an eligible reported reason. Not Run/unestablished rows are not
failed/skipped and do not manufacture numeric outcomes. Coverage gaps and incomplete
scope remain visible; global Mismatch/Unverified/Unresolved totals and terminal
codes stay in model/log/report evidence without becoming extra workflow cards.
Execution records must match the plan domain, action and item. Reported restart
activity remains visible in Progress. A restart failure appears as an unnumbered
category issue even when preferences verify. A module failure alone identifies
only the affected category. Current failure/block/conflict takes
priority over earlier Apply without discarding that fact.

Confirmed user Stop/Force Stop intent is kept only for the current operation ID in
memory: Stopped by User requires a matching handled stop outcome; Force Stop Requested
never replaces an Interrupted outcome or claims that all work stopped.
The persistent Operation Log preserves safe structured diagnostics; its Diagnostic
Report owns preview, copy and save. Workflow screens have no technical disclosure
or copy fallback. If the matching log is unavailable, say so without a dead link.
Categories convey verified work without a repeated successful-area summary; actions
remain in the fixed footer.

| Result | Required meaning |
|---|---|
| Rebuild Completed | Clean completed outcome, or completed execution with only manual App Store work outstanding; the latter retains Needs Attention and manual review. The Complete / N Verified card counts requirements and is not a separate overall-success verdict. |
| Rebuild Completed with Issues | Completed execution with automatic issues; retain their evidence and explanations |
| Partial Rebuild | Supported independent work completed alongside an item-local skip, with the required typed evidence; the Core failure terminal is preserved |
| Failed | Actual prerequisite, execution or runtime failure prevents completed work under the operation contract |
| Stopped | User cancellation after execution begins, with sufficient evidence of handled termination; completed changes may remain |
| Interrupted/Unknown | Terminal evidence is missing, invalid or incomplete; completion and effects cannot be established |

Known unsupported remaining state alone must not become a generic execution failure.
A blocking prerequisite still prevents execution. A supported item-local skip may
be presented as Partial Rebuild only when Core proves completed independent work
and the required complete final evidence; it does not turn Core failure into success.
Preserve Core terminal codes, exits and Verification verdicts in diagnostic evidence. Current
Protocol V1 can retain exit `2` / `bootstrap_failed` for item failures with
`independent_work_completed=true`; the
[Core evidence contract](core/APPLICATION-INTERFACE.md#independent-homebrew-items)
remains authoritative. User stop with incomplete termination evidence is
Interrupted/Unknown, not a confirmed Stopped result. Cancellation before execution
remains Cancelled. No result promises rollback or whole-Mac identity.

## Recent Restore qualification and performance

Qualification is bounded by selected scope and observed evidence. Accepted Capture,
Restore/Result, Bundle Status/handoff, shared UI and Operation Logs do not close
remaining 16I/16K, real interruption or packaged clean-Mac gates. Completed
[Stage 16H identity acceptance](#secure-interactions) has its own bounded evidence.

| Retained evidence | What it establishes / does not establish |
|---|---|
| Controlled real Restore, 24 October 2026, baseline `1bd8d85` | User confirmation and retained typed result: exit `0`, **136/136 Verified**, `unknown_consequences=false`; included a Git clone and Firefox reinstall. Not a clean-Mac or linked-worktree topology gate. |
| Existing-Bundle Rebuild, 21 October 2026 | Launcher and complete **118/118 Verified**, zero mismatch/unverified/unresolved. A fresh full Capture → Rebuild → Verify from a new Bundle remains open. |
| [Controlled macOS 27 Restore](toolkit/CONFIGURATION.md#controlled-macos-27-restore-qualification) | **37/37 saved values matched** independently; not full visual effects, every key/write path or cross-version qualification. |
| Homebrew, baseline `778b816` and real-Mac confirmation, 17 October 2026 | Tailscale 1.104.1 PKG Preparation → Clean Install → Verification → fresh matching Preview passed. Unsafe Repair stays Unsupported (`ownership_unproven`); in-place Repair is not implemented. Separate Homebrew removal was not a Macseed capability. |
| Earlier Repair/no-op gates | Keka, Termius and VLC passed Repair → Verify → fresh no-op; generated completions qualified through the Codex cask. Broader metadata/state combinations remain open. |
| User-confirmed VS Code installation | Previously missing extensions were installed. No retained date/build/log or independent inventory measurement was established; reinstall is not pending, while independent inventory/Preview and Extension Pack dependency closure remain open. |
| Partial and stale-plan results | Confirmed independent work can coexist with a Tailscale mismatch and Rebuild Needs Attention. A real stale plan was rejected before mutation with neutral Not Run categories, then fresh Preview/Rebuild succeeded. These do not establish all interruption/completeness cases. |

The [accepted D1–D4/R5 baseline](../ROADMAP.md#homebrew-and-restore-resilience)
closes its implementation/automated integration queue, not native process/installer
quiescence, recovery, broad Git capability or release readiness. Keep those gates in
[TODO](../TODO.md), without reopening accepted UI work.

Performance uses the existing [opt-in Core trace](core/APPLICATION-INTERFACE.md#opt-in-restore-performance-trace)
and [pass-local observation rules](core/APPLICATION-INTERFACE.md#verification-and-environment-status).
For reproduction, retain the same Bundle/selection/runtime, record cache/load/tool
conditions, compare complete outcomes and exclude only documented volatile fields.
A disposable installed-state fixture is not an installation benchmark. Existing
[development commands](../desktop/Macseed/README.md#performance-diagnostics) and
production fixtures are the reproducible entry points; historical pairs below are
observations, not a benchmark distribution or a guaranteed CI/per-Mac target.

| Comparable pair at preparation/noop checkpoint ([`d93f9ba`](https://github.com/jetiaks-AKS/macseed/commit/d93f9ba), baseline `1bd8d85`) | Before | After | Retained result |
|---|---:|---:|---|
| Real read-only Environment Status | 19.44 s | 15.00 s | 126 matching, 5 differing, 1 extra; only observation timestamps differ |
| Real read-only Restore Prepare | 31.61 s | 22.39 s | Same complete plan/readiness; all 15 Casks satisfied |
| Disposable noop Execute | 54.96 s | 43.54 s | **62/62 Verified**, exit 0, no unknown consequences; ordered evidence preserved |

Each pair was one same-Mac run with the same Saved Environment and production
Desktop runtime/Xcode Python; caches were not cleared. Warm-cache/load effects
remain possible. The disposable scope used 22 formulas, 24 extensions, 15 Casks and
one folder with native-tool stand-ins rejecting installs. Event equivalence excluded
observation timestamps and prepared-plan identity; Prepare additionally normalized
private fixture roots/stage identity. Nested spans are inclusive, not additive.
No separate Desktop event-delivery stall was established. Earlier differing-action
Restore timings do not establish comparable speedup; Git history retains that detail.
Fresh Apply admission, post-checks, final Verification and every item record remain
mandatory. Neither performance improvements nor test fixtures prove native health,
visual effects, authentication or installer recovery.

## Desktop Visual Unification — Completed

**Native UI Alignment was visually accepted on 2026-11-02** across Home, Sidebar,
Settings/About, Capture, Restore and Status. The [approval boundaries](#approval-boundaries)
distinguish that baseline from later refinements awaiting acceptance. Current
interaction contracts above and [Result evidence](#restore-result-contract) own
behavior; this milestone does not close remaining lifecycle or release gates.

<a id="restore-cancellation-safety"></a>

## Restore Cancellation Safety — implementation and remaining qualification

Stage 1–2 fail-closed cancellation and operation-wide checkpoint Graceful Stop are
implemented. Negative stop results or unavailable process observation preserve
`unknown_consequences`; Desktop reports Interrupted/Unknown rather than confirmed
termination. [Core](core/APPLICATION-INTERFACE.md#restore-graceful-stop-checkpoints)
owns exact admission, checkpoint and terminal semantics.

Requests latch during preparation and module work. Active indivisible actions and
required post-checks finish; safe checkpoints stop later work around publication,
modules/items/settings categories and Verification. Atomic publication, clone/install,
Git/SSH/Shell configuration and secure import are not interrupted by Graceful Stop.
Already-running Verification may finish; handled Stop does not start a new full-scope
Verification. Homebrew native-launch admission is atomic and receives no graceful
signal. Partial records and actual publication/mutation facts remain authoritative.

Desktop distinguishes delivered **Stop Requested**, accepted **Stopping Rebuild**,
**Stop Unavailable**, delivery failure and terminal **Stopped by User**. Rejected
requests do not leave Stop Requested on an ordinary final result. State is bound to
the operation ID. Force Stop is separately confirmed and available during waiting;
TERM/KILL can leave unknown detached/privileged effects. Neither path promises
rollback, Resume, automatic installer kill/DMG cleanup or global quiescence.

Graceful waiting has no guaranteed bound for an unresponsive installer. Automated
checkpoint/launch-race fixtures and controlled real-Mac Early Cancelled / Partial
Stopped cases passed, but do not qualify every installer timing or interruption.
After an interrupted Rebuild, **View Log** retains the bounded reason and
**Refresh Preview** asks Core to inspect the retained evidence. Needs Attention
explains a held lock, a remaining resource, changed ownership or missing proof.
When Core confirms eligibility, the existing **Rebuild** action and confirmation
authorize a fresh operation, including when all selected payloads already match.
Check and Clear Logs preserve the recovery evidence.
[Core recovery contract](core/APPLICATION-INTERFACE.md#stage-3c-reconciliation-boundary).
Manual App Store
installation is outside Core's cancellation boundary. Never detach unrelated volumes
or delete user data to recover.

Retained evidence for those open gates:

- **Firefox busy-DMG incident, 13 October 2026:** Stop during installation was
  followed by `item_install_failed`; direct Homebrew also reported `hdiutil: attach
  failed` / resource busy, and an attached Firefox DMG was observed. Restore later
  succeeded after the mount issue was resolved. This is consistent with interrupted
  cleanup; instrumented evidence did not establish the exact orphaning mechanism.
- **Firefox smoke check, 14 October 2026:** Desktop reported Rebuild Stopped /
  Verification Not Run. Subsequent checks found installed Firefox 157.0.1, its app,
  no Firefox DMG and fresh Preview with 120 Already Match / zero changes/attention.
  No event log tied Stop acceptance to active installation; this does not prove
  interruption during native install or universal installer safety.

## Progress, cancellation and re-entry

Use indeterminate progress with named phases and the latest safe category/item.
Render actual phase, execution/record and Capture/secure events; completed phases
are not percentages. Prepare/Inspect may expose only start/result: show Checking
without invented substeps. A result stays provisional until valid terminal evidence;
invalid transport or unexpected exit is Interrupted, never inferred completion.

Before target mutation, **Cancel** ends the operation. Say “No target changes
occurred” only with Core evidence; local configuration publication is separate.
Once mutation may have begun, use **Stop Rebuild** with native confirmation:
“Stop rebuilding? Macseed will stop further work. Changes already completed will
remain. You can inspect the Mac and plan another rebuild later.” Missing effect
facts stay unknown. [Graceful/Force Stop](#restore-cancellation-safety) retains its
operation-bound delivery/acceptance/uncertainty rules and native lifecycle limits.
Secret sheets may send secret-channel cancellation; handle Capture/Restore failed
cancellation codes and Compare's separate cancelled event without conflating them.

Stopped Result preserves partial actions, matching/remaining scope only where
evidenced, publication and possible mutation. Missing records are Not confirmed,
not an exact remaining-item cursor. Changes may remain; there is no rollback.
Re-entry inspects afresh, prepares/previews, confirms, then idempotently applies
remaining differences. Remembered inputs are draft choices, not authorization or
stored-cursor Resume. After prerequisites use Check Again; stale plans return to
Preview. `recovery_required` directs to existing CLI publication recovery, never
silent Desktop recovery. Whole-Mac transactional rollback is outside 1.0 scope.

### Stopped Bundle A, then Bundle B

Choosing Bundle B starts a new Restore operation with new operation IDs. Discard
Bundle A's prepared plan and confirmation; inspect/validate B, inspect the current
Mac through fresh Prepare, show B's fresh Preview and require normal Rebuild
confirmation. State already changed by A is part of the current observed Mac.
Never reuse A's plan or remove state introduced by A merely because it is absent
from B. Absence from a Bundle is not a removal instruction; Macseed 1.0 is not a
cleanup/reconciliation engine. A compact inline notice may mention the stopped
rebuild, without an extra blocking modal. The fresh Preview is the safety gate.

## Secure interactions

**Stage 16H SSH Identities — COMPLETED (2026-11-05).** The user accepted the
following manual E2E results. This retained evidence does not require repeating
real-user SSH workflows during documentation maintenance:

| Accepted manual check | Result |
| --- | --- |
| Automatic SSH Capture → Rebuild → Verification | PASS |
| Manual external SSH Capture → Rebuild → Verification | PASS |
| Byte-for-byte matching | PASS |
| Permissions and fingerprints | PASS |
| Repeated Preview / Already Matches / no-op | PASS |

Supported identities are encrypted in `secure.age`; external pairs can be added
manually. Identities restore into `~/.ssh` by default. Optional custom directories
are accepted in the separate Slice 3 extension below and are not part of the earlier
Stage 16H acceptance. The accepted comparison includes one Secure Transfer
requirement and disables Rebuild for a confirmed no-op. This closes the supported
identity checkpoint, not hosted CI, Stage 17 distribution or clean-Mac qualification.
[SSH Environment Completion — Developer Environment Closure](CAPTURE-RESTORE.md#ssh-environment-completion--developer-environment-closure)
now includes implemented configuration/destination and SSH → Git dependency
integration; joint real-Mac qualification remains open beyond the earlier acceptance.

Core owns Secure Migration. `CoreRuntime` opens `CoreSecureTransport` only for
Capture Execute with explicit identity IDs, Restore Execute with explicit
`include_secure: true`, the selected read-only `secure_restore_compare`, or explicitly requested
`secure_restore_inventory` operation, plus explicitly initiated `secure_check_inventory` /
`secure_check_compare`. Ordinary operations retain their existing launch path.
The selected Macseed 1.0 scope requires 16H and bundled age. Pinned, verified age
v1.4.0 is implemented locally in `Contents/Helpers/age`. `CoreLocationResolver`
binds every production launch to its app; Core validates the fixed helper path,
file safety, architecture and pinned bytes for Capture encryption, Preview and
Restore decryption. No external age/Homebrew fallback or runtime download exists.
Missing/damaged helpers block selected secure work in the existing failure or
prerequisite surface, with rebuild/reinstall guidance; ordinary work continues.
CLI consent-based installation is unchanged. Age updates ship with Macseed
releases. [Distribution](DISTRIBUTION.md#bundled-age--required-for-desktop-10) owns
provenance, redistribution and remaining Stage 17 signing/clean-Mac qualification.

Capture validates typed candidate inventory and preparation counts, shows names,
types and public fingerprints in SSH → SSH Keys, and defaults every identity off.
Prepare does not unlock keys or establish cryptographic pairing. Execute rechecks the prepared ID,
validates all selected pairs and exports `secure.age` with Core's existing engine.
Results require matching preparation/destination, publication evidence and the
secure-component flag; the displayed encrypted count comes from that bound
selection, not an inferred per-key result. Ordinary partial coverage remains visible.

**Add SSH Identity…** in the same Secure Transfer disclosure opens a single-file
native `NSOpenPanel`. Core checks that explicitly chosen private file and its
adjacent `.pub`, including safe sources outside `~/.ssh`/HOME; there is no recursive
search. Validated candidates use the existing name/type/public-fingerprint rows,
with a small Manually Added label and Remove action. Adding starts unchecked;
Remove forgets the candidate without deleting files. The one existing tri-state
master and independent disclosure retain their semantics. Global developer selection and
ordinary domain/item counts remain separate; secure-only Capture is supported.

Review explains the default destination `~/.ssh/<validated-name>` in the receiving
HOME, custom Rebuild destinations and explicitly approved IdentityFile corrections.
Confirmation keeps only the conditional encryption/passphrase disclosure. No custom
destination or source path is stored in the Bundle; the existing encrypted v1 names
authenticate the filenames. These Capture disclosures do not infer a Host-profile
relationship. Core source
checks and format compatibility are owned by [Secure Migration](toolkit/SSH-IDENTITY-MIGRATION.md#manually-selected-desktop-sources).

Source references remain in the current Capture session and private operation
staging, never persistent preferences or ordinary requests/events/logs. Only
explicitly selected manual references enter Prepare/Execute; adding/removing or
changing selection invalidates preparation. New scan, Cancel Review and Done clear
session references. Core rejects changed sources before publication. Candidate
inspection uses the existing cancellable runtime without a secret channel;
encrypted execution keeps the existing FD challenges and operation ownership.
This extension is included in the accepted Stage 16H identity scope. Broader
release and packaged qualification remain separate.

**Slice 3 — optional Restore directories.** The existing Secure Transfer section
adds a compact **Customize…** action when Core advertises destination capability
v1. Secure Transfer remains independent/default-off; explicit parent opt-in selects the whole package unless a subset was chosen;
its shared accordion starts collapsed and participates in For Experienced Users
Expand All/Collapse All. Disclosure changes preserve selection, destinations and Preview.
**Slice 3B** adds per-identity checkboxes when Core advertises selection v2. The
existing sheet is titled **SSH Keys**, with a concise selected/total count.
Unchecked rows retain destinations with inactive controls. Each Customize request explicitly unlocks and
validates the Bundle before showing private authenticated name/type/fingerprint
rows. A native directory-only picker chooses an existing location per identity;
**Use Default** returns that identity to `~/.ssh`. Default Restore adds no unlock
or configuration step. Wrong passwords/cancellation keep Selection available.

Selection and destination references stay in the current review session and private operation
staging. Changing either clears preparation, Preview and Secure Compare evidence;
changing Bundle, Cancel Review or Done clears the session. Preview compares the
actual selected locations; Rebuild revalidates them and verifies imported/matching
pairs there. Only selected identities participate in target conflicts, import,
protected-key prompts and Verification. Excluded entries still undergo full-package
authentication, manifest/hash and public/envelope checks. Zero selected keys switches
the parent off without blocking ordinary categories. Reopening Customize preserves
choices; explicitly enabling the parent with an empty subset selects all keys again.
If a reopened Bundle has changed, the old authenticated context remains bound and
cannot become a whole-package fallback; the user must choose the Bundle again.
Only the Customize sheet displays custom paths. Expanded Selection shows a count
only after authenticated metadata is available. Other surfaces use aggregate selected
scope. Preview reads default/custom/mixed destination scope from
prepared Core evidence; the short custom-location reminder stays inside its expanded
Secure Transfer category. No SSH config rewrite, automatic selection, new wizard or
persistent preference is introduced.
[Secure Migration](toolkit/SSH-IDENTITY-MIGRATION.md#optional-desktop-restore-directories)
owns safety and compatibility; [Core](core/APPLICATION-INTERFACE.md#private-restore-destinations)
owns private transport. Broader SSH Environment Completion qualification
remains open. Optional Secure Check is implemented under [protected Check](#protected-ssh-keys-in-check).

Secure Execute and authenticated secure comparison open the separate inherited Unix-socket FD bridge. Native secure
text fields handle Bundle encryption and protected-key unlock, with distinct
labels; keys retain their original encryption. Import confirmation is an explicit
Import/Cancel decision during Restore, not a passphrase or automatic consent.
Secret responses never enter JSON requests.
Bind each response to the active operation/challenge ID and kind, honor Core's
attempt and timeout limits, and clear transient field content on submission,
challenge replacement, cancellation or close. No persistent secret storage,
clipboard automation or log capture. Never claim complete memory erasure.

The Unlock SSH Key dialog now shows Core-validated name, key type, public
fingerprint and reliable position/total from the active authenticated FD challenge.
The narrow secure-channel v2 extension applies only to `ssh_key_unlock`; Bundle
and import-consent challenges retain v1. Core and Desktop require exact fields and
matching operation, nonce and retry context. Labels are never inferred from UI
order. This context stays in the active dialog and transient transport state, not
ordinary events, operation records, logs, diagnostics or error descriptions.
The earlier generic-dialog limitation is resolved in the completed identity
checkpoint; complete 1.0 qualification remains separate.

Restore Selection reuses the Capture hierarchy: Standard Setup has one ordinary
container; For Experienced Users has one container with sibling Git, SSH, Workspace and Shell
groups. SSH contains Configuration and SSH Keys. SSH Keys retains its independent Selected/Off
master and a separate collapsed-by-default disclosure. The explanation and
Customize controls appear inside expanded content; Experienced Expand/Collapse
includes this disclosure without changing selection.
Secure Transfer is absent without `secure.age`, otherwise defaults off. Explicit
parent opt-in selects the whole package unless a private subset was chosen in
Customize or the authenticated inline list. Authentication alone selects nothing.
When off it is absent from Preview, confirmation, Progress and Result.
Secure-only Rebuild is supported; identities never enter ordinary developer counts.

The existing Preview button runs ordinary `restore_prepare`, then automatically
runs authenticated read-only `secure_restore_compare` when Secure Transfer is
selected. The existing secure dialog requests only the Bundle passphrase, never
an SSH-key passphrase; there is no extra button, screen or card. Complete Preview appears only after comparison
resolves. `restore_prepare` itself still accepts no secrets and performs no decryption.
Comparison reuses authenticated age decryption, strict archive/manifest/hash
validation, OpenSSH public/envelope checks and race-safe exact target-byte checks.
It does not unlock encrypted private keys or claim cryptographic private/public
pair validity. Import confirmation, target writes, configuration publication and
import receipts remain excluded. Execute independently derives and verifies every
selected private/public pair, with original key encryption preserved. Successful pair proof
may be reused only for the exact same private/public bytes within that worker;
file ownership, modes, links and target state are still rechecked. No passphrases
or validation proofs cross operations.

The one package requirement maps `all_match` to Already Matches, `import_required`
to Changes Planned when readiness permits, and `conflict` to Needs Attention.
Expanded “Encrypted SSH identity package” uses the existing secondary text:
“All saved SSH identities already match this Mac. Nothing to restore.”,
“Some saved SSH identities are missing. Rebuild can import them without overwriting
existing keys.”, or “An existing SSH identity conflicts with the saved version.
No keys will be overwritten.” These descriptions require a confirmed comparison.
Existing metrics and category pills consume the same task; ordinary/developer counts
are unchanged and zero pills/cards stay hidden. Partial match plus missing identities
is one planned requirement, not a key count. Secure-only confirmed match disables
Rebuild. Mixed work retains secure scope and revalidates it during execution.
Cancellation, rejected input, unavailable tools, timeout or incomplete evidence use
existing preparation errors; they never fabricate a match, planned import or conflict.

Prepare and Compare reuse the same compact selection: full item domains use their
existing category shorthand, while partial selections retain every explicit Core ID.
Canonical scope validation remains separate, and the comparison receipt preserves
the compact representation so Execute does not retransmit a full inventory.

Comparison is bound to source fingerprint, prepared ID, exact selection, comparison
operation and a private target-observation digest for executable decisions. Selection,
source, Back/Refresh or a new session invalidates it. Every Preview compares afresh.
Execute checks the binding, re-unlocks without cached secrets and rejects a changed
target before secure mutation, retaining no-clobber checks around explicit consent.
Preview presents SSH Keys under SSH in the experienced container. It exposes no
decrypted identity inventory; authenticated per-key selection remains in Selection/Customize.

Execute protects existing identity files and handles
`bundle_unlock`, identity-bound `ssh_key_unlock`, and mandatory explicit
`import_confirmation` through the existing secure dialog and FD. Core completes
import before dependent Bootstrap work. Progress retains the existing flat list
with one Secure Transfer row and evidence-based waiting/input/import/verification
states. Existing Result, Stop and interruption layouts are reused.

Core projects its validated importer receipt into existing operation, coverage and
verification records for `encrypted_identity_set` before the post-import Stop
checkpoint. Desktop retains those records across subsequent work and history
truncation. Only positive import and conformity evidence marks this one logical
requirement Verified; exit zero or phase completion alone cannot. A no-op stays
Already Matches; conflicts preserve target files. Stop retains verified imports,
while missing evidence and interruption remain unverified/unknown. Cancelling
secure input alone does not establish that the whole Rebuild stopped or that no
mutation began. Force Stop keeps existing unknown-consequence and re-entry fences.
Secret-channel content and isolated PTY traffic never enter Details or diagnostics.

Checkpoint 3 local evidence belongs to `RestoreTests --secure-restore-only` and
`PresentationTests --secure-restore-only`: disposable HOME/identities, production
CoreRuntime/importer, typed preparation, selection/counts, challenge lifecycle,
no-clobber/no-op, stale plans, Stop evidence and native 580/1040 pt Light/Dark
fixtures. Checkpoint 3B adds `RestoreTests --secure-compare-only` and
`PresentationTests --secure-compare-only`, plus the focused
`RestoreTests --secure-compare-binding-only` Execute checks: automatic prompts, authenticated
match/missing/partial/conflict, no-op gating, target content/metadata preservation,
private staging cleanup, stale bindings, FD interruption and diagnostic privacy.
Existing transport/Capture/ordinary Restore evidence is reused. These automated
fixtures are distinct from the accepted manual E2E recorded above and do not
establish broad regression, hosted or packaged qualification.

The passphrase-refinement checkpoint adds focused `--secure-passphrase-only`
Restore/Presentation checks and `CoreRuntimeTests --secure-context-only`, plus
`ChallengeContextTests` / `PairProofTests` in the Core secure harness. Disposable
production Capture supplies protected and plain keys; Preview needs one Bundle
prompt and zero key prompts, with unchanged target bytes/metadata and cleaned
staging. Execute covers identity-bound retries, distinct protected keys, exact-byte
proof reuse, changed targets and authoritative Verification. Selection, result text
and secure-dialog layouts are checked at 580/1040 pt in Light/Dark. Earlier evidence
is retained alongside the accepted manual E2E above; no broader release acceptance
is inferred.

## Generic rendering and Protocol V1 fit

The production presentation catalog owns labels, icons, colors, action verbs and
typed reason/prerequisite guidance. It translates Core IDs without becoming an
inventory, observer, readiness engine or domain state model. New items reuse rows;
new categories/reasons normally need catalog entries, not bespoke screens.

| UI input | Structured Core source |
|---|---|
| Selection | Inventory status/mode, groups, stable item IDs and eligible counts |
| Labels and plan | Safe labels/display names, action/disposition/reason and change flags |
| Prerequisites | Readiness domain/code/status/scope and execution bridge conditions |
| Activity/outcome | Ordered events, phase/operation records, terminal and mutation/publication facts |
| Conformity | Verification/Coverage/Comparison records, verdict/counts and actual detail completeness |

Unknown IDs use neutral labels; unknown enum values remain diagnostic codes and
cannot imply success or a supported action. Category-only settings never gain
per-setting selection/editing through rendering. Exact fields, limits, secret
channels and compatibility belong to [Protocol V1](core/APPLICATION-INTERFACE.md).
Decrypted identity selection during Prepare and Desktop recovery remain unsupported;
any extension needs a Core contract decision/test evidence, never a client parser.

## Unified UI Scenario Catalog — deferred UI/dev tooling

The full catalog is deferred, not a functional prerequisite. Existing DEBUG samples,
DemoSession and design-preview remain. A later Lite catalog may cover representative
Ready, Working, Already Matches, Needs Attention, Error, Cancelled and Interrupted
states for Capture/Restore/Status. It owns synthetic fixtures/navigation only:
**fixtures → production presentation models → production/shared views**.
No Core mutation, second UI implementation or copied obsolete styling is allowed.
Small focused fixtures/PresentationTests may support current work without constructing
the catalog. [TODO](../TODO.md#deferred-tooling-and-maintenance) owns future work.

## Local logs and Diagnostic Report

**Stage 16J completed.** The two logging levels remain independent.

- [Core / CLI technical logs](toolkit/CLI.md#output-logging-and-exit-status)
  have local invocation IDs. A managed call can record the Desktop operation
  UUID in the private technical file. A single operation can have several
  invocations or no retained file. Desktop never reads or exports these files.
- The Desktop Operation Log records a sanitized projection of
  [Protocol V1 evidence](core/APPLICATION-INTERFACE.md#operation-local-diagnostic-evidence).
  CoreRuntime starts a session for non-capability requests when logging is
  configured. This includes Capture and its inspections, Bundle inspection,
  Restore, Secure inventory and comparison, SSH review and Environment Check.
  Result semantics stay with the workflow models.

Capability negotiation, startup before a session exists and Native readiness
checks have no standalone operation journal. Opening Installer, Terminal or
the App Store cannot establish installation, cancellation or the contents of
an external session. A later Refresh, Preview or Check records its own Core
observation only. An unavailable journal leaves a support gap even if the
workflow itself succeeds.

The projection separates native tool results, lifecycle causes and Protocol
outcomes. Up to eight observation rows per event can carry tool, probe,
failure layer, duration, native exit or signal and probe-specific quiescence.
Damage, omission, truncation and unavailable storage are distinct where known.
Challenge and retry events retain only approved progress facts. Arguments,
credentials, responses, raw process text and file contents are excluded.
Only the SSH Review result admits `reviewed`. A Secure Compare decision of
`conflict` also appears in Summary. Neither result establishes an import.

### Storage and completeness

Foundation Application Support stores one typed NDJSON file per Core operation in
`org.macseed.desktop/Operations`, with 0700 directories and 0600 files.
Each journal holds up to 8 MiB with a 16 KiB limit per record. Automatic cleanup
also limits history to 90 days and 256 MiB in total, so fewer operations may
be available. A journal expires only after 90 full 24-hour periods from its
header timestamp.

The app's shared runtime records operations here. Other runtimes log only
when given a store. Desktop test builds define `MACSEED_TESTS` for the
test programs and their shared module. The shared store then rejects access
and has no retention preferences. Recording tests supply temporary stores
and settings tests use separate preference domains.

**Keep History** is a local integer preference. Missing or invalid values use
500. Lowering the limit below the current count requires confirmation. Cancel
keeps the previous setting and data. A reduction that leaves no room beyond
active or protected files is refused. Saving the setting leaves files in place.
The next write or history refresh applies the limit. Raising it cannot restore
deleted logs.

Cleanup plans enough space for new data and active writers' finish records.
It removes the oldest eligible inactive schema 2 journals first. If the
reservation cannot fit, existing history remains available without a partial
purge. Legacy and unrecognized journal files count toward the caps and can
prevent a new session. Explicit, confirmed **Clear Logs** removes recognized
inactive journals including legacy history and keeps the selected limit.
Both paths preserve active journals and unrelated files. Neither
consults recovery eligibility. Inactive incident evidence can be lost, including
failed or damaged history with a recognized header. Preserve a needed sanitized
snapshot before clearing. Neither path removes Core logs, recovery state or Bundles.

Ownership, regular-file, hardlink and symlink checks protect storage. Locks protect
active journals across Store instances. Each store rechecks the directory device
and inode through a no-follow path walk and enumerates through the bound directory
descriptor. If the path moves or points elsewhere, the journal becomes unavailable
and the workflow retains its own outcome. Sanitization and append/read work run off
MainActor with bounded ingress. Closed vocabularies and bounded evidence drop
unknown/private values. Private item identities become per-operation local aliases;
the private identity-to-alias mapping is not saved. Omitted evidence and truncation
are explicit. Events include client receipt times, Core sequences/types and safe
phase/domain/action/reason/count/Verification facts. Client records identify only
confirmed transport/stop requests or delivery evidence, without invented Core
sequences or a promise of safe rollback.

The bounded projection retains summaries and prioritizes diagnostic findings,
failures and blockers over ordinary rows within the existing 20-evidence limit.
Omissions remain explicit. An operation-local lookup of salted record references
can attach a closed domain to a diagnostic from its unambiguous owner; the lookup
is bounded by Core's 8,192-record reporting limit and is never persisted. Missing,
conflicting or over-limit ownership leaves the domain unknown. Shell failure-phase
codes, Check failure codes and before/possible-after-mutation execution statuses
remain distinct from the overall process result and Verification verdict.

New journals use schema 2. A finish binds the retained record count, explicit
loss counters and SHA-256 of exact NDJSON bytes including the header and finish
with its digest field zeroed. Readers check one schema throughout, monotonic
sequences, terminal and launch evidence, signal or exit consistency and the
finish proof. The writer syncs the finish body before appending its required
newline, then checks final sync and close. A later successful read establishes
which bytes survived. Sequence gaps are legal. An unchecked tail cannot establish
completeness. A damaged history retains its safe prefix for investigation.
History, Summary, All events and Diagnostic Report withhold the finish and derived
summaries when the proof fails, including on damage after a parsed finish.
This local check cannot authenticate a rewrite by the same account.

Schema 1 remains readable without migration. Known historical outcomes remain
visible with integrity unknown. A historical fallback `not_run` needs explicit
support or established prelaunch rejection. A retained ordinary Restore
predicate rules out a skipped Verification even in older history. A Secure
Import package receipt alone cannot establish entry. Mixed and future schemas cannot
establish a complete operation. A missing optional field stays unknown.
Live and terminal copies with one unambiguous owner can explain the
same issue. Distinct owners remain separate even for identical failure labels.
The Desktop may compare a matching held Restore Preview with failed Execute
diagnostics in memory and retain component-change flags. The comparison inputs
are excluded from the request wire and from saved diagnostics. Only valid
component pairs for this operation and expected plan yield flags. A missing
pair leaves that input unknown. See the [Core contract](core/APPLICATION-INTERFACE.md#restore-plans-and-re-entry)
for the inputs. Scoped effects,
PKG predicates, SSH publication uncertainty and observed recovery restrictions
do not grant execution, cleanup or retry authority.

The transport reader selects typed summaries and causes before queuing the
projection. The 256-record, 8 MiB backlog reserves space for primary domains,
Stop, result and terminal evidence. Oversized input loses detail. Fixed fields
and known bounded arrays still supply eligible facts. File and aggregate
limits also reserve space for finalization. Repeated causes from different
owners use ordinary capacity. Under pressure, distinct causes and changed
effects can use the reserve even within one domain. Bounded summaries can
replace repeated examples to retain an independent failure. The first
occurrence of every possible cause cannot be guaranteed. Dropped events, unsupported events,
malformed evidence, reductions and other omissions can coexist. Loss counters
describe these limits and cannot reconstruct omitted items. Privacy exclusions
alone do not count as evidence loss.

Append and controlled sync preserve complete valid prefixes after a crash. A
missing finish, invalid terminal evidence or damaged/partial tail does not establish
success. Persistence failure changes diagnostic availability, not Capture, Restore
or Status outcomes. Reopening history never retries or resumes a workflow. Signed
application resources remain read-only; private Desktop log placement does not
solve the separate packaged Core writable-workspace requirement.

CoreRuntime tracks up to four open journal generations across operation changes.
Further operations can run with logging unavailable. Quit waits for pending
finalizers even after a terminal result. With approved Stop, five seconds cover
the existing three-second escalation, one-second pipe collection and a second
for scheduling. An operation still active cancels that Quit attempt. A separate
two-second budget covers all remaining writers together. On expiry Quit may
proceed without a confirmed finish. This limit bounds a storage stall and
does not guarantee durability after interruption. Secure Check, comparison,
inventory and SSH review use read-only guidance. Capture publication and
Rebuild retain their respective change warnings.

### Viewer and history

**Open Operation Logs** in Settings opens one shared native window. A new
viewer selects the newest available entry. Bringing a visible or minimized
window forward preserves selection, filters, disclosures and scroll position.
**View Log** in Capture, Rebuild and Check results, failures, cancellations and eligible
Prepare errors selects the linked journal, even if a newer one exists.
Missing journals show an unavailable state. Ordinary Review, Selection,
confirmation, Preview and active work omit local log links.

The window has a minimum content size of 800 × 480 pt. On opening, it
expands older, narrower frames to fit. **History** starts beside **Summary**
or **All events**. The panes scroll independently. Only **Hide History**
and **Show History** change sidebar visibility. Resizing and reopening the
window during the same app session preserve that choice. With focus in the
list, the arrow keys select immediately.

History groups operations by their local start day, newest first. Initially
the selected day opens, or the newest available day if nothing is selected.
Day headers scroll with their rows. Use a day header or **Expand All** and
**Collapse All** to change which rows are visible. With focus on a header,
Return or Space toggles it and Left or Right collapses or expands it. A collapsed
day marks the current operation. Times include seconds and distinguish runs
with the same timestamp.
The information and question mark symbols identify incomplete logs and
legacy logs of unknown integrity. Their explanations are available in tooltips
and accessibility labels.

History uses an `NSTableView` for day headers and operation rows. Restoration
uses native row rectangles and the actual clip view bounds. The observed
viewport confirms positioning. Manual scrolling remains under user control,
and measuring rows does not require opening every journal.

The History menu filters by **Capture**, **Rebuild** or **Check** and offers
an independent **Failed Only** switch. Day counts reflect matching operations.
Only a confirmed **Failed** process counts as a failure, once per saved run.
Large logs first supply their headers. Visible rows use bounded reads to
verify the result. An ellipsis indicates pending results. Under **Failed Only**,
**Check more results** shows the pending count and checks up to four more
journals even when no matches are visible.
Rebuild fractions require consistent Verification counts.

Filtering or collapsing a day keeps the current journal and Report available.
Reset restores the previous day expansions and scroll position by day or
operation identity, revealing any newly selected run. **View Log** reveals its
linked entry and removes conflicting filters. These choices last for the window
session. **Refresh History** updates the list. Confirming **Clear Logs** removes
all saved inactive logs, including hidden entries. Active logs remain protected.
Stop and Cancel controls belong
to the selected active operation.

While the window is open, each visited journal retains its search, filters,
page, visible position, disclosures and return path in memory. Selecting
another operation discards the previous reader's pages. Returning checks
the stored source before restoring the view. Refresh preserves the selection
by storage ID. Removed and replaced records lose their saved view state. If cleanup removed
the selected operation, refresh shows it as unavailable and dismisses its
Report without selecting a different journal.

**Summary** explains the outcome in terms of the selected operation. For
example, a stale Capture can identify the expired scan, show whether the Bundle
was published and suggest a fresh scan under **Next step**. Missing publication
evidence leaves publication unconfirmed. Contradictory evidence raises a warning.
Rebuild shows confirmed effects independently of the final result and reports
matches against the selected requirements when Verification supports the count.

Expand an affected area for independent causes, observations, guidance and
links to the original events. A common area alone never establishes a common
cause. A unique module failure or warning repeated in the final outcome
appears once with both event links when its facts and ownership match.
Ambiguous matches remain separate. **Recorded effect** describes confirmed
publication separately from possible changes and unknown consequences.
**What changed** groups confirmed actions and distinguishes module reports.
**Details** separates execution and verification counters, collects shared
execution sources once and keeps **Timeline** collapsed initially. A finding
recorded only in the terminal event retains its source. The footer distinguishes
known omissions from the absence of an integrity check in legacy logs.
Source links open the corresponding event with its details expanded.
**Summary** returns to the same disclosures and scroll position.

**All events** shows one row per saved record in chronological order. Use
**⌘F** in this window to search saved fields or an exact Core sequence such as
`#147`. Area, event kind and Problems, Changes or Omissions filters apply to the
whole readable log. Counts refer to matching records, including client entries.
A Core failure that also confirms publication appears in both Problems and
Changes. A manual installation requirement alone is not a change. **Reset**
clears restrictions. First, Previous, Next
and Latest navigate 64 matches at a time, including records beyond the original
512-row window. The reader keeps cursor bookmarks and reads pages off MainActor.
Latest follows new complete records during active work. A damaged log can only
expose its readable prefix. Technical Details displays up to 40 lines at a time
in a selectable TextKit viewport. **Copy Details** includes every safe page
for that event. Stop, Force Stop and Cancel use the existing Runtime controls
and confirmations. An active unfinished line ends this
read without consuming it. Readers resume when new bytes arrive. An invalid
or abandoned tail cannot trigger a non-advancing read loop.

Summary separates **Process Result**, **Verification** and **Log completeness**.
Only available counters are shown. Selection, planned work, primary execution,
manual installation requirements, auxiliary actions, Comparison and Verification
keep their own units. A complete producer array can supply counts. A saved
subset cannot. Capture Prepare selections never imply execution. A verification
record can demonstrate partial detail without establishing a final status.
Missing or lost status stays unconfirmed. Invalid, unavailable, incomplete,
not applicable and explicit not-run evidence remain distinct. Complete
Verification can have truncated details or a nonconforming verdict.
Successful execution can coexist with incomplete
Verification or an incomplete log; Log Incomplete is a neutral diagnostic limitation,
not an execution error. Capture normally uses `not_applicable` and an explicit
historical `not_run` remains readable. Neither makes its log incomplete.
Known Capture observation codes, including `source_partial`
and `no_supported_items`, survive both closed diagnostic allowlists. Omitted private
payload fields are distinct from lost technical evidence; unknown/malformed codes,
bounded evidence loss, dropped events, truncation and damage remain incomplete.
Existing records with lost evidence are not retroactively declared complete.

The viewer and export check each saved summary in its own units, including
legacy data. A conflicting verdict or count invalidates that summary while
independent facts remain available. Export retains evidence of a committed
Bundle or configuration pair when a later claim denies the same publication.
Backup and target receipts apply only to their own actions.

### Diagnostic Report snapshot and privacy

**Report** opens **Diagnostic Report** for the selected operation. Search,
filters and disclosures never restrict its input. It captures one
immutable UTF-8 snapshot. A simple monospaced TextKit preview displays it;
**Copy Report** copies it and **Save Report…** writes the same bytes to a text file
through the native save panel. **Refresh Report** explicitly creates a replacement
snapshot; incoming events do not silently change an open report. Cancelling Save
writes nothing; a write error retains the snapshot and shows a safe error message.

Report schema 2 places the outcome, scoped counts, integrity and loss evidence,
independent causes and applicable continuation before chronological detail.
Existing text exports remain snapshots. Desktop reads both journal versions
and never imports a report as execution or recovery authority.
An independent strict export allowlist projects already sanitized typed records.
It includes available application/Core versions, report-host macOS version and Mac
architecture, operation type/action/IDs/times, process exit/reason/terminal validity,
Verification status/details completeness/verdict/counters, phase chronology,
errors/warnings/skipped/unsupported and evidenced Graceful Stop/Force Stop facts.
Publication, possible target mutation and unknown-consequences flags appear only
when recorded. Missing facts remain unknown rather than fabricated zero counts.

For complete Restore details, `operation_record_count` counts source rows.
`executed_count` and `failed_count` count primary actions by outcome.
Manual installation and auxiliary restart activity remain separate.
The importer and Bootstrap receipts for one SSH import retain their own
owners and contribute once to the action total. Conflicting receipts or
partial details withhold exact totals. Verification still counts its own
predicates. Older histories retain their recorded units without conversion.

The independent report projection admits approved causes, predicates, domains,
effect and observation facts. It may number owners within a report to relate
evidence for the same domain and record. These ordinals have no cross-report
meaning. Raw record IDs, journal aliases and the lookup table stay private.

Export excludes even local item aliases, user/object names, paths, filenames,
repository names/remotes, setting contents, environment, SSH material, credentials,
tokens, arbitrary Core text, raw output and Protocol payloads, including nested
fields. Only closed codes, validated versions, bounded counts and typed flags cross
the report boundary; sanitization is not merely regex replacement of dumped data.
No telemetry, automatic upload or implicit Core/CLI-log access is introduced.

Generation streams existing reader pages off MainActor with bounded memory. Report
text is capped at 256 KiB with at most 128 KiB of chronology. Up to 80 prioritized
findings can retain late causes even when chronology is full. Summary and
chronology omissions are reported separately. A cap cannot prove absence of
other failures. The report cap is separate from persistent-log truncation.
Incomplete, damaged,
truncated and unavailable sources are stated honestly, including missing finish
records. The report is an operation snapshot, not a crash dump or full machine inventory.

### Qualification and remaining checks

The Settings tab and shared window await manual Native acceptance. On an
isolated profile, check the three **Keep History** choices, cancel a reduction
that would remove logs and bring the minimized viewer forward. With two saved Rebuilds,
open a late event in the failed run and page through Technical Details.
Collapse its day, hide it with a History filter and confirm the journal and
Report still belong to that run. Reset the filter, select the other run and
return. Verify the event, page, filters and return to the original Summary.
Resize to the minimum with History visible, then hide it, reopen and check
keyboard focus, light and dark appearance, larger text and VoiceOver.
Confirm Report follows the selected run and includes events outside the filter.

Foundation/viewer/report tests cover nested
privacy exclusions, immutable exact preview/copy/save bytes, explicit refresh,
save cancellation/errors, unavailable/crash-tail sources, close-during-load and
bounded native rendering of a 6000-record fixture. CI #108 includes the diagnostic
suites and native PresentationTests. This does not qualify user-driven report
scrolling, native Save panel interaction or signed/notarized clean-Mac behavior.
Those checks remain in [TODO](../TODO.md#cancellation-recovery-and-runtime-reliability).
Secure Capture and Restore have disposable-key log/report privacy fixtures; broader
real application and packaged privacy qualification remains open.

## Implementation slices and qualification

[Roadmap](../ROADMAP.md#stage-16--native-macseed-desktop) owns the historical slice
IDs and completion table; they are identifiers, not a new execution order. Supported
16B–16G flows, 16H SSH Identities, 16I Result, 16J diagnostics and 16K
development-runtime integration are implemented. SSH Environment Completion's configuration,
destinations, independent selection and Git dependencies are implemented; joint E2E
qualification remains open. Unified Developer UI is visually accepted. Secure Check
is implemented with the saved-state boundary above. Remaining 16I/16K cases
and real-Mac recovery qualification stay open.
Accepted UI/controlled Stop checks do not establish universal native lifecycle safety.

The repository Core/external Python runtime is not an installed-app distribution.
[Distribution](DISTRIBUTION.md) owns Stage 17 signed/notarized, checkout-independent
clean-Mac proof, including logs, interruption and exact report-export privacy.
[TODO](../TODO.md) owns unfinished actions; Early Access and Macseed 1.0 gates remain
in Roadmap. Current Core/CLI 3.4.0 and released toolkit history retain their meaning.
