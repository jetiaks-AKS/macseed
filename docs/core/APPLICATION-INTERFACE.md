# Macseed Core — Protocol V1

This reference owns the implemented application-facing contract. Overall
boundaries are in [Architecture](../toolkit/ARCHITECTURE.md); the user workflow
is in [Capture / Restore](../CAPTURE-RESTORE.md).

## Launch and transport

One process serves one operation:

```text
modules/core/application-interface/core.sh [--secure-fd N]
```

Send one JSON object on stdin and close it. Core emits JSONL events on stdout;
stderr is not protocol transport. The launcher resolves the repository root;
production children run from that root. Python 3 must be available. Installed-app
runtime packaging and private writable-state placement remain open under
[Stage 17](../DISTRIBUTION.md); native integration hardening remains
tracked in [Roadmap](../../ROADMAP.md#stage-16--native-macseed-desktop).

Requests require `protocol_version: 1`, `operation_id` and `operation`.
All operations except `capabilities` require `parameters`. Only the specified
fields are accepted; duplicate JSON keys are rejected. The request limit is
4096 bytes. `operation_id` is 1–64 characters matching `[A-Za-z0-9_-]`.
Prepared IDs are 64 lowercase hexadecimal characters.

```json
{"protocol_version":1,"operation_id":"inspect-1","operation":"bundle_inspect","parameters":{"path":"/absolute/path/environment.mbt"}}
```

## Operations

| `operation` | Exact `parameters` fields | Behavior |
|---|---|---|
| `capabilities` | Omit `parameters` | Returns `protocol_version`, `product_version`, `operations` |
| `bundle_inspect` | `path` | Returns Bundle summary and Core-owned `restore_selection` inventory; no Apply |
| `capture_identity_inspect` | `external_identities: true` | One explicit SSH source pair; safe candidate metadata only, no unlock |
| `capture_script_inspect` | `scripts: {id: observation_id}` | Explicit bounded read-only content eligibility; no Discovery/publication/consent grant |
| `capture_prepare` | `selection`, optional `external_identities: true`, `shell_script_selection` | Private staged observation and prepared selection |
| `capture_execute` | `selection`, `destination`, `expected_prepared_capture_id`, optional `replacement_sha256`, `external_identities: true`, `shell_script_ids`, `shell_script_selection` | Fresh observation and Bundle publication |
| `restore_prepare` | `path`, `disabled_groups`, `include_secure`, optional `selection`, `installer_preparations`, `custom_destinations: true`, `shell_script_selection` | Bundle validation, Preview and prerequisites; no publication or Apply |
| `restore_execute` | `path`, `disabled_groups`, `include_secure`, `expected_prepared_plan_id`, optional `selection`, `secure_comparison`, `custom_destinations: true`, `shell_script_ids`, `shell_script_selection` | Fresh preparation, local-state publication and restoration |
| `secure_restore_compare` | `path`, `disabled_groups`, `include_secure: true`, `expected_prepared_plan_id`, optional `selection`, `custom_destinations: true`, `shell_script_selection` | Authenticated read-only comparison of the selected encrypted package; separate secure FD required |
| `secure_restore_inventory` | `path` | Explicit authenticated read-only inventory; separate secure FD, private result only |
| `ssh_restore_review` | `path`, `selection`, optional `ssh_approvals`, `include_secure`, `custom_destinations` | Read-only SSH resolution review. Secure inventory requires the separate channel |
| `secure_check_inventory` | `path`, `expected_bundle_id` | Explicit authenticated inventory for read-only Check; separate secure FD required |
| `secure_check_compare` | `path`, `expected_bundle_id`, `custom_destinations: true` | Read-only comparison of an explicit v2 identity subset and private destination mapping |
| `environment_compare` | `generated_dir`, `blueprint_path` **or** `bundle_path` | Explicit read-only reference-to-current-Mac comparison |

<a id="capture-destination-replacement"></a>

Capture publication remains no-clobber by default. After explicit native Save Panel
Replace confirmation, Desktop may supply `replacement_sha256`: the SHA-256 of the
observed existing regular, user-owned destination. Core rejects a changed file,
creates and validates the replacement privately, then atomically publishes it.
Creation, validation or publication failure preserves the previous Bundle.

Bundle `path` and `generated_dir` are absolute. `blueprint_path` is absolute or
`null`; null explicitly selects no Blueprint, without falling back to a local
saved selection. Compare alternatively accepts exactly `bundle_path`, an absolute
regular Bundle file path; mixed reference fields are rejected. No mode is inferred
from extension. `features.bundle_comparison.version = 1` advertises this additive
Protocol V1 form. Legacy Generated Configuration requests remain unchanged.

Bundle comparison fingerprints the source before validation, uses existing Bundle
inspection/unpacking into owner-private temporary staging, checks source identity
before and after comparison, and cleans staging on success/failure/cancellation.
The saved Blueprint limits selected requirements; retained inventory/provenance
preserves existing extras evidence without selecting excluded items. The adapter
runs the same read-only comparison engine, never configuration/Blueprint publication,
Apply or secure decryption/import. Encrypted `secure.age` remains opaque in temporary
staging. Additive `reference_presentation` carries authoritative Bundle groups and
`app_store_names` keyed by stable numeric item ID. Names come only from validated
Bundle `appstore.conf`, using the same safe label projection as Restore; no metadata
lookup or predicate change is involved. Optional `setting_labels` maps macOS domain
and stable comparison item IDs to labels from Capture’s existing `included_settings`
helper and `modules/settings/macos/records.sh`; missing labels keep technical IDs.
Legacy/missing metadata has a conservative
Desktop fallback. Failure codes include `bundle_unavailable`, `bundle_invalid`,
`unsupported_bundle` and `reference_changed`; no private archive contents are emitted.
`bundle_unavailable` requires an availability error on the selected source path;
internal staging/reporting I/O failures use `comparison_unavailable`. Confirmed
Compare cancellation remains a separate terminal fact, not a missing-Bundle result.

## Capture selection and preparation

Prepare with `selection: null` discovers inventory without selecting requirements.
Then prepare again with the chosen selection, for example:

```json
{"categories":[],"items":{"homebrew-packages":["git"]},"secure_identities":[]}
```

`categories` selects whole domains; `items` selects subsets of item-mode domains,
including supported SSH Host profiles; `secure_identities` selects separate SSH candidates. Duplicates,
unknown IDs and overlap between a whole domain and its item subset are invalid.
Unobserved state cannot be selected for transfer.

Prepare returns `prepared_capture_id`, `inventory`, `secure_identities`, canonical
`selection` and `summary`. Inventory rows contain `domain`, `status`, nullable
`reason`, `selection_mode` and `items` with `item_id`/`label`. Status is `present`,
`unavailable`, `observation_error` or `unsupported`; selection mode is `items` or
`category`. Reasons distinguish missing sources/tools from read errors. Eligible
SSH candidates expose safe names, key types, public fingerprints and
`candidate_requires_pair_validation`; Prepare does not unlock keys.
Inventory limits are 2048 items per domain and 1 MiB internally.

`ssh-configuration` uses `selection_mode: "items"`, with Host aliases as labels and
opaque IDs derived from the validated Discovery snapshot. Whole-category requests
select every supported profile; item requests select complete profiles. An empty
SSH list excludes the domain. Capture binds the full discovered snapshot and exact
requested selection before reducing private staging for validation/publication.
`selected_item_counts` includes the saved SSH profile count. Source exclusions
remain separate from intentional deselection; Secure Transfer is independent.

### Explicit external SSH sources

`features.external_ssh_identities` advertises version `1`, destination
`ssh_directory` and `max_items: 32`. This additive Protocol V1 capability does not
change the secret channel, 4096-byte request limit or encrypted package version.
`capture_identity_inspect` requires exactly one source and returns `identity` with
the existing safe candidate fields plus `source: "manual"`. It does not run
Discovery or request a passphrase. Ordinary Capture requests remain unchanged.

Paths never appear in request JSON. The native transport writes
`external-ssh-sources.json` (`0600`, single regular owned file) inside its existing
private operation directory (`0700`). Its exact object contains `version: 1`,
`operation_id` matching the active request, and `paths`: 1–32 unique absolute paths,
each at most 1024 UTF-8 bytes, without control characters; total file limit 64 KiB.
Core opens this file only when `external_identities: true` is present. Its source
reader rejects unsafe files/parents and aliases; private intermediate metadata
stays in existing operation staging and is cleaned with that lifecycle.

Prepare/Execute supply only explicitly selected manual references, merge them
with the unchanged standard scanner, and reject duplicate case-insensitive target
names/public fingerprints or more than 32 candidates. Source observation errors
remain blocking. IDs, file/content/parent evidence and paths bind the prepared hash;
public events strip private fields. Full pair validation remains in the existing
application export engine. Changed preparation fails before publication; changes
during encryption fail export. Fixed v1 destination names and bytes are encrypted
and authenticated, with no unencrypted source/destination inventory extension.

Safe inspection errors distinguish `external_identity_pair_missing`,
`external_identity_pair_invalid`, `external_identity_name_invalid`,
`external_identity_unsafe`, `external_identity_changed`,
`external_identity_duplicate` and `external_identity_invalid_request` without
paths or private material. [Secure Migration](../toolkit/SSH-IDENTITY-MIGRATION.md#manually-selected-desktop-sources)
owns source eligibility, destination restrictions and v1 compatibility.

### Effective ordinary selection

When selected Cask and App Store requirements have a confirmed shared application
identity, Prepare applies Cask-first precedence. `selection` remains the canonical
requested selection; additive `effective_selection` and `application_duplicates`
(`app_store_item_id`, `cask_item_id` pairs) describe the exact reduction. These
fields are absent when no duplicate is confirmed. `summary` describes the effective
publication scope; unresolved identity preserves both requirements. Desktop
validates each reduction against the requested inventory and uses the effective
scope for confirmation and strict publication-count validation.

The six category-only `macos-*` inventory rows add `included_settings`, an array
of `{ "id": "autohide", "label": "Auto-hide" }` entries. IDs identify preference
keys within that domain. This read-only projection describes only records in the
same validated staged observation, including any supported remainder after a
partial warning. Absent/skipped records are omitted; unavailable or failed domains
have an empty array. Inventory describes the observed domain; category selection
still decides whether that domain is saved. Values are never exposed. Definitions and labels are owned
together by the existing macOS scalar contract. Older clients may ignore this
additive V1 field; it creates no item selection and does not change the prepared
ID binding or Execute semantics.

Prepare validates explicit Workspace dependencies before confirmation. Missing
selected checkout base/parent dependencies report `workspace_dependency_missing`;
conflicting destinations or aliases report `workspace_path_conflict`. A folder
and checkout at the exact same validated path are compatible roles; folder-only
selection does not implicitly require Git. Clients may return
to selection review and prepare again; Core never adds or removes selected items.
Other invalid Workspace metadata reports `invalid_workspace_selection`, while
unreadable staged input reports `capture_inventory_invalid`. These fixed codes
contain no private values. Prepare failure precedes Bundle publication.

Execute requires a non-null selection and the ID from Prepare for that selection.
It repeats Discovery and binds the ID to staged data, candidate metadata and
selection, including the effective scope and confirmed duplicate pairs when present,
then uses production Preview, portability and Bundle checks. Execute receives the
original requested selection and recomputes precedence before checking the ID.
Bundle packing uses that freshly validated effective scope without a second
identity lookup. This adds no archive fields and does not rewrite existing Bundles.
For Git repositories the binding excludes only the observed boolean value of
`HAS_UNCOMMITTED_CHANGES`. Working files are outside Capture. The Bundle retains
the current observation. Repository membership, paths, remotes, branches, HEADs,
worktree relationships, inventory, selection and consent remain bound.

`stale_prepared_capture` requires fresh preparation and confirmation. A failed
event distinguishes `capture_check=prepared_capture_id` from a later
`source_recheck`. When available, `domain` and `discrepancy` identify the first
differing component, such as a selected source, inventory, Shell dependency or SSH
identity observation. A domain can contain multiple items. These facts identify
neither an individual file nor the cause of an edit.

Desktop opts into private comparison evidence for a selected Prepare. Core writes
ID-scoped digests into the transport's private `capture-binding.json` (0600, at
most 64 KiB). Desktop carries the bytes in memory to the corresponding Execute.
Each operation removes its own temporary directory. Core consults this evidence
only after rejecting the authoritative ID. Missing, unsafe or unrelated evidence
leaves the mismatch unclassified. Neither the digests nor private source values
enter diagnostic events, Operation Logs or Diagnostic Reports.

The optional `shell_environment_capture` feature supports `shell_environment: true`
in Capture Prepare/Execute. Each selected B5 item requires its ID in
`shell_plaintext_ids` on both operations. Whole-category selection grants no B5
consent. Inventory items carry Core-generated `environment` explanation, context,
origin and `capture_only`. Scope exclusions use sanitized reasons. Bundle inspection
returns `required_features.shell-state = 2` and `restore_supported = true` for
validated v2 inputs on capable Core. Older capture-only capability responses remain
readable. The flag describes protocol support. Preview qualifies each selected
target operation. Verify and Comparison identify `variable_declaration`,
`path_operation` and `initializer_declaration` by the saved opaque item ID.
Core also advertises `shell_settings` version 1 with `required_feature: {"shell-state": 3}`
and `restore_supported: true`. Clients opt into Settings with `shell_settings: true`
alongside `shell_environment: true` in Capture Prepare and Execute. Each selected
`shell-setting:<digest>` requires the same explicit plaintext consent. A selection
containing B6A Settings emits v3 unless Completion or Starship requires a newer schema.
Settings inventory adds `environment.setting_group` (`options`, `history` or `keymaps`).
Verify and Check use `setting_declaration`. The v2 item-local skip contract also
applies to v3 setting IDs.

`shell_completion` version 1 advertises `required_feature: {"shell-state": 4}`
and `restore_supported: true`. Capture Prepare and Execute require the additional
`shell_completion: true` opt-in alongside both existing flags to expose the
`completion` setting group. The same item IDs, plaintext consent, Settings counts,
item-local skips and declaration predicates apply. Selecting Completion emits v4 unless the
selection also requires Starship v5 or fzf/zoxide v6. The [Completion contract](../toolkit/CONFIGURATION.md#native-zsh-completion-b6b1)
owns the declaration grammar and installed-file prerequisites. Version 1 exposes
no completion-file selection IDs or payloads. A declaration's plaintext approval
does not authorize publication of a function into the target `fpath`.

Core advertises `homebrew_environment` version 1 with
`required_feature: {"homebrew-environment": 1}` and `restore_supported: true`.
Capture Prepare and Execute accept `homebrew_environment: true` alongside
`shell_environment: true`. Inventory marks the declarative Homebrew initializer
with `environment.homebrew_environment: true`. Selecting it adds the corresponding
Bundle requirement alongside the applicable typed Shell schema. The item uses the existing
plaintext consent and initializer declaration predicate. Native validates the
feature against the inventory and the reader's capabilities. Omitting the opt-in
preserves the historical initializer contract. See the
[Homebrew qualification contract](../toolkit/CONFIGURATION.md#homebrew-installation-and-shellenv-qualification).

The `starship` version 1 capability advertises `required_feature: {"starship": 1}`,
`explicit_activation: true` and `restore_supported: true`. Capture opts in with
`starship: true` alongside `shell_environment: true`. Selecting either
`shell-starship-init:<digest>` or `shell-starship-config:<digest>` requires its
plaintext ID and requires at least typed Shell v5. Both contribute to the functional
`integrations` count. Capture Execute requires the selected activation ID in
`starship_activation_ids`. Restore Prepare returns that field for a planned
activation. After the ordinary Rebuild confirmation the client passes those exact
IDs and the prepared plan ID to Restore Execute. The activation field binds
that decision to the selected requirements. It requires no additional user
prompt. Execute rechecks plan identity, provider evidence and the activation
set before publication. Scripts and SSH authorizations remain independent.
Check reports `initializer_declaration` and
`starship_configuration` separately. The [Starship contract](../toolkit/CONFIGURATION.md#starship-prompt-recovery-b6b2)
owns file admission and executable trust.

The `shell_integrations` version 1 capability accepts `shell_integrations: true`
alongside `shell_environment: true`. An fzf or zoxide initializer adds required
features `shell-state: 6` and `shell-integrations: 1`. Its identity is
`shell-fzf-init:<digest>` or `shell-zoxide-init:<digest>`. The existing
`starship_activation_ids` wire field carries the exact selected or planned
initializers, at most one per provider across the portable set. A narrowed v6
Bundle containing only comparison witnesses for fzf or zoxide uses
`shell-integration-placement: 1` in place of `shell-integrations: 1`.
These witnesses carry no initializer payload or activation ID authorization.
Ordinary variables keep their existing
identities and plaintext consent. Historical Bundles retain their original
schema and feature requirements.

For Variables & PATH, the Restore selection inventory also carries the saved
declaration's sanitized `environment` detail (explanation, startup context and
origin), using the same projection as Capture. This detail never authorizes a
write. Public evidence contains sanitized labels and outcomes only.
For a narrowed `shell-state` v2 selection, `shell_skipped_items` contains at
most 512 distinct selected declaration IDs across aliases (at most 256),
functions, variables, PATH operations and initializers. Each must identify exactly
one `shell-zsh` plan row with action `none` and disposition `blocked`, `conflict`
or `unknown`. Core independently qualifies remaining writes and binds the skip
set to Prepare. Execute rechecks the set and Verify reports skipped requirements.
Up to 128 separately selected Scripts retain their own plan rows and consent.
They do not add capacity to this declaration skip set.

`shell_functions_capture` version 1 advertises explicit Functions Capture on macOS
14.4+ with a trusted prepared parser and positively established launch enforcement. Scan
uses `capture_prepare` with null selection. Functions keep B1
`shell-function:<sha256(name)>` identities in the existing `shell-zsh` domain and
require explicit item selection. Category selection retains legacy Shell meaning.
`mixed_legacy_selection: true` advertises explicit mixed Alias/Function selection;
separately approved v5 Scripts can accompany it. All-selected Native item scope retains
explicit IDs. Unavailable or unresolved Functions evidence fails with `capture_functions_unavailable`.
The additive `shell_functions` result contains fixed observation codes, explicit
uncertainties and `restore_supported: true`, never private paths or definition bytes.
Fresh preparation binds the source/file and trusted parser evidence; Execute repeats
it and rechecks before publication. Existing v5 consent and legacy-only Capture are
unchanged. [Configuration](../toolkit/CONFIGURATION.md#functions-capture--bundle-b2b)
owns exact selection, snapshot, limits and qualification semantics.

For typed Functions, Bundle V1 inspection returns `required_features: {"shell-state":1}`,
`restore_supported: true` and an item-based `restore_selection` catalog. This advertises
the implemented workflow, not target readiness. `shell_functions_restore` version 1
advertises the same minimum/gate and `function_definition` predicate. Ordinary
`restore_prepare`/`restore_execute` use existing selection and prepared-plan approval;
each Function must qualify against fresh target, parser and Bundle evidence before
publication. Check (`environment_compare`) remains read-only. Verification/comparison
retain `shell-function:` IDs and distinguish matching, missing, differing and unverified.
Prepare and Check expose `shell_functions: {version:1, predicate:"function_definition",
activation:"unknown", dependencies:"unknown", execution_tested:false}`. Definition Match
does not prove runtime activation or behavior. Fixed `shell_function_*` diagnostic
codes expose unavailable enforcement, unsafe context or unmet prerequisites without
source paths/bodies. [Configuration](../toolkit/CONFIGURATION.md#functions-restore-verify--check-b3)
owns exact target support, append publication, limits and recovery semantics.

B4 can report `shell_functions.status: "observed"` together with exclusion codes:
eligible declarations have a portable restoration recipe while unrelated startup
initialization remains outside the saved scope. Qualified equivalent Function occurrences
share one item; conflicting or uncertain bindings remain excluded. All physical
observations stay bound to preparation even when only one canonical payload is saved.
The existing prepared-plan approval covers either qualified original source writes
or the bounded managed definitions/startup connection described by Configuration;
Check must qualify that connection as well as declaration bytes. No protocol or
required feature version changes.

B4 uses the same typed feature for mixed aliases, functions and independently approved
Scripts. No required feature version changes. Inspection/pruning retain each kind's
stable ID; Restore plans one coherent source candidate for aliases/functions and uses
v5 consent/publication for Scripts. `reference_presentation.shell_function_labels` is
optional display metadata: at most 512 validated names bound to `shell-function:` SHA-256
IDs. Clients use neutral fallback labels for missing/malformed metadata and only use
names with a corresponding `function_definition` record. Existing alias and Script
predicates and privacy boundaries remain unchanged.

`destination` must be an absolute `.mbt` path whose existing parent is canonical
and user-owned. Existing files are refused by default. Replacement requires explicit
consent bound to the existing file's SHA-256 through `replacement_sha256`, under the
[Capture destination contract](#capture-destination-replacement). Core revalidates
that identity and the new Bundle before atomic replacement; failed or stale
preparation preserves the existing Bundle. Success returns
`publication_occurred`, `destination`, `bundle` information and
`prepared_capture_id`. Ordinary Generated Configuration and Blueprint are unchanged.
Capture accepts only exits 0 and 1 from Discovery and selected-input Preview.
A signal or other exit stops the operation before Secure Export and publication.

## Restore plans and re-entry

`disabled_groups` is a unique list drawn from `Applications`, `VS Code Settings`,
`Homebrew`, `macOS Settings`, `Shell`, `Git`, `SSH Configuration`, `Workspace`.
`include_secure` is boolean; true requires `secure.age`. Selection can be narrowed
by group. The additive fine-selection capability also permits domain/item
narrowing within captured eligible content; selection never expands Bundle scope.

### Additive ordinary Restore selection

Capabilities advertises `features.restore_selection` with `version: 1`,
`inventory: "bundle_inspect"` and `selection_modes: ["category", "items"]`.
Clients must check this before sending the new field to an older Core.

`bundle_inspect.restore_selection` contains authoritative `groups` (`id`,
`domains`) and `inventory`. Each row has `domain`, safe `label`, `selection_mode`,
`availability` (`available` or `unavailable`), nullable `reason`, and `items`
with `item_id`/`label`. This is captured selection eligibility, not current-Mac
execution readiness. Missing or ineligible content is unavailable with
`no_selectable_content`; malformed/unsupported Bundles still fail inspection.
Rows additionally report `source_present`: whether the domain's ordinary source
file exists in the validated archive. A present empty file remains present.
`capture_selected` reports whole-category inclusion or nonempty selected Blueprint
items, independently of retained complete inventories. Desktop hides explicit
absence and explicit exclusion in Selection; missing fields retain rows and
diagnostics. Selection eligibility and Restore draft selection are unchanged.

Items are supported for formulae, casks, App Store IDs, extensions, eligible
Workspace folders, repositories, supported Git configuration keys and saved SSH
Host profiles. VS Code settings, Zsh and each of the six macOS domains are whole-domain
only. Individual macOS preference keys and secure identities are not selectable
through this inventory.

Prepare and Execute accept optional ordinary `selection`:

```json
{"categories":["macos-finder"],"items":{"homebrew-packages":["restore:<sha256>"]}}
```

Absent/null preserves legacy whole-category scope within enabled groups.
A non-null object is an explicit whitelist; empty arrays/object select no ordinary
content. Whole item domains include every eligible captured item. Item subsets
must use Core-issued IDs and be nonempty, except that an empty SSH profile list
explicitly excludes SSH Configuration. Unknown IDs, unavailable content,
duplicates, whole/subset overlap and item selection in category-only domains
return `invalid_selection`. Disabled groups remain an upper bound; attempting to
re-enable their content fails. The existing 4096-byte request limit still applies.

IDs are SHA-256 tokens over domain and original item identity, not array position,
values, remotes or narrowed order. Safe identifier labels are exposed; unsafe
identifiers receive a neutral label. App Store display labels use captured application
names from `appstore.conf` where available, independently of stable App Store IDs.
Repository positional Preview `item_id`
remains unchanged; additive `selection_item_id` correlates selectable plan rows
with inventory IDs. Secure material and preference values are never projected.

Prepare returns canonical requested `selection`: sorted category-only domain IDs
and sorted item-ID subsets, expanding whole item domains. New finer selection is
bound into `prepared_plan_id`; Execute repeats the same validated private staged
Blueprint narrowing and rejects mismatched/stale plans before publication/mutation.
SSH narrowing also reduces the private validated snapshot before Preview,
readiness, Execute publication and Verification. Canonical selection expands saved
SSH profiles into exact item IDs; legacy snapshots without profiles retain their
category-only no-requirement/excluded behavior. Aggregate SSH plan and verification
records describe only that staged scope, never unselected Hosts. Full Bundle bytes,
the narrowed snapshot and SSH target evidence remain bound to preparation. Selecting
a subset retains its snapshot version (1–5) and source coverage. V3 stores applicable
shared declarations per literal Host. V4 carries private Include graph and jump-profile
digests where applicable. A jump digest authorizes comparison only. V5 binds
control-directory evidence to the same plan and retains ordered forwarding
rules within selected Host IDs. Only an opaque fingerprint of control-directory
evidence enters plan diagnostics. The same Host IDs
control publication and SSH Keys retains independent consent. See
[SSH configuration](../toolkit/CONFIGURATION.md#ssh-configuration).
Equivalent whitelist representations canonicalize to the same effective scope.
Legacy requests receive the additive public selection/correlation fields after
legacy identity calculation. The source Bundle, ordinary generated state,
persistent Blueprint and mutation consumers remain unchanged during preparation.
`include_secure` and the separate secret transport remain independent.

For proven, selected Cask/App Store overlaps, Core applies
[Cask precedence](../toolkit/CONFIGURATION.md) to the private Blueprint. Additive
`effective_selection` and `application_duplicates` fields occur only when an App
Store requirement is suppressed. Each duplicate contains `app_store_item_id` and
`cask_item_id`, both existing opaque Selection IDs. `selection` retains user intent
for refresh/Execute validation; counts, plan, readiness and Verification use
`effective_selection`. The only permitted reduction is the listed App Store IDs,
each paired with a retained selected Cask. No successful MAS installation is
inferred. Both requested scope and the deduplication decision are plan-bound.
Positive catalog bindings use the bounded private cache described in Configuration;
network loss alone does not change a still-confirmed decision. Cache timestamps
are not plan inputs; the effective staged requirements and qualification remain so.
Execute repeats qualification and rejects changed decisions as `stale_plan`.
Older nonduplicate responses retain their existing fields and behavior; clients
which cannot validate an effective reduction must reject it rather than guess.

Prepare validates/unpacks into private staging, narrows selection and runs the
production Preview. It returns:

- `prepared_plan_id`, selected groups/categories and item counts;
- `modules`, `plan`, `has_planned_changes`, `has_executable_changes`, `warning_count`, `error_count`;
- optional `scope_warnings`: domain names for warning modules without an explanatory
  attention row. These are distinct from item counters and readiness blockers;
  `warning_count` remains the complete module count, including Assisted App Store;
- `include_secure`, `secure_restore_status`, `preview_detail_level`;
- `readiness` with environmental prerequisites.

Plan rows contain `domain`, `item_id`, `action`, `disposition`, nullable `reason`;
repository rows may have a safe `display_name`. Dispositions are `satisfied`,
`planned`, `blocked`, `conflict`, `warning`, `unknown`, `pending_unlock`, and the
bounded informational case: `shell-zsh / scope / none / information /
shell_activation_unknown`. It retains runtime-activation uncertainty independently
of selected item outcomes, without an additional requirement,
planned change, warning or readiness condition. Check retains this limitation as
`resolved / partial` scope coverage with `shell_activation_unknown`, severity `info`,
phase `scope`; unresolved requirements and other diagnostics keep their usual counts.
An unknown observation must not become an Apply decision. For selected Git
scalars, qualified drift yields `set_setting` / `planned`. Prepare binds the
observed direct state to the plan ID. Execute rechecks before writing. A
matching subsequent Prepare is `satisfied`. Git Bundle feature version 2 uses
the existing item hierarchy and confirmation, including the compound
`configuration_matches` predicate for global ignore rules. Version 3 admits the independently selectable
`macseed.personalProfile` and `macseed.workProfile` items beneath the same Git
category. Each binds its condition, fragment and identity pair to the prepared
observation. Check uses `configuration_matches` for the whole relationship.
Version 4 adds independently selected custom profiles and aliases, a global
attributes binding and coherent tool, signing and credential requirements.
Selection IDs remain stable across value changes. Exact feature admission applies
after projection. Display names identify a profile or alias. Identity values,
helper declarations and file data stay out of public operation records.
[Git data and selection contract](../toolkit/CONFIGURATION.md#git-generated-state)

Readiness contains `ready`, `ready_scope=environment`, `conditions`,
`check_policy=all_cask_item_conditions_then_first_operation_blocker_per_domain`,
`reentry=restore_prepare`. Conditions contain `domain`, `code`, `status`, `scope`,
and optionally a cask `selected_item_index` in selected Blueprint order.
Statuses are `satisfied`, `safely_satisfiable`, `external_action_required`,
`unsupported`. Domains report all encountered item-local skips before their first
operation-wide blocker. `scope=operation` retains whole-operation blocking.
For `homebrew-casks`, `cask_execution_requirements_unsupported` and
`cask_target_conflict` with an item index use `scope=item`: the item stays selected
and blocked, while independent planned work may proceed. `cask_rosetta_required`
with an item index also uses `scope=item`,
with status `external_action_required`; it skips only that Cask until manual
preparation and fresh Preview. Other prerequisite failures retain operation-wide blocking.
`ready` expresses environmental safety; `has_executable_changes` requires a
remaining planned action (or selected secure work). An all-unsupported plan offers
no Rebuild; Execute returns `no_executable_work` before publication.
`secure_bridge_required` with `scope=execution_launch` concerns Execute launch,
not environmental readiness. Prepare accepts no secrets.

Execute repeats the same preparation, compares `expected_prepared_plan_id`,
and rechecks launch prerequisites and source/staged fingerprints. `stale_plan`
rejects publication. After external preparation, use **Check Again → Prepare
→ confirm the new plan**. Neither ID nor `ready` is authorization, a transaction
or proof that target state cannot change.

Topology Bundle Prepare uses the same Selection, private staging and plan records.
Git rows retain positional `item_id` and opaque `selection_item_id`, with additive
`checkout_id`, `checkout_role` (`base`/`linked`), `head_kind`, `dependency_ids`, and,
when observed, `local_changes`/`protected_files` booleans. `add_worktree` is a planned
action; `switch_branch` with `head_kind=detached` means an exact detached HEAD target.
No origin, absolute path, OID or file content is exposed. Safe typed reasons use the
`workspace_` prefix. Missing selected base/parent dependencies fail Prepare with
`workspace_dependency_missing`; selection is never expanded implicitly. The domain
contract lists the evidence boundaries in
[Configuration](../toolkit/CONFIGURATION.md#topology-restore-preview--phase-3).

Topology evidence contributes to `prepared_plan_id` and the optional diagnostic
`workspace_observation` digest. Core Execute admits qualified topology plans through
the existing publication and owned Bootstrap lifecycle. A private context binds the
confirmed actions and source/staged/published identities; Workspace rechecks these
before each action. Conditional dependent rows retain `disposition=planned` and
`workspace_dependency_pending` (or `workspace_commit_after_clone`), without claiming
that branch/object availability has already been established.

Readiness and `has_executable_changes` control Desktop Rebuild as for other domains;
all-matching plans require no Execute. Item conflicts/unsupported observations remain
visible and are never converted into mutations. Operation/lifecycle records use the
existing shapes. Global Verification reports `topology` conformity for selected Git
checkouts and `directory` conformity for folders; Git exit 0 alone is insufficient.
Unknown consequences retain the existing durable Execute fence. See the
[execution and recovery limits](../toolkit/CONFIGURATION.md#topology-restore-execute--phase-4).
Selected `vscode-workspaces` items retain stable `workspace-<sha256>` identities in
Capture, Restore Selection, plan and operation records. Preview uses `create_workspace`
for absent descriptors and the existing satisfied/conflict/unknown dispositions.
Global Verification emits `folder_relationships`, checking ordered paths and display
names after selected dependencies. No descriptor content or private absolute paths
enter these records. See the [descriptor contract](../toolkit/CONFIGURATION.md#vs-code-workspace-descriptor-restoration--phase-5).
Environment Status compares these extensions read-only through the same qualified
inspector and the existing Verification/Comparison collector; see
[Phase 6](../toolkit/CONFIGURATION.md#topology-environment-status--phase-6).
Ordinary legacy Bundle behavior is unchanged.

### Optional protected SSH Check

Normal `environment_compare` never decrypts `secure.age`. A Bundle result adds
`secure_check: {version: 1, bundle_id, status: "available" | "absent"}`; the ID is
the exact Bundle fingerprint, not identity metadata. The additive capability
`features.secure_check` names `secure_check_inventory` / `secure_check_compare`,
`selection_version: 2`, `max_items: 32` and `read_only: true`.

Inventory requires an initiated Check and Bundle unlock through the existing
secure FD. It publishes the existing protected inventory format in the owned
operation directory; this operation does not authorize Import or restore anything.
Desktop's initial Check chains inventory and comparison, selecting all saved IDs by
default. Optional custom locations/subsets remain explicit. Desktop may forward the
Bundle passphrase once into that same bound Check comparison within 120 seconds;
this transient handoff is cleared on use, cancellation, failure or completion and
cannot authorize another operation. The Core operations still authenticate their
own inputs. Comparison requires
an explicit nonempty v2 subset, the complete authenticated identity-ID mapping and
its exact Bundle ID. Default destinations are `~/.ssh`; explicit custom directories
must already exist. Both operations validate/stage the Bundle directly, without
Restore Prepare/Execute or import consent. Old Bundles without `secure.age` remain
ordinary Check inputs; explicit protected checking returns `secure_component_unavailable`.

The migration worker authenticates the entire package and reuses
`archive_validate(..., cryptographic=False)` for bounded manifest/integrity checks
and OpenSSH public-envelope type/fingerprint validation. It then observes selected
destinations twice. Check accepts only Bundle authentication, never an individual
key-unlock challenge. Results are per selected identity, counted once:

| Comparison | Required evidence |
| --- | --- |
| `matching` | Safe, stable private and public files exactly match the authenticated saved bytes |
| `missing` | Both files demonstrably absent at a safe, stable destination; a missing default `.ssh` is not created |
| `differing` | Safely observed private and/or public bytes differ; public fingerprint equality alone is insufficient |
| `unverified` | Partial pair, unsafe ownership/modes/links/ACL/path, failed observation or changing target |

Existing destination ancestor pinning, no-follow reads, ownership/mode checks,
no hardlinks, bounded key sizes and ACL restrictions are reused. Direct directory
name inspection is bounded; no recursive key discovery occurs. Unsupported or
unavailable custom directories are Unverified, never Missing. The inherited
conservative destination contract can reject read-only directories.

Exact bytes establish saved-file equality, including encrypted private files. They
do **not** freshly prove the encrypted payload's private/public correspondence or
key usability. Public fingerprint equality alone never establishes a match. Capture,
Rebuild and Secure Import retain their separate cryptographic validation; Check
evidence cannot replace it. No remote SSH authentication occurs.

The child sends authenticated file digests/metadata and observations only over its private FD.
Core validates identity IDs against that binding and publishes `secure-check-result.json`
(mode 0600, owned 0700 operation directory, bounded to 64 KiB). Its context binds the
operation, Bundle, exact mapping, `source_validation: saved_files`, observed target digest and
time. Desktop validates the private file's owner, mode, no-follow/single-link/freshness,
exact fields, selection and context; it never receives keys. No result is an import
receipt, authorization or durable cache. Ordinary JSONL/logs contain only bounded
phase/status evidence and `read_only: true`, `publication_occurred: false`,
`target_mutation_may_have_started: false`.

When Bundle-backed ordinary Check has no encrypted key component, Core inspects
explicit references as part of the selected Host configuration. A safe, stable
local protected key can satisfy reference coverage when its public envelope and
adjacent public file have the same type and fingerprint. It adds no key Match.
An absent, unsafe, mismatched or unsupported pair retains the category diagnostic.
This observation authorizes no import, Git operation or private-key use.

For a Bundle with saved keys, `ssh_reference_coverage` in the private context is `not_selected`, `unresolved` or
`resolved`. Check reuses `identity_dependencies.assess()` with the current operation's
authenticated selected-pair evidence and destination mapping. Every explicit file
reference must resolve to exactly one matching selected identity at that same path;
fresh safe pair observations must match both authenticated file digests. This complete correspondence resolves authenticated saved-state reference coverage for a locked key.
It does not change the dependency assessor's cryptographic qualification or grant
Restore/Import/Git authorization. Missing/partial/unavailable evidence, ambiguous
mapping, nonportable/unapproved paths, different destinations and unsafe or changed
targets retain unresolved coverage. No earlier Bundle or operation supplies evidence.
The public
coverage label `identity-references` means **SSH key references**, not a private Host
or a declaration of missing/invalid keys. Remote SSH authentication is never tested.
Desktop removes only the correlated reference warning; it adds no matching record.
SSH Configuration remains one aggregate `config` comparison. Legacy partial source
coverage and independent diagnostics retain their own warnings and counts.

Cancellation, invalid input, changed Bundle, stale selection and interrupted private
transport return no usable secure evidence. Temporary decrypted staging uses the
existing protected cleanup; SIGKILL/power loss cannot guarantee cleanup. No Check
branch reaches importer Apply, directory creation, chmod, SSH publication or Git.

### Shell alias requirements

Bundle V1 negotiates `shell-aliases: 1` for the original `.zshrc` alias payload
`shell-aliases: 2` for portable source-chain provenance, or `shell-aliases: 3`
for selected structure/dependency recovery, or `shell-aliases: 4` for explicitly
negotiated opaque executable-file transfer, or `shell-aliases: 5` for bounded
Scripts manifests and separate byte members. Core inventory
exposes ordinary `shell-zsh` items with `shell-alias:` SHA-256 identities derived
from exact names. Selection narrows saved order; Preview and `alias_definition`
(v1/v2) or `alias_recovery` (v3/v4/v5) Verification/Comparison records retain independent requirement identities, without
a whole-file aggregate. Partial coverage remains a separate scope diagnostic.
Successful Bundle-backed Check may add `reference_presentation.shell_alias_labels`;
Desktop validates name/ID correspondence and otherwise keeps neutral labels. Command
text never enters public records, requests or display metadata. Existing explicit
Restore approval/fresh preparation applies; Preview cannot plan blocked insertion
or ignore operation-wide prerequisites. The [Shell contract](../toolkit/CONFIGURATION.md#shell--zsh-configuration)
owns parsing, filesystem/publication rules and historical snapshot compatibility.
Capture/Restore Prepare may add `shell_scripts: [{id, path}]` for the selected
scope. Paths are bounded HOME-relative display metadata; IDs are SHA-256 of
`"shell-script:" + path`. Associated dependency files do not add physical Restore
requirements for their aliases; Capture counts independently selected files as
separate objects. Capabilities 4/5 permit
a standalone `shell-script:` + file-ID requirement when its aliases are unselected;
this adds one real file item, with `script_file` Verification, and no startup mutation. Capture Execute may
send `shell_script_ids` (unique, at most 128 for v5; 16 for legacy Capture) to authorize reading/saving those
specific candidates. Restore Execute must send exactly the current missing-script
IDs to authorize executable publication; omitted consent fails before mutation.
Consent is operation-specific, never inferred from saved payloads or environment.
Script contents never enter ordinary events or diagnostic logs.
Successful Check may expose validated `reference_presentation.shell_script_labels`
for all owned capability-4/5 file requirements, including files associated with selected
aliases. Each saved payload contributes one `script_file` Verification/Check
requirement. V5 Preview also emits that file identity for alias-linked payloads;
physical selection counts remain unchanged. Desktop checks path/ID correspondence and the
`script_file` record before using the label; it never infers script execution.

Capture Scan/Prepare and Bundle Inspect may add `shell_script_candidates` rows with
`id`, `path`, `alias_ids` and `observation_id`. IDs/paths retain the rules above;
alias IDs must be unique members of the same item-mode Shell inventory. Saved v4/v5
candidates add `independent: true` and may have an empty alias association; their
file IDs also appear in Core selection inventory and are displayed only in Scripts. The
observation ID is a 64-character lowercase SHA-256 digest. Capture metadata binds
source/dependency observations without reading script bodies; Bundle candidates
derive only from validated saved payloads. Swift never infers associations from text.
Restore Prepare also returns this metadata for its selected payload scope, including
matching files that require no write. The native client compares authorized IDs,
paths and observation IDs with the reviewed Bundle candidates before accepting the
Preview; changed or missing evidence clears authorization and requires reopening
the Bundle. `shell_scripts` continues to describe actual missing-file writes only.
V5 Restore Prepare additionally returns `shell_skipped_items`, the unique selected
alias/file identities whose rejected groups produce no writes (up to 256 aliases
and 128 Script candidates, 384 total). Each identity must
correspond to exactly one Shell plan row with no action and a blocked, conflict or
unknown disposition. This decision is bound into `prepared_plan_id`, recomputed at
Execute and consumed by native gating; a generic warning alone never permits a
skip. Safe file operations remain executable alongside skipped aliases. The
publisher retains per-file consent, full selected-state freshness, no-clobber and
post-publication verification; incomplete selected recovery reports attention.
Legacy readers, the Bundle format, Capture counts and Check predicates are unchanged.

`capture_script_inspect` accepts `scripts`, an exact nonempty map of at most
128 candidate IDs with v5 (16 with the legacy policies) to reviewed observation IDs (both lowercase SHA-256 strings).
It re-observes the bounded static Shell graph without running Discovery or writing
generated state, and reads only requested candidates whose metadata still matches.
The result is `scripts: [{id, observation_id, status, reason}]`; status is
`qualified`, `unsupported` or `unverified`. Only qualified rows have a null reason.
Sanitized reasons distinguish unsupported format/permissions/limits/dependencies,
sensitive indicators, changed evidence and failed observation. No bytes, command
values or paths enter this response. The client validates exact scope and evidence
before retaining the explicitly authorized file selection. Desktop invokes it
automatically after exact-file authorization, never through a separate action.
The response cannot grant consent; final Prepare/Execute retain all existing content and freshness checks.

With `shell_script_policy: "opaque-file-v5"`, Capture inspection, Prepare and
Execute accept `shell_script_paths`: up to 128 explicitly picked absolute paths,
each at most 1024 UTF-8 bytes, inside HOME. The legacy v4 policy retains its
16-file restriction. Core normalizes verified file identity through the existing
Shell contract; there is no directory crawl. Inspection may use an empty `scripts`
map to qualify picked files and returns their `shell_script_candidates`
(HOME-relative paths, stable IDs, alias associations and fresh observation IDs),
plus per-file results. Zero-alias Capture is supported. Native inspects individual
additions so one rejection preserves other valid files. Picking grants no inclusion
consent. Prepare/Execute accept only selected file references, repeat validation
and bind staged manifest/content hashes and source observations into freshness.
Execute requires exact file consent; there is no new Restore or Check operation.

`features.shell_script_transfer` advertises version `5`, policy `opaque-file-v5`,
`legacy_policies: ["opaque-file-v4"]`, inspection `capture_script_inspect`,
`max_files: 128`, `max_file_bytes: 1048576`, `max_content_bytes: 16777216`,
`max_manifest_bytes: 262144`, and request manifest `shell-scripts-request.json`.
Capture advertises `shell_script_policies: ["opaque-file-v4", "opaque-file-v5"]`
even with no candidates. It echoes and binds the chosen policy and exact
`shell_script_selection`; unknown policies fail closed and omission retains v3.
V5 payloads declare Bundle feature 5; v4 is never silently upgraded on read.
V5 quarantine state participates in saved-file integrity, preparation freshness and
Check. Attribute values remain private Bundle metadata, never public JSONL fields;
inspection exposes only a sanitized qualification or rejection reason.
The [Shell contract](../toolkit/CONFIGURATION.md#script-files-capability-5) owns
format, privacy, metadata and content limits.

The generic Protocol V1 request remains **4096 bytes**. When file references do not
fit, Native writes an operation-private `shell-scripts-request.json` under Core's
existing TMPDIR, removes those fields from the wire request and supplies
`script_manifest: "<SHA-256 of exact manifest bytes>"`. The manifest is bounded to
256 KiB, mode 0600, owned, regular and single-link in an owned 0700 operation
directory. It has `{version: 5, operation_id, parameters}`. Allowed fields are
`scripts`, `shell_script_paths`, `shell_script_ids`, `shell_script_selection`,
`shell_items` and, only for Secure Restore Execute, `comparison_shell_items`.
The latter carries the exact second copy from `secure_comparison.selection`.
Both ordered lists and both remaining selections must agree before expansion.
`shell_items` supplies the otherwise absent `selection.items.shell-zsh`
subset. The legacy bound is 384 alias/file identities. Restore Prepare, Execute
and Secure Restore Compare can carry a typed Shell subset of up to 512 declarations
(including at most 256 aliases) plus 128 Scripts. Larger-than-legacy subsets require
distinct canonical typed IDs and the same per-kind limits as the saved inventory.
Bundle membership, per-file consent and the 256 KiB envelope still apply.
Duplicate fields, conflicting inline
fields, stale operation/hash, unsafe files, unknown fields and oversized control
data fail closed. Expanded fields pass the ordinary operation validators again.
The manifest cannot expand unrelated parameters or transport file content. Native
cleans it with the existing operation directory on completion/cancellation.

Core's Capture summary counts Aliases & Functions, Scripts and Variables & PATH
once each when selected. V3 also counts Shell Settings once and adds the saved setting count
to `shell_functional_counts.settings`. Presentation subgroups contribute zero domains and items.
These categories use the physical `shell-zsh` domain.
Native applies that contract in live Selection and validates Core preparation for
Confirmation. Result projects functional counts from
validated Bundle inspection. For `shell-state:2`, inspection returns
`shell_functional_counts` with saved item counts for `aliases_functions`, `scripts`
and `variables_path`. Native checks all three against prepared item IDs and file consent.
Earlier formats retain the existing `shell_script_candidates` and `selected_item_counts` projection.
Each selected declaration and each unique selected script file contributes one item,
including files referenced by aliases. With 11 other selected domains, the three
v2 Shell groups give 14 domains. Selecting Shell Settings as well gives 15 in v3.

Optional `shell_script_selection` is a unique list of at most 128 valid script IDs
(legacy Capture policies retain 16),
including an explicit empty list. Capture Prepare validates content after this
explicit per-file authorization and binds the selection in its prepared identity.
Execute requires `shell_script_ids` to equal that selection. Restore Prepare filters
the temporary selected payload to these IDs, retaining alias/dependency evidence;
missing unselected dependencies remain blockers. It echoes `shell_script_selection`
and binds it into the prepared identity, including secure comparison/re-entry.
Execute still requires exactly the currently missing selected writes in
`shell_script_ids`. Unknown IDs, unselected requirement scope and stale plans fail closed.
Omitting the new field retains the earlier consent protocol. The fields themselves do not change legacy contracts. V4/v5 standalone scope adds
only the actual independent file requirements described above. Native Selection collects
default-off file consent. Direct Scripts bulk selection resolves to exact reviewed
eligible IDs and automatically preflights newly authorized Capture files; collapsed selection shows executable disclosure in the native dialog.
Parent selection requires a separate informed choice before adding executable
permissions. Its pending file/observation snapshot cannot authorize changed or newly
discovered candidates. Capture and Restore permissions remain independent.
Confirmation only summarizes consent and discloses the ordinary
unencrypted-code boundary. File/association/observation metadata is not persisted in
operation logs or Diagnostic Reports.

Shell Verification diagnostics retain explicit `shell_*_prerequisite` codes for
missing versus unobservable commands, files and folders, unsupported operands and
selected-scope blockers. Comparison preserves these codes without changing
conformity or counts. Unknown codes remain rejected.

Capability-2/3 source observations join the private Prepare/Execute identity and are
rechecked at the Bootstrap Apply boundary; comments and inode changes invalidate
stale plans. Source relationships and unsaved dependencies never add logical
requirements or counters; explicitly saved v4/v5 files retain their version-specific
identities described above. Existing-file additions use the existing `set_setting`
action, approved execution and predecessor-preserving publication. Pending publication
evidence blocks fresh mutation; ordinary-Cask resource reconciliation is described below.

### SSH Host presentation evidence

Successful Bundle-backed `environment_compare` may add
`reference_presentation.ssh_hosts`; `restore_prepare` may add
`ssh_host_presentation`. Both use version `1`, `snapshot_id`, `observation_id` and
an ordered `hosts` array (1–2048 entries). Each entry contains the existing opaque
Restore `item_id`, a validated ASCII Host `label` (1–160 characters), `state`
(`matching`, `missing`, `differing`, `unsupported`, `unverified`) and nullable
`reason`. Reasons are bounded to `target_conflict`, `unsupported_target` and
`observation_failed`. These are private display metadata, not new requirements.

Check binds `comparison_record_id` to the single `ssh-configuration / config /
supported_config_match` owner. Host assessment is independent; aggregate success
never manufactures individual matches. Core validates the complete ordered roster
against the current snapshot and retains detail only when safe target evidence is
unchanged across comparison and agrees with the aggregate predicate. Unsupported
or unavailable observations cannot contain positive Host states.
Desktop Check statistics replace this one aggregate contribution with the qualified
Host outcomes at category, SSH parent and summary levels. Independent coverage and
SSH Keys retain their own counts. Core counts, records and verdict are unchanged.

Preview binds `prepared_plan_id` and `plan_item_id` (`config` or `missing-profiles`)
to the existing plan. Each Host adds `disposition`: `satisfied`, `planned` or
`blocked`. `planned` requires an actual permitted aggregate create/add action,
ready operation prerequisites and no SSH blocker. The metadata neither changes
the plan ID nor authorizes Execute. Existing freshness/approval/re-entry checks
remain authoritative; no Host outcomes are inferred for execution or Result.
Desktop Preview replaces only this owner's contribution with qualified Host
dispositions in its category/parent/global statistics. Original plan records remain
intact. A version-1 `config`/`missing-profiles` binding defines the currently supported
Host evidence, not the category's future requirement inventory. Independent
domain/item identities keep their own contributions; display labels never bind detail.

When SSH Keys are selected, successful `secure_restore_compare` may return the
same optional `ssh_host_presentation` container, reprojected using its authenticated
decision and current SSH resolution. A key conflict blocks missing Host actions;
qualified explicitly approved corrections can release a pending action. Target
changes during comparison reject the update as stale. Desktop uses this result
only after validating the prepared ID, unchanged snapshot/target and Host roster.
Older Secure Compare results retain the aggregate Preview fallback. Its Execute
receipt encoder omits this display container; aliases never return in a request.

Desktop validates bounds, unique case-insensitive aliases, alias/ID correspondence,
owner identity, state/reason consistency and aggregate agreement. Preview also
checks the exact selected catalog roster/order and current prepared ID. Malformed,
foreign, duplicate, unexpected or contradictory records are rejected. In Check,
absent or invalid optional detail uses the valid aggregate fallback; invalid aggregate
results still fail closed. Preview rejects invalid Host evidence. Older Protocol V1
clients can ignore it.
Bundle V1 and SSH snapshot v1/v2 formats are unchanged.

Only aliases and opaque IDs enter this explicit display boundary. No raw SSH
configuration, directives, usernames, addresses, identity paths or key material are
emitted. Operation persistence and Diagnostic Reports use their existing allowlist
projections and omit the whole Host metadata container. Failure/cancellation events
do not carry it. Independent source-coverage, target-scope, IdentityFile and SSH Keys
evidence/counts remain unchanged. See [Configuration](../toolkit/CONFIGURATION.md#host-detail-in-check-and-rebuild-preview).

### Authenticated secure Preview comparison

`secure_restore_compare` is an additive Protocol V1 operation. It recomputes ordinary
preparation and rejects a different expected plan before requesting secrets. It then
runs `application-compare` through the existing owned secure process relay, decryptor,
manifest/archive validation, shared pair readers and `target_plan`. The comparison
branch returns before import consent or any Apply code; it creates no target files,
Bootstrap/Blueprint publication, import journal or mutation receipt. Plaintext is
bounded by existing package limits, staged privately and cleaned on handled success,
failure, cancellation and timeout. Existing process supervision owns cleanup;
uncatchable OS termination cannot promise cleanup or memory/swap erasure.

Successful result fields are `decision` (`all_match`, `import_required`,
`conflict`), `target_state`, `source_fingerprint`, `prepared_plan_id`, `selection`,
`include_secure: true`, and `comparison_operation_id`, with optional SSH resolution
and [Host display evidence](#ssh-host-presentation-evidence). Source fingerprint matches
`plan_diagnostics.bundle`. `selection` echoes the validated request representation
(or canonical selection when omitted), including whole-domain shorthand for fully
selected item domains. Native Prepare and Compare share the same compact request;
Prepare's canonical expansion is still validated against the exact inspected scope.
The receipt retains that compact representation for Execute, which accepts either
its validated request selection or the matching canonical plan selection. Partial
whitelists stay explicit. Native checks the complete proposed Execute encoding,
including the consent identifiers, before presenting confirmation. The global
4096-byte request limit remains in force. Oversized selections fail before launch
without truncation, substitution or implied consent.

Executable decisions carry a 64-hex digest of the relevant
owned target metadata and bytes, observed before and after strict comparison;
conflict carries null because a safe executable target observation is unavailable.
HOME contributes its directory identity, owner, group, permissions and flags.
Core checks ancestor safety and ACLs during each observation. Creating the private
lifecycle directory can change HOME timestamps between comparison and Execute.
Selected destination directories and key files keep their full metadata and
byte checks. This includes HOME when explicitly selected as a destination.
No names, key counts, paths or key bytes leave the worker. Phase is `secure_compare`.
Only `bundle_unlock` is permitted: zero SSH-key unlock or import-confirmation
challenges. Preview verifies authenticated decryption, manifest hashes, names,
public-key format and readable private-key envelope through OpenSSH, presence,
permissions and race-safe exact saved/target bytes. Equal files establish state
equality, not cryptographic validity of an encrypted private/public pair.
Failures/cancellation emit no comparison result and explicitly report no publication
or target mutation. They are incomplete comparison, not target conflict.
The child receives a canonical private staging parent, preserving strict checks on
the package entry itself. Comparison startup failures before decryption report
`secure_comparison_failed`; they do not establish an invalid encrypted payload.
Decrypted archive/pair validation retains `secure_payload_invalid`.

Native clients bind the result to the active operation and preparation, and discard
it on selection/source/plan replacement, cancellation or new session. `pending_unlock`
alone is not a planned-change observation. Map the authenticated package once into
existing Preview metrics: match, planned missing identities (subject to readiness),
or conflict. A matching secure-only selection has no executable work.

Native Execute sends this result as optional `secure_comparison`. Core validates
its source, exact selection and prepared-ID binding before publication, rejects a
conflict or secure-only no-op, and passes only the target digest to the existing
importer. The importer decrypts and validates afresh, rechecks target state before
consent and after consent, and preserves all no-clobber and post-import validation.
Execute always derives the private key's public key with OpenSSH and verifies
pair equality before import. Within that worker, successful cryptographic proof is
bound to the exact private and public bytes (at most 32 pairs); repeated target
checks still re-read bytes, ownership, modes, links and observation state. This
avoids duplicate unlocks for unchanged pairs, including post-import checks. Proof
is cleared at completion; no passphrase or proof crosses operations. New operations
and distinct protected keys require fresh unlock; rejected input may retry.
Existing clients without the additive comparison
retain the original fresh-import contract; a comparison is never mutation authority.
A changed bound target fails with `secure_target_changed`. Ordinary Execute and
Checkpoint 3 importer/Stop evidence remain unchanged.


### Explicit PKG installer preparation

For an unregistered native PKG cask without usable captured/local payload
requirements, a blocked plan row may include `installer_preparation_id` and
`diagnostic: {primitive: "pkgutil", condition: "preparation_required"}`. The stable
reason remains `cask_execution_requirements_unsupported`; no installation is planned
yet. Known unsupported profiles do not offer preparation. Ordinary Prepare,
readiness and Verification never download archives.

After explicit consent listing the casks, `restore_prepare` accepts optional
`installer_preparations`: 1–32 unique opaque IDs from the retained plan. Consent is
for this request only, not future downloads or Rebuild. Core validates the complete
approved list against the selected Bundle/selection and current metadata before
calling the existing inert inspector. Failure returns `pkg_preparation_failed`
without publishing configuration or installing applications. No URLs or local
archive paths enter this contract. Older requests remain unchanged;
`features.pkg_installer_preparation.version=1` advertises the additive support.

Only portable app/receipt requirements are retained under private Homebrew workflow
state (`pkg-preparations`, directories 0700/files 0600), bound to Bundle/staged
selection fingerprints and installer metadata, including token, version, URL,
checksum and artifacts. Registration/time observations are not installer identity.
Records expire after 30 minutes, with bounded lazy cleanup during explicit
preparation (maximum 64 records/temporaries); ordinary Preview only reads evidence.
Archives and consent are not retained; interruption may leave only a private,
unusable temporary requirements file for later expiry cleanup. The source `.mbt`
is never modified. Expired/changed evidence requires new explicit consent.

Successful preparation returns a fresh plan. Execute repeats preparation and
native qualification without download permission, then uses ordinary Homebrew
Install and actual target receipts/payload Verification. Evidence never creates
receipts or authorizes ambiguous Repair. A native command's success alone cannot
establish installation. Rebuild confirmation remains separate.

Optional diagnostic response fields preserve V1 requests and the existing plan-ID
calculation. Prepare returns `plan_diagnostics`: SHA-256 fingerprints for `bundle`,
`stage`, canonical `selection`, preparation `parameters`, `plan`, `readiness`
(excluding external-tool provenance), and `modules`. These fingerprints are
computed before public row correlation and never authorize execution.
When present in the plan identity, the same private comparison covers
`shell_observation`, `settings_observation`, `git_observation`,
`operation_predecessor`, `cask_predecessor`, `ssh_observation`,
`ssh_control_directories`, `ssh_identity_dependencies`, `ssh_approvals`,
`secure_destinations` and `workspace_observation`. Absent inputs have no
component. A mismatched expected ID alone leaves the cause unclassified and
the evidence unavailable in Core. A failed recheck during preparation can
identify the affected domain and check, including Shell, predecessor state
and an SSH approval or destination bound to another Bundle. No comparison
identifies who made the change.
Topology plans with SSH clones additionally bind `git_ssh_observation` to private
local configuration/key evidence. Fixed per-clone reasons express local readiness,
conditional restoration or unresolved requirements without exposing Host/key links;
see [SSH clone dependencies](../toolkit/CONFIGURATION.md#ssh-dependencies-of-planned-clones).
On a freshness refusal, Execute adds `plan_validation` with allowlisted `check`
(`prepared_plan_id` or `input_recheck`), `expected_id`, `recomputed_id` and the
recomputed `components`. Input rechecks also report Boolean
`bundle_changed_after_prepare` / `stage_changed_after_prepare`.
Clients can compare against retained Prepare fingerprints without sending a baseline
back to Core. Missing evidence is unknown; a changed planning fingerprint alone does
not establish actual target-state drift. [Desktop](../DESKTOP.md#rebuild-and-result-navigation)
owns current presentation and diagnostic access.
No paths, settings values, Bundle contents, free-form diagnostics or secrets enter
these fields. Older clients can ignore them and older Core responses remain usable.

Failure to run the required process observer before Bootstrap returns
`process_observation_unavailable`, preserving publication/mutation facts.
It is distinct from `bundle_unavailable`, which still reports inaccessible input.


Pending local publication returns `recovery_required`. Prepare does not recover
or mutate it; the existing CLI Restore owns recovery.

### Plan-sensitive application execution

| Selected work | Current application contract |
|---|---|
| Homebrew formulae | Usable Homebrew; an existing installation may be activated in the child PATH. Missing/broken Homebrew needs external action; no automatic installation |
| Casks | The Homebrew provider uses nonempty typed payload predicates, independently of registration. Qualified apps/suites, typed relocated payloads, binary/static ancillary links, declarative wrappers, bounded generic artifacts and observable native packages can install or repair through Homebrew. Requirements, ownership, historical cleanup and privilege are qualified separately. Unknown executable behavior fails closed |
| VS Code extensions | Usable `code` in PATH or the official stable CLI in `/Applications` or `$HOME/Applications`. Two copies without an explicit choice are ambiguous. CLI is required before publication even if VS Code's cask is selected |
| Git repositories | Usable Git and safe destinations. Clones use recorded remotes without credential/askpass prompts; SSH uses existing config/agent and strict known-host checking. HTTP(S) credentials and URL query/fragment are prohibited |
| App Store | Assisted Restore only: fresh read-only `mas list` inventory by numeric ID; missing/unverified items never block independent Restore work. No automatic installation, privileged fallback, or account probing |
| Secure SSH | Usable `age` and the separate secret bridge; importing user keys does not require administrator authorization |

App Store Preview rows use `action: inspect`: `satisfied` means installed in the
current validated inventory; `warning` / `manual_installation_required` means
missing; `unknown` / `observation_failed` means unverified. These rows are never
executable changes. Bootstrap retains its existing App Store module entrypoint but
only observes; a missing/uncertain item yields warning `1`, preserves
`MODULE_CHANGED`, and does not prevent later modules or Global Verification.
Verification performs a separate fresh inventory and reports verified, mismatch
or unverified. A successful page-open action is never evidence. Numeric `ID|label`
Bundle records and selection correlation are unchanged. Observation uses exact IDs,
not names; unavailable, failed or malformed inventory cannot establish presence or
absence. As before, this is inventory presence, not receipt signature or entitlement
validation. Spotlight indexing limitations of `mas list` still apply.


Cask repair is `reinstall` in Protocol V1 and delegates to native
`brew reinstall --cask TOKEN`; fresh installation uses `brew install --cask TOKEN`.
Macseed does not implement artifacts or edit Homebrew receipts/Caskroom. Ordinary
Restore never requests `--zap`, `--force` or `--adopt`.

Registration and a valid nonempty payload requirement must both match before an
item is satisfied. Apps require an Info.plist identity and executable; suites
require valid application members. Links must resolve to their declared executable
or cask-owned staged payload. Wrappers allow executable/arguments and bounded
locale/terminal environment declarations, not arbitrary content. Relocated artifacts
use explicitly supported standard destinations. Package evidence combines exact
macOS receipt IDs with actual required apps/files; receipts alone cannot verify a
package. Shared/ambiguous package ownership blocks cleanup.

PKG state inspection does not download installer archives to discover expected
payloads. Preview/readiness, Apply admission and Verification use local receipt
contents, typed metadata and portable captured payload requirements. Without
enough local payload evidence, the item remains unsupported/unverified; this does
not make every PKG unsupported. Homebrew still owns downloads during qualified
installation, and source requirements alone never establish target conformity.

Qualified generated completions use the public
`generate_completions_from_executable` declaration, an associated declared binary
or application executable, bounded completion commands/formats and standard shell
destinations. Observe and Capture read nonempty, user-owned regular output files;
they never invoke the generator. Native Homebrew owns generation during lifecycle
execution. Installation requires a checksum and available macOS sandbox support.
Repair binds historical/current generation semantics and requires Macseed's saved
output hashes before replacing remaining completion files; foreign or edited output
fails closed. Missing generated output remains drift even if Homebrew exits zero.

Current installation and historical cleanup are independently qualified. Compatible
version/checksum changes and newly qualified `quit` directives do not require
whole-definition equality. Replacement identities, saved destinations and current
requirements remain bound. Existing relocated replacements, pins, opaque hooks,
uninspectable history and broad destructive selectors block repair. Macseed prefers
its own post-Verification contract records; legacy inert JSON receipt/config evidence
has a structurally checked, fail-closed compatibility reader. No Ruby API, Ruby
execution, timestamp snapshot selection or private wrapper-directory layout is used.
Public current JSON is not claimed to be historical lifecycle evidence.

Qualified cleanup includes exact `quit`/service/package identities and bounded
`delete`, `trash`, `rmdir`, and login items whose application relationship is
observable. Active services need owned plist/program evidence; unknown jobs and
foreign login items fail closed. Existing configuration data without independent
ownership is preserved. Declared absent preference-file cleanup can be authorized;
absence does not imply native cleanup is unprivileged.

Unprivileged execution retains `HOMEBREW_NO_SUDO=1`. An
`authorized_native_lifecycle` profile runs Homebrew as its managing user, using
native sudo suboperations. Execute uses a fixed masked askpass prompt through
`sudo -A -v`; passwords go directly from the helper to sudo, never through Core,
Protocol, argv, environment values, files or logs. Preview does not authenticate.
The contract is requalified after authorization and before native mutation.
Checksummed HTTPS downloads retain Homebrew's checksum verification. Standard
`no_check` declarative payloads explicitly use HTTPS/source trust, not a claimed
checksum or publisher signature; unchecked native packages remain unsupported.
For native PKG Repair, caveats are informational only after the complete installed
and current lifecycle, exact receipts and cleanup ownership qualify. Private
receipt-backed `pkg_ownership` provenance detects stale source/receipt identities
and changed receipt-owned cleanup files; fingerprints do not establish ownership.
Unreceipted legacy wrappers cannot be adopted from path or content and remain
Unsupported (`ownership_unproven`). No in-place Repair is implemented; see the
[PKG Repair contract](../toolkit/HOMEBREW-CAPABILITIES.md#receipt-backed-pkg-repair-provenance).

Rosetta availability is a read-only, item-scoped prerequisite; see the
[provider contract](../toolkit/HOMEBREW-CAPABILITIES.md#rosetta-prerequisite).
Unqualified activation/license requirements, manual/script installers,
flight blocks, unqualified generated executable behavior and kernel-extension cleanup still
need external action or additional capability support.

Each privileged lifecycle holds a private lock and durable uncertainty journal.
A nonzero/aborted privileged operation is conservatively unknown because root
children or installer services may survive. Further mutation stops; Prepare blocks new Restore execution, including unrelated
selected domains, with `privileged_lifecycle_unknown`. Payload Verification remains
independent and cannot clear the journal. Manual process/state inspection is required
before explicitly reconciling this quarantine; no automatic rollback or safe root
cancellation is claimed. Completed native lifecycle plus quiescent tracked processes
allows final independent Verification and repeat-run idempotency.

Formula execution uses the same `active.json` and lifecycle lock with write-ahead
publication before its outer metadata/native chain. Homebrew dependency metadata
observers also establish active state before launch. Private files and directory
entries must both pass fsync before any affected subprocess starts; preparation,
publication or durability failure denies launch. Nested Formula supervisors inherit
the validated owner lock descriptor; they cannot clear the parent's journal.

Unconfirmed quiescence overrides zero and nonzero exits with
`privileged_lifecycle_unknown`. The operation marker blocks later items/modules;
the durable active record survives supervisor termination and failed diagnostic
updates, blocking fresh Execute before publication even without Homebrew selected.
Only the owning supervisor can publish confirmed quiescence. A successful,
quiescent operation removes its own record; a confirmed safe item failure retains
`quiescent`/`failure` state and allows independent work. Active/unknown records are
never cleared by failed operations, later observation or Verification.

This closes D1's detected-uncertainty and durable re-entry gap. ProcessTree still
cannot prove absence of children that detached before observation or of external
service activity outside its tracked identities/session. Real native/watchdog
qualification remains open. Ordinary-Cask resource admission is described in Stage 3C.1 below.

### External tool adapter results

The concrete Homebrew adapter exposes contract version 1 with `tool`, `state`,
`compatibility`, `reason`, `operation`, `provenance` and `capabilities`. Normalized
states are `satisfied`, `installable`, `repairable`, `unsupported`, `incompatible`
and `observation_error`. Compatibility distinguishes `compatible`,
`item_unsupported`, `tool_unavailable`, `capability_unavailable`,
`metadata_incompatible` and `observation_failure`.

Readiness adds `external_tools` capability/provenance records and a `compatibility`
field on relevant conditions. `homebrew_capability_unavailable` and
`homebrew_metadata_incompatible` block the operation; unsupported individual
artifact semantics retain the existing item-scoped reason.
`cask_launchctl_observation_failed` is an observation failure, never absence.
Public `brew help` command/option availability and actual inventory/JSON shape are
checked; observed version alone neither grants nor denies compatibility.

Blocked cask rows may add a bounded `diagnostic: {primitive, condition}`; matching
item-correlated readiness conditions preserve it. The context contains no paths
or raw output and participates in plan identity. It explains the existing reason
without changing readiness scope or authorizing mutation. See the
[capability matrix](../toolkit/HOMEBREW-CAPABILITIES.md).

Qualified planned cask rows add `qualification_id` and `authorization_required`;
these fields participate in prepared-plan identity. Provider results also carry
typed `evidence` and an action-specific `execution` contract. Credentials are not
part of either value.

Native command construction, artifact/receipt qualification, observation,
dependency metadata and post-install observation belong to the Homebrew adapter.
Domain consumers retain selection, lifecycle hooks and Verification reporting.
The adapter repeats all repair checks inside the same watchdog after dependency
resolution and immediately before native execution. The qualification digest and
authorization requirement are prepared-plan fields; a changed digest skips mutation. Changed preconditions
emit a structured skipped operation reason, prevent that item's native mutation
and preserve independent work and final Verification. No preview or precondition
snapshot provides an atomic filesystem/launchd guarantee.

Internet is required for missing automatic installs/clones, and Command Line Tools
for missing Homebrew formulae/casks. Qualified Homebrew authorization follows the
selected plan. Manual App Store installation uses Apple App Store's own account
and authorization outside Core; there is no MAS installation or sudo prerequisite.
Unrelated prerequisites do not block settings-only or Secure-only plans.
Selected SSH configuration is an existing operation-wide Restore prerequisite.
Preparation and Execute reuse its read-only inspector: conflicts or excluded source
report `ssh_configuration_not_ready`, and observation failures report
`ssh_configuration_observation_failed`, before configuration publication or Apply.
Matching partial snapshots and absent source requirements retain their existing behavior.
Network, Marketplace, account and clone failures can still occur during execution;
a missing prerequisite is distinct from unsupported execution. Independent macOS
or vendor dialogs are not suppressed. CLI retains its own preflight policy.

## Events, completion and mutation

Each event has `protocol_version`, `operation_id`, increasing `sequence`, `type`
and optional `data`. Accepted operations begin with `started`; request rejection
may emit `failed` without it. Success emits `result`, then `completed`. Failures
carry a stable `data.code`.

V1 sequences can have gaps. Every operation has at most one `result`, required
for `completed`. A failure or cancellation normally has none. Two read-only
sequences allow a provisional result. Environment Compare can report a partial
observation before failure or cancellation. Restore Prepare can be cancelled
after a Preview arrives during Refresh. Neither sequence authorizes Apply.
The terminal decides the operation outcome. Repeated snapshot fields such as
publication, Verification and Comparison must agree. If both events carry
`prepared_plan_id` or `prepared_capture_id`, each repeated ID must match.
An empty `completed` remains valid after a result. Desktop rejects conflicting
or duplicate results and retains independently observed effects. Unknown additive
events and optional fields do not change result multiplicity. A successful process
exit alone cannot establish conformity or journal completeness.

Progress uses `phase_started` / `phase_completed`, `capture_category`,
`secure_packaging`, `secure_challenge_waiting`, `secure_retry_required`,
`secure_publication_started` and
`execution_event` where applicable. Restore also emits `operation_record`,
`verification_record`, `coverage_record`, `diagnostic_record`.

### Operation-local diagnostic evidence

V1 sequences can have gaps. Within one operation a record owns its diagnostics
by `record_id`. Secure Import reserves `o:secure:0`, `c:secure:0` and `v:secure:0`
for its package receipt. Bootstrap uses independent numeric offsets by record
kind. A repeated live row in final details has the same owner. Ambiguous owners
cannot establish attribution. The run-wide owner is `run`. A module or
`bootstrap_failed` summary can coexist with several primary failures in one
domain. Equal wording alone cannot establish that two failures are the same.

Optional evidence is scoped to the row or event that supplies it. Missing
evidence stays unknown, including in older recordings.

| Scope | Meaning |
|---|---|
| Cause | Domain, phase, action, predicate, reason/code, severity and `failure_class` where known. PKG preparation conditions, external lifecycle causes and execution outcomes remain separate. Challenge progress exposes kind and attempt only. |
| Freshness | `freshness_check`, `delta_class`, `evidence_status` and the affected domain when established. Only a verified transition can be `operation_induced`. A changed input alone identifies no writer. |
| Consequence | `effect_scope` and `effect_status` distinguish Bundle, configuration, Secure Import, directory, backup, target, restart and external work. VS Code Settings can retain `directory_created`, `backup_published`, `target_published` and `postcheck_failed` independently. Configuration publication proves no individual destination changed. |
| Recovery | `recovery_reason`, reconciliation and observed eligibility describe that inspection only. Retain the fence and obtain fresh authoritative inspection before proceeding. No diagnostic authorizes retry, proves worker collection or grants consent. |

After a Settings publication, a failed reread retains that step's receipt
and marks the failed postcheck. Backup publication alone leaves target
replacement unconfirmed. Application execution reports a successful
`set_preference` after the checked write and a successful `create_directory`
after checking the new Workspace folder. A `restart_process` receipt proves
the command returned successfully. The relaunched application's health
requires independent evidence. Matching state produces no new write
receipt. A subsequent category check can still fail.

Application `result`/`failed`/`cancelled` payloads may include
`observation_diagnostics`. A row identifies a bounded tool and probe class,
optional evidenced domain, failure reason, observation phase, duration and
quiescence for that probe. An optional native exit or signal is independent of
supervisor outcomes, deadlines, output limits and the Protocol terminal event.
Unknown tools fall back to `other`. Arguments, paths, environment, exception
text and process output are excluded.

Private scratch bounds the projection to 64 rows and 32 KiB. Valid rows survive
damage to another row. Compare clears inherited observation settings and
passes only its current dispatch's scratch path to the comparison child.
Missing or damaged diagnostics leave the Check verdict and exit unchanged.
`observation_status` can indicate `partial`, `invalid`,
`truncated` or `unavailable`. Damage and truncation can coexist. A detected
technical-log failure may add `technical_log_unavailable`. These signals are
best effort. Their absence cannot establish complete logging, successful
observation or conformity.

### Completion and publication

A handled operation has exactly one terminal event. Capture/Restore cancellation
uses `failed` with `cancelled` or `secure_cancelled`; Compare uses `cancelled`.
Process exits are `0` for completion, `2` for failure, `130` for handled cancellation.
CLI's `0/1/2` lifecycle is a separate contract.

Restore distinguishes `publication_started`, `publication_occurred`,
`target_mutation_may_have_started`, `execution_status`, `bootstrap_status` and
`secure_restore_status`. Restore reports exact Bootstrap warning and error
counts only from a validated summary. Partial records and reasons remain
available on failure. Failure after publication
or mutation does not imply rollback. Capture cancellation after Bundle publication
retains `publication_occurred=true`. Successful Bundle link or replacement and
the Restore pair's complete marker establish publication. A later cleanup error
returns `failed` with `publication_cleanup_failed` and `publication_occurred=true`.
Restore stops before Secure Import or Bootstrap in that case. Capture waits
for private staging cleanup before emitting success. If cleanup fails after
commit, it reports the Bundle effect and cleanup failure in a single terminal
event. A pending cancellation retains its cancellation outcome.

Core owns child process groups, closes interactive stdin, isolates tool output
from JSONL and terminates owned processes on forced cancellation. Graceful Stop
uses the safe checkpoints below. Private staging is
cleaned on handled exit; SIGKILL/power loss cannot guarantee cleanup. There is no
daemon, XPC service, persistent session/resume database or Bootstrap transaction.

### Restore Graceful Stop checkpoints

The existing private control pipe and locked state now cover the whole Execute
operation, starting before preparation. A delivered `S` is latched independently
of the current module and emits the existing `graceful_stop_accepted` event.
Preparation completes to its next checkpoint; atomic publication finishes before
Stop is applied. No Bootstrap starts after an observed pre-Bootstrap stop.
The same controller/state is shared with OwnedBootstrap; there is no second reader.

Bootstrap checks Stop before/after modules, between Workspace folder/repository
items, VS Code/App Store items and macOS settings categories, and before/after
Global Verification. A clone, individual install with required local post-checks,
settings-category application, Git configuration, SSH/Shell application and secure
import remain indivisible. A Verification already in progress may finish; Stop does
not start a new full-scope Verification. Homebrew admission still orders Stop and
native launch under the same `flock`; Graceful Stop never signals an active installer.
Errors retain precedence and partial records/publication/mutation facts are preserved.

An active installer may continue until the aggregate execution deadline after
accepted Stop: the ordinary no-progress termination remains suppressed while stopping. Force Stop is separate
and may leave unknown consequences. This is not rollback, Resume, Stage 3C durable
ordinary-Cask reconciliation, or qualification of arbitrary privileged descendants.
Automated fixtures establish checkpoint behavior, not real-Mac installer safety.

### Independent macOS settings

Application Restore validates all selected macOS configuration inputs, including
the Screenshots destination safety checks, before applying the first category.
It uses `run_module` over the existing `apply_macos_components` dispatcher:
Finder, Dock, Windows, Keyboard, Trackpad and Screenshots each retain their own
Check → Apply → Verify sequence. A category observation error skips its Apply;
an Apply or local Verify failure retains partial changes. Independently checked
categories continue, while the aggregate remains failed with existing counters
and category failure records. Normal Global Verification still follows safe
partial failures; it does not erase the execution failure.

Invalid selected inputs block the entire group. Existing Stop checkpoints and the
external-tool unknown-consequences marker block subsequent categories. Ordinary
CLI retains its aggregate `run_configuration` Check gate. Disposable fixtures
(`bash scripts/test-macos-bootstrap.sh --d4-only`) cover these boundaries; they do
not qualify real macOS 27 visual effects or remaining native Restore gates.

### External process waiting and Git clone (R5)

Application process bounds and the shared durable-admission fence are implemented;
the [D1–D4/R5 repair queue is accepted](../../ROADMAP.md#homebrew-and-restore-resilience)
within its documented implementation and automated integration boundaries.
This is not native lifecycle qualification. Existing ProcessTree birth identities,
private sessions, private directory checks and atomic/fsynced journal publication
remain authoritative. No second execution engine or Protocol V2 is introduced.

| Operation / caller | Mode and budget | Progress evidence | Quiescence / re-entry |
|---|---|---|---|
| `repository_clone` → `clone_execution.py` | Restore Execute only; 7,200 s per clone | Local Git `Receiving objects`, `Resolving deltas`, `Updating files` increasing numeric counters/received bytes: 600 s without advancement while a reported phase is incomplete | Bounded owned TERM/KILL/reap and pipe EOF; known partial destination retained and fenced; unknown blocks every fresh Execute |
| VS Code extension install / Execute inventory | Existing Restore lifecycle; 3,600 / 120 s | Deadline only | R5A durable uncertainty and continuation rules retained; open output writer cannot be success |
| VS Code Discovery, Preview/readiness, Comparison, secure verify-only; assisted App Store `mas list` | Read-only inventory: 120 s | Deadline only | Complete bounded output required; no persistent observer journal/lock |
| Git repository/configuration reads, developer-tool readiness, macOS scalar reads | Application read-only calls: 30 s | Deadline only | Failed read remains observation failure, never absence/match |
| Capture macOS settings serialization | 30 s for all sequential reads in one category | Deadline only | Existing Bash serializer inside one owned observer; atomic publication waits for quiescence, EOF and validation |
| Homebrew shell inventories/metadata; Python provider reads | Application reads: 120 s inventories, 30 s provider/local reads | Deadline only; existing Homebrew installation progress policy unchanged | Read-only route, no installer lifecycle adoption |
| Preview, staged Capture/Discovery, Comparison, final Verification | 900 s aggregate phase budget; readiness 180 s | Deadline only | Failed/incomplete result; final Verification retains operation context until collection |
| Owned application Bootstrap | 86,400 s last-resort aggregate budget | Deadline only, including otherwise unqualified local subprocesses | Interrupted mutation is unknown; no independent continuation or automatic retry |
| Watchdog `ps` / `lsof`, report drain, final child reap | 2 s per kernel observer; 32 chunks per drain; 1 s final reap | No inferred progress | Failed observation cannot certify quiescence |

Budgets are production policy constants; tests inject short budgets without changing
production defaults. Completed Git phases revert to deadline-only waiting until a
new numeric phase starts. Increasing received-byte totals also count, even inside
one large object. Remote messages, stdout volume, a live PID and generic
CPU activity never reset the clone no-progress timer. Authentication, DNS, initial
negotiation and unreported local work remain deadline-only. The overall no-progress
qualification checkpoint therefore remains open.

Clone admission requires application Restore flags and a private execution-state
directory. Missing/invalid state does not select native Git. Before launch, the
GitClone lifecycle lock and `active.json` under
`~/Library/Application Support/Macseed/GitClone/` and the existing operation-local
`external-tool-active.json` are durably published. Publication failure denies launch;
active state survives supervisor death. Only its owner publishes confirmed completion.

The clone passes the selected branch directly to Git and retains the original remote.
It disables prompts, credential helpers, hooks, templates, automatic maintenance,
recursive submodules and local hardlink cloning for that command. The child isolates global/system Git configuration. Admission recognizes stock Git LFS
declarations and the qualified global identity-only includeIf graph. Other filters,
includes, URL rewriting, global remote/upload-pack customization and Git routing
overrides are declined before mutation. Explicit HTTP configuration on an HTTPS
route also blocks isolation. Supported transports are local
paths/file, HTTPS and SSH. SSH uses a private, bounded snapshot of the local
`~/.ssh/config` when present, preserving native `Host` matching, hostname/user/port,
identity/certificate files and ordinary connection settings. Bounded live Include
graphs can supply an inert per-host snapshot. Match/exec, providers, agent routing
and delegated transports are declined before launch.
Missing config uses `-F /dev/null`. Strict known-host verification, no host-key
updates, no multiplexing, proxies, forwarding, local commands or agent additions
remain mandatory command overrides. No global Git/SSH
configuration, known_hosts, keys, shared master or agent is changed or terminated.
See [Git clone](https://git-scm.com/docs/git-clone) and
[OpenSSH configuration](https://man.openbsd.org/ssh_config) for command semantics.

A confirmed terminated controlled clone may leave a known partial destination.
It is never deleted or repaired. A durable path-digest fence prevents treating even
an apparently valid `.git` as ready on Preview, Verification or another Execute.
The failure record stays a failure. Later repositories may run only at disjoint
resolved destinations without linked/shared Git metadata; earlier successful Changed
state and ordinary Global Verification are retained. This does not extend D3 checkout-refusal evidence to partial clones.
Stop still acts at item checkpoints; Force Cancel terminates owned work.
Unconfirmed process observation/termination or state publication leaves unknown
consequences and blocks later modules and fresh Execute, even with Git unselected.
There is no journal-clear, rollback, cleanup or automatic retry command.
The global external-process fence is checked before recomputing Execute preparation:
an existing unknown lifecycle retains `privileged_lifecycle_unknown` even when
the interrupted work also changed Preview. Publication checks remain fresh.

Clone failures carry bounded typed authentication, host-key, branch/source,
configuration, observation or lifecycle reasons. When available, the native exit
is retained separately as `native_exit_code` in the operation record and existing
Desktop Log. Raw stderr, SSH configuration, identities and remote URLs are not
exported. The result row shows one short explanation, retaining independent
Verification findings without replacing the operation failure.

Homebrew application reads set `HOMEBREW_NO_ANALYTICS=1` and
`HOMEBREW_NO_AUTO_UPDATE=1` per process. This prevents detached analytics workers
without changing global Homebrew preferences or accepting live workers as success.

Read-only calls use bounded nonblocking output collection and confirm owned-tree
termination plus pipe EOF. A reaped root, EOF and a final empty owned-tree scan
complete a read without redundant stop scans; failures still require bounded
termination and EOF confirmation. Timeouts/errors do not publish an empty inventory.
These calls create no durable mutation state and never clear safety journals. Within an
existing Execute, unconfirmed termination marks the operation unsafe; its parent
retains the write-ahead `ExternalProcesses/active.json` fence using the same journal
primitives. A last-resort Bootstrap deadline also retains this fence. Readiness only
reads it. Read-only failure alone does not imply installer uncertainty. Python shell
entrypoints use `-B`, including Capture helpers, to prevent startup/import bytecode
writes into the observed HOME.

Capture groups each macOS category's short `defaults read-type/read` calls inside
one supervised serializer, avoiding repeated Python startup and nested process-table
scans. The private child admits only these read commands; ordinary CLI and other
application reads retain their existing routes. Warning/error classification and
the existing candidate-file validation/publication remain production-owned.

Restore Execute first takes the [shared CLI and application directory locks](../toolkit/CONFIGURATION.md#paths-and-publication).
Bootstrap inherits the locked descriptors and verifies their identities.
Comparison against local generated inputs holds shared locks while reading.
A busy reference reports `reference_unavailable`. Bundle comparison uses private staging.
The selected [VS Code Settings observation](../toolkit/CONFIGURATION.md#vs-code-settings-lifecycle)
contributes to the prepared ID and remains private through Apply.
An unfinished settings publication keeps the operation-wide
`preview_observation_failed` gate and reports `vscode_settings_recovery_pending`
on the blocked plan row. A collected pre-exchange failure can support
[explicit VS Code Settings recovery](../toolkit/CONFIGURATION.md#recovery-before-vs-code-settings-exchange).
The archived observation changes the private preparation fingerprint.
Apply failures carry a bounded reason on the
`vscode-settings` / `replace_with_backup` operation record. Typed Shell failures
also retain their qualified phase and reason. Desktop logs and diagnostic
reports accept only reviewed codes. File contents, xattr bytes and exception text
stay private. A failed operation can coexist with independently verified items.

Restore Execute takes the exclusive private `ExternalProcesses/lifecycle.lock`
and durably writes the new owner's `active.json` before Bundle publication or
Secure Import. It holds that admission through Bootstrap collection. An intervening
completed owner invalidates the current recomputation before publication. Ordinary
no-op operations keep stable public plan IDs. Bootstrap rechecks the same lock
and record before launching. It passes the matching descriptor and owner token
to its supervised children. A hard crash during the handoff keeps the active
record blocking. Bundle publication and Secure Migration keep their independent
integrity, consent and recovery checks.

Collection may finalize only the same owner's active record, after normal root
exit, observed tree quiescence and no uncertainty marker. A mutation must also
have reached traversal completion or an accepted Graceful Stop checkpoint.
Confirmed ordinary failure is not success, but does not leave a false global
block. Hard cancellation, abnormal exit and unconfirmed completion retain blocking
active/unknown state, even when owned processes were stopped. A valid quiescent
record permits later admission; existing unknown or foreign records are never
automatically cleared. Force Cancel with retained uncertainty returns
`privileged_lifecycle_unknown`, exit `2`, with `unknown_consequences=true` and the
existing mutation/publication facts. Observed child termination alone cannot turn
it into `cancelled` / `130`. An accepted Graceful Stop finishes the current
indivisible work and reaches a confirmed safe boundary; without uncertainty its
handled result remains `cancelled` / `130`.

Preview/Prepare, Comparison and secure verify-only create
no such journal or lock. Disposable fault injection covers admission write failure,
parent exit after mutation before collection, blocked retry, owner protection and
normal completion and fresh re-entry. A secure import failure after possible
target mutation retains operation uncertainty even if the importer preserved
or removed its own output. Further execution requires authoritative evidence.
The Stage 3C.2 route below handles qualified collection receipts.

Limitations: ProcessTree covers observed descendants and private-session members,
not a child that escapes before observation, arbitrary external services or concurrent
unowned changes. Unsupported clone delegation is declined rather than qualified.
The 24-hour aggregate bound is not per-command lifecycle qualification for existing
checkout, preferences or other local mutations. Blocking filesystem/kernel calls,
including an uninterruptible fsync, are outside a Python subprocess deadline.
Real network/large-repository budgets, SSH transport, native Stop timing and detached
workers remain qualification work. The ordinary-Cask resource contract follows.
Focused CI entry:
`scripts/test-external-process-reliability.py`; all mutations use disposable fixtures.

### Stage 3C reconciliation boundary

Stage 3C.1 covers the resource fence of an ordinary, unprivileged Cask install or
reinstall. Under the existing private Homebrew lock, Core creates an exclusive
0700 workspace for `HOMEBREW_TEMP`. Its v2 journal binds the owner, operation,
Cask token, accepted qualification, workspace device/inode and a pre-launch
digest of disk identifiers, mount points, volume identities and image attachments.
Core also fingerprints the admitted prefix's Caskroom slot for this token. It
opens directory components without following links and records a digest of up to
256 immediate entry identities and metadata. It never reads their contents. Homebrew remains responsible
for mounting and unmounting images. Core only observes `diskutil list -plist`
and `hdiutil info -plist`. Image paths, mount names, device lists, process
arguments and user files are excluded from diagnostics.

The owning supervisor journals launch intent before spawning Homebrew. After
collecting the child and confirming its observed process tree is quiescent, it
can publish a terminal receipt bound to that exact record. A read-only
`homebrew_lifecycle.py --inspect-cask-resources` returns a state and a bounded
reason. For a v2 predecessor, Prepare exposes these same two fields in
`readiness.cask_resource_reconciliation` and binds the private predecessor digest
to the prepared plan. Execute recomputes it and checks again before publication.
Fresh Homebrew execution takes the existing exclusive
lock and repeats the assessment before replacing a reconciled predecessor.

| Observation | Resource decision |
| --- | --- |
| Lock held | Active. Another operation cannot adopt it. |
| Prepared, launch never started, original empty workspace and disk inventory | Incomplete, safe for fresh preparation. |
| Bound terminal receipt, unchanged terminal Caskroom slot, original empty workspace, baseline disk inventory | Completed on native success. A confirmed failure permits fresh qualification only if the slot also matches its pre-launch state. |
| Partial Caskroom changes after failure or a registration change since collection | Incomplete or foreign. Keep the fence and preserve target files. |
| Image mounted under the owned workspace, or retained workspace contents | Incomplete and blocked. Preserve the contents and attachment. |
| Replaced workspace, lock owner or mismatched terminal receipt | Foreign or inconsistent evidence blocks admission. |
| Missing process receipt after launch, missing active record with unarchived resource evidence, unreadable evidence, unattributed disk change or historical uncertainty | Unknown and blocked. |

Fresh admission preserves an interrupted predecessor's exact record and receipts.
A live owner can retire its own marker and empty workspace at normal collection.
During a watchdog stop, the outer supervisor first signals its exact Cask bridge
and allows bounded time for the inner supervisor to collect the native process
tree. The outer supervisor still checks its own tree and escalates if necessary.
Resource completion is separate from application installation, payload Verification
and whole-operation completion. Cask evidence cannot release the independent
operation-wide, privileged installer, Formula, VS Code or Git fence. Historical
confirmed lifecycle outcomes retain their existing meaning. Historical uncertainty
without resource evidence stays blocked. The resource gate grants no authority
to delete user files, detach an image, clear another journal or roll back an install.
A crash before v2 admission, during normal retirement, or before the terminal
receipt can leave insufficient evidence; fresh mutation then remains blocked.

#### Stage 3C.2 operation recovery and disposition

After collecting Bootstrap and accounting for its observed descendants, the
owning supervisor can publish a v2 collection receipt. It binds the operation
owner to the target HOME, journal directory and lock identities. A clean domain
traversal and complete reporting can leave this receipt if finalization is
interrupted. If a single ordinary Cask is outstanding, the supervisor also
requires the original private item directory, its own marker, the traversal
boundary preceding Verification and the matching Cask resource journal. It
records that journal's digest. A lost Stop channel, uncertain outer process tree, or contradictory evidence keeps
the independent fence. The operation's original outcome remains unchanged.

Use **Refresh Preview** to inspect and **Rebuild** to authorize a fresh attempt.
Core adds optional `readiness.operation_recovery` with `reason` and `eligible`.
A bounded `recovery_reason` explains blocked conditions in Needs Attention and
View Log. For support, `external_state.py --inspect-recovery` reads the same
operation evidence. Inspection and Check only read the durable evidence. An
eligible receipt contributes a private digest to the plan, even when selected
automatic payloads already match. Assisted App Store selection alone remains
read-only. A collected predecessor stays in place, eligibility is false and
Execute rejects `no_executable_work` before publication. With automatic work
selected, Execute rechecks the digest, all independent domain
gates, selection and consent, then reserves the predecessor under its exclusive
lock before publication. Cancelling before admission leaves the receipt intact.
The admission step archives the predecessor and establishes the successor
before publication. Bootstrap rechecks the successor. A conflicting archive
blocks both inspection eligibility and execution.

When a Cask receipt is linked, both process collection and current resource
reconciliation must pass. Under the Homebrew lock, Core preserves the journal
and launch/terminal evidence. It may retire the confirmed empty workspace when
its flags, extended attributes and ACL contain no additional metadata. A normal
Cask owner can release its original empty workspace with the same OS provenance
it observed at creation. Unknown or changed metadata stays in place. A native privileged exit of 132 requires an independently recorded
pre-launch Stop to qualify as cancellation. Native success requires collection
and unchanged owner evidence. A subsequent verified operation may release
only the exact temporary receipt it created. Historical copies, replacements
and copies with changed metadata remain available for review. An interrupted
handoff can require manual review.
A missing collection receipt, active lock, foreign target, unqualified
installer, partial clone or pending VS Code operation continues to block fresh
mutation. Global Verification and independent Check report conformity separately.

The [Shell publication contract](../toolkit/CONFIGURATION.md#source-aware-aliases-capability-2)
describes target and predecessor evidence. Only a normally collected, successful
Rebuild with complete reporting and verified selected requirements may dispose
of its own empty creation workspaces. Original user files and historical or
uncertain backups stay in place. Recovery evidence lives outside Operation Logs.
The locks serialize participating operations. These checks cover changes
observed through final revalidation. They do not provide isolation from another
program running as the same user that rewrites private state between filesystem
calls.
Real installer and detached-service quiescence, interrupted mounted DMGs,
power loss and packaged recovery remain Final Qualification gates.

### Bounded VS Code CLI execution

Inside application Restore Execute, the extension module and final Verification
use supervised `--list-extensions` and `--install-extension` calls over Core's
existing `ProcessTree`. Absolute policy budgets are
120 seconds for inventory and 3,600 seconds for one extension installation,
including its CLI-managed dependencies. They bound waiting; they do not detect
absent progress. No terminal output, CPU sample or Homebrew `ProgressProbe` resets
these budgets. Downloads can run for the entire installation budget. Exceeding it
is `vscode_install_deadline` (inventory: `vscode_inventory_deadline`), never a
claim that a slow operation made no progress. Real budget qualification remains open.

The shared `vscode_cli()` retains its native shell invocation. Ordinary CLI keeps
its native contract. Application Preview, Prepare/readiness, Capture/Discovery,
Comparison and secure verify-only inventory use the bounded read-only observer
above, without permanent VS Code lifecycle state. Installation lifecycle
supervision remains explicit to Restore and its final extension Verification.

The supervised route requires application mode, active Bundle Restore,
`MODE=--bootstrap`, and no Preview/secure verify-only scope. Its dedicated Bash
consumer supplies `MACSEED_VSCODE_SUPERVISED_RESTORE=true` to Python. Both inventory
and installation then require a valid operation-state directory before any durable
state is created; missing state denies launch without a native fallback.
The owned Bootstrap keeps that operation-state directory alive through final
Verification and removes it only after the child exits and lifecycle facts are
collected. Readiness observations within Execute still use the read-only route.
Installation diagnostics follow the selected route: native installs retain the
bounded output classifier plus captured native/reader exit statuses; supervised
installs consume the supervisor's typed result and additionally require quiescence.
Native execution never claims ProcessTree quiescence it did not observe.

The supervisor starts a private session, drains output without forwarding it,
and reuses birth-identity/session tracking and bounded TERM → KILL termination.
It also bounds the root wait after termination. Failed process observation or
unconfirmed termination cannot become Success, including after native exit zero.
Only validated extension IDs leave inventory; installation output reaches only
the existing bounded, closed `network_reset` classifier. URLs, credentials,
profile paths and arbitrary arguments/output never enter reports or logs.

Before either supervised CLI call, the existing private-directory/atomic-journal primitives
publish and fsync VS Code safety state under
`~/Library/Application Support/Macseed/VSCode/active.json`, holding its lifecycle
lock and publish the existing operation-local `external-tool-active.json` marker.
The global `--pending` check only reads existing state, including in Prepare and
live readiness; it creates no journal, lock or directory and never clears one.
Failure to establish durable state denies launch. Confirmed ordinary completion
publishes a quiescent success/failure record and removes only its own operation
marker. Interrupted, timed-out or unobservable calls retain blocking active or
unknown state, including if the supervisor dies or a diagnostic update fails.

An interrupted installation stays unknown even when the observed tree stops;
unchanged inventory cannot rule out detached/delegated background work. Later
modules are blocked by the operation marker, and the global readiness gate denies
fresh Restore before publication even with Applications unselected. Existing V1
`unknown_consequences` / `privileged_lifecycle_unknown` carry this fail-closed
result; the legacy code name does not imply that VS Code ran privileged.
Verification and another Preview cannot clear the journal. No automatic retry,
rollback or journal reconciliation is introduced.
Prepare also checks the persistent domain fence when Applications are disabled.
The live Execute gate rechecks it before publication.

Independent continuation remains limited to a normally exited `network_reset`
failure, confirmed observed quiescence, successful diagnostics and a fresh
unchanged inventory with the requested ID still absent. Native signals, deadline,
observation/quiescence failure and unknown errors do not authorize another install.
Surviving observed workers after root exit are terminated, but retain unknown
consequences (`vscode_process_interrupted`); a killed worker is not a normal
quiescent completion.
The disposable orphan-worker fixture covers root exit zero with a live owned
worker, confirmed and unconfirmed termination, retained unknown journals and
blocked fresh Execute before publication, including without Applications selected.
Graceful Stop still waits for the existing item checkpoints; it does not signal
active VS Code work. Hard Cancel preserves uncertainty instead of reporting safe
cancellation from command termination alone.

The [macOS launcher](https://github.com/microsoft/vscode/blob/main/resources/darwin/bin/code.sh)
can redirect through remote IPC. An inherited `VSCODE_IPC_HOOK_CLI` or resolved
`remote-cli` path is declined before launch; no remote target is silently changed.
ProcessTree still cannot prove absence of children detached before observation,
external services or concurrent unowned VS Code activity. Read-only observers are
bounded separately above; real termination/re-entry and Extension Pack dependency
closure remain separate qualification work. Disposable coverage:
`python3 scripts/test-vscode-extensions.py --r5a-only`. The focused
`--routing-only` selector also checks native/typed diagnostic separation,
operation-state admission and lifetime, and full HOME snapshots for
Prepare/readiness, Comparison and secure failure verify-only. The latter uses a
separate secure Bundle and the real verification dispatch. Snapshots include
caches, bytecode and lifecycle state without exclusions; only mock interpreters
receive a mock-local bytecode setting. Production reporting disables bytecode
before imports and at its Bash entry point.

### Independent Homebrew items

Application Restore watches each formula/cask metadata/install subprocess for
**180 seconds without observable progress**, rather than limiting total runtime.
Owned writable regular-file growth, advancing artifact read offsets (excluding
logs, locks and terminal output), and compiler/linker CPU time reset the timer. Curl/Ruby CPU activity,
process liveness and diagnostic output do not count. Progress observations remain
private; they are not percentages, network speed or proof of installation.

Accepted item-local `cask_target_conflict`, `cask_rosetta_required` and
`cask_execution_requirements_unsupported` casks remain visible in Prepare and final
results without becoming executable actions. Global prerequisites remain blocking.
Core carries
their identities in private per-operation state; the production consumer records
`skipped` / `cask_execution_requirements_unsupported` without invoking their
installer, even if metadata later becomes eligible. It also repeats the existing
artifact safety gate for planned casks. Supported independent items and domains
continue, retaining production ordering, cancellation and watchdog behavior.
Cask dependencies are recursively qualified before planning native installation;
accepted skips also seed the Homebrew dependency gate. Broken registered dependencies
are not silently treated as repairable by a parent install. Selection and prepared-plan binding remain intact.

Native Homebrew exit numbers alone cannot indicate a timeout, user Stop,
authorization decision or observation failure. The bridge requires the matching
supervisor decision. A collected `brew info` failure prevents installation.
Its exit code cannot declare unknown lifecycle consequences. Other nonzero
native exits remain failures, subject to the same independent collection and
resource checks.

A stalled item records `failure` / `item_stalled_timeout`. Core terminates its
owned process tree, including descendants in Homebrew-created process groups,
within a private session using TERM followed by KILL. Other selected independent
Homebrew items continue.
Homebrew JSON dependency metadata gates later items against an operation-local
failed/unverified-item ledger, cleared only by local Verify; failed dependencies record `skipped` / `dependency_failed`.
Unknown dependency metadata blocks that item with `dependency_observation_failed`.
Existing prerequisite gates and execution order remain authoritative. This
watchdog does not cover unowned VS Code app processes, MAS or other domains.

Secure-only Bootstrap uses the same traversal evidence, Stop checkpoints and
900-second final Verification deadline as mixed execution. A deadline cannot
undo import or establish quiescence. Missing collection evidence retains the
recovery fence.

Normal final Verification still runs after item failures. Core retains failure
exit `2` and `bootstrap_failed`; additive `independent_work_completed=true` means
Bootstrap reached the end of independent-work traversal, not successful conformity.
Clients may present partial success only with that evidence, complete final
Verification/details, matching prepared-plan identity and successful operation
records with matching verified observations. Failure, cancellation and interruption never authorize rollback or resume.
The temporary failed-item ledger is private and removed on handled completion.

## Opt-in Restore performance trace

For a diagnostic run only, start Desktop from a shell with an explicitly private
output directory (use a fresh directory for each operation):

```bash
trace_dir="$(mktemp -d /private/tmp/macseed-performance.XXXXXXXX)"
MACSEED_PERFORMANCE_TRACE=1 MACSEED_PERFORMANCE_TRACE_DIR="$trace_dir" \
  /path/to/Macseed.app/Contents/MacOS/Macseed
# After the operation: read "$trace_dir/totals.json".
```

The executable must be launched directly; an already-running Desktop process does
not inherit newly set shell variables. No workflow runs merely by enabling trace.
Desktop forwards only `MACSEED_PERFORMANCE_TRACE=1` and a nonempty
`MACSEED_PERFORMANCE_TRACE_DIR` from its parent environment; it neither creates
the directory nor inherits arbitrary diagnostic variables. Core retains ownership,
permission and symlink checks. Quit the diagnostic instance and launch normally
to disable it. Unset/`0` starts no clock helpers and writes no trace. The same
explicit opt-in also measures Capture Prepare and Environment Status reads.

`totals.json` is a private `0600` aggregate in a user-owned `0700` directory. It
contains fixed metric names and `count`, `seconds`, `max_seconds` only; no item
identifiers, argv, paths, URLs, Bundle data or secrets. Concurrent writers merge
under a file lock. Scopes distinguish `preview`, `requirements`, `publication`,
`bootstrap`, `verification` and the outer `core` process. Timings include Bundle
validation/unpack and fingerprints, readiness passes, startup validation, Bootstrap
launch-to-first-lifecycle delivery and the shell interval before the Launcher module, Cask metadata/prefix/inventory commands and external observer
commands. The explicit PKG inspector retains a download timer, but state
classification no longer invokes that download. Timings also include unsupported
classification and Verification domains, plus `observation.read` and
`observer.process_table` call counts and durations. Formula/VS Code inventory and
module spans, `readiness.lifecycle`, and `reporting.record` separate native reads,
journal checks and ordered operation-record serialization.

Python uses `time.monotonic()`. Bash uses one persistent opt-in clock helper per
Bootstrap process, with acknowledged begin/end messages; no Python is launched
per measurement. Nested timings are inclusive and must not be summed as disjoint
phases. `cask.unsupported` measures classification that returned unsupported,
not installation. Metrics aggregate across items: a maximum does not identify a
specific Cask. Instrumentation adds diagnostic IPC/I/O overhead; it is for locating
expensive work, not comparing small timing differences. The helper flushes on idle
and an acknowledged finish request. An opt-in Bash EXIT hook waits for its own
clock helper and forcibly reaps a stuck helper after a bounded wait, preserving
the command's exit status. An existing EXIT hook is left intact and prevents
starting the clock. Forced termination can omit unfinished/unflushed spans.
The final shell `wait` reaps that same nonprivileged Python child after normal
exit or SIGKILL; the helper neither changes identity nor launches delegated work.
This bounds ordinary user-space stalls, including interpreter finalization, but
is not a hard wall-clock guarantee against an unresponsive kernel or storage stack.
Invalid/unwritable output or unavailable helper
disables diagnostics without changing operation outcomes. No trace enters Protocol
V1, operation JSONL or Diagnostic Report. This trace is not restoration evidence.

### Workspace and Git observation efficiency

Workspace reduces duplicate work inside fresh observations and confirmed process
completion, without sharing repository observations across mutation boundaries:

- One `ls-files --stage -v -z` read supplies index modes/stages and visibility
  flags. Gitlinks, assume-unchanged, skip-worktree and abnormal index states remain
  unsupported; native failures still fail observation.
- One `rev-parse --show-object-format --verify HEAD^{commit}` read supplies HEAD
  and object format. Exactly two complete fields are required, and the existing
  worktree/HEAD and expected-format comparisons remain.
- Successful literal branch-name syntax checks are shared only within one
  `Inspector.plan()` pass. Failures are not retained, and both independent passes
  in every `inspect()` validate names afresh.
- Clone cleanup omits a repeated stop scan only after confirmed empty-tree
  cleanup. Uncertain cleanup is retried without clearing the earlier failure;
  root reaping and pipe EOF remain required before verification.
- On first root exit, `observation.read()` attempts one additional bounded,
  nonblocking stdout read. Already available EOF can share the existing fresh
  completion scan. Additional data retains the output limit; EAGAIN preserves
  the exit scan and subsequent EOF verification.

Pre-launch admission, initial process observation, PID/birth identity and descendant
tracking, Stop, deadlines, unknown-consequences fences, input fingerprints, final
pre-mutation inspection, post-operation checks and Global Verification remain.
Prepared private observation fingerprints can change with the command sequence;
old evidence requires fresh preparation, not compatibility reuse.

Local qualification on 2026-11-02 used disposable repositories and isolated HOME.
Each row below has its own baseline; these measurements are **not additive**:

| Change and fixture | Calls before → after | Wall time before → after |
| --- | --- | --- |
| Combined index read; four existing checkouts and folder Execute + Verification | Supervised Git reads: 472 → 440 | 75.960 → 70.110 s |
| Combined HEAD/format read; same fixture shape | Supervised Git reads: 440 → 408 | 68.025 → 65.139 s |
| Branch syntax reuse; local clone/folder Execute + Verification | Supervised Git commands: 738 → 722 | 114.832 → 117.406 s |
| Available-EOF completion; 20 identical short local Git reads per version | Process-table calls: 80 → 60 | 3.561 → 2.723 s |

The first two timings are means of two runs per version; the branch row is one
pair, and the EOF row alternates batches of five reads. Branch syntax reuse and
confirmed clone-cleanup scan removal did not establish an overall topology
wall-time improvement. Targeted fixtures retained matching results and preservation
evidence and covered observation failure, delayed EOF, limits and cancellation.
No combined five-change full Restore or new real-Mac Restore was measured; these
results do not establish a full-Restore speedup or new native lifecycle qualification.
Fresh whole-scope Git observations remain a significant cost.

## Verification and Environment Status

Each structured Restore Preview, read-only readiness invocation and Global
Verification domain pass obtains fresh formula, App Store and VS Code inventories.
Cask passes reuse their common prefix/registration inventory and batch public
metadata for 2–128 selected tokens. A batch must contain exactly one row for every
selected token and no other tokens. Failed, malformed or incomplete batches provide
no evidence; the pass falls back to independent per-item reads with their existing
error classification. Single-item and larger scopes use the per-item path.
Receipt, payload, ownership and installation requirements are still checked per
item. Snapshots stay shell-local to that read-only pass; Cask Apply requalification
and post-Apply checks retain fresh per-item observations. Capture and ordinary CLI
Preview retain their existing observation path.

During application Restore, each formula or supervised VS Code module obtains one
fresh, complete, validated inventory for consecutive Already Matches records.
An absent item in a reused snapshot requires a fresh read before installation.
Every installation attempt invalidates the snapshot; successful installation still
requires observed post-Apply verification. Each selected item retains its own
operation record and Stop checkpoint. A later module invocation and final Global
Verification start fresh. Failed or malformed inventories remain observation
errors, never absence or Match.

| Repeated work | Purpose and retained boundary | Reuse within one pass |
|---|---|---|
| Cask public metadata | Current provider facts; separate receipt/payload/ownership checks | One complete batch in each read-only pass |
| Formula/VS Code inventory | Observe installed IDs; fresh pre/post-Apply and final Verification | One validated snapshot for consecutive noops |
| Bundle/plan validation and readiness | Fresh Execute preparation, pre-publication admission and Bootstrap startup | No reuse across those boundaries |
| Lifecycle journals and item records | Block uncertain re-entry; preserve every outcome and event order | No removal or batching; trace measures their cost |

Inventory-based Verification records use the snapshot's observation timestamp.
Application macOS scalar Preview, category Check and Verification batch native
`defaults read-type`/`read` calls inside one owned observer per selected category,
reusing the authoritative comparison and byte validation. The private snapshot is
local to that call; Apply's per-record pre-check and post-check read fresh state.
Batch failure remains an inspection error. Capture already uses category batches;
ordinary CLI reads retain their existing path. No snapshot crosses operations.
Readiness reports validate their private inputs once while retaining live-state
checks per domain and mandatory fresh readiness before publication/execution.

Results project existing Verification, Coverage and Operation records, without
a second observer. `verification` contains status, verdict and counts. Restore
places details in `verification.details`; Compare uses `records`. Detail objects
contain `status`, `verification_records`, `coverage_records`, `operation_records`,
`diagnostics`, `module_outcomes`.

Use `not_run` for a known skip, such as a Stop before Bootstrap. An owned
Verification entry marker or ordinary Verification record establishes entry.
An interrupted worker with that evidence and partial details reports
`incomplete`. With uncertain entry or an untrusted final frame, Restore
reports `unavailable`. A Secure Import package receipt alone cannot establish
entry. Retained detail completeness is independent of the final status.

For Restore, `selected_count` equals the sum of `verified_count`,
`mismatch_count` and `unverified_count`. A successful process exit does not
establish a complete verdict. Native checks the selected verdict against
the reported counts, detail status and individual Verification records.
An independent operation failure can leave selected conformity intact while
preventing overall success. Before verified Recovery disposition, Core checks
the corresponding coverage, domain predicates, diagnostics, publication steps
and importer evidence. A contradictory report cannot release a predecessor.
Compare validates its own verdict and counts against matched Verification
owners, Comparison rows, unresolved coverage and separate inventory evidence.

| Record | Fields / meaning |
|---|---|
| Verification | `record_id`, `domain`, `item_id`, `predicate`, `conformity` (`verified`, `mismatch`, `unverified`), `support`, nullable `observed_at` |
| Coverage | `record_id`, `domain`, `item_id`, `disposition`, `source_status`; resolved/unresolved/excluded/no_requirement remain distinct. Restore omits excluded rows; Compare retains them |
| Operation | `record_id`, `domain`, `item_id`, `action`, `outcome`, nullable `reason`. Clone and VS Code CLI may supply a bounded `native_exit_code` when observed |
| Diagnostic | Record owner with `code`, `severity`, `phase` |

Operation success does not prove conformity. Unsupported is part of unverified;
unresolved is counted separately. Installation does not establish application
health; a stored preference does not prove a visual effect. Observations are
sequential. SSH `identity_pair_matches_package` describes local importer evidence
at observation time, not network authentication, agent or Keychain readiness.

Core reconciles the private Verification summary with complete detail records
before accepting its verdict. Counters are bounded nonnegative integers up to
8,192. Selected equals verified plus mismatch plus unverified. Unsupported
belongs to unverified. Unresolved coverage and diagnostic warnings/errors
are counted separately. Positive results require unique counted predicates,
valid support and observation evidence, matching importer observations and
a consistent verdict. Missing, invalid or incomplete evidence can leave
Verification unavailable while independently established operation outcomes
and valid rows survive. Check, Preview and Bootstrap module totals have their
own units and cannot fill gaps in Verification.

Secure Restore additionally projects the validated importer receipt before the
post-import Stop checkpoint as one `secure-ssh-identities` / `encrypted_identity_set`
requirement: operation `validate_and_import`, resolved/unresolved coverage, and
verification predicate `identity_set_matches_package`. These existing record types
contain no key names or counts. They remain in terminal verification details when
Stop prevents Bootstrap or later work fails, without upgrading whole-run
Verification status. Core counts per-key observations in Global Verification
and excludes the package receipt. Desktop presents the selected package once
and never adds its receipt to the per-key count. Bootstrap can also report
`import` for `secure-selection`. The two operation owners describe the same
import when their outcomes agree. Positive
package verification requires successful/no-op import, resolved coverage and
supported, timestamped verified conformity. Phase completion or exit zero is
insufficient. Application execution also replaces identity names with a generic
label in textual Core Verification logs; CLI labels and structured evidence are
unchanged. This does not change the secret-channel protocol.

Compare returns `read_only=true`, `publication_occurred=false`,
`target_mutation_may_have_started=false`, `comparison`, `comparison_records`,
`verification`, `records`, `extra`. Comparison rows contain `record_id`, `domain`,
`item_id`, `comparison_kind`, nullable `reason`/`phase`, `support`. Kinds are
matching/missing/differing/unverified; mismatch of unknown difference type remains
unverified with `unknown_difference`.

Comparison counts are matching, missing, differing, unverified, unsupported,
unresolved, extra, unknown_difference. Verdicts are `incomplete`,
`differences_detected`, `no_differences_detected`, `no_comparable_requirements`.
`also_incomplete` preserves coverage gaps alongside proven differences. Incomplete
run integrity takes precedence; otherwise differences precede verification gaps,
confirmed matching requirements or proven empty scope.

These are predicate-level counts: a legacy repository can contribute separate
Worktree, Origin and Branch results. Topology Bundles contribute one `topology`
predicate per selected checkout, `folder_relationships` per selected descriptor,
and `directory` per selected folder; no duplicate legacy Git evidence is added.
Desktop aggregates visible rows and category badges by stable item identity,
without replacing these Core totals. Topology checkout identities use the existing
opaque projection of stable checkout IDs; descriptor IDs remain `workspace-<sha256>`.
Comparison preserves the reference Blueprint; unlike Restore Prepare, it does not
apply Cask-first narrowing or return `effective_selection`. A legacy reference
selecting both Telegram Cask and its App Store ID therefore retains both
provider-specific requirements, even when their application identity overlaps.
A matching Cask cannot satisfy the App Store predicate. Extending Comparison to
an effective scope requires an explicit contract decision covering records,
counts, verdict and source-inventory provenance together.

Topology comparison uses direct absence/difference evidence, not planned Restore
actions. Failed dependencies prevent Matching. Unsafe/unobservable state is
Unverified, unsupported predicates remain its counted subset, and confirmed
differences retain `also_incomplete` when other requirements cannot be verified.
Two topology observations must agree. Bundle and private-stage fingerprints are
rechecked before results; changes return `reference_changed`. Staging is removed
without configuration publication, Git mutation or secure decryption/import.

`extra.domains` contains status/count/reason; `extra.items` exposes safe IDs.
Extras are supported only for casks, App Store and VS Code extensions with complete
digest-bound source inventory and valid successful target enumeration. Excluded
Blueprint items in the full source inventory do not become extras. Missing evidence
means unavailable, not zero. Formulae and other domains do not gain extras or removal.

Reference is never substituted. Typed failures include `reference_unavailable`,
`reference_invalid`, `reference_changed`, `comparison_reporting_incomplete`.
Observation errors and optional inputs retain production Coverage/Verification
semantics. Completed comparison can still report differences or unverified state.

Internal records are limited to 4096 bytes and 8192 records per subprocess;
these are not aggregate `result` event limits. Detail status is
complete/partial/truncated/invalid/not_run. Compare rejects incomplete record
transfer; Restore retains available details with their actual status. Order and
IDs derive deterministically from source records; timestamps remain actual observations.

<a id="private-restore-destinations"></a>

## Private Restore destinations

`features.secure_restore_destinations` advertises version `1`, inventory operation
`secure_restore_inventory`, `max_items: 32`, and `selection_version: 2`. Desktop negotiates this capability
before offering Customize; older clients retain their default Restore behavior.
Selection checkboxes require `selection_version: 2`; destination-only clients
continue using mapping v1, and Core without this capability rejects mapping v2.
Bundle v1, `secure.age` v1 and standalone CLI destination/consent contracts are unchanged.

`secure_restore_inventory` validates the Bundle and complete decrypted package
through the production comparison engine, allowing only `bundle_unlock` challenges.
It returns ordinary `result: {"status":"authenticated"}` without identity details.
Only after full validation and a final Bundle recheck does Core publish
`secure-restore-inventory.json` in the private operation directory (`0700`; file
`0600`). Its version-1 object contains `operation_id`, `bundle_id` (Bundle SHA-256)
and `items`: `identity_id`, `name`, `key_type`, `fingerprint`. Each ID binds the
validated name/type/fingerprint and both file hashes. Desktop validates, consumes
and removes the private result with operation cleanup; only the active Customize
sheet receives these metadata. No password is retained.

A customized Prepare/Compare/Execute request carries only `custom_destinations:
true`, including a subset with default destinations. The same private directory holds `secure-restore-destinations.json`, a
bounded 64-KiB, single-link regular `0600` file containing `operation_id` and
`mapping`. Mapping fields are exactly `version: 1`, `bundle_id`, and sorted `items`
with `identity_id` and `directory` (absolute custom directory, or null for default).
The complete authenticated identity set is required, with no duplicates, omissions
or extra rows. Paths and identity IDs are absent from ordinary parameters, argv,
environment, events, logs, diagnostics and persistent preferences.

Mapping v2 keeps the same envelope and full identity set, adding a required boolean
`selected` to every item. V1 has no selection field and means whole package. Unknown
versions, missing/nonboolean flags, duplicate or unknown IDs fail closed; importer
validation binds every ID to the authenticated package before filtering. Only
selected directories receive target safety/freshness inspection. Desktop retains
excluded locations in session memory and sends null for them. Names, IDs and
individual choices never enter ordinary request/event/log fields.
Once Customize authenticates inventory, Desktop sends v2 even for all selected
keys using default locations, keeping that choice bound to the same Bundle.

An all-false mapping is explicit zero work, never a default-package fallback.
Core Prepare/Execute treat it as `include_secure: false`, binding the private
context into preparation while allowing ordinary work. Secure Compare rejects an
empty active subset; no importer or empty successful secure receipt is produced.
Desktop normally sends an ordinary nonsecure request after switching its parent off.

Core binds the mapping and fresh directory identities into the prepared ID, and
requires bound Secure Compare evidence for custom Execute. The internal importer
socket requires a version-2 `restore_context` handshake, returning an explicit
`mapping_version` (1 or 2), followed by indexed `restore_destination`
messages to deliver the mapping, and `restore_identity` acknowledgements to return
validated inventory. Indices only frame private messages; identity IDs bind rows.
These messages never reach the Desktop challenge stream or ordinary JSONL. Frame
and secret limits remain unchanged. Core and its internal importer ship together.

Selected secure Prepare also returns `secure_destination_scope`: `default`,
`custom`, or `mixed`, derived from its validated mapping and actual default SSH
directory. This additive presentation field contains no paths, names or counts;
it does not change prepared-ID calculation or execution checks. Desktop uses it
for destination wording only; absent evidence never implies `~/.ssh`.

Compare and Execute authenticate and structurally validate the entire package,
then inspect only selected identities and destinations with the same importer.
Execute cryptographically validates only selected private/public pairs; excluded
protected keys never request a passphrase. All selected targets must pass before
import, and importer/Verification evidence counts only that subset.
Filesystem replacement, selection/mapping/source change
or changed target bytes invalidate evidence. Only legacy default `~/.ssh` creation
is allowed. [Secure Migration](../toolkit/SSH-IDENTITY-MIGRATION.md#optional-desktop-restore-directories)
owns directory safety, no-clobber, cleanup and unresolved `IdentityFile` boundaries.

## SSH identity dependency assessment

Selected SSH profiles retain the Slice 4A read-only dependency projection;
[Configuration](../toolkit/CONFIGURATION.md#read-only-identityfile-dependencies)
owns evidence, bounds and unresolved cases. `restore_prepare` adds
`ssh_identity_dependencies: {"version":1,"findings":[...],"reasons":[...]}` when SSH is selected.
The additive `reasons` list contains only allowlisted aggregate codes; legacy
projections without it remain valid. Only aggregate kinds/reasons cross JSONL; ordered Host/reference rows and local evidence
remain private and contribute to the prepared ID. Secure-only selection omits it.

Slice 4B advertises `ssh_identity_resolution: {version:1, review:"ssh_restore_review",
max_items:32}`. The read-only `ssh_restore_review` request takes `path` and ordinary
Restore `selection`. The default validates/unpacks/narrows the Bundle without unlocking
it, then returns only `status: "reviewed"`. Review emits success after leaving
its staging and signal contexts. Accepted cancellation produces one `failed`
terminal with `secure_cancelled` or `cancelled` and exit 130. A cancellation
request alone proves neither acceptance nor cleanup. Its protected `ssh-restore-references.json`
result uses the existing inventory envelope (`version`, `operation_id`, `bundle_id`,
`items`). Only missing/unresolved/unsafe references are returned; rows contain `host_id`,
`host`, zero-based `index`, `reference`, `status`, optional `reason` and nullable `proposal`. A qualified
proposal contains `reference`, nullable `identity_id` and `status` (`local_satisfied`
or `selected_expected`). Review can consume the same protected proposal envelope via
`ssh_approvals:true`, but requires `approved:false`; these rows cannot authorize
Prepare or Execute. Only an explicit secure-identity proposal permits `include_secure:true`
and optional `custom_destinations:true`: it uses the existing Bundle-unlock-only Compare
helper and fresh private identity evidence. Disclosure never requests that secure mode.

Prepare/Compare/Execute accept the boolean `ssh_approvals: true`, never paths or
mapping data in the request. A protected `ssh-restore-approvals.json` envelope
contains `operation_id` and `approvals`: `{version:1, bundle_id, items}`. Each sorted
unique `(host_id,index)` row contains `original`, `reference`, nullable `identity_id`
and explicit `approved:true`. Unknown/stale Host or reference associations fail
closed. Desktop uses the same private operation directory (`0700`) and bounded,
owned, single-link `0600` no-follow file transport as custom destinations.
The execution context keeps the original SSH snapshot in a separate bounded protected
file, bound by SHA-256 and freshness metadata; the 64 KiB control limit is unchanged.
[Configuration](../toolkit/CONFIGURATION.md#explicit-identityfile-resolution-and-v2-restore)
owns the file and publication safeguards.

For selected v2, Prepare and the Secure Compare receipt add `ssh_resolution`:
`{version:1, action, ready, pending, dependencies, remote_authentication:"not_assessed"}`.
Actions are `create`, `merge`, `noop`, `blocked`; dependencies use the aggregate
projection above. `ready` describes safe configuration resolution, including any
explicitly approved corrections; it does not assert that all keys qualify.
Unchanged missing/unverified/unsafe-to-inspect references remain advisory. Pending
means an approved correction still needs authenticated selected-import evidence.
Pending is not ready or Already Matches. Compare uses fresh
authenticated selected identities and exact intended destinations. Its additive
`ssh_identity_dependencies` event remains separate from config conformity.
The strict comparison validator accepts the optional bounded resolution projection;
legacy receipts remain valid for scopes without v2 dependencies.

The importer sends private `restore_identity` v2 rows after Compare, or after a
cryptographically validated successful/no-op import. Inventory remains v1. v2 adds
`target` and private/public `pair_digest` to the identity fields. Core validates
shape, uniqueness, identity/hash binding, selected-ID completeness and agreement
with Compare or the verified importer receipt before releasing evidence. Neither
stored inventory nor exit zero establishes qualification. No such rows reach the
Desktop challenge stream or JSONL.

Execute checks original selected Hosts before corrected-source equivalence, validates
its prepared inputs and Compare binding, then imports keys before the existing SSH
consumer publishes config. Fresh verified evidence and approvals travel in the
existing protected Bootstrap item-state directory, not argv/environment content.
Preview contexts cannot authorize Apply. The consumer rechecks dependencies and
target evidence at publication and separately verifies effective config and keys.
Successful Restore also returns freshly assessed `ssh_identity_dependencies`
separately from configuration Verification. No new selection domain or Bundle
format is introduced. Unsuccessful selected import stops before config publication. Existing recovery,
no-clobber, unrelated execution order and Git transport are unchanged.

## Separate secret channel and privacy

The client passes one endpoint of an anonymous connected Unix stream socket pair
as an inherited FD greater than 2, using `--secure-fd N`. This is launch metadata,
not a JSON field. It is required for Execute with selected identities and for
`secure_restore_compare` / `secure_restore_inventory`; ordinary `restore_prepare` still accepts no secret channel.
Core validates the channel and restricts inheritance; ordinary Bootstrap children
do not receive it. Secrets must not enter JSONL, argv, environment, Generated
Configuration, logs or persistent secret-response files.

Frames use a four-byte unsigned big-endian length followed by 1–2048 body bytes.
Challenge JSON has exact base fields `type=challenge`, `protocol_version`,
`operation_id`, fresh 32-hex `challenge_id`, `kind`, `attempt` (1–3).
Bundle and import-consent challenges use version 1 and only these fields.
`ssh_key_unlock` requires secure-channel version 2 plus exactly one `identity`
object containing `name`, `key_type`, `fingerprint` and, optionally, both
`position` and `total`. Names are 1–80 ASCII `[A-Za-z0-9_.-]` characters, start
alphanumeric and do not end in `.pub`. Types are `ssh-ed25519`, `ssh-rsa` or
`ecdsa-sha2-nistp256/384/521`; fingerprints are canonical `SHA256:` plus 43 Base64
characters encoding 32 bytes. Position/total must be integers with
`1 <= position <= total <= 32`. Core obtains these from the actual validated pair,
never UI order. Duplicate/extra fields, legacy context-free SSH challenges, wrong
operations, replayed nonces and changed identity during a retry fail closed.
Retries require the same kind/context and the next attempt number.

This is a narrow secret-channel compatibility boundary: update Core and Desktop
together. Older strict v1 clients reject v2 SSH challenges; current clients reject
context-free SSH challenges. Ordinary Protocol V1 requests/events are unchanged.
Restore kinds are bundle_unlock/ssh_key_unlock/import_confirmation; Capture kinds
are bundle_encrypt/ssh_key_unlock. Read-only comparison permits only bundle_unlock.
Identity context travels only through this authenticated FD and the active native
unlock dialog, never JSONL, logs, reports, operation history, error/debug strings,
argv or environment. Responses remain 16 decoded challenge-ID bytes, followed by:

- `S` and a nonempty UTF-8 passphrase of at most 128 bytes without control characters;
- `Y` alone for import confirmation;
- `C` alone for cancellation.

JSON responses, wrong IDs, unsolicited input, invalid sizes, EOF and timeout
block execution. Response timeout is 120 seconds; the secret tool timeout is
30 seconds. Keep the endpoint open until Core finishes or cancellation completes.
Age/OpenSSH use an isolated PTY with echo disabled; PTY content never enters
protocol/logs. Bundle and protected-key passphrases differ; keys retain their
original encryption. Full memory/swap/crash-dump erasure is not guaranteed.
Runtime/age/OpenSSH qualification belongs to [Desktop](../DESKTOP.md) and
[Distribution](../DISTRIBUTION.md).

Ordinary records expose safe IDs, setting keys and typed reasons, not original
Git identities, setting contents, credentials, private keys, remote URLs or commands.
Private subjects use opaque IDs; Restore repositories use selection indices. Bundle-backed
Comparison may expose optional `reference_presentation.repository_labels` only in
successful result display metadata: exact opaque repository IDs map to safe names
from the validated selected Blueprint or topology repository metadata. Optional
`reference_presentation.workspace_labels` maps stable descriptor IDs to qualified
basenames. Repository labels reuse Restore sanitization and Capture's restricted
repository-name rules; descriptor labels reuse the Workspace basename qualification.
Both maps belong only to successful result display metadata. They are local UI
metadata, not diagnostic identities; diagnostic records, failure payloads and
exported diagnostics must not include these labels. Clients must use neutral
repository/workspace labels when trusted metadata is absent or unsafe.
Public fingerprints appear in Capture SSH candidate inventory and the explicit
private Restore inventory/unlock UI; never ordinary Restore events or diagnostics. Capture's
absolute `destination` result returns the necessary path supplied by the client.
