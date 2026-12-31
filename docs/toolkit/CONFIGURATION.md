# Macseed Configuration

This reference owns Generated Configuration, Blueprint, Bundle data formats and
domain producer/consumer contracts. [Capture / Restore](../CAPTURE-RESTORE.md)
owns the workflow; [Core](../core/APPLICATION-INTERFACE.md) owns application
execution restrictions and Protocol V1.

## State model

```text
Discovery → Generated Configuration + Blueprint Desired Selection
          → Selected Supported State → Preview / Bootstrap / Verification
```

Observed State is discovered supported state. Generated Configuration represents
its machine-specific values; Blueprint selects categories/items without copying
or overwriting those values. Consumers apply only selected supported requirements.

## Bootstrap Bundle v1

Capture creates a private `bootstrap-*.mbt` tar archive using `MBT-BUNDLE-1`,
with `manifest.json`, `blueprint.conf`, supported `generated/` files and optional
`secure.age`. Manifest format version is `1`; it records file names, sizes and
SHA-256 checksums. Validation detects corruption/incompleteness, not authenticity.
Archive validation rejects unsafe paths, links, unexpected members and malformed
content. Current bounds are 48 MiB per archive, 33 MiB per member and 32 ordinary
entries, plus the separately bounded Scripts v5 members. Domain-specific limits
are stricter; [Functions Capture](#functions-capture--bundle-b2b) adds one definitions
member without changing the archive version or legacy Scripts budgets.

Every Core archive reader checks the named regular file and size before opening,
refuses leaf links, and compares descriptor and path identity before and after
bounded reads. SHA-256 uses chunks of at most 64 KiB. Header validation and
tar decoding use the same bounded bytes. Directory walks apply only to local
configuration and private staging. Replacement still requires owner and digest
checks.

Allowed generated content covers Homebrew, App Store, VS Code extension inventories
and selected Git, Workspace folders/repositories, SSH configuration, Zsh,
VS Code settings and macOS settings. `workspace.conf`, `vscode-workspaces.conf`
and `inventory.conf` have no restoration consumer and are excluded. Unselected
inventory entries are omitted unless digest-bound completeness requires retaining
the full inventory of a partially selected category for Comparison. New Captures
omit comparison inventories and markers for entirely unselected application
categories. Retained inventory never expands Apply; existing Bundles remain readable.

Capture stages Discovery, Blueprint and Preview privately; it does not replace
ordinary source state. Source selection is the Restore ceiling. Restore can
disable groups, including VS Code Settings independently, but cannot add missing
categories/items. Programs, working trees and user data are not archived.

The Bundle is `0600`, staging directories `0700`. Normal configuration is
unencrypted and may expose personal data. Only explicitly selected SSH pairs
are encrypted in `secure.age`. Before unlocking, validation establishes ciphertext
presence, header, size and checksum; plaintext package validity requires `age`
and the passphrase. Keys retain their original encryption. See
[Secure SSH Identity Migration](SSH-IDENTITY-MIGRATION.md) for package details.

### Paths and publication

Workspace repository paths inside source HOME become relative HOME paths in the
Bundle and are validated under target HOME on Restore. Folders create structure;
repositories are cloned from recorded remotes. Screenshot destinations inside
source HOME become `~/`; an external absolute destination blocks Capture of that
selected category. Git identity, SSH remote users and arbitrary Zsh/VS Code values
are not rewritten. Arbitrary Zsh/VS Code content is not guaranteed portable.

Restore validates the archive and previews staged input before replacing local
state. After confirmation, `config/generated/` and `config/blueprint.conf` are
published with a private recovery copy and pending marker. They are two paths,
not one filesystem transaction. Failure before committing the new pair restores
the previous pair; after commitment, recovery removes the marker. A later CLI
Restore recovers known state before selection/Preview, or stops on ambiguity.
Application Prepare instead reports `recovery_required` without recovery.

CLI and application Restore take nonblocking exclusive locks on the checkout
configuration and target HOME directories. A competing publisher or recovery
helper cannot claim a live publication. Restore runs Bootstrap and Verification
with the selected private configuration. The published pair is for subsequent
workflows. Locks coordinate participating processes only. The existing durable
operation and tool journals still govern re-entry after interruption.

Publication recovery does not roll back target installs/settings/imports.
After publication, ordinary Workflow uses local state and no longer needs the
Bundle. Partial generated state is valid for the saved selection; missing
unselected domains are allowed, selected required input blocks continuation.

## Generated Configuration

`config/generated/` is private local derived state, excluded from Git. It may
contain personal paths, Git identity, repository URLs and application settings.
It is not a credential vault. Producers must not intentionally publish passwords,
tokens, private keys or credential-bearing URLs. Opaque VS Code/Zsh snapshots
can still contain sensitive content; their checks do not prove absence of secrets.
Review and protect data before transferring it.

Exporters use **Collect → Validate → Serialize → Safe Publication**. A generated
file is replaced only after preparing valid new state. Handled collection,
serialization or publication failure preserves the previous valid file.
Most files publish independently. Workspace metadata `workspace.conf` is
independent; `folders.conf`, `repositories.conf`, `vscode-workspaces.conf`,
`inventory.conf` and optional `topology.json` / `vscode-workspaces.json` form one
rollback group, including retirement of obsolete optional sidecars.

Configuration is data, never shell code: generated content is never `source`d or
`eval`uated. Use the domain's existing reader, including the Configuration Engine
for sectional Workspace files and native Git parsing for `git.conf`.

## Blueprint

Private `config/blueprint.conf` stores Desired Selection and is excluded from Git.
See [blueprint.example.conf](../../config/blueprint.example.conf) and the
[Blueprint module guide](../../modules/blueprint/README.md) for structure and
selector behavior. Item sections select inventories; category flags select settings.

Normal Workspace Folder candidates are exactly `workspace`-classified records.
Observed `user`/`system` folders remain generated data. Saving normalizes legacy
choices; cancellation preserves the original Blueprint.

Absent Blueprint retains all-inclusive compatibility for supported generated
scope. Malformed Blueprint returns `2` and blocks mutation; stale selection
warns with `1`. Old Blueprints without `macos-windows`, `shell-zsh` or
`ssh-configuration` remain valid with those categories disabled until saved anew.

## Common consumer contract

Validate all required input for the selected scope before its first mutation.
Missing, unreadable or malformed required input returns `2`; optional input uses
warning/skip only where defined below. Empty/disabled scope does not require
unrelated files. Observation failure is distinct from confirmed absence or mismatch.
Apply only confirmed actionable changes and verify them where observable.
Matching supported state is no-op. CLI uses `0` success, `1` warning, `2` error;
application prerequisites/exits have their own Core contract.

## Shell / Zsh configuration

Shell sources are observed strictly as data. Discovery never starts Zsh, sources
files or evaluates expressions. New Capture prefers qualified alias items. Eligible standalone whole-file Capture
remains the fallback when no aliases qualify. Source-aware aliases extend the first independent-alias slice with bounded
startup/source relationships and safe additions to qualified existing files.
New Desktop captures use capability 3 for alias/source recovery and explicitly
negotiated Scripts capability 5 for file transfer. Legacy capability 4 remains
readable under its original limits. Aliases & Scripts v5 is **Implemented / Real
GUI E2E Accepted** within the [four-object A/B/C scope](../qualification/SHELL-RECOVERABILITY-2026-11-12.md#real-gui-abc-acceptance--2026-11-15).
Broader dynamic/managed-source recovery remains outside this scope.
See [Roadmap](../../ROADMAP.md#current-practical-execution-order) for Shell hosted qualification.

The capability taxonomy is **Shell → Custom Commands / Variables & PATH / Settings**.
Capture/Rebuild Selection groups **Aliases & Functions / Scripts** under Custom
Commands; other workflows retain their existing projections, as specified by
[Desktop](../DESKTOP.md#check-environment-status).
Only populated supported categories appear, except Scripts remains available in
Capture so users can add files when Discovery found none. **Plugins & Themes** is a conditional
fourth category, reserved until useful Core support and selected/saved items exist.
Startup files, ZDOTDIR, source paths and dependencies are provenance, not additional
categories. Legacy whole-file requirements appear as **Settings → Saved Zsh file**
with their existing Core identity and restoration policy. Aliases, Functions and
qualified Variables & PATH requirements support Capture, Restore, Verify and Check
with Native selection. [Shell Settings](#shell-settings-b6a) shares those workflows.
Plugins & Themes remains deferred.

### Shell Settings (B6A)

Capture admits the following standalone, parser-bounded declarations in a qualified
user startup file or literal source. Each selected declaration retains its exact bytes.

| Group | Qualified forms |
|---|---|
| Shell Options | `setopt NAME` and `unsetopt NAME`, one uppercase name from `AUTO_CD`, `BEEP`, `HIST_IGNORE_DUPS`, `HIST_IGNORE_SPACE`, `HIST_REDUCE_BLANKS` |
| History | `HISTSIZE=N` and `SAVEHIST=N`, decimal 1 through 1,000,000 without leading zeros. `HISTFILE="$HOME/.zsh_history"` also accepts `${HOME}` and the basename `.zhistory`. |
| Key Bindings | `bindkey -e` (Emacs) or `bindkey -v` (Vi) on an interactive startup route |

The setting identity binds its source, key and occurrence. The Bundle records the
enabled state, number, portable filename or keymap, with source spans and load order.
Core qualifies each setting on its observed startup routes. A literal option operation,
history reference or key binding can exclude the affected item while leaving independent
settings selectable. Repeated declarations, shadowed commands, uncertain source edges
and unbounded statements still restrict qualification. Unsupported history declarations
remain excluded from ordinary variables. Historical v2 Bundles retain their variable
identities and comparison predicates. Across formats the source reader rejects
`.zsh_history` and `.zhistory` as configuration sources.

The [controlled B6A acceptance](../qualification/SHELL-SETTINGS-B6A-2026-11-25.md) covers five
requirements restored at their original qualified startup location.

An explicit option, numeric history assignment or standard keymap can follow a
parser-bounded external initialization on every applicable route. Core records the
declaration at that position. It neither runs the initializer nor infers the shell
state its output would create. A later initializer could override the declaration.
An earlier initializer before a required source edge could redirect it. Either
uncertainty blocks the item. The HOME-relative history filename also requires
qualified HOME resolution. An unresolved startup root or computed command can
leave the whole affected route unqualified.

Rebuild compares each setting at its qualified source. Matching declarations are preserved.
An opposing declaration stays in place and Preview identifies the conflict. A qualified
missing declaration can be inserted alongside an independent conflict. Verify and Check
compare saved startup configuration. Runtime key events and future session behavior are
outside that evidence. The history file supplies only destination metadata. Its contents
are excluded from migration. Per-key widgets, custom keymaps, option aliases and dynamic
configuration remain outside this contract.

For settings on routes with bounded external initialization, Capture can retain a private
placement record in the selected v3 item. It contains one SHA-256 digest of the ordered
executable operations and applicable source visits, plus the number of non-setting
operations preceding the declaration in its file. Literal load edges are bound to their
parent operation. Blank lines, outer comments and independently selectable settings do
not contribute to the operation digest. Omitted source text is never stored in the record.

Preview compares that evidence with the observed target and the reparsed insertion. The
setting must occupy its saved operation boundary on every applicable route. Changed
executable context, unresolved boundaries, command shadowing and conflicting declarations
retain their existing safety checks. Exact bytes and filesystem metadata still bind
Prepare to publication, including changes to comments after Preview. Ordinary clean-target
reconstruction remains available. Older v3 items without a placement record retain the
exact-source proof for crossing initialization. V1 and v2 contain no Settings evidence.

A symbolic source such as `source "$CONFIG_ROOT/interactive.zsh"` or its `.`
equivalent can also qualify. The startup root must begin with an unconditional
scalar assignment of a portable directory under `"$HOME"`. Ordinary literal
configuration assignments may occur before its use. Earlier roots on the same
route may contain comments, blank lines and ordinary aliases with qualified
command resolution. Core reads the named, user-owned `.sh` or `.zsh` file with
the existing protected source reader. Every executable statement in that file
must be a parser-bounded literal option operation with known effects. An
operation affecting a selected option prevents qualification of that option.

For this case the placement digest also binds the portable file identity and
its exact contents. The optional v3 placement flag `source_required` requires
this evidence even on an empty target. The dependency supplies no Bundle payload
or Restore destination. Freshness checks cover its filesystem identity through
publication. A missing or linked file, unresolved binding, shadowed command,
nested load or opaque library body prevents selection on the affected route.
Earlier Bundles remain readable. A missing setting can cross a symbolic source
only with the dependency evidence from a fresh Capture.

### Native Zsh Completion (B6B.1)

B6B.1 is functionally accepted for the declarations and installed dependencies
described below. The [November 30 qualification record](../qualification/SHELL-COMPLETION-B6B1-2026-11-30.md)
distinguishes the mixed Native run from the subsequent disposable accounting replay.

Completion uses the B6A Settings item identity, explicit plaintext selection,
startup routes, candidate reparse and protected publication. A selected Completion
item requires typed Shell state v4, or a later schema when also saving Shell Integrations. Selection containing only earlier item kinds
still emits the applicable v1, v2 or v3 format.

| Selectable requirement | Accepted declarations on a qualified interactive route |
|---|---|
| Initialize completion | A standalone `autoload -Uz compinit` (also `-zU` or `-U`) followed by `compinit`, `compinit -i` or `compinit -D`. A newline, semicolon or `&&` may join the two commands. |
| Initialize with a search directory | An immediately preceding `fpath=(DIR $fpath)`, `fpath=($fpath DIR)` or `fpath+=(DIR)` belongs to the initialization item. The splice can also be `"${fpath[@]}"`. The saved bytes preserve prepend/append order. Variables & PATH does not select this directory separately. |
| Completion style | A separate static `zstyle ':completion:*'` declaration after the qualified initialization. Also accepts a double-quoted context. Supported styles are `menu` (select/yes/no), `verbose` (yes/no/true/false), empty `group-name` or `list-colors`, and the literal case-folding `matcher-list` values `m:{a-z}={A-Z}` and `m:{a-zA-Z}={A-Za-z}` in single quotes. |

HOME directories can be `~/.zsh/completions`, `~/.config/zsh/completions`,
`~/.local/share/zsh/completions` or `~/.local/share/zsh/site-functions`.
They also accept `$HOME` and `${HOME}`. The protected reader requires a nonempty
user-owned tree, at most 128 regular functions with simple `#compdef` headers,
256 KiB per file and 4 MiB total. Restore requires the saved names and bytes.

Homebrew directories can use a conventional absolute prefix or the quoted
`"$HOMEBREW_PREFIX/share/zsh/site-functions"` form (including braced expansion).
An absolute fpath operand retains its spelling and requires that location on the target.
For the variable form a unique preceding unconditional literal assignment must
bind the independently qualified prefix on every interactive route. A login-only
binding cannot cover an interactive non-login shell. Command substitution such
as `$(brew --prefix)` remains outside the grammar.

New Homebrew directory evidence requires the private `homebrew-completion:1`
contract inside Shell state v4. Core checks the local prefix, repository and
launcher relationships, the architecture for conventional prefixes, and the
installed `_brew` link to the repository completion with a `#compdef brew`
registration. Other simple command completions can be regular files or direct
links to the same named completion in a protected keg. Unrelated files such
as `git-prompt.sh` do not participate. Core rejects competing initialization
helpers, compiled completion overrides, external links and unqualified registrations.
The scan is bounded to 1,024 entries, 1 MiB per function and 16 MiB total.

Ancestors must be root- or user-owned with protected ACLs. The existing installation
policy accepts group write only for wheel or admin. The function directory and its
immediate parent must additionally exclude group and other write, as must the
admitted function files. Core never bypasses native compaudit. These checks qualify
the specified directory; other runtime fpath entries are outside the evidence.

The saved requirement is a qualified search directory providing Homebrew completion.
Formula upgrades can change function names or bytes between Capture and Restore.
Each Preview binds the current target files, links and metadata through Execute.
If every selected Shell requirement already matches, a preceding planned formula
installation can add its own qualified completion link. Shell rechecks the entire
selection and requires successful installation evidence from this operation.
Only the added link, its protected keg path and the completion directory change
time can differ. This permits a no-op only. Any Shell write still requires its
original publication checks and approvals.
Earlier v4 directory digests retain their original protected reader and exact
content requirement. Older readers reject the new required contract. Core never
creates substitute directories, transfers functions or transfers a completion dump.

Each style depends on a preceding initializer. A canonical Homebrew environment
block can precede initialization. With the declarative contract, an existing
completion declaration can match after a qualified absolute shellenv invocation
with verified placement. Inserting a missing completion declaration on that
route still requires the canonical block. Historical recipes retain their own
execution evidence. The possible completion directory must qualify even in
the idempotent case. An unrelated static variable or a bounded PATH operation after
initialization can coexist. An earlier PATH change, opaque evaluation, shadowing,
duplicate setup or uncertain placement blocks recovery. Verify and Check describe
declarations. Actual command completion depends on interactive startup. Custom dump
paths, `compinit -u/-C` and dynamic styles remain outside the contract. Restoring
a missing initializer that could load or regenerate an existing default dump
requires manual resolution.

Shell state v4 saves one digest over the user directory's filenames and content
hashes. The Bundle contains the selected declarations. It has no file payloads or
individual selection IDs for the functions in that directory. Scripts v5 rejects
an extensionless `#compdef` function, including a regular mode-0600 file.

Automatic transfer of user-owned completion files is deferred until external
user feedback justifies implementation. A fresh `compinit -D` uses `fpath` order
when two directories provide the same function basename. In an isolated example,
the later directory supplied `_seedtool` for `unrelatedfixture`. Adding a new
`_seedtool` with the static header `#compdef seedtool` to the earlier directory
removed the registration for `unrelatedfixture` on the next startup. Both files
remained intact. The v4 directory check qualified the earlier directory in both
states. Its evidence covers only the named directory.

File recovery needs a separate activation contract. Preview must identify
registration conflicts in the supported target lookup order and bind that
evidence through Execute, including when initialization already matches.
Per-file approval must identify the file being made available to Zsh. A selected
initializer may depend on files the user left unselected. Publishing it requires
fresh evidence that the selected writes and existing files together satisfy the
saved directory prerequisite. Historical declaration and Scripts approvals retain
their original scope.

### Starship prompt recovery (B6B.2)

Shell Integrations owns two independently selectable requirements, **Initialize
Starship** and **Prompt configuration**. Applications & Tools owns the Homebrew
formula. Variables & PATH owns any selected `STARSHIP_CONFIG` declaration.
Capture discovers both forms automatically and offers each eligible item for selection.
Bundles carrying either integration item require `shell-state:5` and `starship:1`.
Earlier selections retain their existing formats.

The structural parser recognizes an unconditional, standalone
`eval "$(starship init zsh)"` in the interactive startup file. A literal absolute
path ending in `/bin/starship` must resolve to the qualified local launcher.
Core follows observed literal source edges in order on the interactive login
and non-login routes. A bare name must positively resolve to the qualified
provider on at least one route. The other may reach the same initializer with
PATH inherited unchanged. Core checks both routes through their last statement
and requires the same configuration on each. A static PATH declaration or the
qualified Homebrew environment block can establish the provider directory. For an
existing absolute `brew shellenv zsh` declaration, Core verifies the direct PATH
prepend and the protected site-functions directory. On a directly installed
launcher the declarative recipe can also qualify a compatible upgrade by inspecting
the launcher, OS helper, explicit shellenv dispatch and emitter. Code after the
dispatcher exits for shellenv can change independently. Preview binds the complete
observed files, including those bytes, and Execute rechecks that evidence.
Earlier supported system bin
directories, `~/bin` and `~/.local/bin` must be protected and contain no
`starship` entry. The process PATH can expose a competing launcher on an inherited route.
It cannot supply the required positive evidence. An inherited route may fail
to activate or resolve differently in an actual parent shell. Check reports
conformity of the declaration and its prerequisites.

Restore preserves an existing qualified declaration byte-for-byte. For missing
initialization it emits the stable target-local launcher and limits PATH to that
launcher's bin directory for the generator process. A standard Apple Silicon
installation produces this declaration.

```zsh
eval "$(PATH=/opt/homebrew/bin /opt/homebrew/bin/starship init zsh)"
```

Starship performs its own executable lookup when generating prompt hooks. The
scoped PATH binds that lookup to the same stable launcher and leaves the parent
shell's PATH intact. Compatible package upgrades use the same Homebrew link.
A historical absolute invocation without the scoped PATH still depends on
hook lookup and is checked for conflicts.

A retained PATH declaration after the initializer can shift when that line is
removed or recovered with the qualified target spelling. Check and Preview can
map its position when substituting the saved line reproduces the complete archived
source digest in both the observed and projected layouts. The existing route,
ordering and parameter dependency checks still apply. This evidence establishes
the position of an existing declaration and grants no permission to write PATH.

Inert named functions, ordinary aliases and literal fragments can follow the
initializer. Duplicate initialization,
command shadowing, unresolved sources, loader overrides and conflicting prompt
or configuration bindings block qualification. Earlier qualified Completion and
Shell Settings declarations retain their own verification.

Preview binds the local Homebrew layout, direct keg link, architecture, core
bottle receipt, protected executable, system-library dependencies and signature.
The executable digest detects changes within an operation. Compatible upgrades
qualify through a fresh Preview. With a qualified Homebrew installation and the
Starship formula selected for installation, the Applications executor must record
its verified installation and the provider must be freshly qualified before dependent Shell publication. A stale input, foreign
keg or occupied unsafe destination blocks the dependent action.

The default file is `~/.config/starship.toml`. A preceding static export of
`STARSHIP_CONFIG` can select that file or `~/.config/starship/<name>.toml`,
using a literal HOME-relative path or a qualified `XDG_CONFIG_HOME` explicitly
bound to `$HOME/.config`. Setting XDG_CONFIG_HOME alone does not move Starship's
default file. Core inspects one regular, user-owned file of at most 64 KiB with
mode 0600, 0640 or 0644. Protected parent traversal, ACL, link and metadata checks
apply. Capture saves exact admitted UTF-8 bytes after plaintext selection.
Restore creates missing protected directories and publishes the file without
replacement before publishing the startup declaration. Identical bytes and mode
match. A conflicting existing file is preserved. Initialization captured without
a configuration file restores without creating one.

The configuration grammar admits single-line TOML values for top-level format,
right format, newline and palette settings, the standard schema URL, named RGB
palettes and presentation fields across 102 standard modules. Shared rules cover
format, symbol, style and disabling modules. Individual rules cover fields such
as battery symbols and the OS symbol map. Format variables are scoped to their
module. Literal TOML strings may escape Starship brackets and parentheses.
The [Nerd Font Symbols](https://starship.rs/presets/nerd-font) and
[Bracketed Segments](https://starship.rs/presets/bracketed-segments) presets
fit this grammar. Glyph rendering depends on the terminal font.
Custom modules, executable conditions, alternate binaries, detection paths,
shell substitutions, unsafe prompt interpolation and sensitive content exclude
the whole file. Capture preserves the accepted file byte-for-byte.
The installed provider owns ordinary module observation when a shell renders
the prompt. Macseed does not render a preset to validate it.

Saving the activation requires explicit selection and plaintext consent. For
recognized, bounded initialization, requirement selection, a prepared Preview
and final Rebuild confirmation authorize the qualified target-local provider.
The same authorization applies to qualified fzf and zoxide initializers.
Arbitrary imported code, custom commands, unqualified providers and unsupported
configuration are outside its scope. Scripts and SSH keep their independent
authorization. New interactive shells run the installed provider's hooks;
compatible updates can change that code, and qualification gives no assurance
about the safety of a future version. Macseed never runs the initializer,
renders the prompt or evaluates configuration during its workflows. Verify and
independent Check compare declarations, provider prerequisites and saved
configuration. Interactive activation requires a separate controlled shell run.
See the upstream [Zsh integration](https://github.com/starship/starship/blob/v1.26.0/src/init/starship.zsh)
and [configuration reference](https://starship.rs/config/).

Local qualification used a disposable seven-requirement Shell Bundle. Restore
added the two Starship requirements, independent Check matched all seven and
repeat Preview planned no changes. A second target used a fixture package
installation to exercise Applications verification before Shell publication.
A separate isolated Zsh session with the installed Starship 1.26.0 registered
both standard prompt hooks from the restored declaration. The [December 4 mixed
Native acceptance](../qualification/SHELL-STARSHIP-B6B2-2026-12-04.md) covers the operator
workflow and final cleanup. Hosted [CI #190](https://github.com/jetiaks-AKS/macseed/actions/runs/47420609546) passed at `3f326ac`.

The practical compatibility replay qualified the operator's login route. Its
non-login route reached the bare initializer before any observed PATH producer.
In a disposable copy with Homebrew setup on both routes, the original
declaration matched. Removing it from the copy restored the stable launcher at
the saved position, preserved surrounding bytes and created no TOML file.
Both official presets also restored byte-for-byte with independent comparison
and repeat no-op.

The subsequent route qualification exposed the original initializer in the
operator's read-only Capture inventory. Its login route established the
provider, its non-login route inherited PATH, and declaration Check matched.
The selected requirement restored to an empty disposable home. In a separate
disposable layout with home-local source references, Restore replaced only
the missing line at its saved position. Independent Check matched and repeat
Preview planned no writes on both targets. A literal copy retaining absolute
source references to the original account stopped before publication.

In isolated non-login shells the original bare line installed hooks only when
the inherited PATH contained Starship. Six further isolated Zsh sessions with
Starship 1.26.0 exercised
login and non-login activation with the provider present, absent or shadowed
on ambient PATH. Both hooks registered, and the prompt used the stable launcher in every case.

### fzf and zoxide recovery (B6B.3)

Shell Integrations discovers standalone `source <(fzf --zsh)` and
`eval "$(zoxide init zsh)"` in the observed interactive Zsh startup routes.
An explicit stable Homebrew bin path is also eligible. For zoxide, `--cmd NAME`
or `--no-cmd` and `--hook pwd|prompt|none` may appear before or after `zsh`.
Each option may occur once. A command prefix matches `[a-z][a-z0-9_-]{0,23}`.
Both the prefix and its interactive counterpart must be available. Reserved names,
hooks, aliases, functions and known external commands can conflict. The documented
`--cmd cd` may replace the ordinary builtin. Existing declarations keep their
spelling. Recovery writes the qualified stable target launcher. Standard Completion,
when configured, precedes initialization. A qualified completion directory and a
supported static `zstyle` can coexist with the providers.

Variables & PATH owns literal assignments and exports for `FZF_DEFAULT_OPTS`,
`FZF_CTRL_T_OPTS`, `FZF_CTRL_R_OPTS`, `FZF_ALT_C_OPTS`, `FZF_COMPLETION_OPTS`
and `_ZO_FZF_OPTS`. Examples include `--height 40%`, `--layout=reverse`,
`--exact`, basic colors and `--bind=ctrl-j:down,ctrl-k:up`. Only recognized
display, search and navigation actions are eligible. An empty `FZF_CTRL_T_COMMAND`
or `FZF_ALT_C_COMMAND` disables the widget starting with fzf 0.48.1. Empty
`FZF_CTRL_R_COMMAND` requires fzf 0.66.0. Set switches before initialization for
startup binding changes. Other supported zoxide preferences are `_ZO_ECHO`,
`_ZO_DOCTOR`, `_ZO_RESOLVE_SYMLINKS` (0 or 1) and a positive decimal
`_ZO_MAXAGE` of up to eight digits. Custom commands, executable bindings, previews,
options files and database locations are outside the integration contract.
Historical Variables & PATH Bundles keep their original declaration rules.
The widget switches follow the [fzf 0.48.1 changelog](https://github.com/junegunn/fzf/blob/0.48.1/CHANGELOG.md)
and [fzf 0.66.0 release](https://github.com/junegunn/fzf/releases/tag/v0.66.0).

Core checks the stable Homebrew receipt against its installed keg, native launcher
and code signature. The standard recipes require fzf 0.48.0 or later and zoxide
0.9.0 or later. zoxide startup can qualify with its interactive chooser unavailable.
The chooser requires a separately resolved fzf of at least 0.51.0. fzf lookup
includes the standard widget helpers, including `mktemp`. Applications & Tools
can supply a selected missing formula. Execute checks its installation ledger,
current provider evidence and the prepared scope before Shell publication.
A changed installed provider requires fresh Preview. The [zoxide configuration
reference](https://github.com/ajeetdsouza/zoxide#configuration) describes its
interactive commands and chooser prerequisite.

The Core process PATH supplies no evidence for interactive Zsh lookup. Recovery
requires a recognized startup PATH producer on both login and non-login routes,
with the target provider ahead of any unknown inherited tail. Core checks later
startup PATH changes, known earlier hits and local helper availability. Quoted
literal tildes remain literal. A missing absolute generator or one absent from a
fully known route can be isolated from other providers. A bare command that
could resolve to an unknown generator keeps shared routes uncertain.

An ordinary `eval "$(/opt/homebrew/bin/brew shellenv)"` in `.zprofile` can
establish login PATH. For this retained invocation Core checks the shared
Homebrew layout, the reviewed parent-detecting shellenv implementation and
the Apple-signed `/bin/ps` parent lookup. The reviewed implementation preserves
already-leading bin and sbin or emits the Zsh prefix when it detects its caller.
Core gives no credit to a fallback shell guess or a redirected Homebrew PATH.
The linked Intel launcher calls bare `readlink` before resetting PATH, so its
argumentless invocation currently supplies no automatic PATH proof.
A non-login child can inherit the login result. An independently launched
non-login shell skips `.zprofile`, so initializer recovery still requires a
qualified producer on its own route. Only selecting the Homebrew environment
item can restore its [declarative block](#homebrew-installation-and-shellenv-qualification).

An existing declaration may qualify conditionally
when a route inherits PATH. Saved declaration conformity does not establish
future inherited variables, helper precedence, active bindings or hooks in a
particular Terminal. Those require an observation in that interactive environment.

When Capture or Rebuild narrows the selection, v6 can retain hashes and saved
line positions for neighboring initializers. This evidence permits independent
PATH comparison and ordered recovery alongside a previously restored canonical
launcher. Changed surrounding bytes or an ambiguous slot block insertion.
Only selected initializer IDs enter the authorization and publication scope.

The Homebrew `shell/key-bindings.zsh` and `shell/completion.zsh` files are
separate executable inputs. Their individual source statements and generated
`~/.fzf.zsh` wrappers are outside the embedded-initializer contract. Shell
Integrations transfers no provider scripts, plugins, shell history, caches or
zoxide navigation database.

### Structural parser foundation

Core has a bundled, read-only native Zsh parser foundation under
`modules/shell/parser/`. It uses one pinned default grammar and returns bounded
structural spans over unchanged input bytes. Production Core uses it for
explicitly selected Functions under the [B2B Capture](#functions-capture--bundle-b2b)
and [B3 Restore/Check](#functions-restore-verify--check-b3) contracts.
It does not qualify Restore eligibility. Legacy whole-file and Aliases & Scripts
capabilities 1–5 retain their existing behavior. Functions remain inside Aliases & Functions.

The [internal parser interface](../core/SHELL-PARSER.md) owns invocation, admission,
resource limits, reproducible builds and remaining qualification gates. Source/load
context, dependency and activation qualification remain separate from the codec
foundation below; structural success alone cannot authorize publication.

### Variables & PATH Capture (B5B)

Explicit Capture can save a variable declaration, a PATH operation, or a recognized
initializer within the existing Shell domain. Archive version 1 negotiates
`shell-state:2` for a selection containing any of these items. The typed v2
snapshot uses the same member paths as v1. B4-only selections retain the existing
format. Current Core can inspect and plan v2 recovery. Each selected requirement
undergoes target qualification in Preview and again before publication.

Core records parser-bounded bytes, declaration form, ordered literal/reference words,
quoting of references, attributes, guard, source span and load occurrences. A physical
declaration has one ID derived from kind, portable source, binding and occurrence
ordinal within that family. Repeated loads keep their own context and source site.
A group of operands on one declaration builtin is indivisible. Simple scalar defaults
retain the unset/empty operator. Static indexed/associative assignments, array
appends, bounded decimal integer arithmetic (addition, subtraction and multiplication)
and shell attributes retain their original operations.
PATH keeps its scalar or array interface, splices, resets, empty components and
explicit uniqueness attributes. No process PATH is sampled.

Core records the latest preceding declaration for symbolic reads, including
appends, attributes, tied PATH interfaces and the nvm recipe's `NVM_DIR`.
When Capture or Restore narrows a v2 selection, the private snapshot can carry
the inner required contract `selection-evidence:1`. It retains fingerprints of
omitted parser-admitted declarations, their saved source size and digest, byte
position, family ordinal, load-route evidence and affected sets of preceding
bindings. Only selected items have payloads. Scripts never supply declaration
fingerprints or receive transfer consent through this contract.

On the target, Core can use an omitted declaration after observing its exact
bytes and load visits and qualifying its prerequisites. A uniquely ordered
subsequence can identify physical occurrences after a deletion shifts their
ordinals. A shifted traversal index preserves the original visit when the
physical route agrees. A displaced source-command offset needs a unique
literal load in a fully inspected parent. Repeated or opaque load sites
require their original placement. Ambiguous occurrences stay unresolved.
A historical narrow v2
snapshot can use its whole-source fingerprint when the candidate reproduces
the original file and an independent observation identifies its retained
predecessor. Narrowing a complete historical
snapshot can use the declarations actually saved in that archive.

Recognized tool recipes include Homebrew shellenv and bounded pyenv, mise, fnm,
direnv, nvm, asdf and Cargo initialization forms. Go and other tool directories
use ordinary variable/PATH declarations. Capture can retain the declaration
without qualifying a target executable or activation. Unrecognized command
substitution, unsafe expansions and secret indicators are excluded.

Checking a B5 item authorizes its plaintext capture. Native sends that item's ID
with Prepare and Execute. Ordinary declarations use the same checkbox and
existing Capture confirmation. Custom Commands selection grants no B5 consent.
Secret indicators exclude entire declarations, including array keys and values,
as well as dependent declarations and private source paths. Short ordinary
literals may be indistinguishable from credentials, so custom plaintext needs review.
Values stay out of public inventory. Core supplies bounded labels, descriptions,
startup contexts and safe provenance. New whole-file fallback admits only benign
comments, bounded editor/locale preferences and simple option lines after the
existing safety checks. Other custom values require typed review. Historical
archives keep their original reader.

### Variables & PATH recovery (B5C)

Core compares typed operations in their saved startup stage, load chain and order.
A mixed snapshot uses the B4 declaration checks for existing Aliases and Functions,
including definitions in externally managed sources. For an existing PATH or
variable declaration, identical source bytes, load sites and statement placement
can establish conformity across bounded earlier initialization and literal option
settings. A later opaque evaluator in the same startup stage blocks that proof.
A bounded evaluator in a subsequent startup stage does not change an independently
observed declaration’s placement in the earlier stage. With no startup-file writes
planned, Core can match a byte-identical, unconditional scalar literal assignment
at a shifted offset in an earlier startup root. Its load visits, declaration order
and bindings must still qualify. Opaque statements in the same stage retain their
placement checks. For an existing declaration,
an unselected binding in the same fingerprinted source can satisfy a symbolic read
when the target parser verifies its preceding assignment in every required context.
For a missing consumer, recovery can use an independently qualified producer
when selection retained its declaration and binding evidence.
Provider lookup still needs independent target evidence and qualified preceding startup state.
In a bounded partial startup graph, a retained declaration proven at its exact
saved site can anchor a selected tail append. Core checks every load visit,
the order of literal initialization and option statements, and the selected
dependencies in the reparsed candidate. Earlier login-stage additions crossing
a later literal initialization require a scalar literal assignment and an
independent retained anchor after the initialization. Managed destinations and
unqualified insertion points remain blocked.
A matching declaration stays in place. A missing declaration can be added to its
qualified original destination, including a standard startup file that is absent.
Retained declarations and source sites can anchor insertion at line boundaries.
Core reparses the combined B4/B5 candidate before protected publication. Existing
bytes, repeated loads and target-local PATH are preserved. An unresolved reference,
conflicting declaration or unsafe destination blocks its requirement and any
dependent binding sequence. Core may publish independent requirements only after
reparsing a candidate that excludes all blocked bytes. Preview binds those item-local
skips to the plan. A complete lexical observation can establish a missing
independent assignment even when the original insertion site cannot be proven.
An existing consumer whose preceding binding requires recovery stays unverified
in Check. Preview plans that dependency and preserves the consumer's bytes.
Across files Core publishes missing producers before their consumers and blocks
cyclic file-publication dependencies. Changed evidence invalidates preparation. Result and Check retain
the failed requirements individually.

### Homebrew installation and shellenv qualification

Shell uses one local installation check for declarative environment recovery,
completion directories and historical executable-backed initialization.
It checks the independently identified prefix,
repository tree, executable, link relationships, ownership and ACLs.
Version strings do not establish any of these facts. The native Setup probe
uses the standard architecture/prefix layout. Package and cask operations use
their public CLI capabilities and their own lifecycle and authorization rules.

Homebrew documents PATH, MANPATH, INFOPATH and prefix/Cellar/repository exports.
With bin and sbin already leading PATH, its output can be empty. Zsh implementations
may also prepend site-functions to fpath. An empty result alone cannot establish
the full effect, and a populated result cannot establish the behavior of a future
interactive invocation. [Homebrew shellenv](https://docs.brew.sh/Manpage#shellenv-shell-)

Macseed's external observation runner bounds output, time and descendant cleanup.
It grants ordinary filesystem access to the program. A probe of an unknown shellenv
could therefore write files. Shell qualification neither launches that probe nor
evaluates provider output. Qualifying an installed search directory grants no
authority to insert a future `eval` into a startup file.

New Native captures offer **Homebrew — Shell environment** for a
recognized `eval "$(brew shellenv)"` initializer, including a supported absolute
invocation, explicit `zsh` argument or supported login/interactive guard.
Selecting the item authorizes the `homebrew-environment:1` recipe. Core requires
one independently discovered target installation, its protected sh/bash launcher
and repository layout, the protected bin, sbin, Cellar, man and info directories, and
qualified native site-functions. A custom prefix requires root-owned paths.d
enrollment. Unqualified brew.env overrides block recovery.

Capture checks an absolute source invocation against the enrolled source installation.
Restore resolves its own prefix, including when an enrolled custom installation
moves between Macs, and writes a bounded Zsh block using that target prefix. When bin
and sbin already lead PATH, it leaves all values alone. Otherwise it exports
HOMEBREW_PREFIX, HOMEBREW_CELLAR and HOMEBREW_REPOSITORY, prepends bin and
sbin to PATH and site-functions to fpath, exports FPATH, and prepends the man
and info directories with a colon preserving inherited paths or default lookup.
It retains the startup guard. Preview, Verify and independent Check recognize
the captured original invocation when its absolute launcher matches the qualified
local prefix and the declaration, startup route and dependencies conform. They
also recognize the canonical target block. A bare executable lookup still requires
review. Only the declarative block is eligible for publication. The recipe does not reproduce arbitrary provider output,
invoke path_helper, run brew, or assert activation in the operator's shell.

Compatible upgrades can change Homebrew versions, internal dispatcher or shellenv
implementations, or package completion names without new release profiles. Target filesystem evidence is
refreshed for each plan. Revisit the contract when supported layout, documented
effects, or Zsh security requirements change.

Historical Bundles and clients selecting the original executable recipe retain
its exact-eval protections. The reviewed launcher, dispatcher, shellenv and helper hashes cover
5.0.0, 7.0.11 and 7.0.15. Both 7.x profiles require the reviewed OS helper.
The 7.0.11 dispatcher calls `id` before shellenv. Its reviewed launcher resets
PATH with `/usr/bin` first. Core checks ownership and permissions along
`/usr/bin/id` and verifies its Apple signature and `com.apple.id` identifier
during each preparation.

Homebrew formula launchers for pyenv (full or shims), mise, fnm and direnv require
a core bottle receipt, matching architecture and protected installation chain.
Native formula executables require reviewed bottle member hashes (fnm 1.39.0,
direnv 2.38.2 and mise 2026.11.10), compatible deployment and system loader
prerequisites, and macOS signature verification. The pyenv 2.6.14
libexec tree, bundled rehash hooks and Zsh completion are hash-bound. Custom
hooks, plugin overrides and unreviewed native helpers block qualification. Default
rehash also needs a proven leading pyenv bin directory and no competing pyenv shim.
Full interactive init enumerates commands to generate a shell function and needs
a completely qualified search path. Shims-only init with explicit no-rehash
avoids both lookups. An explicit HOME-relative mise
launcher can link to the qualified installation or match an official standalone
v2025.11.7 or v2026.11.10 executable for the target architecture.
Legacy asdf uses reviewed 0.15.0 files. Modern asdf shims and static Go and uv paths
use the ordinary symbolic PATH contract. Cargo's sourced environment requires the
bounded rustup template and a reviewed native rustup/cargo pair. Guarded nvm
requires a selected, resolved HOME/XDG directory and a reviewed 0.40.3 or 0.41.0
script. Automatic Node activation also depends on project/version and executable
state, so only the qualified `--no-use` variant can be published.

Verify and Check report declaration, PATH operation and initializer predicates.
A match establishes saved structure, placement and required inspected prerequisites.
Future process state, project trust, version-manager downloads and third-party
behavior remain outside this evidence. Virtual environments need independent
recreation. Framework plugin arrays, themes, prompts and completion require the
separate integration contracts.

The release boundaries above come from the provider-owned implementations and
artifacts. [Homebrew shellenv](https://github.com/Homebrew/brew/blob/7.0.15/Library/Homebrew/cmd/shellenv.sh),
[fnm bottle metadata](https://formulae.brew.sh/api/formula/fnm.json),
[direnv bottle metadata](https://formulae.brew.sh/api/formula/direnv.json),
[mise bottle metadata](https://formulae.brew.sh/api/formula/mise.json),
[pyenv init](https://github.com/pyenv/pyenv/blob/v2.6.14/libexec/pyenv-init),
[nvm activation](https://github.com/nvm-sh/nvm/blob/v0.41.0/nvm.sh),
[legacy asdf](https://github.com/asdf-vm/asdf/blob/v0.15.0/asdf.sh),
[mise releases](https://github.com/jdx/mise/releases) and
[rustup's environment template](https://github.com/rust-lang/rustup/blob/1.28.2/src/cli/self_update/env.sh).

### Typed Shell state foundation (B1)

**Implemented; used by Functions Capture, inspection and bounded Restore/Check.**
`modules/shell/state.py` owns the private typed model, codec, structural-evidence
admission and explicit selection pruning. It has no filesystem observation,
process launcher or publisher. Existing whole-file
and capabilities 1–5 readers, limits, predicates, Scripts consent/quarantine and
mutation policies are unchanged. A valid typed snapshot alone does not authorize
restoration; B3 independently qualifies the destination and prepared selection.

The evolution boundary remains `MBT-BUNDLE-1` with additive required feature
`"shell-state": 1`, not Bundle V2 or `shell-aliases:6`. The private snapshot keeps
the existing logical path `generated/shell/zshrc.snapshot`, distinguished by
`MBT-SHELL-STATE-1\n`. B4 admits mixed Alias/Function definitions and independently
approved v5 Script files in this existing schema. New bytes without the required feature are rejected. Legacy
Bundles are never rewritten or silently promoted. Older clients reject the entire
unsupported required feature; B2B-only clients reject typed Restore/Check.

The magic is followed by one strict UTF-8 JSON object. Its exact fields are:

| Field | B1 contract |
|---|---|
| `schema` | Integer `1`; booleans are not integers |
| `semantic_profile` | `shell-semantics-1` |
| `resource_profile` | `shell-resources-1` |
| `required_contracts` | Exact map of kinds used by items **or dependency targets** to integer `1` |
| `sources` | Source-unit records, independent of selection items |
| `loads` | Ordered load occurrences with explicit context and ancestry |
| `items` | Selectable `alias`, `function` or `script` records |
| `dependencies` | Outgoing typed reference evidence, including targets absent from selection |
| `content_refs` | Exact bounded byte references; one per item |

No optional extension bags, saved `qualified`/`eligible` flags or target write
permissions exist. Unknown fields, kinds, versions/profiles, duplicate JSON keys,
non-integer numbers and malformed required contracts fail closed. Variables & PATH
uses the [v2 contracts](#variables--path-capture-b5b). B6A Settings uses the
[v3 contract](#shell-settings-b6a). [Completion](#native-zsh-completion-b6b1) adds v4,
[Starship](#starship-prompt-recovery-b6b2) adds v5 and [fzf and zoxide](#fzf-and-zoxide-recovery-b6b3) add v6.
Changes to shared
semantics or limits require an explicitly supported profile version.
Kind contract `script: 1` versions the new descriptor, not the legacy transfer
policy: its payload validation still uses Scripts v5.

Exact record shapes and rules:

- **Source:** `{id, path, role, size, sha256}`. `path` uses the existing bounded
  portable HOME-relative Shell policy; `role` is `zsh` or `script`. Size/digest
  describe the original source. Source identity is `shell-source:` plus SHA-256
  of UTF-8 `home\0<path>`, independent of bytes. Duplicate/case-colliding source
  paths, including competing content roles, are rejected. No source file bytes
  are bundled merely to retain provenance.
- **Load:** `{id, source, parent, order, context, entry, condition, site}`.
  `context` is `noninteractive|interactive|login|interactive-login`;
  `condition` is `unconditional|conditional|unknown`. A root has null `parent`
  and `site`, and `entry` is `zshenv|zprofile|zshrc|zlogin|manual`; login and
  interactive entries require the corresponding context. A child uses
  `entry: source`, references an earlier parent in the same context, and has a
  half-open byte `site` in that parent's source. Strictly increasing integer
  `order` retains gaps after pruning. Load identity is `shell-load:` plus SHA-256
  of compact JSON `[source,parent,order,context,entry]`. Repeated loads of a source
  remain distinct; cycles/forward references and excessive depth are rejected.
- **Item:** `{id, kind, key, source, loads, content, details}`. Alias and Function
  keys are bounded ordinary ASCII names; Script keys are portable paths. Alias ID
  remains `shell-alias:` plus SHA-256 of its UTF-8 name. Function ID is
  `shell-function:` plus SHA-256 of its name. Script ID remains the v5
  `shell-script:` plus SHA-256 of UTF-8 `shell-script:<path>`. Content changes never
  change item IDs. Repeated definitions of one typed binding are ambiguous, not
  separate selectable items. `loads` names that source's occurrences in load order;
  scripts have no load occurrences. Sources, loads and dependencies are not items.
- **Alias details:** `{mode, span}`, with `mode: ordinary`, exact original byte
  `span` and the B4 literal assignment validator. Global/suffix
  bindings require future explicit contracts. Bytes are never reformatted.
- **Function details:** `{span, body, name, parser_profile}`. All spans are
  half-open byte offsets in the original source; `parser_profile` is
  `zsh-default-1`. The unit must be at most 64 KiB, its name bytes must match `key`,
  and its name/body must fit the unit at UTF-8 boundaries. B1 represents one named
  outer unit per item, including complex bodies. Overlapping units in one source
  are rejected; nested, anonymous and multiple-binding units are not independent
  items. Conditional activation is not inferred from structural evidence.
- **Script details:** `{mode, managed, consent, quarantine}`. `consent` must be
  `file-transfer`; it records Capture transfer scope and never grants Restore
  consent. The codec reuses the v5 validator for bytes, language, paths, mode,
  ownership observation and exact quarantine record. It never adds execute bits,
  drops quarantine or rewrites the separate script payload.
- **Dependency:** `{owner, target, relation, phase, evidence, site}`. `owner` must
  be a saved item. `target` is `{id, kind, key}` with a validated typed identity;
  its item need not be selected. Supported relation/target/phase tuples are
  `calls/function/invocation`, `expands/alias/parse` and
  `executes/script/invocation`. `evidence` is `static-reference|unresolved`.
  A static reference requires a bounded original-source `site` within its owner;
  unresolved evidence may have a null site. Duplicate/conflicting edges are
  rejected. Reference evidence is neither proof of runtime execution nor an
  unconditional prerequisite; an empty edge list does not prove independence.
- **Content reference:** `{id, member, offset, length, sha256}`. ID is
  `shell-content:` plus SHA-256 of the owning item ID. Aliases/functions occupy
  contiguous, non-overlapping slices of one `generated/shell/definitions.data`,
  in canonical item order. Scripts retain exact v5
  `generated/shell/scripts/<legacy-script-hash>.data` members with offset zero.
  Exact lengths, UTF-8/NUL admission, hashes, member ownership and the complete
  member set are checked. Gaps, trailing/unreferenced bytes and extra members fail.

Source hashes and load sites are private provenance claims: omitted full source
bytes cannot be reconstructed or authenticated from them. `function_evidence`
consumes a bounded result from the existing helper with successful process exit,
exact source digest/length, supported schema/profile, bounded counters and validated
definition/name/body/parent ranges. It returns the selected original bytes and
structural details. It never launches a parser or Shell, infers eligibility, or
certifies stored evidence as authentic. The future caller owns bounded process
transport and fresh source observation under the [parser interface](../core/SHELL-PARSER.md).

`assemble` constructs canonical records; `decode` and `encode` enforce the same
validation. Serialization sorts object keys and emits compact ASCII-escaped JSON
plus LF; source bytes stay outside JSON. Items, sources and content refs sort by ID;
loads retain execution order; edges sort by `(owner, relation, target.id, phase)`.
Decoding rejects incorrectly ordered arrays; JSON whitespace/key order may vary and
are canonicalized on encoding. Definition-blob order is not activation order.

`select` accepts explicit existing item IDs only, rejects duplicates/unknown IDs,
and retains selected content plus the minimal source/load ancestry and outgoing
dependency evidence. It never selects a dependency implicitly. It repacks definition
slices without changing their bytes, removes unselected Script members and updates
contracts/refs deterministically. An empty selection produces an empty private
state, not permission to publish or restore anything.

The initial bounded codec profile is independent of legacy limits:

| Resource | B1 limit |
|---|---|
| Manifest including magic | 1 MiB |
| JSON nesting / value-and-key nodes | 16 / 65,536 |
| Zsh source / aggregate observed Zsh source bytes | 128 KiB / 2 MiB |
| Zsh source units / Script source units | 128 / 128, independent budgets |
| Load occurrences / load depth | 512 / 16 |
| Alias + Function items / aliases | 512 / 256 |
| Definition unit / aggregate definition payload | 64 KiB / 2 MiB |
| Dependency edges | 4,096 |
| Scripts | Existing v5: 128 files, 1 MiB/file, 16 MiB total; original metadata rules |

All limits apply simultaneously; a manifest/aggregate budget may bind before a
count limit. No silent truncation is allowed. No production Bundle entry/member,
48-MiB aggregate, Protocol or Native selection budget is widened by B1. Aggregate
codec performance on minimum macOS/physical Intel remains unqualified.

Records, source paths, names, digests, manifests and payloads remain private.
`ShellState` has a content-free representation. Failures expose only
`shell_state_` plus `schema_invalid`, `unsupported_contract`, `resource_limit`,
`identity_invalid`, `reference_invalid`, `content_invalid`, `ambiguous_record`,
`parser_invalid` or `selection_invalid`; no raw source or nested exception text
belongs in ordinary diagnostics. This codec emits no logs/events or public inventory.

### Read-only Functions observation (B2A)

**Implemented; reused by the bounded B2B Capture and B3 Restore/Check adapters.**
Functions observation requires macOS **14.4+**, positively established launch-constraint
enforcement, and the [protected parser caller](../core/SHELL-PARSER.md#core-caller-b2a).
On 14.0–14.3 or without enforcement evidence it fails closed with
`shell_observation_functions_unavailable` before source reads;
missing Functions are never presented as a successful complete observation.
The overall application minimum remains 14.0 and Aliases & Scripts v5 remains
available under its existing contract.
`modules/shell/observe.py` exposes `observe(home, parser, zdotdir=None, contexts=...,
cancelled=...)` to trusted Core callers. The result contains a private B1 snapshot,
private source outcomes and fixed diagnostic/uncertainty codes. It creates no
generated configuration, Bundle, logs or public inventory. Neither observation nor
structural success authorizes restoration. Aliases & Scripts v5 remains unchanged.

Source reads reuse `sources.file_state()` and the existing HOME, parent, ownership,
symlink, hardlink, permissions, ACL, flags, pending-publication and compiled-source
guards. All read and missing sources are checked again before return; changed bytes
or identity invalidate the entire observation. Unsafe sources contribute no items.
Source outcomes distinguish `missing`, `unsafe`, `unsupported`, `ambiguous`, `partial` and
`observed`; these are private observation results, not new serialized item kinds.

The bounded outer profile accepts comments, ordinary named function units,
existing validated alias declarations and standalone literal `source`/`.` paths
qualified by the existing HOME-relative reference policy. Complex function bodies
are opaque exact bytes, including nested constructs and heredocs; their contents
are never evaluated. Admitted CRLF and UTF-8 byte offsets are preserved. Outer-line
extraction uses LF boundaries only; a bare CR inside a comment cannot introduce a
source command or ZDOTDIR assignment. The pinned grammar accepts the corpus's
interior-CRLF form but rejects CRLF after a closing
function unit; rejection never triggers normalization or a parser fallback. Dynamic/conditional
outer statements, quoted/computed bindings, arbitrary commands, anonymous invocations and unsupported source
forms make that source opaque in the default strict target-observation profile.
Capture opts into the independent-declaration profile described under
[B4](#unified-aliases--functions-b4); source safety and native parser admission are unchanged.
Nested definitions and multiple-name units never become independent items. Repeated
definitions, conflicting bindings, observed alias/name collisions, source cycles,
case-colliding sources and repeated loading within one context remain ambiguous in
the strict profile; Capture's narrow equivalent-Function exception is specified in B4.

The explicit `zdotdir` argument can select a qualified directory inside HOME;
ambient process ZDOTDIR is ignored. A single literal HOME-relative ZDOTDIR assignment
in the initial `.zshenv`, preceding function/source/alias statements, may redirect
later startup files. Other redirects remain unsupported or ambiguous. Observation
retains standard startup order for separately identified `noninteractive`,
`interactive`, `login` and `interactive-login` contexts, and depth-first literal
source relationships with exact call-site spans. One physical definition may have
one occurrence in each context. Item IDs remain B1 name identities; load IDs and
ordering use the B1 contract. Only contributing sources and load ancestors enter
the snapshot; missing/rejected source outcomes remain private alongside it.

These contexts are hypothetical, not observations of a live Zsh session. System
startup files, inherited bindings, options and external configuration are unobserved;
every load has `condition: unknown`. Function calls, parse-time alias expansion,
script invocation/transfer consent and activation remain explicitly unresolved.
No dependency edges are invented from body text, and an empty dependency array
does not prove independence. Incomplete source relationships retain uncertainty;
the Capture adapter retains this context in preparation, even when independently
qualified declarations can be saved. Bundled load conditions remain unknown.

Observation uses B1's 128-KiB source, 2-MiB aggregate source, 128-source, 512-load,
16-level load-depth and 512-definition limits (including non-selectable structural
units). Missing/rejected source attempts count toward the source limit. Aggregate
admitted parser responses are limited to 1 MiB; candidate occurrences to 2,048 across four
contexts. A 30-second operation deadline and cancellation are checked between
bounded reads, parsing and assembly; ordinary filesystem calls are not a hard
kernel-I/O deadline. The [private parser caller](../core/SHELL-PARSER.md#core-caller-b2a)
owns bounded transport and process cleanup. Only fixed `shell_observation_*` errors
and `Observation.codes` belong in ordinary diagnostics; source paths, names, bytes,
digests, detailed outcomes and raw helper output are private.

### Functions Capture & Bundle (B2B)

**Implemented for production Core Capture and validated read-only Bundle inspection.**
`modules/shell/capture.py` connects the existing observer/codec to Protocol V1
Capture. It adds no filesystem discovery, Shell interpreter or process manager.
Scan (`capture_prepare` with null selection) exposes individually qualified
`shell-function:<sha256(name)>` items in `shell-zsh`. Labels contain validated names;
source paths, bodies, per-source hashes and parser responses remain private.
The additive `shell_functions` result reports observation status, fixed codes,
unresolved dependency/activation qualifications and `restore_supported: true`.
This advertises the B3 workflow, not eligibility of a particular target or definition.
Observation failure or an unavailable helper is not proof of absence.

Functions require explicit `selection.items.shell-zsh` IDs. Category selection
keeps its legacy meaning and never opts into Functions. B4 accepts arbitrary explicit
Alias/Function subsets with stable distinct IDs, including all eligible items. Selected
Scripts join the typed snapshot only through existing independent v5 consent. Other
domains can accompany these definitions. Legacy-only
Capture preserves whole-file snapshots, capabilities 1–5 and existing independent
Scripts consent, quarantine, mode and payload limits. No automatic migration occurs.

Prepare and Execute each observe source files and invoke the protected parser.
Only individually qualified declarations with a supported portable Restore order
are admitted. Unrelated rejected startup statements remain outside the saved scope;
ambiguous bindings and unsafe sources contribute no eligible items. This does not
prove live activation. The prepared ID binds private source
bytes/identities, missing-file observations, full typed evidence and the trusted
parser manifest anchor. Execute checks that ID before staging selected definitions,
then repeats observation after validation/secure packaging and immediately before
Bundle packing. Changed sources, newly appearing startup files or changed parser
evidence prevent publication. This is a bounded observation, not a filesystem lock
over the user's future edits. B1 selection prunes unselected definitions, content,
sources and load ancestry without implicitly selecting dependencies.

Bundle V1 uses required feature `{"shell-state":1}` plus
`generated/shell/zshrc.snapshot` (`MBT-SHELL-STATE-1`) and
`generated/shell/definitions.data` when definitions are present. Independently selected
Scripts retain v5 members under `generated/shell/scripts/`, mode, quarantine and limits.
Pruning removes unselected payloads; a Script-only typed subset needs no definitions member.
Exact manifest membership, per-member size/SHA-256, B1 content references,
schema/ordering and resource profiles are validated. Definitions are capped at 2 MiB,
the typed snapshot at 1 MiB; existing archive limits and legacy Scripts limits remain.
Unknown/boolean feature versions, missing/extra content, malformed spans or integrity
mismatches are rejected. Existing Protocol request bounds still limit each explicit
selection; there is no unbounded bulk-selection channel.

Inspection returns counts, the required feature, `restore_supported: true` and
individual typed requirements in the existing Restore selection inventory. This means the
B3 workflow is available; fresh target qualification still decides each item.
Capture validates typed bytes directly and excludes this domain from its legacy
dry-run projection; Capture itself never reports a Function matching or verified.

### Functions Restore, Verify & Check (B3)

**Implemented for bounded Core workflows.** `modules/shell/functions.py` reuses
B1 decoding/selection, the B2A observer and protected parser, and the established
`sources.py` append publisher. It adds no Shell evaluation, source discovery engine
or process supervisor. Bundle selection retains each `shell-function:` identity;
pruning includes only chosen definitions and necessary private provenance.

Restore prefers a standard HOME `.zshrc`, or an already qualified literal source chain
rooted there. Saved and observed chains must agree in both interactive contexts; an
absent direct `.zshrc` may be created. If that original structure is unavailable,
the [B4 portable destination](#unified-aliases--functions-b4) reconstructs only selected
declarations, without recreating original directories or initialization. Unsafe,
externally managed, redirected or incompletely observed target startup remains blocked.
Encoded dependency requirements also block this slice.
An unrelated ordinary alias is not evidence that a Function expands it. Opaque function bodies are preserved, not analyzed into an
independence or successful-execution claim. Unknown external options, system startup,
function calls and activation remain unknown even for a matching definition.

Preview is read-only. Each item is matching, missing/planned, conflicting or unverified.
Matching requires the exact definition bytes, named structural spans and qualified
source/load context. Read-only conformity is evaluated before publication suitability:
an already satisfied definition does not require a writable original or managed
destination. Restore/Check use the same independent declaration observation as Capture,
including qualified equivalent Function occurrences. Original-source matches retain
the saved canonical path/load chains and relative selected declaration order; unrelated
earlier initialization remains outside scope. Unresolved source relationships and
later dynamic overrides cannot establish a match. All physical observations still
bind preparation freshness, and publication retains its stricter destination guards.
Same-name differences, non-equivalent duplicate bindings and alias collisions
never become overwrite plans. Unsupported/unsafe context remains blocked, not missing.
The protected launch gate runs before target source reads; unproven enforcement yields
`functions_unavailable`. API presence alone never enables this workflow.

Execute requires the existing approved prepared-plan ID. Fresh preparation binds
Bundle bytes, pruned selection, parser anchor, all observed source identities/bytes
and missing-file observations. All selected Functions must qualify before configuration
publication. The publisher rechecks that evidence before staging and immediately before
atomic publication, preserves unrelated bytes and supported metadata, and reuses its
existing pending fence/displaced-file preservation on uncertainty. It never overwrites
a conflicting definition or rolls back a competing edit. The only new source relationship
permitted is the qualified B4 managed-file startup connection, covered by approval.
Post-publication observation must match; repeat Restore is a no-op. Cancellation uses
existing Core process ownership and publisher recovery semantics.

B1/B2A byte, source, load, nesting and item budgets remain unchanged. Each preparation
has a 60-second deadline covering observation, saved-definition admission and candidates;
each candidate source is at most 128 KiB. Bundle integrity alone is insufficient:
the trusted parser revalidates each saved definition and its relative name/body spans,
then the entire append candidate. For schema 1, up to 32 saved functions from
one source can share a protected launch within one plan. Each must occupy
exactly one outer statement and one complete named definition at its expected
byte range. Without that boundary evidence, Core checks units individually.
Parser failures remain fail-closed. Definitions remain byte-exact, including qualified
UTF-8/interior CRLF; only separating LF bytes are appended outside definition spans.
Prospective aggregate source bytes, structural declarations (including nested units),
parser-output bytes and loads are checked before the first publication.

Verify and read-only Bundle Check use `function_definition` with stable Function IDs.
Match means exact saved definition/source-state reconstruction; missing, differing and
unverified remain distinct. When observation succeeds and only bounded declaration
coverage or runtime activation remains unknown, Preview emits
`information / shell_activation_unknown`. Check retains `resolved / partial`
coverage with an `info` diagnostic. Each selected item keeps its own outcome.
An independent source observation failure, such as an unresolved load, retains
`partial_source_coverage` and a scope warning.
This resolves selected conformity, not runtime activation. It adds no requirement,
warning, readiness blocker or attention count. Any unresolved selected predicate,
conflict or genuine source/dependency limitation retains its actionable evidence.
The structured
`shell_functions` qualification reports `activation: unknown`, `dependencies: unknown`
and `execution_tested: false`; no function is invoked and no successful execution is
claimed. Only fixed reasons and opaque IDs enter ordinary diagnostics. Representative Native
visual/real-Mac, independent syntax/native robustness and platform/signed-release qualification remain
separate gates. Aliases & Scripts v5 and historical whole-file workflows are unchanged.

### Unified Aliases & Functions (B4)

**Implemented for mixed Core and Native workflows.** The observer optionally admits
ordinary aliases through a literal assignment validator and exact parser-backed
source envelope. Capture also admits independently qualified declarations beside
unrelated `eval`/command substitutions, assignments/exports and option initialization.
The native parser must accept the complete source. A private lexical projection
replaces complete outer function spans with unique inert declaration markers; the
existing bounded alias classifier proves unconditional statement positions. Neither
projection nor original source is executed. Definition bytes/spans never change.
Conditional/pipeline/substitution positions, explicit binding mutations, conflicting
names, overlapping units and unsafe sources remain excluded. Dynamic/conditional source relationships are not
invented; their exclusion remains explicit alongside eligible declarations. Legacy-only inventory/selection retains its
existing path; no stored legacy snapshot is silently migrated.

A typed Alias uses one ordinary name and one single-line quoted value (up to
2,048 characters). Inside that literal value, escapes, quoted arguments, pipes,
separators, redirections and deferred expansions can travel byte-exact. A
double-quoted assignment must keep expansion inert at declaration time. The
observer excludes computed names, concatenated or load-time-expanded values,
sensitive content and ambiguous positions. Explicit Script selection still checks
source-file exclusions. A complex source operand that cannot be resolved safely
can block combining that declaration with a Script. Runtime command availability
is outside the definition predicate.

Capture can return an optional `shell_functions.excluded_aliases` map for
unambiguous, safely displayable names with fixed reasons (`literal_required`,
`restricted_content`, `unsupported_mode`, `unsupported_position`, `unsupported_declaration`). These records carry no selection
IDs or payloads. `alias_scope_unresolved` reports unresolved declaration scope
without estimating names or counts.

Capture can coalesce equivalent physical Function definitions (including repeated
loads of one file) into one logical `shell-function:` item. Every physical mention
must be an admitted single named outer Function, with identical exact bytes, parser
profile and relative definition/name/body spans; Alias collisions and unadmitted
same-name bindings reject the group. All relevant sources/loads must be safely
observed, without unresolved, conditional, cyclic or shadowed source relationships.
Unreadable or unresolved known sources cannot be discarded to make a readable peer
appear unique. Unadmitted alias/function binding syntax also blocks equivalence.
In each context, no other outer statement may intervene between equivalent copies
except a qualified literal source edge: alias/option/environment changes cannot be
assumed harmless to definition-time semantics. Explicit evaluation or binding
mutations after the first copy also reject equivalence. Earlier unrelated initialization
remains excluded; this qualifies a transferable declaration, not live runtime equivalence.
The bounded barrier check reuses B1 source/load ordering and fails closed at its
2,048-event limit. Typed Restore/Check reuse this qualification for existing
definitions; legacy alias duplicate-binding policies remain unchanged.

The first physical occurrence in deterministic startup/source traversal is canonical
only if that source/span occurs in every relevant context. One load per context and
one exact payload enter the existing B1 item, without changing IDs or schema. All
physical source bytes/metadata and the complete load traversal remain private and
freshness-bound through Prepare/Execute, including copies omitted from the Bundle
recipe. A changed second copy invalidates preparation even if canonical bytes are
unchanged. Restore publishes one declaration through the existing qualified-source
or managed-file strategy, never redundant files/hooks solely to reproduce duplicates.

The typed adapter constructs one candidate and one protected publication per source
for all selected aliases and functions. Original definition bytes and relative selected
order are preserved; an append that would reverse retained definitions or cross a saved
selected load site is blocked. The complete candidate is parsed before publication.
For original-source appends, ownership checks cover the destination and its saved
load chain. An independently managed sibling source remains read-only and contributes
to conflict and freshness checks. When unrelated startup initialization is opaque,
Core reparses the proposed append against the frozen observed sources and requires
exact selected definitions, order and load chains before planning a write.
Unselected bytes and competing definitions are preserved. Typed Alias and Function
Match proves declarations, not availability of invoked tools, operands, services or
environment. Explicit dependency records still block unresolved restoration; absence
of such records is not proof of independence. Legacy capabilities 1–5 retain their
existing tool/path/dependency predicates. Alias presence does not prove runtime expansion.

When original source relationships cannot be reused, the portable destination is
`~/.macseed-shell-definitions.zsh`, with the exact `# Macseed portable definitions 1`
header and one literal `source "$HOME/.macseed-shell-definitions.zsh"` appended to a
qualified standard `.zshrc`. The existing publisher writes definitions before startup
integration. B1 load-site/source-span order is projected into a deterministic order
consistent across saved contexts; contradictory ordering is rejected before Capture.
No original initialization or arbitrary source directory is recreated. An existing
destination must have the exact header and a qualified declaration-only envelope;
the header alone does not authorize connecting dormant unselected declarations.
Qualified exact definitions already satisfied at their original source require no
managed-file publication. Competing definitions outside a proposed managed
destination remain conflicts. Existing safe bytes
are preserved, and an append cannot reorder retained selected declarations.

The ordinary prepared-plan approval and Native Rebuild confirmation authorize these
file/startup changes. Check requires exact declarations, relative order and the single
qualified interactive/interactive-login connection. A detached definitions file is
not Match. Interrupted publication retains safe evidence without rollback; fresh
inspection can complete a selected-only interrupted connection. Repeat Restore is
a no-op. All source, parser, aggregate, cancellation and publisher guards still apply.

Explicitly approved Scripts use the existing v5 validator/publisher, not the source
writer. The native observer's qualified file map supplies source safety for file-only
v5 plans alongside complex Functions; legacy observation defaults remain unchanged.
Observed source files cannot be transferred as Scripts. Restore requires separate exact
Script approvals. A Script carrying a source-manager marker may be created at a safe
missing destination. Create-only publication rechecks the destination and verifies the
staged bytes and metadata. Existing conflicting or manager-owned targets remain protected. Selecting definitions never selects or installs referenced dependencies.
Verify/Check retain `alias_definition`, `function_definition` and `script_file` identities.
Typed scope follows the source observation rules above. A missing, conflicting
or unverified item contributes its own result. Runtime activation and dynamic
startup remain unverified.

Native uses one Aliases & Functions parent with None/Partial/All states. All-selected
item mode keeps explicit IDs; compact selection remains enabled for other domains and
actual legacy whole-file Shell state. Capture Confirmation counts both kinds within the hierarchy. Unavailable or
unsupported Functions are explained without source details. When declarations qualify
alongside excluded initialization, one coverage message describes the excluded scope;
it does not label qualified Functions unavailable. Scripts remain a separate
consent scope. Optional Check names are bound to their kind-specific SHA-256 identities;
invalid/missing names use neutral labels. See [Desktop](../DESKTOP.md#check-environment-status).

### Historical whole-file snapshots

`config/generated/shell/zshrc.snapshot` retains the `MBT-ZSHRC-1` reader: `status`,
`reason`, `length`, `sha256`, separator `---`, then exact bytes for `eligible` state.
Absent/excluded states contain no payload. Existing hazard reasons remain
`external-owner`, `sensitive-content`, `portability`, `dependency` and
`unsupported-source`. Known hazards include credential assignments/URLs, absolute
user/Homebrew paths, sourced files, `eval` and substitutions; a marker alone does
not prove external dotfile ownership. Symlinks and unsupported source types remain
excluded. Read failures preserve previous generated state. Snapshot mode is `0600`.
Historical eligible snapshots retain byte comparison and absent-target-only Restore;
identical regular targets keep their mode and differing files are never replaced.

### First-generation alias compatibility

The same generated path can contain `MBT-ZSH-ALIASES-1` followed by strict JSON:
`version: 1`, `coverage: complete|partial`, and an ordered `aliases` array of
`{name, statement}`. First-generation Capture recorded partial coverage. The bounded
contract accepts at most 256 independent definitions in 64 KiB, with ordinary ASCII
names and one literal single- or double-quoted command per definition. Alias bodies
are at most 2048 characters. Quotes, comments and supported escaped newlines are
recognized structurally; the supported statement and command text are preserved,
without execution or HOME/prefix rewriting. Only names and opaque requirement IDs
cross public inventory/status boundaries; command text stays in the private Bundle.

The first grammar excludes global/suffix/dynamic aliases, duplicates, redefinitions,
removed aliases, aliases depending on other alias names, compound command bodies,
substitutions, credential-like values and machine-specific absolute paths. Definitions
inside conditionals, functions, groups or multiline tests are not extracted as
unconditional requirements. Here-documents, ambiguous/unterminated syntax and
unsupported alias-command mutation fail closed. Static secret checks cover known
forms; they cannot prove that arbitrary user configuration contains no private data.
Unrelated complete `source`, initialization, function or variable statements can
remain excluded without discarding otherwise supported top-level aliases.

Bundle remains `MBT-BUNDLE-1`; alias payloads require the additive manifest feature
`"shell-aliases": 1`. Existing Bundle/snapshot readers remain available, and older
clients reject this unknown required capability rather than interpreting it as a
whole-file snapshot. Strict schema, bounds, unique names and declaration validation
apply at both producer and consumer boundaries. Selection narrows the payload in
saved order through Core; aliases are individually selectable under `shell-zsh`
without new categories or Blueprint section formats. CLI's existing whole-category
selection includes all saved aliases.

Preview, Verification and Check use one `alias_definition` requirement per selected
alias. Matching compares the supported literal command value; missing, differing
and unverified are distinct. Partial source coverage remains a separate diagnostic,
never an additional matching alias. No whole-file aggregate is counted alongside
alias requirements. These results prove saved declarations, not that a running
interactive shell loaded them, that an external command exists or that all startup
options/dependencies are portable.

Capability 1 creates a missing `.zshrc` only after existing explicit approval and fresh
Core preparation. It writes selected declarations in order to a private staging
file, fsyncs and uses no-clobber publication; an intervening target is preserved.
Owned HOME/ancestors, regular files, permissions, ACLs, links and stable observations
are checked without evaluating content. Existing user files may retain macOS
`UF_TRACKED` document identity metadata during reads; other flags fail closed, and
private snapshots require no flags. Existing matching definitions are no-op;
a differing alias is a conflict. A missing alias in an existing file is Missing in
Check but blocked in Preview: this slice does not append, merge, back up or replace
user-managed configuration. Unsafe/unobservable state is unverified, never absence.
Operation-wide blockers cannot produce planned alias actions. Post-publication
uncertainty remains an error with mutation evidence; no automatic rollback occurs.

In capability 1, alternate `ZDOTDIR`, known startup-location/options redirects and
compiled startup files block qualification. Other startup files are inspected only for these bounded
prerequisites; their contents are not captured. Zsh's actual
[startup order](https://zsh.sourceforge.io/Doc/Release/Files.html) distinguishes
`.zshenv`, login `.zprofile`, interactive `.zshrc` and login `.zlogin`, with `ZDOTDIR`
and RCS options affecting loading. [Grammar and quoting](https://zsh.sourceforge.io/Doc/Release/Shell-Grammar.html)
and [alias semantics](https://zsh.sourceforge.io/Doc/Release/Shell-Builtin-Commands.html#index-alias)
inform this conservative subset; inspection does not execute those startup paths.

### Source-aware aliases (capability 2)

Capability-2 source payloads use `MBT-ZSH-ALIASES-2`, `version: 2`, partial coverage,
four ordered startup `roots`, and ordered alias records containing `name`, exact
supported `statement`, portable `source`, `chain` and positive `order`. Bundle V1
requires `"shell-aliases": 2`; capability 1 and historical whole-file readers retain
their original meaning. A Bundle contains one Shell representation, preventing
whole-file/item-level overlap. Requirement identity remains SHA-256 of the exact
alias name; source nodes never become extra Match or Planned requirements.

Capability 2 accepts names matching `[A-Za-z_][A-Za-z0-9_.-]{0,63}`, including dotted
names. The literal single- or double-quoted command and original statement bytes
remain unchanged. In addition to the original command forms, it accepts bounded
HOME-relative command/argument references and inert `source`/`.` aliases with exactly
one HOME-relative operand. `$HOME/` and `${HOME}/` references require an outer
single-quoted alias value so they remain literal until invocation; unquoted `~/`
inside the value is also supported. Inner double quotes can protect a HOME-relative
path containing spaces. Path components remain bounded ASCII, with no empty,
leading/trailing-space, traversal or `.git` components. Quoted tildes are not
interpreted as HOME references. Arbitrary parameters, substitutions, compound
commands, sensitive literals and nonportable
absolute paths remain excluded. No captured alias body is executed during any
Macseed operation. Previously accepted literal forms retain their reader meaning;
the extension does not reinterpret literal operands as portable dependencies.
Capability 1 retains its original name/command grammar.

Discovery inspects `.zshenv`, `.zprofile`, `.zshrc`, `.zlogin`, an explicitly qualified
HOME-contained environment ZDOTDIR, or one literal HOME-relative ZDOTDIR assignment
in the initial `.zshenv`. Static unconditional `source` and `.` accept explicit
`$HOME/`, `${HOME}/`, unquoted `~/`, or literal absolute paths under the exact current
HOME boundary. Only that observed HOME prefix becomes portable source provenance;
the original source statement and alias command bytes are never rewritten. Other
users' paths, HOME-prefix lookalikes and traversal are rejected. No cwd/PATH lookup
or directory crawling occurs. Nested references are bounded
by depth 8, 32 files, 256 KiB total input, 64 KiB per file/snapshot, 512-character paths,
128-character components and 256 aliases. Repeated references/cycles, compiled files,
ambiguous startup redirection and unsafe parents fail closed.
Paths containing spaces require quotes; an unquoted multiword `source` operand is
not interpreted as one path.
Unrelated unsupported statements can retain independent declarations with incomplete
coverage; conditional declarations, duplicates/overrides and known function/alias
dependencies are not promoted to supported requirements.
An unconditional literal absolute HOME-contained source can still be inspected after
unknown initialization because resolving that path needs no variable expansion.
This proves a static declaration/source relationship, not that a running shell
reached it. Unknown initialization continues to block automatic writes; conditional
source relationships and uncertain HOME-relative expansion remain unqualified.

Owned, safely readable sources under Git/dotfile management can supply declarations
for Capture and Check. Management markers and file comments do not authorize
changes: creating or modifying alias source files in managed directories, or adding
to files marked as managed/generated, remains blocked. Matching declarations are
read-only no-ops. Parent identities and observed directory management markers join
the private freshness evidence; permissions, ACLs, file flags, link restrictions,
observation bounds and selected-only serialization remain in force.

Detection and Capture eligibility are separate claims. A named alias declaration
can be present in an inspected source yet excluded by the current supported name
or command grammar, portability/privacy checks, dependency ambiguity or source
qualification. Only qualified declarations become selectable requirements and
contribute to item counts; excluded definitions remain part of incomplete coverage.
The existing `source_partial` Capture reason and `partial_source_coverage` diagnostic
describe that boundary without exporting excluded command text or creating extra
requirements. Absence from the qualified set does not prove absence from the shell.

Runtime `whence` evidence identifies command types for that session only. It cannot
establish a definition's source chain, loading order, portability or eligibility.
Functions are not aliases; commands absent from a session are not invented as
requirements. Diagnosis reads qualified source files as data and never executes
startup files. Expand supported cases only from source evidence and focused tests;
do not infer a parser defect from runtime names alone. Preserve the
[accepted Shell UI](../DESKTOP.md#check-environment-status) as coverage grows.

Check compares selected declarations at their qualified source and chain. Missing
relationships, unsafe observation and ambiguous names are Unverified, not absent.
Matching alias results remain independent of the partial Shell coverage warning.
This establishes textual declarations, not effective interactive startup behavior.

An alias that invokes a HOME-relative script or `source`/`.` carries a runtime
prerequisite derived from its validated command. That reference is not a startup
edge: Discovery does not traverse its contents, and Capture never copies the script.
Metadata observation requires owned, qualified parents and a regular owned file,
safe permissions/ACLs/flags, one link and, for direct execution, owner execute
permission. A Git/dotfile-management marker alone does not disqualify an otherwise
safe existing dependency: this is metadata-only observation, without mutation of
the dependency or manager resources. Missing dependencies remain missing; unsafe
owners/permissions/ACLs/flags, symlinks, hardlinks, compiled source alternatives and
unobservable state remain unqualified. Parent and management-marker observations
are bound alongside the dependency file metadata. These checks establish bounded
local availability only, not matching script contents, trusted behavior or runtime
usability. The alias declaration and referenced script are separate claims.

Missing/unqualified runtime prerequisites add the existing `dependency_unavailable`
diagnostic to the same partial-coverage record. A matching alias remains Match;
dependencies add no items or counts. New insertion is blocked until prerequisites
qualify, except an inert reload reference to the source file already authorized for
creation. Scripts, source links and prerequisites are never installed implicitly.
Dependency metadata participates in Prepare/Apply freshness checks; completed
matching declarations remain an honest no-op even when coverage needs attention.

Rebuild can create an absent qualified file when its parent and source relationship
already exist, or add selected missing independent aliases to an existing file only
when the inspected graph is closed and statically supported. Missing unselected
source dependencies, unknown/dynamic statements, conflicts and ambiguous definitions
block the selected mutation scope. Source relationships and directories are never
created implicitly. Added declarations preserve selected order; the exact existing
bytes remain an immutable prefix, with a required newline boundary if necessary.
Conflicting definitions are never replaced. Older capability-1 snapshots still use
absent-`.zshrc` creation only; they do not silently acquire insertion semantics.

Preview checks atomic publication support on the destination volume before proposing a source write. For missing parent directories, it qualifies the existing parent where creation would begin.

Core binds private source-file observation digests into fresh Prepare/Execute identity,
including comments and inode changes. Publication rechecks source evidence and pinned
parents, stages privately, preserves existing mode/group and bounded extended
attributes, uses full fsync and Darwin no-clobber creation or atomic exchange, and
verifies both published data and the displaced predecessor. Existing-file additions
reject ACLs and all file flags; read-only matching accepts the qualified UF_TRACKED
case. Other permissions/ownership/link/metadata uncertainty blocks publication.

Atomic exchange is not inode compare-and-swap: a last-gap concurrent writer is detected
by inspecting the displaced predecessor. Both versions remain in an owned private
`.macseed-shell-pending-*` directory on uncertainty; no rollback or deletion follows.
After a successful exchange and displaced-file verification, Core renames the
pending directory to `.macseed-shell-predecessor-*` beside the target. It retains
the original inode and observed copy. A private `publication.json` binds a
verified exchange to its publication ID, relative target, parent, original and
published inode metadata. Supervised Rebuild also records its operation owner.
These originals can hold unique user data or metadata and stay available for
recovery. Historical predecessors without an owner receipt remain untouched.

For a new file, the workspace has no displaced original. A private directory
attribute and the collecting operation's register bind the empty workspace to
the published target. Only that owner, after successful execution, complete
reporting and full selected Verification, can release it. Core rechecks target
and workspace identities, permissions, directory attributes, absence of any
extended ACL and pending siblings.
A changed target, incomplete verification, additional file or foreign attribute
preserves the workspace. There is no age-based expiry or HOME-wide cleanup.
For read-only inspection of a single retained publication, run
`python3 -B modules/shell/sources.py --inspect-predecessor <HOME-relative-target> <publication-id>`.
The result contains a fixed reason code. Pending evidence blocks fresh writes
until separately reconciled. Multi-file work is not transactional:
a later failure retains completed changes and reports mutation/Verification honestly.
No operation modifies real developer dotfiles during fixture validation.

### Selected recovery (capability 3)

Declaration/legacy wrapper Capture uses `MBT-ZSH-ALIASES-3` and Bundle V1's required feature
`"shell-aliases": 3`. It preserves the v2 alias grammar, identities, exact declaration
bytes and portable source chains, adding a bounded `layout` and optional `scripts`.
Layout records contain HOME-relative paths, ordered selected alias/source entries,
observed management evidence and whether the source slice is statically closed.
Selection prunes unselected declarations, edges and script payloads together. Readers
validate the complete traversal against saved chains/order; malformed, cyclic,
extra or inconsistent entries fail closed. Total snapshot limits remain 64 KiB.
Capabilities 1/2 and historical whole-file snapshots keep their previous contracts.

For closed, qualified slices, Rebuild creates missing HOME-relative directories with
mode `0700`, source files with `0600`, and normalized static
`source "$HOME/relative/path"` relationships. Only selected definitions and their
required relationships are reconstructed; arbitrary initialization and original
whole-file content are not transferred. Existing files keep their exact byte prefix,
mode/group and supported metadata. Existing selected relationships must be an ordered
prefix that can safely be completed by appending. Conflicts, reordered relationships,
unknown target initialization, unsupported metadata and unsafe paths block changes.
A narrow exception permits creating a missing default `.zshrc` with selected
independent standard commands (including ordinary `ls` display/sort flags), even
when unrelated initialization in the original source was excluded. This never
copies or runs that initialization, inserts a source edge, changes an existing
file, or qualifies a mixed selection containing dependent aliases. Partial
coverage remains explicit.
Connecting a dormant existing file is allowed only when its entire static content
is the selected slice; unknown code cannot be activated by adding a source link.
Qualified alternate ZDOTDIR can be observed, but reconstructing its assignment is
not part of this slice: the target startup location must already match.

Dependencies and leaf files publish before the startup relationships that activate
them. Prepare binds source/dependency/ancestor observations and installed-tool
metadata; Execute recomputes them before publication and Apply rechecks again.
Publication uses the existing no-clobber/exchange and retained-predecessor machinery.
Multi-file work is not atomic. An interrupted attempt can retain directories, files
or pending evidence; it reports uncertainty and never deletes or rolls back user
state. A later inspection must qualify retained state before retrying.

### Opaque executable files (capability 4)

Executable transfer is **default off**, separately from alias selection. Scan uses
only the existing static source graph and dependency metadata: portable paths,
stable file IDs, associated alias IDs and freshness observations. Several aliases
share one candidate. No HOME crawl, dynamic inference or recursive script discovery
occurs. Unknown dependencies remain incomplete coverage. Existing source management
and ancestor evidence remains bound to preparation; no Git ownership is bypassed.

Selecting an individual file or accepting the existing parent Include dialog
explicitly authorizes reading that exact file set. Desktop automatically invokes
`capture_script_inspect`, shows **Checking…**, and prevents final Prepare until it
finishes. There is no manual inspection action. Qualified files remain selected;
rejected files remain unselected with sanitized reasons. Rejection/cancellation
preserves unrelated alias choices; cancellation permits retry without a new Scan.
Prepare and Execute repeat eligibility/freshness checks. Rejected Prepare returns
to retained Selection for a fresh choice and preparation. Disclosure never grants
permission, and newly discovered files never inherit it.

Explicit `shell_script_policy: "opaque-file-v4"` selects `MBT-ZSH-ALIASES-4` and
Bundle V1's required feature `"shell-aliases": 4`. It preserves the same declaration,
source-layout and dependency identities. Older capabilities 1/2/3 retain their
reader meaning; clients omitting this policy keep the existing v3 wrapper policy.
The v4 reader transfers a bounded UTF-8 Shell or Python file as exact bytes, including Unicode,
CRLF, comments, functions, conditions, loops and complex commands. It does not
interpret their program semantics. The first line must identify `/bin/sh`,
`/bin/bash`, `/bin/zsh` or `/usr/bin/python3`, or use `/usr/bin/env` with exactly
`sh`, `bash`, `zsh`, `python3` or `python` (no interpreter options). Binary/control data and other encodings/interpreters are
outside this contract. Limits are 16 files, 8 KiB per file and 64 KiB for the entire
serialized snapshot. UTF-8/JSON expansion counts toward the aggregate limit.

### Script files (capability 5)

**Implemented / Real GUI E2E Accepted (2026-11-15), within the documented A/B/C scope.** Desktop negotiates
`opaque-file-v5`. Within unchanged `MBT-BUNDLE-1`, required feature
`"shell-aliases": 5` identifies `MBT-ZSH-ALIASES-5`; older readers must reject this
capability instead of treating it as v4. Existing Bundles are never rewritten.
Legacy capabilities 1–4 retain their original readers and limits.

The simultaneous v5 limits are **128 files**, **1 MiB of original UTF-8 content per
file**, and **16 MiB of original content per Bundle**. The Shell snapshot contains
bounded metadata only: source layout plus each script's stable path-derived ID,
normalized HOME-relative path, original byte length, SHA-256, supported original
mode, source-management observation, explicit file-transfer consent marker,
exact member reference and quarantine state. Raw bytes occupy separate
`generated/shell/scripts/<64-hex-id>.data` members. The manifest is capped at
256 KiB; its alias/startup/source structure retains the 64-KiB limit. Member IDs,
paths, lengths, hashes, duplicates and total content are validated before use.
Only this namespace permits up to 128 extra archive entries. The existing 32-entry
budget for other entries, 33-MiB member limit and 48-MiB total Bundle limit remain;
combining large Scripts and Secure payloads can still exceed the total Bundle limit.
Capture, Bundle write/read, Prepare, Execute and Check use the same validation.
The operation-scoped request representation is specified in
[Core interface](../core/APPLICATION-INTERFACE.md#shell-alias-requirements).

V5 supports Shell/Python files with the supported shebangs listed for v4 above.
Executable or extensionless files require that interpreter evidence; an executable
filename extension never qualifies code. Non-executable UTF-8 `.sh`, `.bash`,
`.zsh` and `.py` files may instead identify their language by extension, while all
content/path/metadata checks still apply. No executable bit is added. File transfer
does not establish direct-invocation readiness: an alias still requires an
executable dependency. Standalone file restoration does not install or require an
interpreter; it proves file conformity, not runtime usability.

Capture's **Add Script…** is a compact action inside expanded Scripts. The native
picker accepts multiple files, including repeat selections from different folders,
without aliases or directory scanning. Core deduplicates verified file identity
and safe normalized paths with automatic alias-linked candidates, preserving alias
associations. Picking authorizes read-only qualification; files are added unchecked
and inclusion remains explicit. Rejections explain the relevant limit or safety
condition without disclosing code. Manual locations last only for that Capture
session. Scripts transfers selected files, never directory contents; it provides no
editor, launcher, dependency manager or general-purpose backup.

Aliases & Functions and Scripts are independent **functional domains** in Capture
Selection, Confirmation and Result. Core's aggregation counts either populated
selection once, both twice and neither zero; physical `shell-zsh` and historical
Bundle IDs remain unchanged. Capture Selected Items counts each selected alias
definition and each unique selected script file independently: 12 aliases plus one
linked file contribute 13 items; plus three files, 15 items. Manual/automatic
discovery of the same file contributes only one Scripts item. Result derives these
counts from the persisted alias/file identities and validates them against
Confirmation; it does not display the physical module count. Physical Bundle/Restore
requirement counts remain unchanged. Check separately
reports each saved file's bytes/mode/quarantine evidence, including associated files.

V5 uses a closed extended-attribute policy. `com.apple.TextEncoding`,
`com.apple.metadata:kMDItemDownloadedDate`, `com.apple.metadata:kMDItemWhereFroms`,
`com.apple.lastuseddate#PS` and OS-created `com.apple.provenance` are permitted as
annotations, without transferring them or treating them as trust evidence. Reads
retain the existing bounds of 32 attributes, 8 KiB of names and 32 KiB per value.
Unknown attributes and resource forks remain unsupported.

`com.apple.quarantine` is separate [macOS quarantine](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/LaunchServicesKeys.html#//apple_ref/doc/uid/20001431-113253) security state. Each v5 file record must contain
`quarantine`: either `null` for observed absence or
`{version:1,data:<canonical-base64>,sha256:<digest>}`. The original attribute is
limited to 256 bytes and a validated four-field record (hexadecimal flags and
timestamp, bounded printable agent, optional UUID). It is preserved byte for byte;
flags and event identifiers are never cleared or rewritten to imply trust. No
arbitrary attribute names or other metadata payloads are accepted. The 256-KiB
manifest limit includes this field. Inner and outer checksums detect corruption,
not source authenticity.

Restore applies the validated attribute to the private temporary file **before**
atomic no-clobber publication, then verifies the published attribute. Unexpected
inherited quarantine, application failures or unverifiable publication fail closed;
no existing destination attribute is replaced or removed. Check requires exact
quarantine state as well as bytes/mode: missing or changed quarantine differs,
malformed or unreadable metadata is unverified. Match means saved-file conformity,
not trusted code, Gatekeeper approval or permission to execute. Macseed never runs
the script. Legacy v4 retains its provenance-only xattr policy.

The following file safety and Restore rules apply to both v4 and v5.

Files must be regular, owned, single-link and safely located under HOME. Symlinks,
hardlinks, unsafe ancestors, ACLs and file flags are rejected. Extended attributes
follow the version-specific policy above; quarantine/resource forks are never
silently discarded. Protected credential
locations, startup/source files and compiled startup files cannot be payloads.
V4 requires owner-readable/executable modes; v5 also supports non-executable
owner-readable modes (for example `0400`, `0600`, `0640`, `0700`, `0750`, `0755`).
Shared-write and special bits remain prohibited; supported modes are preserved exactly. Metadata and bytes are checked
for concurrent changes. Existing conflicting or unsafe targets are preserved.

Known private-key/token patterns, literal credential assignments and credential
URLs fail closed. Runtime credential references do not themselves copy credentials.
These checks cannot prove absence of secrets. Normal Bundle data is unencrypted;
explicit consent is required even when no indicator is found. Absence of an
indicator does not certify safety, portability or behavior. For directly invoked alias dependencies the interpreter is a
known target prerequisite; dependencies inside opaque code remain unresolved and
are never recursively included or executed. Restored code may run in a later user
session. Shell does not test network connectivity, credentials or remote services.

Historical capability 3 retains its bounded ASCII static-wrapper grammar (128
lines/16 statements) and known command availability checks. Unsupported wrappers
are not silently reinterpreted as v4. Capture must explicitly negotiate the new
policy. Files outside either contract must be recovered through their owner or an
explicitly selected qualified Git/Workspace checkout, followed by fresh observation.
No second Git, Workspace or file-migration engine is introduced.

Bundle inspection offers only saved qualified payloads for Rebuild Selection,
with independent default-off Restore consent. An empty `shell_script_selection`
removes payloads from the temporary plan but retains dependency evidence: missing
unselected files block dependent aliases. Matching files require no write.
Execute requires authorization for exactly the selected missing writes.
Deselecting the last associated alias retains an independently selected file and
its consent. Capabilities 4/5 support saving/restoring that file on its own, with no
alias declarations, source files or startup edges. Its stable `shell-script:`
identity appears independently in v5 Rebuild Preview even when selected aliases
reference it. Each saved file has its own destination qualification and operation;
an unsafe alias-source group contributes no writes and cannot suppress safe files.
Shared files still produce one file row. Existing physical Bundle/Restore selection
counts retain alias-associated accounting; explicit `shell_script_selection` binds
the separately selected files. Capture functional counts and Check predicates are
unchanged. Capabilities 3/4 retain their existing planning behavior. Back/Next retains
choices; a fresh Scan/Bundle resets consent.

Each saved script has an exact HOME-relative destination, byte content, SHA-256 and
validated original mode. V4 embeds text; v5 uses the separate members above. Both
retain a Boolean source-management observation. This provenance does not prohibit
an explicitly consented copy to a safe missing destination on another Mac. Actual
target Git/manager markers still block writes with `managed_source_prerequisite`;
recover that target through its owner or the existing selected Workspace route,
then re-observe it. An existing matching file needs no write or extra consent,
including inside a managed target. Different or unsafe files remain preserved.
Readers independently
validate content, integrity and either its selected direct-execution alias
association or explicit standalone-file scope. Startup files, selected source files and files
also referenced by a source/reload alias cannot become executable payloads. On the
target, an existing startup `source` edge to the proposed script blocks transfer,
even if the script is missing. Explicit consent cannot authorize this activation.
Restore's existing confirmation requires separate explicit
per-file authorization before creating a missing script. Missing safe parents inside
the destination HOME are created with mode `0700`, in dependency order before files,
using the existing descriptor-based checks and no-clobber publisher. Existing differing or
unsafe files are preserved. Matching bytes/mode and version-specific metadata require no consent or write.
Scripts are never executed by Capture, Restore, Verification or Check. Saved files
are unencrypted and checksums do not authenticate their author; the confirmation
asks the user to trust the saved environment before authorizing executable writes.

Capabilities 3/4/5 emit one `alias_recovery` predicate per alias. Verification and
Check also emit one `script_file` predicate per explicitly saved capability-4/5 file,
including a file associated with selected aliases. Shared aliases reuse the same
file observation; the file is counted once. This adds one comparison requirement
per associated saved file to the previous alias-only total. Rebuild v5 also exposes
those existing file identities for alias-linked payloads;
standalone files retain their existing identity. No file predicate is inferred from an unselected dependency,
and capabilities 1/2/3 retain their historical predicates.
The file predicate distinguishes Match (exact bytes/mode and qualified metadata),
Missing (confirmed absence), Different (bytes, supported mode or v5 quarantine differ), and
Unverified (unsafe or incomplete observation), independently of alias/source
prerequisites. It does not claim an alias was restored or code was executed.
For capability-4/5 aliases, Check distinguishes saved-source evidence from Restore
editing prerequisites. A safely read and parsed source, with its saved source chain
still qualified, can prove a declaration Missing or Different even when unrelated
dynamic startup code prevents additions. Ambiguous definitions, an unqualified
source chain, unsafe/unreadable sources or changing observations remain Unverified.
This is evidence about the saved declaration, not proof of the dynamically resolved
Shell environment. Shell coverage stays partial; a Missing Check result does not
authorize source editing or remove any Restore prerequisite.
V5 can publish independently qualified scripts while leaving blocked alias/source
groups untouched. Preview retains each blocked requirement and Shell coverage;
partial execution verifies every published file and retains unresolved selected
requirements in Verification/Check, reporting attention.
V5 can append missing literal declarations to an existing, readable known source
even when unrelated dynamic startup commands prevent whole-environment qualification.
The saved source chain must still be qualified. The bounded parser must prove that
the original statements remain unchanged and the appended declarations are complete,
unconditional statements at EOF. Conflicting/duplicate names, functions or removals
using those names, ambiguous syntax, unqualified explicit source edges, dormant
activation and managed destinations remain blocked. This establishes saved-source
definitions, not the effective state produced by executing dynamic configuration.

For qualified v5 source appends, the existing atomic safe-save publisher supports
`UF_TRACKED` only with valid document IDs and filesystem support for document IDs
and atomic exchange. It stages the exact original bytes plus the alias suffix,
copies validated ownership/mode/xattr metadata and sets tracking on the staging file.
For these v5 source updates, opaque OS-created `com.apple.provenance` on a
new staging inode may retain that inode's own OS-created value after `fcopyfile`.
Macseed neither parses, sets nor removes it and makes no trust decision from its
contents, following [Apple's guidance on OS-owned metadata](https://developer.apple.com/forums/thread/855525).
Every other copied attribute must match exactly; this exception never includes
quarantine. Source and displaced-file metadata remain exact. Staged metadata is
bound before exchange and must remain exact on the published inode. A missing or
unexpectedly changed attribute fails closed. Scripts v5 payload/xattr rules and
legacy source copying are unchanged.
The kernel preserves the original document ID at the source path during exchange;
the inode changes. Tracking is never cleared. Prepare binds the document ID along
with existing source evidence; publication rechecks both files and verifies document
IDs, flags, metadata and content after exchange. Failure retains the existing pending
journal and available versions for inspection, never a destructive automatic rollback.
This includes pre-publication staging failures: a pending directory is not proof
that the source was replaced. Existing pending evidence blocks retries until
separately reviewed; neither Check nor Refresh Preview clears or ignores it.
Preview retains `shell_publication_uncertain` instead of reducing that known
condition to a generic read failure. Apply diagnostics retain a bounded phase and
reason code in the existing technical log/operation evidence, without source text
or exception paths.
Other file flags, legacy writers and opaque script-file publication retain their
existing restrictions. Disposable Core/Native tests and the accepted real A/B/C
workflow qualify this mechanism within the saved-definition scope; they do not
qualify every dynamic startup configuration.
An alias Match requires the
qualified definition/chain and currently observable dependencies. Transferred
scripts additionally require exact bytes/mode and qualified metadata. Capability 3
checks known wrapper commands; capability 4 checks the interpreter only. Matching
opaque bytes does not establish body dependencies, safe behavior or successful execution. Non-transferred local files are only metadata-qualified; their
contents, transitive dependencies and behavior remain unproven. Ordinary commands
are observed without execution in the fixed system/Homebrew executable locations;
unsafe/unavailable tools or unqualified path operands remain prerequisites. A
literal `cd` alias with exactly one portable HOME-relative operand can qualify an
existing owned safe directory, including an independently restored managed checkout.
Its ancestor/management evidence is bound to Prepare/Apply; a missing, linked or
unsafe directory stays a prerequisite. Shell never creates that Workspace directory
implicitly. Literal quoted tildes retain their legacy meaning and are not rewritten.
Per-alias diagnostics distinguish a missing executable from failed safe observation,
a missing HOME-relative directory from unsafe access, and unknown operands from
known absence. A blocker for another selected alias is never reported as a missing
command for this alias. No tool is installed implicitly. Missing dependencies cannot yield a Match merely because
the declaration exists. Independently matching aliases keep Match and are suppressed
in Preview. V5 selected script payloads have the independent file requirements
described above; unsaved dependencies, directories and consent add no requirements.
Capabilities 3/4 retain their historical Preview accounting.
Selected aliases retain independent partial Shell coverage. A capability-4/5 file-only
selection has no alias/startup coverage requirement: Preview, Verification and Check
report its file conformity and actual blockers without inheriting unselected source
diagnostics. Opaque body dependencies and behavior remain explicitly unproven;
their absence from this file-only diagnostic count does not certify execution.
This proves static recovery/availability, not successful execution, interactive
startup, remote access or a command's intended outcome.

Managed directory *names* are not ownership evidence. Actual `.git`/`.chezmoiroot`
markers, managed/generated file comments, link/ownership evidence constrain writes.
Saved managed source paths are never synthesized as unmanaged replacements.
The supported route is to restore the matching repository through existing Workspace
capabilities, or restore through the responsible manager, then Refresh Preview.
An already matching qualified tree can Verify/Check/no-op; incomplete managed sources
remain blocked. Macseed does not infer a clone URL, run a manager, retarget links,
or silently add Workspace selections. Stow symlinks and unqualified manager layouts
require separate resolution. A safely readable script owned by a manager may be
explicitly captured under the negotiated transfer contract; its source is never mutated.

| Recovery scenario | Current recovery result |
| --- | --- |
| Closed static alias, or selected independent standard command in a new default `.zshrc` | Clean-HOME creation, Verify, Check, repeat/no-op |
| Alias in a qualified static source chain | Missing directories/files/edges reconstructed in order |
| Existing safe connected file | Prefix-preserving insertion; conflicting definitions/order blocked |
| Selected qualified script file | Separate Capture and Restore consent; exact bytes and supported original mode |
| Missing dependency without payload | Selected alias retained as a prerequisite; no false Match/planned write |
| Existing non-transferred local dependency | Metadata availability only; opaque behavior/transitive scope remains incomplete |
| Existing qualified managed checkout and HOME-relative `cd` destination | Read-only Match; resolve missing/changed managed files through their owner |
| Missing installed tool, dynamic initialization, unsafe paths | Explicit Needs Attention; no speculative installation or rewrite |

The sanitized `infra` fixtures exercise a sourced HOME-relative directory alias,
including a managed source and separately restored destination. `adns` fixtures
exercise local executable dependencies, safe `0755` wrappers and the v3 rejection
of complex control flow. Capability-4 fixtures separately prove inert transfer of
complex Unicode Shell files, including file-only scope, without qualifying their
behavior or bypassing managed-source recovery. Discovery count alone cannot close the
Shell Aliases checkpoint. V5 focused fixtures cover multi-file manual Capture,
non-executable/Python/extensionless files, separate members and resource boundaries,
legacy compatibility, no-clobber Restore and independent file Check. The separately
accepted real A/B/C workflow captured two aliases and two files, established four
Missing results after controlled removal, restored all four through the GUI, then
reported four Match and a fresh no-op Preview. Independent inspection confirmed
source bytes, document identity and required metadata. The known partial Shell
coverage warning remains outside this acceptance. These fixtures had no quarantine;
positive quarantine preservation retains its focused-test evidence. Hosted and
clean-Mac qualification remain separate open gates.

### Remaining Shell recovery integration (planned)

The [12-alias recoverability assessment](../qualification/SHELL-RECOVERABILITY-2026-11-12.md)
records the gaps observed after the A/B/C slice. Individual alias selection and
presentation counts retain their accepted behavior.
The integration checkpoint qualified a selected Workspace folder before a fresh
Shell Preview of a managed alias and its directory operand. The source checkout
and startup declaration remain independently owned. Missing tools and missing
directories retain separate findings in Preview and Check. Installed-provider
and selected package evidence still belong to their existing Shell/Homebrew
contracts. Recovering an inert declaration never invokes its command or selects
another domain implicitly.

The table identifies remaining integration work and the capability that owns it.

| Dependency | Next bounded Core work | Existing owner and acceptance boundary |
| --- | --- | --- |
| Startup/source reconstruction | Classify required static source edges separately from excluded initialization; bind selected edges, order and conflicts into fresh plans. Extend only proven independent slices. | Shell source/recovery contracts; no startup execution, unknown initialization copy or dormant-code activation. |
| SSH-backed aliases | Associate qualified local references with existing selected SSH configuration/key requirements where evidence is unambiguous; report unresolved local prerequisites separately. | Existing SSH Configuration and Secure Migration; preserve consent and SSH-before-Git ordering. No second SSH engine. |
| Git/Workspace-managed sources | Relate portable source paths and directory operands to explicitly selected qualified checkouts/folders. Reuse Workspace preparation/execution, then re-observe Shell before authorizing changes. | Existing Git/Workspace ownership, hooks, conflict, freshness and no-clobber gates. No inferred clone URL, silent selection or dotfiles manager. |
| VS Code CLI | Qualify the CLI entrypoint independently from app installation; expose an unmet local prerequisite and reuse existing application/provider setup where supported. | Existing VS Code/application capabilities; no speculative install or unmanaged symlink. |
| Script or Git-backed recovery | Use the existing per-file consent contract for qualifying scripts; otherwise identify an explicitly selected qualified source checkout or an owner-provided recovery step. Re-observe after recovery. | Existing Shell transfer and Workspace engines; retain size/path/metadata/integrity gates, unresolved transitive dependencies and no execution during inspection/transfer/Verification. |

Implement one bounded dependency path at a time with sanitized source/destination
fixtures covering Capture → Rebuild → Verify → Check → no-op, missing prerequisites,
conflicts, consent and stale evidence. New Core dependency evidence must not create
duplicate requirements/counts or let Desktop infer readiness. Cross-domain scheduling
must reuse the existing Bootstrap/Restore order; a fresh Preview after separately
completed prerequisites remains the safe boundary until an integration is qualified.

Correct restoration of a saved alias declaration/source chain does **not** require
external network connectivity or successful remote authentication. Those are distinct
operational claims. Qualify required local files/tools under their owning contracts;
report opaque behavior and unresolved dependencies honestly without converting a
network outage into a declaration mismatch or claiming command execution succeeded.
These broader dependencies do not reopen the accepted four-object checkpoint.
Bounded [Functions Restore/Check](#functions-restore-verify--check-b3) follows B2B Capture.

Broader Functions prerequisites, provider profiles, alias forms, metadata-safe
updates and framework/plugin prerequisites extend beyond this contract. The
[Shell priorities](../PRODUCT-DIRECTION.md#shell-scope-for-10) define the planned
B6B scope and deferrals.
Oh My Zsh and plugin-manager configuration is distinct from installed frameworks;
Homebrew initialization is distinct from a portable static value. Neither silent
installation nor arbitrary sourcing is part of this contract.

The subsequent dependency slices must distinguish configuration from prerequisites:

| Arrangement | Candidate configuration | Separate dependency / current exclusion |
|---|---|---|
| Homebrew initialization | Explicit target-qualified initialization intent | `brew shellenv` emits PATH and related exports for the installed prefix; its output is not a portable literal. Never replace Intel/Apple Silicon paths inside arbitrary commands. |
| Oh My Zsh | Ordered plugin names, theme and declared custom locations | Installed framework/plugin code and custom overrides have load-order dependencies. Names alone cannot prove availability or equivalent behavior. |
| Antidote and sourced scripts | Ordered declarative plugin references or individually qualified file relationships | Generated sourced loaders, downloaded plugin repositories and arbitrary script bodies are not this alias payload. |
| User-managed dotfiles | Explicit ownership and selected portable requirements | Repository checkout, symlinks, secrets and machine-local paths require their own contract; a matching marker is only an exclusion signal. |

These are proposed boundaries, not implemented framework migration. Primary references:
[Homebrew shellenv](https://docs.brew.sh/Manpage#shellenv-shell-),
[Oh My Zsh customization](https://github.com/ohmyzsh/ohmyzsh/wiki/Customization),
and [Antidote plugin lists and generated loaders](https://antidote.sh/usage).

## macOS settings

Records are `domain|key|type|value`. Types are `bool`, `int`, `string`, with
integer/float compatibility specifically for Dock size properties according to
the plist. `modules/settings/macos/records.sh` supplies shared category-aware
validation before Discovery publication, startup and consumption. File names do
not determine allowed keys.

| Category | Domain | Keys / type |
|---|---|---|
| Finder | `NSGlobalDomain` | `AppleShowAllExtensions` / bool |
| Finder | `com.apple.finder` | `ShowPathbar`, `ShowStatusBar`, `_FXSortFoldersFirst`, `FXRemoveOldTrashItems` / bool; `FXPreferredViewStyle`, `FXDefaultSearchScope` / string |
| Finder | `com.apple.finder` | `AppleShowAllFiles`, `ShowHardDrivesOnDesktop`, `ShowExternalHardDrivesOnDesktop`, `ShowMountedServersOnDesktop`, `FXEnableExtensionChangeWarning` / bool; `NewWindowTarget` / string enum |
| Dock | `com.apple.dock` | `autohide`, `show-recents`, `magnification` / bool; `tilesize`, `largesize` / int or float according to plist |
| Dock | `com.apple.dock` | `orientation`, `mineffect` / string enum; `minimize-to-application`, `show-process-indicators`, `launchanim`, `mru-spaces` / bool |
| Window Management | `NSGlobalDomain` | `AppleActionOnDoubleClick`, `AppleWindowTabbingMode` / string enum; `NSCloseAlwaysConfirmsChanges`, `NSQuitAlwaysKeepsWindows` / bool |
| Window Management | `com.apple.WindowManager` | `HideDesktop`, `EnableStandardClickToShowDesktop`, `EnableTilingByEdgeDrag`, `EnableTopTilingByEdgeDrag`, `EnableTiledWindowMargins` / bool |
| Keyboard | `NSGlobalDomain` | `KeyRepeat`, `InitialKeyRepeat`, `AppleKeyboardUIMode` / int |
| Keyboard | `NSGlobalDomain` | `ApplePressAndHoldEnabled`, `NSAutomaticCapitalizationEnabled`, `NSAutomaticSpellingCorrectionEnabled`, `NSAutomaticPeriodSubstitutionEnabled`, `NSAutomaticQuoteSubstitutionEnabled`, `NSAutomaticDashSubstitutionEnabled` / bool |
| Trackpad | `com.apple.AppleMultitouchTrackpad` | `Clicking`, `TrackpadRightClick` / bool |
| Screenshots | `com.apple.screencapture` | `location` / string with path policy below; `disable-shadow`, `show-thumbnail` / bool |

Unknown/cross-category keys, wrong types, duplicate domain/key pairs, wrong field
counts, ASCII control bytes including NUL, delimiters inside values and multiline
scalars return `2`. Bytes are checked before shell parsing, without silently
losing meaningful trailing newlines. Bool accepts `0/1/true/false`; int accepts
an optionally negative integer. No unproven ranges or general float contract
are introduced.

Blank/whitespace-only lines and empty category files are valid; the final record
without newline is processed. Absent source preferences normally create no record;
the qualified [Screenshot Desktop default](#screenshots) is the explicit exception.
An absent record never removes a target setting. Empty ordinary strings differ from
absence; empty paths/enums are invalid. Validation failure preserves the previous
snapshot. Consumers verify stored typed values, not visible application effects.

### Finder

`macos-finder` accepts old seven-record files and empty files. `NewWindowTarget`
accepts only `PfCm`, `PfVo`, `PfHm`, `PfDe`, `PfDo`, `PfAF`. `PfLo` and
`NewWindowTargetPath` are unsupported. Consumers reject invalid enum input before
observation/mutation. Discovery skips safe unsupported enums with warning `1`
while publishing other valid records; read/native-type/unsafe-scalar errors return
`2` and preserve the old file. Absent keys remain unmanaged.
Preview plans one restart for changes; Apply restarts Finder at most once after
successful changed writes. Matching state causes neither writes nor restart.

### Dock

`macos-dock` preserves old five-record and empty-file compatibility.
`orientation` accepts `left/bottom/right`; `mineffect` accepts `genie/scale`.
Invalid/empty enums are rejected by consumers; safe unsupported source enums
are skipped with warning. Observation/type/scalar/candidate errors preserve the
old snapshot with `2`. Preview plans one restart; Apply restarts Dock at most
once after successful changed writes. Dock items (`persistent-apps`,
`persistent-others`, `recent-apps`), hot corners and other Mission Control/Spaces
settings are unsupported.

### Window Management

`macos-windows` uses `macos/windows.conf` for nine allowed preferences.
`AppleActionOnDoubleClick` accepts `Minimize/Maximize/Fill/None`;
`AppleWindowTabbingMode` accepts `manual/always/fullscreen`. Other/empty values
are rejected by consumers; safe unsupported source enums warn and are skipped.
`HideDesktop=true` hides standard Desktop items; false shows them. Preview uses
semantic hide/show messages. Absent preferences remain unmanaged.
`NSQuitAlwaysKeepsWindows` transfers without inversion; System Settings' “Close
windows when quitting an application” switch has the inverse meaning.
The four additional `com.apple.WindowManager` preferences use native bool values
(`true/false`, with `1/0` accepted in configuration):

| Key | Included Settings label | Meaning |
| --- | --- | --- |
| `EnableStandardClickToShowDesktop` | Click wallpaper to reveal Desktop | true: always; false: only in Stage Manager (not disabled) |
| `EnableTilingByEdgeDrag` | Tile windows by dragging to edges | Enable edge-drag tiling |
| `EnableTopTilingByEdgeDrag` | Fill window by dragging to top | Enable filling by dragging to the menu bar; distinct from Mission Control |
| `EnableTiledWindowMargins` | Tiled window margins | Enable gaps around tiled windows |

Wallpaper-click is a macOS 14+ feature; native tiling is a macOS 15+ feature.
Apple documents these controls in macOS 27 as well. Tiling does not require
Stage Manager; margins apply to tiled windows, and wallpaper-click's false mode
only acts while Stage Manager is enabled. Macseed does not change these modes
or synthesize absent source preferences. Old five-record and empty files remain
valid. Discovery errors preserve the previous snapshot; Capture includes only
observed records. Preview is read-only; Apply validates the entire configuration,
skips matches and rereads each write. Verification confirms stored preferences,
not app support for tiling or visible behavior in the current session.
No process restart or logout is performed: a required refresh has not been
established by this read-only qualification. The controlled macOS 27 test below
confirms stored values for its included records; visible effects and writes to already-matching keys remain separate gates.

Qualification evidence: native boolean reads on macOS 26.7.1;
[nix-darwin WindowManager definitions](https://github.com/nix-darwin/nix-darwin/blob/master/modules/system/defaults/WindowManager.nix);
Apple's [macOS 27 tiling controls](https://support.apple.com/guide/mac-help/mchl118087b0/27/mac/27)
and [wallpaper-click modes](https://support.apple.com/guide/mac-help/mchl534ba392/27/mac/27).
Dock items and Menu Bar/Control Center configuration remain unsupported.

### Keyboard

`macos-keyboard` preserves old two-record and empty-file compatibility.
`AppleKeyboardUIMode` uses integer normalization without an added range;
switches use bool. Discovery serializes present valid preferences and validates
the whole candidate. It does not synthesize Apple defaults. Errors preserve the
old file with `2`. No process restart or live-effect guarantee applies. Shortcuts,
input sources/layouts, dictation, text replacements, per-app and hardware-specific
keyboard configuration are unsupported.

### Trackpad

`macos-trackpad` supports only Apple trackpad `Clicking` (tap-to-click) and
`TrackpadRightClick` (secondary click) as bool. Absence remains unmanaged;
observation/type/validation error preserves the old snapshot with `2`.
There is no restart, immediate-effect, external Magic Trackpad, Bluetooth/ByHost
or all-device restoration guarantee. Legacy
`NSGlobalDomain|com.apple.trackpad.scaling|int|...` is rejected before mutation;
refresh it through Discovery. Speed, Natural Scrolling and extra gestures lack
a proven effective-restoration contract and are unsupported.

### Screenshots

`macos/screenshots.conf` supports `location` plus two independent boolean records:
`disable-shadow=true` removes the shadow from window screenshots (false retains
it); `show-thumbnail=true` shows the floating thumbnail (false hides it). Desktop
labels them **Window shadow** and **Floating thumbnail**. Records store the native
boolean value; Preview explains the inverted shadow meaning.

The existing `location` record is a logical destination requirement, independent
of the source OS and the target OS preference key. Discovery distinguishes implicit Desktop,
explicit Desktop, another HOME directory, an external directory and unknown
observation; the origin is diagnostic detail, not another Bundle requirement.
For each supported backend, confirmed absence of its location key with an absent
or `file` target captures `~/Desktop`. A failed type/value read or a non-file target
never implies Desktop. The legacy backend also rejects mixed-generation keys.
`location-last` is not the effective destination and is never migrated.

One version-aware domain reader supplies Discovery, Preview, Apply and Verification.
The target OS selects the native representation; Bundle origin never selects it.

| Target OS | Location read/write | File-target observation |
|---|---|---|
| macOS 15 / 26 | `location` | `target` |
| macOS 27 | `location-screenshot` | `target-screenshot` |

macOS 27 ignores stale legacy location/target values rather than falling back to
them. Only the selected native location key is written; an absent file-target key
keeps its system-default representation. An explicit non-file target blocks Apply
instead of being changed to `file`. No operation writes recording-specific keys.
`disable-shadow` and `show-thumbnail` retain the existing independent scalar
contract; absent source booleans remain unmanaged. Unknown/future OS backends fail
closed. Existing pre-15 legacy code is retained for compatibility, not newly
qualified by the Desktop macOS 14 deployment target.

Preview reports an unknown backend or non-file target as a blocked item with
`screenshots_location_unsupported` or `screenshots_non_file_target` and an
operation-scoped Unsupported condition.
Both Preview startup and its separate read-only readiness report validate input
safety independently of OS support. Restore Prepare retains the selected scope and
independent inspection results with readiness false; publication/Apply stays blocked.
There is no implicit category skip. Optional preference absence requires exit 1 with a matching native
missing-key diagnostic, including macOS 27.2's `Could not find key` format and
the `kCFPreferencesAnyApplication` alias for `NSGlobalDomain`.

Only `location` enters path validation and directory creation. Boolean-only files
create no destination and request no process restart. Missing boolean source keys
remain unmanaged. Observation/type errors preserve the previous Discovery
snapshot; application Capture does not expose failed observations as selectable.
The whole selected file and all observations are checked before category Apply
changes anything. Matching effective destinations, including implicit Desktop,
are skipped. Typed writes require fresh post-write reads, followed by the existing
SystemUIServer refresh for a changed location and another complete category check.
Global Verification checks the destination preference and directory separately.
This establishes configuration conformity, not proof of a rendered/saved image.

Discovery serializes paths inside source HOME as `~/...`. Bundle v1 keeps the
same four-field `screenshots.conf`; no schema or key migration is required. Old
absolute source-HOME records are still normalized by Bundle packaging. Old empty
or boolean-only files do not acquire a destination during Restore. An absent
**configuration record** remains unmanaged, unlike a confirmed absent **native
preference** during new Capture. External destinations can be observed and used
by direct configuration, but Bundle packaging still rejects paths outside source
HOME. No silent `/Users/old-user` rewrite or external mount creation is allowed.

- Accept absolute paths and leading `~/` resolved under target HOME; compare and
  store the resolved absolute path.
- Reject `$HOME`, `${HOME}`, other variable expansion, backticks, backslashes,
  relative paths, `~otheruser`, empty values, `.`/`..`, repeated `/`, control bytes
  and `|`. No general shell expansion occurs.
- Create missing directories/parents only inside HOME after validating the whole
  path and existing components. Files, inaccessible components, dangling/looping
  symlinks and symlink escapes return `2`.
- Existing directory symlinks inside HOME require their physical target to remain
  inside physical HOME. Outside-HOME destinations must already resolve to an
  accessible writable directory; external symlinks are allowed on those terms.
- Destination requires write/execute access. Observation failure is not absence;
  path checks are not a race-free sandbox.

For a managed save location, Preview reports directory availability and the effective
location preference as separate requirements, including when both match.
Preview distinguishes directory creation, preference write and restart, in that
order. Prepare/verify the directory before writing the preference; failure blocks
the write. Directory-only and boolean-only changes do not restart SystemUIServer.
The legacy location setting can also affect screen recording destinations on
macOS 26. Macseed does not migrate recording-specific settings.

Qualification and deliberately excluded settings:

| Setting / mechanism | Evidence and current boundary |
|---|---|
| Desktop / save folder | Apple documents Desktop and Screenshot's Save To UI. Read-only macOS 26.7.1 observation finds `location` and a different `location-last`; only the former is used. Targeted fixtures cover default/explicit Desktop, HOME remapping, external-path rejection by Bundle, conflicts, failed reads, safe creation, old Bundles and repeat/no-op. |
| macOS 15 ↔ 26 ↔ 27 | All nine source/target combinations have isolated production serializer → Bundle v1 → Protocol Preview/Execute/Verification → repeat/no-op fixtures. Each uses the corresponding native keys, portable HOME paths and both optional booleans. Desktop/default representations, non-file targets and unknown backends have focused domain fixtures. This is automated contract evidence, not real Intel/Apple Silicon acceptance. |
| Window shadow / floating thumbnail | Existing typed `disable-shadow` / `show-thumbnail` boolean read/write/readback contract. Missing source keys stay unmanaged; native visual effects remain a separate gate. |
| Mouse pointer | Apple documents the UI option; `showsCursor` is reported by third-party implementations. No qualified cross-version preference contract; not captured or written. |
| Remember last selection | Apple documents the toggle. Observed `last-selection` / `last-selection-display` are geometry/device state, not a proven portable toggle; excluded. |
| Timer | Apple documents the UI timer; no qualified persistent scalar read/write/verification contract; excluded. |
| SDR/HDR and file format | Apple documents Capture Format on supported Macs. Storage, display dependencies and interaction with the legacy `type` preference are not qualified; excluded. |
| Capture mode, recording audio, naming and other options | No additional validated portable contract; excluded. |

Sources: Apple's [Screenshot guide for macOS 26](https://support.apple.com/guide/mac-help/take-a-screenshot-mh26782/26/mac/26),
[default Desktop behavior](https://support.apple.com/en-us/102646), and Tendedero's
[preference writer](https://github.com/alejandrobujan/tendedero/blob/main/Sources/Tendedero/Inbox.swift)
and [destination reader](https://github.com/alejandrobujan/tendedero/blob/main/Sources/Tendedero/ScreenshotWatcher.swift).
These establish documented UI behavior and implementation evidence, not Macseed
native end-to-end acceptance. Real Intel macOS 15 and Apple Silicon macOS 27
Capture/Restore must separately verify the actual screenshot output, defaults,
boolean visual effects and refresh behavior in both transfer directions before
native qualification is claimed. On 2026-10-25, one read-only production Screenshot
Capture serializer run on macOS 26.7.1 produced a HOME-relative requirement and
left preferences unchanged. This was not a mutating Restore or actual screenshot-output
test. Independent qualification must inspect Save To in
Screenshot, take a new screenshot with a normal system shortcut, confirm the
actual output folder, then repeat Restore and confirm no writes/restart. An
explicit-output `screencapture` command or `defaults write` exit alone cannot prove
the default destination. Real mutating Restore requires separate authorization;
remaining gates are in [TODO](../../TODO.md#macos-settings-manual-qualification).

### Controlled macOS 27 Restore qualification

On 2026-10-28, user-completed native macOS 27.2 acceptance reported **113 verified**
Restore requirements, **34/34 matching macOS Settings**, **5/5 restored Homebrew
requirements**, and a restored Screenshots location. All nine 15/26/27 fixture
directions also passed. This accepts that native 27.2 Restore run; it does not
replace real Intel macOS 15/cross-version qualification or the remaining visual
effects, default-state and repeat/no-op gates.

On 2026-10-17, a controlled real Restore from a Bundle without SSH exercised
37 saved preferences after artificial drift created with `defaults write`:

| Category | Records |
| --- | ---: |
| Finder | 12 |
| Dock | 10 |
| Windows | 8 |
| Keyboard | 4 |
| Trackpad | 2 |
| Screenshots | 1 |
| **Total** | **37** |

Preview reported **92 Already Match, 38 Changes Planned, 0 Need Attention**.
The 38 actions were **35 preference changes plus 3 refresh/restart actions**;
`EnableTilingByEdgeDrag` and `EnableTopTilingByEdgeDrag` already matched and were
not written. Rebuild reported **127/127 Successful** in Macseed Verification.
An independent read-only comparison with the source Bundle reported **37/37 MATCH**,
`Differences from Bundle: 0/37` (zero differences).

This qualifies restoration of the **saved preference values in that Bundle**.
It does not qualify every supported key, visual effect, mode dependency or
cross-version combination. In particular, the already-matching Windows keys did
not exercise Apply, and the single Screenshots record does not qualify both new
boolean controls or the effective output location on macOS 27. Full visual-effect
checks, including the new Windows switches,
were not performed. Remaining gates stay in [TODO](../../TODO.md#macos-settings-manual-qualification).

## Homebrew formula generated state

`brew-packages.conf` has one formula name per line. Names may be short or
`owner/tap/formula`; every component starts with an ASCII letter/digit and then
uses letters, digits, `+`, `_`, `.`, `@`, `-`. Reject whitespace, option-like
values, paths, URLs and `.rb` references. Empty lines, comments starting with `#`
and a final line without newline are supported.

Validate the entire required list, including unselected entries, before install.
Missing/unreadable/invalid files block installs; empty Blueprint scope requires
neither this file nor Homebrew. Presence comes from successful
`brew list --formula --full-name`: short names match a formula identity, qualified
names match the exact tap. Ambiguous names and inventory errors block install.
Check presence again after installation.

## Other application generated inputs

After complete publication of `brew-casks.conf`, `appstore.conf` or
`vscode-extensions.conf`, Discovery publishes
`provenance/<domain>.sha256` containing `complete <sha256>` for the exact full
inventory bytes. Empty inventory can be complete. Missing, invalid or mismatched
markers mean unknown completeness; legacy state remains compatible. Capture
retains these inventory/marker pairs when at least one item in the category is
selected, preventing excluded source items from becoming false extras. Entirely
unselected categories have no comparison scope, so new Captures omit their pairs
after validating observed provenance. Existing V1 Bundles that retain them are
still accepted; Check reports those domains as `category_excluded`. Without a
marker, transfer is selected-only. Formulae get no marker because Discovery
exports only the installed-on-request subset.

All three lists accept blank lines, leading-`#` comments and final entries without
newline. Read/validate the entire required file before observing/installing; a
late invalid entry cannot allow partial application of earlier entries.

| File | Entry contract |
|---|---|
| `brew-casks.conf` | Short token, ASCII letter/digit followed by letters/digits/`+`/`_`/`.`/`@`/`-`. No slashes, URLs, option-like tokens, tap-qualified syntax, or `.rb/.json/.sh/.bash/.zsh/.dmg/.pkg/.zip` endings |
| `appstore.conf` | Exactly `ID\|name`; ASCII numeric ID, nonempty name without leading `-`, edge whitespace, controls or extra `\|`. Internal spaces, Unicode and punctuation remain |
| `vscode-extensions.conf` | Exactly `publisher.extension`; each part starts with ASCII letter/digit followed by letters/digits/`_`/`-`. No paths, URLs, versions or local `.vsix` references |

Empty Blueprint scope needs neither the file nor CLI. Nonempty scope validates
the whole required file before filtering; unrelated files are not required.
Invalid input takes precedence over missing CLI. In the ordinary CLI consumer,
missing `mas`/`code` warns; missing Homebrew errors. Application readiness is
stricter and belongs to the Core reference.

App Store presence uses exact ID, VS Code exact case-sensitive extension ID.
Inventory errors are not absence; exact presence is verified after installation.
VS Code CLI installation output is drained without retaining or displaying raw
stdout/stderr, including in verbose mode. The Core technical log retains the
native exit code. Existing operation records carry `network_reset` only for a
recognized pre-install `read ECONNRESET` failure; other output is `unknown`.
Unknown/contradictory output, signals, failed observation and post-install Verify
failures stop further extension installs. A recognized network reset may continue
with later selected items only after a fresh, valid, unchanged inventory confirms
the failed requirement is still absent. Earlier changes remain recorded; any
failed install keeps the module/Restore failed, and normal Global Verification
still observes the complete selected scope.

Extension packs and their dependencies remain owned by the VS Code CLI; Macseed
does not infer dependencies from IDs or introduce a dependency graph. A later
pack installation can retry its dependencies through the CLI. A failed pack is
recorded as failed, never installed or successfully skipped. Current Verification
qualifies installed IDs, not a separately audited dependency closure or runtime
behavior. No new Protocol V1 fields or automatic retries are introduced.

App Store absence means its provider-specific requirement is unsatisfied; it does
not establish physical application absence. Bundle v1 `ID|name` records do not
prove an App Store ID-to-bundle-identifier relationship. Matching display names
or Homebrew installation never satisfy an App Store requirement.

When both requirements are selected and their application identity is confirmed,
**Homebrew Cask takes precedence over App Store**. Capture removes the duplicate
from the saved effective Blueprint; Restore applies the same rule to its private
Blueprint after Selection. Original archives and complete Discovery inventories
remain intact. Selecting App Store without the Cask preserves the App Store
requirement. Preview, execution and Global Verification use the effective scope;
an excluded duplicate contributes neither a manual action nor a MAS mismatch.
Failure of the retained Cask remains a Cask failure, with no App Store fallback.

Confirmation requires an exact numeric ID binding from Apple's HTTPS Mac software
catalog and a single app identity from satisfied Cask payload evidence. Existing
`homebrew-casks.json` supplies qualified source evidence. For legacy Bundles
without it, bounded read-only inspection can identify a currently registered,
qualified local app Cask; its portable predicates then accompany the private
Restore stage. Names, token guesses, unqualified bundle IDs, suites, ambiguous
matches and non-Mac catalog records cannot establish an overlap.

Confirmed catalog bindings are retained for 30 days in owner-private
`~/Library/Application Support/Macseed/ApplicationIdentities/` (0700 directory,
0600 atomic records, at most 2048 records). They contain only the numeric ID,
bundle ID, confirmation time and schema version, not installation or ownership
state. Repeated Prepare, Execute and Result refresh reuse unexpired bindings
across Core processes; offline reads do not renew their lifetime or erase them.
Selected Cask qualification is still required on every preparation.

The optional catalog request sends unresolved selected numeric App Store IDs to Apple, never
names, paths or credentials. It uses one request for at most 50 IDs, a four-second
transfer deadline and a 1 MiB response limit, without redirects or retries.
Failed lookups are not cached. Missing, expired, malformed or unsafe records need
fresh confirmation; without it, requirements remain selected. An unwritable/full
cache can use current HTTPS evidence but cannot guarantee offline reuse. Restore
does not require network availability. Execute recomputes the effective scope:
changed evidence rejects the old plan before publication and requires fresh
Preview. Captured metadata and Bundle checksums are not source authentication;
catalog identity is not proof of target distribution ownership or installation.

The Cask adapter protects exact artifact targets containing `Contents/_MASReceipt`,
including registered Casks and suite members. Such a marker is a conservative
conflict signal, not validated App Store ownership. Missing, malformed or stale
receipt contents cannot authorize replacement. This item-local conflict is
rechecked during execution qualification; independent categories can continue.
Absence of the marker does not prove distribution equivalence. Provider precedence
never relaxes this protection or authorizes adopting/replacing an MAS target.
Cask presence requires public Homebrew registration and nonempty typed payload
predicates. Apps require valid bundle metadata/executables, links require owned
sources, and packages require exact macOS receipts plus actual required payload.
An empty observation set or receipt alone never proves satisfaction. Optional
`homebrew-casks.json` captures selected requirement identities and portable package
postconditions; registration with missing payload remains explicitly different.
Preview/readiness, pre-Apply qualification and Verification classify PKG state
from local metadata, receipts and captured payload requirements without downloading
an installer archive. Insufficient local payload evidence remains unsupported,
reported as unverified by Verification; captured requirements never prove target
presence. Qualified Install/Repair still lets Homebrew obtain and execute the
installer. The matrix separately describes the retained explicit archive-inspection
helper; it is no longer an automatic state-classification fallback.
Native Install/Repair qualification separately checks installation, historical
cleanup, ownership, requirements and privilege. Homebrew owns all lifecycle writes.
Unknown observation is not absence; unknown execution behavior fails closed.
The [Homebrew capability matrix](HOMEBREW-CAPABILITIES.md) defines bounded
primitive/state ownership contracts, orphan lifecycle qualification and
non-prompting Automation readiness.
See the [execution policy](../core/APPLICATION-INTERFACE.md).

## Workspace Bootstrap actionability

`workspace/folders.conf` uses `folder|classification`;
`workspace/repositories.conf` uses sections with `NAME`, `PATH`, `REMOTE`,
`CURRENT_BRANCH` and Discovery metadata. Apply uses `CURRENT_BRANCH`, not `BRANCH`.
`workspace.conf` describes observed source HOME; target root remains current HOME.
Workspace Folders recreates directory structure only, not user file contents.
Folder Discovery currently classifies immediate children of HOME; configurable
discovery roots and bounded useful unique-data transfer remain future investigations,
requiring explicit product/safety contracts rather than a general backup engine
([TODO](../../TODO.md#broad-restore-manual-gate--2026-10-05)).

Validate both required inputs and build a full selected snapshot before any
Workspace mutation. Use the Configuration Engine for sections/values, reading
section IDs with spaces line by line. Final lines without newline and blank lines
are supported; no new comment/escaping syntax is added.

Selected folders accept simple/nested relative paths including spaces. Reject
absolute paths, empty components, `.`/`..`, controls and existing symlink escapes
from HOME. Repository `PATH` must be an absolute descendant of current HOME under
the same rules; existing components must be directories.

The snapshot validator checks structure. Selected `NAME`, `REMOTE`,
`CURRENT_BRANCH` must be nonempty; controls and ambiguous action-field quotes are
invalid. Backslashes in section IDs are unsupported by the Configuration Engine.
Remotes retain SSH/scp, URL and local-path forms; reject empty/option-like values,
edge whitespace and empty URL/scp components without network requests.
Discovery strips HTTP(S) userinfo without preserving credentials; query/fragment
or unsupported userinfo excludes the repository with warning. Ordinary SSH/scp
usernames remain. Workspace generated directory mode is `0700`; grouped files
are `0600`. Validate branches locally with `git check-ref-format --branch`,
rejecting option-like values and shorthand requiring Git expansion.

Required-input error, including a late bad entry, blocks mkdir/clone/checkout.
Empty scope does not require its file. Validate whole-file structure and selected
item actionability. Create folders only on confirmed safe absence; wrong type,
unsafe links and access error block `mkdir -p`. Verify created directories; matching
ones are unchanged. Folder failure blocks repository restoration.

A failed `mkdir` permits later independent folders only after reinspection confirms
safe absence or a usable retained directory at the same physical destination.
Failed paths and related ancestor/descendant creation requests are not retried;
relations use component boundaries and physical aliases, conservatively including
case aliases. Every later path is checked again before creation. Errors remain
item-specific, partial directories retain Changed, and the group returns `2`
without a completion-success message. Path/observation or post-Verify errors,
changed destinations, accepted Stop and unknown external consequences stop further
creation. Git Repositories remains blocked by any final folder failure.

### Workspace repository inspection

Check access to the existing destination ancestor before clone. An existing
non-Git directory is a conflict. `.git` directories/worktree-files require successful
`git rev-parse --is-inside-work-tree`; Git/access errors return `2`.
Origin mismatch warns without replacement; failed origin read, including missing
origin, blocks action. Successful empty `branch --show-current` means detached
HEAD, permitting safe branch restoration after confirming clean state. Failed
branch reads are not mismatches.

Clean-state checks use both tracked/staged `git diff --quiet` forms. Untracked
and ignored files are not dirty criteria; checkout uses `--no-overwrite-ignore`
so Git refuses conflicts with either kind of local file and preserves their
contents. Nonconflicting local files do not block checkout. Observation errors
block that repository's action.
Clone only on confirmed absence; verify destination/worktree/exact origin.
Checkout only on confirmed branch mismatch or detached HEAD with clean state;
verify exact `CURRENT_BRANCH` afterwards. Failed observation or mismatch is an
error. No reset, clean, forced checkout or automatic remote change occurs.

Application Restore alone may continue after a narrowly qualified checkout
refusal: a local target branch has an observed untracked/ignored obstruction,
Git exits normally with `1`, and complete before/after evidence is identical.
Evidence includes HEAD/current branch, origin/configuration, raw index, Git
metadata, tracked and protected local file bytes and file identity/mode/timestamps.
Read-only Git observations use `GIT_OPTIONAL_LOCKS=0`; evidence remains private
process-local digests, not a recovery journal or a second Restore engine.

Qualification requires an existing ordinary repository with its own `.git`
directory and exactly one worktree. Hooks, filters, fsmonitor, shared metadata,
alternates, submodules, symlinks/hardlinks, foreign/writable-by-others entries or
incomplete/unstable observations decline qualification. Inspection is limited to 4,096 filesystem entries and
64 MiB across worktree and Git metadata; oversized Git output or an observation
timeout also declines it. These limits do not turn an error into success.

Before each later repository, recheck the failed evidence and prove a disjoint
existing worktree/common directory, including filesystem identity. An absent
destination or unproven relationship stops traversal. Preserve the original
checkout `failure`, earlier Changed and overall `2`; normal Global Verification
still follows safe partial failures. Failed post-checkout Verify, unknown
errors/consequences and accepted Stop still block further work. Application clone
uses the separate bounded contract below. Ordinary CLI retains immediate failure semantics and the Folders → Repositories gate is
unchanged. Fixtures: `bash scripts/test-workspace-bootstrap.sh --d3-only`.

### Application clone reliability

Application Restore clones the selected `CURRENT_BRANCH` with a two-hour absolute
deadline. Increasing local Git receive/resolve/update counters and received bytes
support a ten-minute no-progress limit within an incomplete reported phase; silent phases remain
deadline-only. Ordinary CLI retains its clone-then-checkout sequence. SSH clones
in CLI and application Restore use the same inert configuration snapshot and
per-command SSH options. An ordinary CLI clone on another supported transport uses the same bounded clone
command with SSH disabled. Legacy index inspection and checkout suppress global
attributes, hooks and filesystem monitors and decline local filters and includes.

Clone requires durable private safety state before launch. It disables interactive
prompts, credential helpers, hooks/templates, recursive submodules and shared SSH
connections for that invocation. The child reads neither global nor system Git
configuration. Standard Git LFS clean, smudge, process and required declarations
may be installed. The clone leaves repository blobs as committed, with no LFS
download, filter execution or pointer hydration. Other filters, unqualified
includes, URL rewrites and custom Git routing block admission. HTTPS clones with
explicit `http.*` configuration are declined because isolating that configuration
could discard a site proxy, CA or client certificate. SSH uses a bounded private snapshot of eligible
local configuration, preserving native Host matching and identity/certificate routing.
Unsupported includes, Match/exec, providers and delegated transport are declined;
strict host checks and no multiplexing/proxies/forwarding remain mandatory. This
local authentication snapshot is not SSH migration. Exact admission/override rules
belong to the [Core clone contract](../core/APPLICATION-INTERFACE.md#external-process-waiting-and-git-clone-r5).

A failed, confirmed stopped clone preserves its destination and records a private
path-digest fence. Even a `.git` left there is not treated as a ready repository.
Preview/Execute and Verification report the conflict or failed observation; Macseed
never deletes, overwrites or repairs that directory automatically. Independent
disjoint clones can continue with an overall Failed/Partial result. Unknown process
consequences block all subsequent mutations and fresh Execute, including selections
without Git. Existing journals are never cleared by inspection.

Read-only application Git, VS Code, Homebrew, assisted App Store inventory and scalar
preference observations have separate deadlines and cannot turn timeout into absent/matching state. Budgets,
ownership limits and remaining real-Mac qualification belong to the
[Core process contract](../core/APPLICATION-INTERFACE.md#external-process-waiting-and-git-clone-r5).

### Linked Git worktree capability limits

Repository Discovery scans HOME folders classified as `workspace` for `.git`
directories and files, without following directory symlinks. Explicit additional
roots use `MACSEED_WORKSPACE_ROOTS`: newline-separated HOME-relative directories
(for example `Documents/Code`), subject to the same path/alias checks. Roots must
exist; external paths, traversal and symlink roots are rejected. A pass is bounded
to 50,000 filesystem entries and the metadata limits below.

Discovery groups main/linked checkouts by native common-directory observations,
cross-checks registration, branch and OID, and retains independent groups even
with equal origins. Duplicate basenames, nested paths and detached HEAD are
supported. Missing, locked, prunable, external or otherwise unsupported registered
members exclude their whole group and dependent nested checkouts. Aggregate
counts in `inventory.conf` record these conditions without private paths/reasons;
they are not Bundle members. Unreadable or inconsistent observations fail with
`2` and preserve the previous snapshot. Exclusions return `1`; Capture exposes
an entirely excluded Git inventory as `unsupported`, and read failures as
`observation_error`, never selectable absence or independent clones.

Git reads disable optional index writes and fsmonitor. Repository includes,
filters, partial-clone configuration and alternates remain unsupported; Discovery
does not run fetch, clone, checkout, worktree mutation or external filters.

Legacy Bundle repository records do not encode a common Git directory or relationships
between worktrees. Restore can inspect an existing linked worktree, but ordinary
planning still handles individual records: an absent path plans a clone, and branch
mismatch can plan checkout without detecting occupancy in another worktree. This
does not provide topology restoration or justify treating an absent linked worktree as an
independent clone. The bounded refusal-continuation gate above rejects linked or
shared topology. Adding `.git` file detection alone is not a complete solution.

Topology-aware Discovery and Capture implement Phase 2 of the
[Workspace/Git checkpoint](../../ROADMAP.md#complete-workspace--git-worktree-restoration)
using the Phase 1 schema below. Phase 3 adds read-only Core Restore Preview;
Phase 4 adds Core Restore Execute and Global Verification; Phase 5 adds selected
VS Code workspace descriptor restoration; Phase 6 adds read-only Environment Status
within the limits below.
Independent-clone fallback is forbidden. Protocol V1
retains its selection/plan model. Capture inventories use stable checkout IDs and display names.

### Workspace topology schema — Phase 1

**Implemented: schema, Discovery, selected Capture, Bundle inspection, Core Restore
Preview/Execute, Global Verification and read-only Environment Status.**
Capture validates new relationships/dependencies before using the existing Preview
for other selected domains. Its temporary Preview Blueprint omits new topology;
the saved Bundle retains the original explicit selection. Core Prepare/Execute use
private staging and explicit selection narrowing. Environment Status preserves the
original selection in private staging and uses the same qualified topology readers.
Ordinary CLI Bundle unpack continues to reject topology; Core Execute has a separate
validated admission to the existing publication and owned Bootstrap paths.
Discovery publishes the complete Workspace group through the existing rollback path.

`workspace/repositories.conf` retains the existing required fields and sectional
Config Engine. New records additionally require `TOPOLOGY_VERSION="1"` in every
section. Section IDs are `checkout-<sha256>`: SHA-256 of UTF-8
`checkout + NUL + NFC(HOME-relative path)`, without `~/` in the hashed path.
`NAME` is a display label; duplicate basenames are valid. IDs survive source/target
HOME changes and inventory reordering; moving a checkout changes its ID.
The legacy validator remains strict in legacy mode. Ordinary CLI Workflow,
Preview and Bootstrap validate topology v1 and admit only selected singleton
named-branch groups to existing repository actions. Linked/shared or detached
groups are refused before mutation. Topology Bundle execution uses Core Restore,
never the legacy independent-repository consumer.

`workspace/topology.json` is a strict JSON object with these required fields:

| Field | Contract |
| --- | --- |
| `contract` | Integer `1` |
| `roots` | Nonempty list of HOME-relative discovery roots: existing Workspace roots plus explicit roots; at most 64 |
| `groups` | Nonempty list of repository groups |
| Group `id` | `repository-<sha256>` using the same identity rule with kind `repository` and the base path |
| Group `base_item_id` | Existing checkout section ID, also present in this group's members |
| Group `object_format` | `sha1` or `sha256` |
| Group `members` | Nonempty list of `{item_id, head_kind, head_oid}` |
| Member `head_kind` | `branch` or `detached` |
| Member `head_oid` | Nonzero lowercase hex OID, 40 or 64 characters according to `object_format` |

Every repository section belongs to exactly one group. All members have the same
recorded origin; equal origins alone never merge independent groups. `PATH`,
`REMOTE` and `CURRENT_BRANCH` remain authoritative in the sectional file. Named
HEAD requires a valid nonempty branch; its source OID is diagnostic, not a promise
of identical history. Detached HEAD requires an empty `CURRENT_BRANCH` and exact
OID. Only the new schema validator admits that combination; it cannot enter the
old consumer through a placeholder branch or a flat-record fallback.

All checkout paths must lie under a declared HOME-relative root. Bundle paths use
`~/...`; packing converts sectional source-HOME absolute paths through the existing
portability path. External destinations, traversal, controls, `.git` components,
duplicate checkout destinations and case/Unicode aliases are rejected. Nested
checkouts add parent dependencies; cycles between nesting and base dependencies are invalid.
Optional target inspection rejects symlink/filesystem aliases and access/type
errors without creating paths. Physical identities are transient validation data.

Each selected linked member requires its explicitly selected base; selected nested
checkouts also require their parent checkout. A Workspace Folder and a checkout
at the exact same validated path are two roles of one destination, not a conflict.
Both selected roles remain in their respective Bundle records. Folder structure
alone does not select or require Git, including when nested inside an unselected
checkout. Cross-role conflicts and target checks use only selected roles;
full inventory/schema validation remains mandatory. Topology Preview plans the
checkout as the owner of shared destination creation; the folder row retains its
relationship with action `none`. [Execute](#topology-restore-execute--phase-4)
verifies the resulting directory without precreating it ahead of clone admission.
No fallback is allowed.
Selection never adds a base or other hidden dependency. Validate the full inventory
before reducing it to the selected Bundle projection; records and topology members
must then match exactly.
Unknown fields, duplicate JSON keys and mixed legacy/topology records are invalid.
Absolute common-dir paths, Git objects, filesystem identities, credentials and
project contents have no schema fields. HTTP(S) userinfo/passwords/query/fragment
are rejected; local/file origins are not portable topology inputs in Phase 1.

The optional Blueprint item section `[vscode-workspaces]` carries a
separately selected capability; an absent or empty section means no selection.
Packing and unpacking omit an empty section to preserve legacy Blueprint syntax.
`workspace/vscode-workspaces.json` contains `{contract: 1, items: [...]}`. Each item
has `item_id`, portable `path` ending in `.code-workspace`, and ordered `folders`.
Its ID uses kind `workspace` and the descriptor's HOME-relative path. Each folder
has `domain` (`git-repositories` or `workspace-folders`), `item_id`, `subpath` (empty
for the root, otherwise safe relative components), and optional `name` (160 UTF-8
bytes maximum). References must resolve; selected descriptors require explicitly
selected dependencies. Arbitrary settings, tasks, launch data and file bytes are
not accepted. Discovery accepts bounded JSON/JSONC folder relationships and names;
other descriptor content is discarded. Native Capture and Rebuild Selection expose
individual descriptors under **Advanced → VS Code Workspace**, using the unchanged
`vscode-workspaces` domain, stable IDs and safe basenames. Only explicitly selected
descriptors with their selected dependencies enter the Bundle. An empty selection
adds no extension requirement.
Confirmed missing folder references exclude only that descriptor as unsupported.
Access errors or changing observations fail the snapshot and preserve prior state.

Bundle format/version stay `mac-bootstrap-bundle` / `1`. The new allowlisted
members require manifest `required_features` entries `workspace-topology: 1`
and/or `vscode-workspaces: 1`, exactly matching the payload. Existing size/checksum
validation applies; each metadata/sectional topology input is limited to 1 MiB,
lists to 2,048 entries, while the archive retains its 48 MiB / 32-member limits.
Missing sidecars/markers, unsupported versions or capabilities fail closed.
Old Core rejects the new archive members through its existing strict allowlist.
Old `.mbt` and Blueprints retain their IDs and flat-record semantics; no topology
is inferred or automatically migrated. Future migration of a saved Selection must
use an unambiguous observed path mapping, never basename matching alone.

Static branch metadata validation does not invoke or require Git. Future Git
operations must additionally pass native `check-ref-format --branch` and readiness
checks. Git version alone is not a worktree parser capability. The read-only probe
checks `git --version` before/after `git worktree list -h` in an observed checkout, requiring both
`--porcelain` and `-z` in the advertised options. Git 2.24.x lacks `-z`; unsupported
options, missing Git or changing version evidence never fall back to line parsing.
The producer then validates actual NUL-delimited records with a bounded strict
parser; unknown/duplicate fields, ambiguous paths and malformed records fail closed.
Git 2.24.3 therefore reports Unsupported; no alternative line parser is qualified.

### Topology Restore Preview — Phase 3

Core Prepare validates the original Bundle, narrows its private Blueprint, validates
explicit base/parent dependencies and observes only selected target paths. Existing
Preview handles other domains using a private compatibility Blueprint. The domain
inspector reuses Discovery's qualified porcelain parser and safe local Git readers;
it does not publish Restore configuration or run Git mutations. When no checkout
exists, the capability probe uses builtin `git worktree -h` and requires the explicit
`list ... --porcelain [-z]` synopsis, with unchanged version evidence before/after.

| Target evidence | Preview |
| --- | --- |
| Absent/empty base | `clone` / planned; detached HEAD is conditional on finding the exact commit after Clone |
| Absent/empty linked destination, available base and local branch/exact commit | `add_worktree` / planned |
| Matching common repository, exact origin and desired HEAD role | satisfied; local changes retained |
| Different HEAD, available/free local target, clean tracked/staged state, no protected-path overlap | `switch_branch` / planned |
| Wrong destination/origin/common repository, occupied branch, protected-path overlap | conflict |
| Missing local branch/detached commit in an available base | blocked; no branch creation/fetch is inferred |
| Selected base/parent has a planned creation | conditional dependent action; reinspection after creation is required |
| Missing qualified capability or unsupported repository configuration | blocked / Unsupported |
| Access failure, corrupt required Git evidence or changing observation | unknown / Unverified |

Named branches match by name, irrespective of the diagnostic source OID. Detached
HEAD requires the exact available commit. Independent clones never satisfy linked
relationships. Symlinks in destinations or Git metadata, aliases, submodules,
external Git directories and unqualified Git configuration or index flags that can
hide edits fail closed. Git operations/locks
block planned HEAD changes. Registered-but-missing worktree destinations are conflicts;
folders below an unavailable selected checkout wait for that dependency.
Selected checkout evidence is read twice and must agree; its private digest binds
target changes into the prepared-plan identity. Reads use no optional index locks,
no lazy fetch, no prompts, disabled fsmonitor and bounded process/output budgets.
Already Match uses checkout metadata and tracked/staged status, without collecting
additional file-content evidence. Content symlinks and large ignored build products do
not obstruct a no-op. `protected_files` is omitted when that evidence is not needed.
Potential Git changes still hash tracked, untracked and ignored file evidence
privately (16 MiB per pass, 4,096 names per enumeration); symlinks and exceeded bounds
block the action. Fixed typed reasons distinguish count/byte limits, file types,
hooks, configuration, index flags and worktree metadata without exposing private values.
File opens use `O_NOFOLLOW | O_NONBLOCK`; `fstat` must confirm the original regular
file identity before any bytes are read. Reads use at most 64 KiB chunks with
deadline checks before/after each read; type/identity changes fail closed and
descriptors always close, including a regular-file-to-FIFO race.
An existing safe Workspace Folder is satisfied independently of a Git blocker at
the same destination. An absent shared destination remains owned by the checkout
plan; no separate directory creation or dependency bypass is introduced.

Potential Git actions reject native
local/global/system `core.hooksPath`, configured hooks or unresolved config includes
without following those paths. Clone also rejects custom template overrides.
For existing repositories, executable `post-checkout`, `post-index-change` and
`reference-transaction` hooks in the common hooks directory block switch/add plans;
symlinks, special files and observation failures also fail closed. Nonexecutable
regular hooks are inert. Already Match needs no Git action and retains its no-op
result despite hooks. Hooks are never executed, edited or disabled by Preview. Execute repeats this
qualification and also disables hooks in its owned Git command profile. See
[Git hook semantics](https://git-scm.com/docs/githooks).

### Topology Restore Execute — Phase 4

Core Restore reuses the same Bundle validation, Selection, prepared-plan identity,
publication recovery, SSH prerequisites, owned Bootstrap and Global Verification.
The Workspace domain consumes a private digest-bound execution context; legacy
Bootstrap never receives linked records as independent Clone requests. Every
mutation rechecks source/staged/published inputs and the confirmed scope, then
fresh destination, Git metadata, hooks/configuration, branch occupancy, commit and
file-preservation evidence. No new action is inferred for an unselected checkout.

Execution orders selected base and nested dependencies before their children.
Missing parent directories are created without following symlinks. Shared
Folder/checkout destinations belong to Clone/Add Worktree; folder-only selection
creates structure without selecting Git. Matching checkouts perform no Git mutation.
Clone uses the existing bounded Git/SSH executor. Linked creation uses native
`worktree add --detach` with an exact local commit; a named requirement then uses
`checkout --no-guess --no-overwrite-ignore` after fresh inspection. This avoids
Git's implicit remote-tracking branch creation. Existing safe HEAD changes use
the same owned executor and qualified local branch/exact detached commit.

A new Clone normally creates only its selected local branch. Other named linked
requirements remain blocked if their local branches are absent; remote-tracking
refs do not authorize branch creation. Detached requirements after Clone are
conditional on exact commit availability. There is no fetch, force, reset, clean,
prune, remote replacement or independent-clone fallback. Git/SSH, filters/LFS,
submodules and configuration exclusions are not expanded by this phase.

Each Git subprocess uses the existing timeout/output bounds, process-tree ownership
and write-ahead journal. Native success is followed by independent topology and
other-worktree preservation checks. A retained partial destination is fenced from
retry; no automatic checkout/worktree deletion is performed. Unconfirmed process
or preservation consequences retain the operation-wide ExternalProcesses fence.
Graceful Stop completes the owned step and prevents the next launch; resume means
fresh Preview and confirmation. Force Stop can require manual lifecycle inspection.
Publication recovery protects configuration only, not Git state.

#### SSH dependencies of planned clones

Topology Restore qualifies literal scp-style and `ssh://` destinations through
`modules/ssh/git_dependencies.py`, reusing the SSH snapshot parser, Safe Merge and
IdentityFile qualification. Only planned clones are inspected: matching checkouts,
local worktree/HEAD operations and HTTPS remain independent. Existing file/local
transport admission is unchanged; this does not add file remotes to topology Bundles.

| Clone finding | Preview |
|---|---|
| Safe local configuration and qualified explicit references | Changes Planned; remote authentication untested |
| Selected Host publication or possible selected identity import required | Conditional; no claim that the encrypted package contains the needed key |
| Missing/unqualified required explicit reference | Clone blocked; configuration itself can still retain its advisory |
| Differing selected Host or unsupported/unsafe SSH input | Clone blocked; existing files preserved |
| Existing matching checkout | Already Matches; no SSH requirement added |

The selected effective snapshot includes only explicitly approved corrections.
Literal Host matching is case-sensitive; HostName is never reverse-mapped into an
alias. Qualified literal profiles can carry the everyday preferences and inherited
settings defined below. A shared default alone cannot qualify an unlisted clone
destination. A qualified live Include graph can supply the effective literal
profile. The executor snapshots its inert settings without passing Include paths
to SSH. Explicit `ProxyJump none` is eligible. A route requiring a jump, forwarding
or control settings is blocked. An unrelated jump profile does not delegate a direct
clone. Include-managed targets retain the existing matching-only publication rules. Complex patterns, Match, certificate/provider expansion and
default key discovery remain outside this check. Core evaluates the admitted profile with system OpenSSH in configuration-dump
mode. URI user and port override profile values; scp-style destinations can override
the user. Only a plan whose every planned clone resolves directly to a numeric IPv4
loopback address can omit the internet prerequisite for Git. DNS names, including
localhost, and mixed external selections keep the gate. Other domains keep their
own prerequisites. The effective host, user and port stay in private evidence.
At most 32 distinct literal destination/user/port combinations are qualified, using the existing per-profile reference/location
bounds and a 1 MiB budget for private dependency details; excess rows stay
unqualified. Planned configuration must also fit the Clone Executor's unchanged
128 KiB inert-config limit. All explicit ordered file references must qualify; implicit files,
unbound agent identities and `IdentityFile none` remain unassessed remote authentication inputs. Unsupported
local configuration remains unresolved rather than being interpreted speculatively.

An existing destination identity can qualify through the runtime's `SSH_AUTH_SOCK`
without captured SSH configuration or keys. Core requires a safe explicit file pair,
reads only its public key for this path, and uses native `ssh-add -T` to obtain and
verify a fresh signature from the expected key. Listing an agent's keys is insufficient.
The socket must be user-owned inside a private, safely traversed directory. Public
key bytes, pair metadata and socket identity enter private plan evidence; the proof
is repeated during authoritative Execute preparation and before clone admission.
A changed endpoint, key or file binding invalidates the prepared plan. Agent failure
cannot retain an earlier qualification. Desktop forwards only its own agent locator;
it never starts an agent, loads/unlocks keys or inherits Terminal credentials.
This proves local possession, not Git server authorization or remote authentication.

Only fixed clone reasons enter ordinary events; no Host/key relationship or extra
dependency task is published. Private per-clone evidence extends the existing
digest-bound Workspace context and prepared-plan diagnostics. After successful
Secure Import, only receipt-qualified changes to the required paths may update key
bindings. Failed/cancelled import never reaches Git. The existing Restore SSH
prerequisite publishes/verifies configuration before Workspace; the consumer and
Clone Executor admission recheck exact expected config bytes and safe key evidence,
including the inert config snapshot actually supplied to SSH. Native host-key,
BatchMode, process ownership, cancellation and retained-partial safeguards remain.

An unrelated SSH dependency does not mark HTTPS or local worktree operations
blocked. Existing operation-wide readiness still applies when an unsafe/conflicting
SSH Configuration category is explicitly selected; exclude or resolve it before
Execute. Late native Git failure retains the existing stop/fence policy. Legacy
non-topology Restore retains its existing readiness and executor contract, without
the new per-clone dependency projection.

Global Verification emits the existing coverage/conformity records with a
`topology` predicate for each selected checkout and directory predicates for
folders. It independently checks common repository/base/linked relationship,
origin, required HEAD and dependencies. Partial, blocked or unobservable results
cannot establish full verification. A successful repeat Preview reports Already
Match. Local disposable fixtures qualify this implementation; hosted CI and
representative real-Mac Execute qualification remain separate gates.

### VS Code workspace descriptor restoration — Phase 5

Structured Core Capture/Restore and Desktop support the optional `vscode-workspaces`
extension through the existing Selection, Preview, Execute and Verification path.
Each descriptor requires its explicitly selected Workspace Folders and Git checkouts,
including base/parent dependencies. Missing selection returns `workspace_dependency_missing`;
Core never adds dependencies. Folder-only descriptors need no Git capability.
Combining descriptors with selected legacy flat Git records requires a fresh
topology Capture; Core refuses that unqualified mixed runtime scope.

Preview inspects both the descriptor and its referenced directories. Execute orders
selected folders/checkouts before descriptors and rechecks the prepared scope and
source/staged/published inputs before writing. An absent descriptor is created
exclusively, with mode `0600`, as JSON containing only ordered `folders`, relative
paths and optional display names. Parent traversal uses HOME-anchored directory
handles without following symlinks. No source HOME path, arbitrary settings/tasks,
launch data, extension configuration or original file bytes are copied. VS Code
is never launched.

An existing descriptor with the same ordered relationships and names is Already
Matches, even if it has additional unrelated settings. Different relationships,
names or unsafe destinations are conflicts; no overwrite, merge or deletion occurs.
An enclosing branch switch is also blocked when a selected existing descriptor is
tracked by that checkout, protecting it from Git replacement or deletion.
Unreadable, malformed or changing observations remain Unverified. Missing referenced
subdirectories must be restored by the selected checkout or explicitly selected
Workspace Folder; the descriptor action never creates them implicitly.

Global Verification uses the `folder_relationships` predicate and confirms actual
relationships, display names and dependencies. File presence alone is insufficient.
Creation and no-op results use the existing operation/mutation records; failed writes
retain their state for inspection. Repeated matching Restore performs no descriptor
write. Protocol V1 and diagnostics carry IDs, safe labels and fixed reasons, never
raw descriptor contents or private absolute paths. Legacy Bundles without this
optional extension retain their previous schema and behavior. Disposable fixtures
cover this implementation. The [bounded real-Mac Core E2E](../../ROADMAP.md#complete-workspace--git-worktree-restoration)
includes descriptor restoration, relationship verification and repeat/no-op.
Native Desktop E2E with the retained selected Bundle, full SIGTERM reconciliation/
recovery and packaged clean-Mac qualification remain open.

### Topology Environment Status — Phase 6

Core Bundle comparison supports selected ordinary/base/linked Git checkouts,
supported nested dependencies, Workspace Folder structure and VS Code descriptor
relationships. It validates the optional payloads and explicit selection, then
uses the existing topology inspector in a read-only comparison mode. Legacy Git
Verification does not also inspect those checkouts. Other selected domains keep
their existing Comparison behavior; the saved Blueprint is never narrowed.

| Qualified target evidence | Comparison |
| --- | --- |
| Matching common repository, origin, required HEAD and verified dependencies | Matching |
| Confirmed absent/empty checkout destination, or absent descriptor with verified dependencies | Missing |
| Confirmed different origin, common/base/linked relationship or required HEAD | Differing |
| Existing supported descriptor with different ordered folder paths/display names | Differing |
| Unverified selected base/parent/folder dependency or missing referenced subdirectory | Unverified |
| Non-Git destination conflict, symlink, operation lock or retained lifecycle uncertainty | Unverified; Needs Attention |
| Unqualified Git capability/configuration or unsupported descriptor structure | Unsupported within Unverified |
| Failed, malformed or changing observations | Unverified; never Missing or Matching |

Named branches compare by name; their captured OID remains diagnostic. Detached
HEAD compares by exact OID. Comparison does not require a prospective checkout's
local branch/commit to be available to prove a different current HEAD. It does not
qualify a future mutation, inspect remote availability, or collect project content
for a planned branch switch. Existing Git configuration/submodule/filter exclusions
remain. Folder-only descriptors require no Git capability. A shared existing folder
can match its structural requirement independently of its Git role; enclosing
selected checkout dependencies still apply.

Both observation passes must agree. Each checkout contributes one `topology`
predicate, each descriptor one `folder_relationships`, and each selected folder
one `directory` predicate to the existing Verification/Comparison collector.
Source Bundle and staged-input fingerprints are checked before returning results.
No target files/refs, ordinary Generated Configuration, Blueprint or SSH identities
are changed; private staging is removed. Invalid selection/payloads fail validation;
mixed selected legacy Git records plus descriptors still require a topology Capture.

Focused disposable Core/Desktop validation establishes this implementation, not
representative real-Mac Execute/E2E acceptance. The
[remaining gates](../../TODO.md#complete-workspace--git-worktree-restoration)
remain open. Status never authorizes Restore or cleanup.

## VS Code settings lifecycle

`vscode/settings.json` is an optional byte-for-byte snapshot. Missing source
warns with `1`; existing source must be a readable regular file or returns `2`.
Contents, including JSONC comments, are not transformed or newly JSON-parsed.

Preview and Apply check the same HOME-relative directory identities, ownership,
permissions and ACLs. The Finder hidden flag on `~/Library` is preserved and
bound to that directory. A matching leaf symlink remains a read-only no-op.
Writes require safe regular single-link files, supported flags and metadata,
and filesystem support for exclusive creation and exchange. An unsafe backup,
ancestor link or incomplete publication blocks a write. The source and existing
settings and backup are bounded to 33 MiB each. Backup replacement cannot
grant broader access to previously private settings.

Restore binds the observation to Preview and rechecks it before writing.
Create missing directories one component at a time. Save the observed original
in `settings.json.bootstrap.bak` before updating the target. Verify the new
bytes, metadata and displaced file after exchange. The shared publisher retains
displaced inodes under private `.macseed-shell-predecessor-*` directories.
For opaque settings and backup replacements, a new staging inode may retain
its own OS-created `com.apple.provenance` value observed before the metadata
copy. Other copied attributes must match exactly. Source and displaced metadata
remain bound to the original, and published metadata must match staging.
An interrupted staging step may leave only `observed` before any exchange.
Preview reports `vscode_settings_recovery_pending` for retained pending evidence
and blocks automatic publication even if the backup matches the current settings.
If a competing save wins the last instant before exchange, the new settings
may already be visible. The actual displaced edit remains in
`.macseed-shell-pending-*/swap`. Apply reports failure and blocks automatic
retry pending review. Preserve both sides and the backup.

### Recovery before VS Code settings exchange

Application Restore records a private fingerprint of the directory chain,
settings and backup immediately before each replacement, including a backup
already published by this attempt. After collecting the failed Bootstrap and
its workers with complete reporting, Core can retain a separate
`vscode-observed-<owner>` record under the private ExternalProcesses journal.
This binds the operation, lock and HOME identities, replacement scope, original
file observations, pending directory and its sole `observed` file. It records
no successful publication. The copy can have incomplete metadata and is never
used to reconstruct settings.

For an explicitly authorized recovery, run this from the checkout for the
affected account while other workflows are stopped.

```bash
python3 -B modules/vscode/settings.py recover
```

The helper takes the configuration, HOME and lifecycle locks. It requires the
same quiescent owner, unchanged bytes, file identities and metadata, and exactly
one qualifying pending directory. It archives that directory intact under
`.macseed-vscode-recovered-<token>` beside the settings using exclusive renames.
A second pending name keeps publication blocked through the move and recheck.
If the final rename races with an edit, the helper keeps the archive and
restores the pending fence before releasing the locks.
The settings, backup, earlier predecessors and failure evidence stay in place.
Exit 0 permits a fresh Preview. The archive invalidates the previous prepared ID.
Rebuild still requires its usual confirmation and Verification.

Exit 2 requires review. Preserve all evidence. This includes legacy observations
without independent owner evidence, an active or unconfirmed operation, multiple
workspaces, unexpected entries, a swap, a publication receipt or a predecessor
with the same token, unsafe links, changed files and interrupted archival.
Repeating recovery after success cannot
consume the archive. Preview and Check never perform recovery.

## Git generated state

`git.conf` uses native Git config syntax. Readers use `git config --file ...
--no-includes` and reject unknown and duplicate keys. The seven historical
requirements retain their names and selection behavior: `user.name`, `user.email`,
`init.defaultBranch`, `pull.rebase`, `core.editor`, `user.useConfigOnly` and `pull.ff`.
Bundle V1 declares the highest Git feature in the selected payload. Historical keys
alone need no Git feature declaration. Everyday settings, aliases and global ignore
rules in their historical forms require version 2. Historical personal/work profile
records use version 3. Additional selections and extended forms use version 4.
Projection recomputes the exact feature for the selected records.

Discovery reads direct global-file entries with origin checks. The qualified
profile graph below is the only supported include graph. Other includes in the
primary or XDG global file mark the category externally managed. Discovery emits
an empty snapshot with a warning and Restore preserves the configuration.
Ambiguous keys across direct global files are excluded at source and block target
action. `GIT_CONFIG_GLOBAL`, symlinks and foreign ownership block automatic Apply.

Absent key means unmanaged, not deletion. Category is `git-configuration`;
optional same-named item section selects individual keys. An absent item section
in an old Blueprint selects all present keys; an explicit empty section selects
none. Stale absent-key selection warns without deletion. Without Blueprint all
present supported keys participate.

`user.name`/`user.email` must be nonempty single-line control-free strings.
Git validates `init.defaultBranch`. The identity, branch, profile and Git data-path
checks exclude recognized credential material. Unsupported recognized preferences
produce partial Capture coverage without exposing their values. `pull.rebase` accepts
`true/false/merges/interactive`; `user.useConfigOnly` accepts `true/false`;
`pull.ff` accepts `true/false/only`. Discovery normalizes Git-valid boolean forms.
The historical editor values are `vi`, `vim`, `nano`, `nvim` and `code --wait`.
The provider and additional editor forms are listed below.

Preview shows keys, not values. Bootstrap creates only selected missing direct
global entries and verifies value/origin. Matching state is no-op; differing or
multiple values and unavailable editors warn and preserve the target. Observation
failure blocks mutation and preserves unrelated entries. Preview checks the physical
HOME-relative origin, Git lock, directory chain, mode, ACLs, metadata and proposed
size. Each direct configuration file used for scalar publication is limited to 1 MiB.
Ordinary Bootstrap does not replace values.

Bundle Restore plans `set_setting` for selected differing scalars and restores the
saved value in its unique validated physical origin. Native Git edits a private
copy after Core confirms the unique old value and origin.
Core confirms the ordered rows, rechecks both global files under the destination
Git lock, then publishes through the guarded file exchange. A missing file uses
exclusive creation. Predecessor and uncertain-publication evidence stays in private
local recovery directories. Verification checks the saved value and single origin.
Matching values are no-op and unselected keys remain untouched. Multiple values/origins, unsupported includes, externally managed files, unavailable
saved editors and observation errors retain their existing protections. Restore
never removes keys or changes Capture semantics.

### Personal and work Git identity profiles

Under **Git Configuration**, each identity selects one relationship. Bundle V1
saves its declaration order, scope, portable fragment location and static
`user.name` and `user.email`. Up to 32 disjoint scopes are supported. Historical
**Personal Identity** and **Work Identity** keep their identifiers. Other profiles
use the fragment basename as their display name and a stable identifier derived
from the full portable path. Global defaults
remain separate selections. Selected names, emails and paths are private data in
the ordinary unencrypted Bundle. Unselected identities, fragment comments and other
file contents stay out of the selected Git payload.

| Element | Qualified form |
| --- | --- |
| Global file | A single user-owned `~/.gitconfig`. Each direct default identity key occurs at most once, before the first include. An additional XDG global file, competing system identity or system include/file-consumer directive blocks profile qualification. |
| Condition | One direct `[includeIf "gitdir:~/Projects/Work/"]`-style condition per profile. The trailing slash includes repositories below that directory. Scopes have 1–8 literal ASCII components, at most 256 characters total. Each component has at most 63 characters, starts with a letter or digit and may contain letters, digits, spaces, underscores, dots and hyphens. A trailing space or dot is unsupported. Roots must be disjoint even under case folding. |
| Fragment | Historical locations are `~/.gitconfig-ROLE`, `~/.config/git/ROLE.inc` and `~/.config/git/ROLE.gitconfig`. Custom names include `.gitconfig-NAME`, `NAME.gitconfig` and extensionless or `.inc`/`.conf`/`.cfg` fragments in qualified Git directories. Relative locations resolve from the primary file. Execute creates missing safe ancestors at mode 0700. Preview never creates directories. |
| Contents | Exactly one value for each identity key, in either order. Each value is nonblank, at most 512 UTF-8 bytes and excludes the Unicode Other categories (control, format, surrogate, private-use and unassigned). Primary and fragment files are bounded to 64 KiB and 8 KiB. Nested includes, extra keys, ambiguous origins, shared declarations and unsafe files or ancestors block qualification. |

The primary and fragments must be direct, single-link, user-owned regular files
with mode `0600`, `0640` or `0644`. The filesystem guards check directory
ownership, ACLs, flags and extended attributes. Publication requires support for
exclusive rename and atomic exchange on the destination volume.

Macseed parses the held file bytes through native Git with includes disabled. It
constructs a temporary global configuration containing only admitted declarations
and checks both identity values, global scope and physical origin using native
Git in disposable repositories inside each scope and outside all scopes.
Repository-local settings, environment overrides and commit authorship are outside
this global-configuration check. For a linked worktree Git matches its resolved
Git directory. A checkout under Personal linked to a main repository under Work
used the Work fragment in the disposable Restore test. [Git conditional includes](https://git-scm.com/docs/git-config#_conditional_includes)

Prepare observes active declarations, selected candidate files and directory
identities together. Execute rechecks that evidence and takes exclusive Git
configuration locks. New fragments are created without replacement, then verified
before one guarded primary-file publication activates the declarations. A matching
inactive fragment can be adopted. Explicit global ignore, attributes, mailmap,
commit template and ignored-revisions file references must resolve through direct
HOME-relative or HOME-absolute paths with safe ancestors. Indirect or shared
references, differing fragments and dangling active includes block profile recovery. Existing comments, unrelated settings, file
metadata and declaration order are preserved within the qualified publication
forms. If a race interrupts activation, a newly created fragment may remain
inactive. The guarded publisher retains predecessor or pending recovery evidence.
After an interrupted writer, inspect any surviving Git lock or pending recovery
directory before retrying. Fresh preparation can adopt an unchanged fragment.
Check independently reopens
the graph and verifies the selected bindings. A matching repeat performs no writes.

Workspace checks native conditional declarations against this same identity-only
global graph and binds the observation to Preview. Clones and managed worktree
operations isolate global/system Git configuration. Ordinary Git subsequently
resolves identity through the user's original files. Nested or conflicting
includes, missing or executable fragments and local hook routing remain blocked.

When a joint Restore creates a project-scope parent before publishing its selected
identity fragment, Workspace passes Git a private receipt for the directory it
created. Git reopens the chain under HOME and compares its identity, mode and
ownership with that receipt. The original observation still binds the root
configuration, fragments, earlier ancestors and management markers. A replacement,
an unaccounted-for directory or a new management boundary requires fresh Preview.

### Everyday Git settings and aliases

| Selected requirement | Accepted saved values | Effect during subsequent Git use |
| --- | --- | --- |
| `push.default` | `nothing`, `current`, `upstream`, `simple`, `matching` | Selects the default push refspec behavior. |
| `push.autoSetupRemote` | Boolean | Sets upstream tracking on a qualifying first default push. |
| `fetch.prune` | Boolean | Prunes stale remote-tracking refs according to the fetch refspec. |
| `rebase.autoSquash` | Boolean | Reorders fixup and squash commits during interactive rebase. |
| `merge.ff` | Boolean or `only` | Controls fast-forward merging. |
| `merge.conflictStyle` | `merge`, `diff3`, `zdiff3` | Selects conflict-marker style. |
| `commit.verbose` | Boolean | Controls the diff shown while composing a commit. |
| `diff.algorithm` | `myers`, `minimal`, `patience`, `histogram` | Selects the diff algorithm. |
| `diff.colorMoved` | `no`, `default`, `plain`, `blocks`, `zebra`, `dimmed-zebra` | Selects moved-line coloring. |
| `branch.sort` | `refname`, `committerdate`, optionally prefixed with `-` | Orders branch listings. |
| `tag.sort` | `refname`, `version:refname`, optionally prefixed with `-` | Orders tag listings. |
| `rerere.enabled` | Boolean | Records and reuses conflict resolutions during subsequent Git operations. |

Discovery canonicalizes the supported Git boolean spellings, including bare
true and explicitly empty false for these new boolean keys. Equivalent target
booleans satisfy the requirement. Restore replaces ordinary supported scalar
drift in a unique direct origin. It preserves conflicting bare values and
unrecognized target forms. The extended catalog includes `color.ui`, line-ending
and path quoting preferences, short/branch/untracked status, fixed log-date
styles, rename detection, `push.followTags`, `fetch.pruneTags`, `rebase.autoStash`
and `rerere.autoupdate`. These settings affect future user Git commands. Macseed
never pushes tags, prunes refs, rebases or stages resolutions as part of recovery.
A selected `push.default=matching` uses capability 4. It affects which branches a
subsequent user-initiated default push publishes. Macseed issues no push. The catalog defines the exact
saved scalar values. [Git setting catalog](../../modules/core/git/settings.tsv)

Each alias is selectable independently. Ordinary `alias.NAME` and the native
`[alias "NAME"] command` spelling retain their exact parsed values. The latter
supports spaces, case and Unicode when the target Git advertises subsection
aliases. The five historical keys retain their selection identities. Additional
IDs bind the exact physical key. Examples include `status -sb`,
`log --graph --oneline -12`, `log --format="%h %s"` and `diff --cached --stat`.
Only known Git builtins, bounded options, format strings, refs and relative
arguments are admitted. Shell aliases, leading Git options, external commands,
execution switches, credential-like values and ambiguous definitions are excluded.
Macseed never invokes the alias. Differing target aliases are preserved.
[Git aliases](https://git-scm.com/docs/git-config#Documentation/git-config.txt-alias)

### Global ignore rules

`macseed.globalIgnore` is one selectable generated requirement. Its private
value encodes a binding kind (`dot`, `xdg`, `default` or a canonical `path-` token), a colon and canonical
base64 for the exact UTF-8 bytes (up to 32 KiB). Only an explicit binding
publishes `core.excludesFile`. Macseed never installs the generated
`macseed.globalIgnore` key into Git. The ordinary Bundle is unencrypted.

A single direct `core.excludesFile` may name `~/.gitignore_global`,
`~/.config/git/ignore` or another qualified HOME file, such as
`~/Rules/team.ignore`, using tilde or the matching source HOME path. Restore
writes the portable tilde spelling when adding a binding. With no explicit
setting, Git's standard XDG ignore file is eligible when no system override or
unqualified system include intervenes. An unreferenced `~/.gitignore_global`
is unmanaged. G1 restricts XDG to its default HOME location. Project
`.gitignore` files, repository exclude files, external destinations and ignored
project contents stay outside the Bundle. [Git ignore precedence and syntax](https://git-scm.com/docs/gitignore)

Capture preserves comments, ordering, negation, escapes, CRLF and final-newline
state. It excludes the entire file on unsupported metadata, control bytes,
recognized credential material or source-manager markers. Eligible files are
user-owned, regular, single-link, mode 0600, 0640 or 0644, without file flags,
extended ACL entries or xattrs other than OS provenance. Recovery checks the
HOME-relative directory chain by descriptor and rejects symlinks, writable-by-others
parents and repository or manager roots. It creates missing qualified parents
with mode 0700 and publishes a complete new file at mode 0600 with an exclusive
rename. Existing matching bytes retain their metadata. Differing files and
conflicting bindings are preserved. An explicit dot-file binding cannot hide
existing active XDG rules.

Preview binds the selected direct observations and ignore-file evidence to the
prepared plan. Apply rechecks them before writing. File creation precedes a new
binding. A failure between the two may leave the qualified file available for a
fresh Preview and retry. Independent Check compares both effective global
binding and bytes. Repository-specific ignore precedence and runtime alias
execution are outside this predicate. Workspace continues to protect staged,
dirty, untracked and ignored paths during checkout.

### Practical Git recovery matrix

Each row uses existing Git Configuration selection. Ordered or coupled directives
form a single requirement, so narrowing a Bundle cannot detach a tool override,
a credential reset, a signing reference or a file from its binding. The item inventory is bounded
to 2,048 selections. Generated compound input is bounded to 1 MiB.

| Requirement | Supported forms | Qualification boundary |
| --- | --- | --- |
| Global attributes | Standard XDG attributes or one direct `core.attributesFile` under HOME. Exact bytes including comments, CRLF and final newline state. Explicit text/EOL values, unset/reset text, diff and export-ignore, and unset merge (`-merge`). | Git can expand bare `text` and `export-ignore` through a system or repository macro. An explicit `!merge` can select an external `merge.default` driver. Capture and recovery exclude the whole file in either case. Existing v4 records remain inspectable. Filters, named drivers, custom macros, working-tree encoding and unsupported patterns are excluded. File/origin conflicts preserve the target. [Git attributes](https://git-scm.com/docs/gitattributes) |
| Custom Git data paths | Examples include `~/Rules/team.gitignore`, `~/Rules/team.gitattributes` and `~/.config/git/profiles/Studio.inc`. File kinds use customary Git filenames or a Git-specific directory. Examples of dedicated Git directories include `~/.config/git` and `~/.gitconfig.d`. The portable path is bounded to 12 components and 384 UTF-8 bytes. | Ownership, links, metadata and ancestor checks apply before creating parents or publishing. Existing active default data cannot be silently displaced. Repository-owned, app/startup, external, shared or secret destinations are excluded. |
| Core and sequence editor | `vi`, `vim`, `nano`, `nvim`, `emacs`, `emacsclient -c`, `code --wait`, `subl -w`, `mate -w`. Each editor is independent. | Resolve the named target-local program. Shell commands and arbitrary launchers require an execution contract. |
| Pagers | `core.pager` and per-command log/diff/show/branch/tag/blame/reflog/status/grep/config pagers. Boolean per-command selection, empty pager, `cat`, `less`, `less -FRX`, `less -R`, `more`, `delta`. | Keep direct values together. External pipelines and unqualified programs are excluded. |
| Diff and merge tools | Separate groups for `tool`, `guitool`, known native tool path and supported prompt, backup, temporary-file and trust-exit settings. Vim/Neovim diff, FileMerge, Meld, KDiff3, Beyond Compare, P4Merge and TkDiff use their named executables. | Target must resolve the qualified implementation. Custom `cmd`, external drivers and ambiguous cross-tool fallbacks are excluded. Git can inherit a mergetool command or path when a difftool-specific one is absent. |
| SSH signing | `gpg.format=ssh`, optional standard signer, commit/tag booleans and one public `key::` reference or direct `~/.ssh/NAME.pub` with the captured public blob fingerprint. | Recheck target public bytes. No private-key access, agent use, signing operation or allowed-signers trust database transfer. |
| OpenPGP signing | Full 40-hex v4 key or subkey fingerprint, optional exact-key `!`, standard GnuPG program, `commit.gpgSign` and `tag.gpgSign`. | Match the public packet fingerprint and KBX v1 index in the target default public keybox. Competing stores and configuration that can redirect the keyring block qualification. Short IDs, secret material, keyboxd, other formats and external stores have no qualified correspondence. Signing usability requires separate evidence. |
| Credential helpers | Exact ordered empty resets and `osxkeychain`, `manager` or `manager-core`, including registered GCM paths. HTTPS host contexts and `useHttpPath` are supported. The exact GitHub CLI `!gh auth git-credential` declaration, including registered absolute paths, is admitted for GitHub and Gist. GCM explicit storage is restricted to `keychain` or `none`. | Qualify program metadata without invoking it. Preserve order and reset semantics. Reject competing origins, unqualified stores, extra credential settings, arbitrary shell snippets, credentials embedded in URLs, tokens and plaintext helpers. Keychain contents and remote authentication stay outside recovery. [Git credentials](https://git-scm.com/docs/gitcredentials) · [GitHub CLI](https://cli.github.com/manual/gh_auth_setup-git) · [GCM configuration](https://github.com/git-ecosystem/git-credential-manager/blob/main/docs/configuration.md) |

Custom ignore filenames include `gitignore` or `.gitignore` with an optional
dot, dash or underscore suffix, and files ending in `.gitignore` or `.ignore`.
Attributes use the corresponding `gitattributes` name or `.gitattributes`
suffix. Inside a Git directory, `ignore`, `excludes` and `attributes` naming
families also accept descriptive suffixes. The portable-path and command
grammars define the full accepted spellings.
[Git data paths](../../modules/core/git/data_paths.py) · [Alias and provider forms](../../modules/core/git/preferences.py)

Target provider evidence includes the resolved executable, installation origin,
ownership, permissions and file identity. Supported origins are platform tools,
registered application launchers and matching installed Homebrew formulae.
For Xcode's Keychain helper and FileMerge launcher, Core resolves the active
developer directory using system tools, checks the Xcode bundle identity and
requires the expected physical tool path, protected metadata and Apple signing
identifier. Versioned Xcode installations use the same checks. The fixed Command
Line Tools Keychain helper and Homebrew Git retain their own installation paths. Capture and Check do not
launch providers. In ordinary Git use the user's environment and repository
configuration can override a global preference. Check verifies the admitted
global declarations and qualified local dependencies. Repository-local and system
attributes can independently affect a subsequent user checkout.

Managed Git uses noninteractive editor and pager settings. Workspace clone
suppresses credential helpers and global attributes. Its independent gate admits the
qualified [identity-only graph](#personal-and-work-git-identity-profiles). Proprietary
Git client preferences, unpushed commits and working-tree contents are outside this contract.

## SSH configuration

`ssh/config.snapshot` is a `0600` versioned snapshot of canonical supported Host
profiles. Discovery reads `~/.ssh/config` and qualified Include files as data and publishes atomically;
read/parse failure preserves the previous snapshot. Each selectable profile has
one literal, unique Host alias. Case collisions, multi-pattern or negated Hosts,
Host patterns other than a literal alias or `Host *`, unsupported Includes and `Match` exclude the source.
An unsupported setting in an independent literal block excludes that Host.
Unsupported shared settings prevent a trustworthy projection for every Host.
The input and canonical projection are bounded to 1 MiB. Full-line comments may
contain Unicode. Directives take unquoted ASCII arguments. Equals syntax and
inline comments are excluded. In an Include graph the first applicable scalar
wins across file boundaries. Standalone blocks reject duplicate historical
scalars. The v5 scalars below use the first applicable value.

The original scalars are `HostName`, `User`, `Port`, `ServerAliveInterval`,
`ServerAliveCountMax`, `TCPKeepAlive` and `ConnectTimeout`. The identity
extension adds ordered `IdentityFile` and explicit yes/no `IdentitiesOnly`,
`AddKeysToAgent` and `UseKeychain`. The everyday extension adds the following
target-independent preferences.

| Directive | Accepted values |
|---|---|
| `AddressFamily` | `any`, `inet`, `inet6` |
| `Compression` | `yes`, `no` |
| `ConnectionAttempts` | Decimal integers 1 through 10 |
| `LogLevel` | `QUIET`, `FATAL`, `ERROR`, `INFO`, `VERBOSE`, case-insensitive |

Discovery visits the preamble, literal and ordinary `Host *` blocks in source
order. For each literal alias it retains the first applicable value of each
scalar and the ordered list of applicable identities. An earlier global scalar
therefore wins over a later per-Host setting. A missing `HostName` stays omitted,
preserving OpenSSH's target-name fallback and lower-priority configuration.
The snapshot materializes those declarations inside each literal Host. Selecting
one or all saved Hosts publishes only their literal blocks. Unlisted hosts have
no saved requirement. Shared rules without a literal Host have no selectable
scope and are reported as unsupported.

Up to 32 `IdentityFile` entries per profile retain their order and spelling.
Accepted file references are `~/path` (portable relative to receiving HOME) and
`/absolute/path` (recognized but portability unresolved), at most 1024 ASCII bytes, with nonempty components
containing only letters, digits, dots, underscores and hyphens. Dot/dot-dot
components, repeated/trailing slashes, relative paths, foreign-user homes,
variables and percent tokens are rejected. Capture preserves their spelling; Restore
changes a reference only through the explicit approval contract below.
A lone `IdentityFile none` suppresses default identity-file loading, not agent
authentication. Mixed `none`/file lists and repeated file references are excluded.
See [OpenSSH semantics](https://man.openbsd.org/ssh_config) and
[Apple Keychain/agent options](https://developer.apple.com/library/archive/technotes/tn2449/_index.html).

Original profiles with explicit `HostName` retain **v1** or **v2** (identity
directives). Shared defaults, omitted `HostName` or everyday preferences use
**v3**. Qualified Include graphs and ProxyJump use **v4**. Forwarding and
connection reuse settings use **v5**. Bundle V1 requires the matching
`ssh-configuration` capability (2 through 5) and
validates that exact version. A v1 snapshot has no required SSH feature. Reading
and narrowing preserve historical grammar, operation gates and coverage.

**Include.** Relative paths start at the user's `~/.ssh`, including when nested.
The equivalent `~/.ssh/…` and literal absolute paths under that same directory
qualify. Each operand names a regular `.conf` file or uses a final `*.conf`
component. Components use ASCII letters, digits, dot, underscore and hyphen,
start with a letter, digit, underscore or hyphen, and are at most 128 bytes.
An empty glob in a qualified directory contributes no declarations. File order
is lexical within a glob and left to right across operands. Preamble and `Host *`
Includes may introduce literal Hosts. Includes inside a literal Host may supply
options and nested option fragments. A new Host or Match inside such a fragment
is unqualified. The caller's active context resumes after each included file.

The observation admits up to four levels below the root, 32 file visits including
the root, 64 operands in total, 16 per directive, eight path components and 1,024
directory entries per listing. Input and expanded configuration each fit 1 MiB.
Traversed entries require the current owner, safe modes, exact unambiguous
spelling, supported ACLs and no links. Cycles, external paths, substitutions,
other glob forms and missing literal files prevent graph recovery. A private
digest binds root ancestry, file identities, metadata and content, and ordered
expansion membership. Discovery rechecks the graph before publication. Capture
rechecks it before packing and Restore binds the receiving graph to its plan.
The portable payload contains selected effective profiles and private evidence.
Restore publishes no fragment files, source comments or Include paths.

**ProxyJump.** Accepted operands are `none` and `[user@]alias[:port]` for one
exact, qualified literal Host in the observed roster. An alias starts with an
ASCII letter or digit and uses letters, digits, dots, underscores or hyphens
(160 bytes maximum). A user starts with a letter or underscore and uses the
same set thereafter (64 bytes maximum). A port is 1–65535 without leading zeros.
The jump Host may have no ProxyJump or explicitly use `none`. Capture excludes
destinations with absent or unqualified dependencies, including cycles and chains.
A narrowed destination retains only its jump Host's comparison digest. This
binds effective scalar values and ordered identity references, without adding
the jump Host to the selection or authorizing its keys. Restore may publish
both selected Hosts together, add a selected missing jump for an otherwise
matching destination, or use a matching existing jump Host. Missing and
conflicting unselected dependencies block publication. Independent Check compares
the dependency again. No workflow executes the saved proxy configuration.

Restore can recognize matching profiles in a qualified target Include graph
as a no-op under v4/v5 target inspection. It preserves any tree requiring additions
or corrections. Atomic publication exchanges only the root file. An independent
writer can change a fragment or glob membership between validation and exchange,
and the retained predecessor covers only the root. On a
qualified flat target the existing atomic publication also protects unrelated
Hosts that reference a newly introduced jump alias. Complex matching, global-only
policies, multi-hop routing and executable proxy commands remain outside recovery.

### Forwarding and control sockets

| Declaration | Qualified user configuration |
|---|---|
| `LocalForward`, `RemoteForward` | `[bind:]port destination:port` for static TCP. Listener ports are decimal 1024–65535. Explicit binds are `127.0.0.1`, `[::1]` and `localhost`. Destinations are ASCII DNS names, IPv4 or bracketed IPv6 with a fixed port 1–65535. |
| `DynamicForward` | The same listener forms and port range for a local SOCKS proxy. |
| `GatewayPorts` | Only `no`. An omitted local or dynamic bind requires this **explicit effective** value. An omitted remote bind preserves the client's default loopback request. Server policy determines the actual remote listener. |
| `ExitOnForwardFailure`, `ClearAllForwardings` | `yes` or `no`. Preserve the supported underlying declarations even when clearing suppresses the listeners. |
| `SessionType`, `RequestTTY` | `none` or `default` for session type, `no` or `auto` for TTY. |
| `ControlMaster`, `ControlPath`, `ControlPersist` | Explicit `auto` or `no` with a qualified template. `ControlPath none` disables the path and can stand alone. Persistence may be omitted, `no`, or a positive decimal duration with optional `s`, `m` or `h`, up to 24 hours. Finite persistence requires `auto`. |

Forwarding declarations accumulate in source order. Identical mappings coalesce.
Local and dynamic rules share an ordered list, and remote rules have their own
order. A Host may have up to 32 mappings. Ambiguous same-side port reuse, wildcard
listeners, ephemeral or privileged listening ports, socket forwarding, remote SOCKS
and substitutions are excluded. A merge checks inherited prefixes before appending
a missing Host. Unsupported declarations retain the existing coverage or conflict
diagnostic even if a clearing rule would hide their runtime effect.

Active control templates start with `~/.ssh/` or `%d/.ssh/`, optionally include
one literal private directory, and end with an optional ASCII prefix and `%C`.
The directory starts with a letter and admits letters, digits, underscores and
hyphens (32 characters maximum). The prefix allows the same characters and an
interior or trailing dot (24 characters maximum, with a digit, underscore or
hyphen also allowed initially). Capture admits up to 32 template spellings.
An observation admits 16 control parents and 1,024 entries per directory.
The original template spelling is saved. Static ownership, mode `0700`, ACL,
link safety and exact directory spelling are checked. The expanded path reserves
space for the 40-character hash, OpenSSH's temporary master name and the Darwin
socket path terminator. A matching filename (including a temporary master name)
blocks qualification regardless of its type or owner. Macseed inspects directory
entries without opening those objects. Shared templates require provably distinct
hostnames. `ControlMaster no` still permits reuse with an active path and receives
the same checks. Indefinite persistence and other token combinations are excluded.
An isolated `ControlMaster` or `ControlPersist` declaration without an effective
qualified `ControlPath` is excluded.
In particular, `%h-%p-%r` lacks the local-host and jump-route inputs of the
qualified `%C` form, and its expanded length depends on endpoint text. Macseed
preserves the native template and never evaluates an imported config to find a socket.

Capture binds qualified source control directories and graph evidence. Restore
binds target directory identities to Prepare and rechecks them at publication.
When creating an absent configuration, it can create `.ssh` and an explicitly
required `cm`, `controlmasters` or `sockets` child with mode `0700` under the
same no-clobber publication marker. Other parents, and all subdirectories for
existing-file merges, must already qualify. A planned parent that overlaps a
selected identity reference blocks publication. A declared identity also reserves
its filename when the key is absent. A control parent or possible socket name
that overlaps a declared key path disqualifies the control profile. For a joint
Native Rebuild, authenticated comparison and the importer independently check
the selected key destinations against the effective snapshot's control paths
before key creation. A disjoint custom destination can qualify under the
existing destination rules. A pending publication retains evidence
for manual review. Repeat recovery preserves both config and directory identities.

Check verifies declarations and local prerequisites. Port availability, tunnel
delivery, server-side listening policy, authentication and master health require
an actual SSH session and remain unassessed. Capture, Preview, Rebuild and Check
never establish that session, activate a tunnel or manage a control socket.
The [OpenSSH reference](https://man.openbsd.org/ssh_config) defines runtime behavior.

### Selecting Host profiles

Capture and Rebuild support selecting complete Host profiles through the existing
item-selection API. Capture enumerates only its validated Discovery snapshot;
Rebuild enumerates only the validated saved snapshot. A subset produces a private
snapshot containing exactly those profiles, in source order with every supported
directive intact. Unknown, duplicate or case-mismatched IDs are rejected before
publication. There are no per-directive controls or new live-file reads for selection.

Intentional deselection does not increase `excluded-profiles` or turn a complete
source into partial coverage. Existing partial/unsupported coverage is retained.
Narrowing retains the original snapshot version even when all remaining
directives fit an older grammar. Bundle v1 and the
whole-category Blueprint flag are unchanged; the filtered snapshot is the saved
and published SSH scope. Check compares that saved scope, not omitted profiles.

Preview, Verification and Environment Comparison share the domain-owned reader.
They distinguish exact file bytes, matching selected supported profiles, missing
profiles, conflicting profiles, unsupported/ambiguous syntax and unsafe/unavailable
observation. Independent literal Host order, scalar directive order, whitespace
and comments do not change selected-profile conformity; IdentityFile order does.
An unsupported selected target profile is unverified, not missing. Independent
unsupported target blocks and excluded source profiles retain unresolved coverage,
even when every comparable selected profile matches.

File conformity and permission to Apply are separate. Legacy v1 creation on
confirmed absence retains its no-clobber publication and byte/metadata verification
(`~/.ssh` `0700`, `config` `0600`). Existing fully supported configurations can
receive **only missing literal Host profiles from a complete qualified source**. Matching
selected profiles are no-op, including differences in scalar order, comments and
formatting. Different settings for an existing Host, case-only alias differences,
duplicate aliases and any unsupported target block prevent additions. For v3,
the planner also projects target defaults. It omits scalars and an ordered
identity prefix already supplied by those defaults and refuses an addition if
the target would change the selected effective settings. Legacy snapshots retain
their previous target grammar. Partial sources cannot merge into an
existing file; their excluded coverage remains unresolved.

The candidate retains the entire original file as an unchanged byte prefix,
followed by a line boundary when necessary and canonical missing blocks in source
order. The shared parser validates the candidate and proves that its ordered
profiles equal the original profiles plus exactly the missing profiles. Existing
directives, comments, whitespace and Host order are preserved. The saved snapshot
never replaces the existing file wholesale; no system SSH file is modified.
This preservation proof covers the supported per-Host model; it does not evaluate
system configuration, external defaults or identity availability.

Existing-file mutation requires an absolute path without symlink ancestors,
trusted root/current-user ancestors, current-user HOME, private `.ssh`, and a
single-link current-user-owned `0600` config. Writable shared ancestors are refused
except root-owned sticky directories. Ancestor ACLs must be deny-only; target and
`.ssh` ACLs and nonzero file flags are outside the mutation contract. Ownership,
group and permissions are retained. Extended attributes are bounded (32 entries,
32 KiB each, 8 KiB total names), copied using native file descriptors and checked
for equality. Preview checks whether the publisher can retain the original group.
Creation requires a writable parent and, for v2–v5, exclusive rename on the
target volume.

Existing-file publication requires Darwin volume support for atomic `RENAME_SWAP` and exclusive
rename; there is no overwrite-rename or concatenation fallback. A new private
sibling directory `.macseed-ssh-pending-<id>` holds `observed` (the inspected
predecessor copy) and `swap` (the validated candidate). Files are flushed with
`fsync`/`F_FULLFSYNC`; directory entries are synced before exchange. Immediately
before mutation, pinned ancestors, the target's identity/content/metadata and the
recovery directory are rechecked. Atomic exchange moves the **actual displaced
target** to `swap`. Both resulting files and their metadata are verified before
the directory is renamed exclusively to `.macseed-ssh-predecessor-<id>`. Successful
predecessors are retained; repeat/no-op creates no additional backup.

Atomic exchange is **not inode compare-and-swap**. A concurrent edit in the last
check/exchange gap can make the candidate visible while preserving the concurrent
file at `swap`. The post-check then fails, keeps both files and the pending marker,
and never attempts automatic rollback. Failure, interruption or uncertain identity
retains artifacts for manual inspection; pending markers block further Apply and
produce unverified/unresolved Verification and Check coverage. If an external actor
moves `.ssh`, retained artifacts remain with the pinned original directory. A crash
before completion marking can require manual review of an otherwise valid merge.
This is bounded predecessor retention, not transaction resume or Stage 3C recovery;
do not remove pending artifacts until the visible config and both retained files
have been inspected.

Preview performs no publication and reports an eligible addition as planned.
Core binds SSH file bytes (including comments), identity, metadata and ancestor
identity into the prepared plan, recomputes that evidence for Execute, and passes
the existing-target binding through to the production domain consumer. Changed
evidence rejects the old decision before mutation; the publication reader performs
its own fresh checks. CLI and Desktop use the same consumer. Verification can
confirm the selected profiles while leaving unrelated supported profiles intact;
neither merge success nor conformity proves connectivity or authentication.

**Configuration independence:** v2/v3 creation, missing-Host merge and no-op preserve
original IdentityFile references even when keys are missing, unverified or unsafe
to inspect. These are advisory findings, not permission to read unsafe files or
proof that connections work. Configuration and publication safeguards remain strict.
An explicitly approved replacement still requires qualified identity evidence. Neither configuration nor key qualification proves remote
authentication, agent availability or Keychain readiness. No `ssh-add` or Keychain
mutation is performed. Ordinary records expose aggregate statuses/reasons, not
Host aliases, users, addresses or identity paths. Selection inventory exposes Host
aliases as labels and opaque item IDs; directive values use the private review boundary.

### Host detail in Check and Rebuild Preview

Host selection in Capture/Rebuild is unchanged. Check assesses only the saved
snapshot; Preview assesses the narrowed selection for the current attempt. Both
reuse `config.profile_assessment` and the existing safe SSH target reader. Optional
bounded display evidence preserves saved Host order and aliases; it contains no
directives, addresses, users or identity paths. Unsafe/incomplete target observation
cannot produce an individual match. Unsupported or unrepresentable snapshots and
older Core results retain the aggregate fallback.

SSH Configuration remains one aggregate Core `config` comparison requirement. Check
presentation counts replace that aggregate with qualified selected Host outcomes,
without counting both. Category, SSH parent and summary statistics agree; Missing
and Different remain separate. Restore operation counts remain aggregate.
Rebuild Preview likewise counts qualified Host outcomes in place of their owning
operation: two permitted Host additions mean two Planned items, even when Core
publishes one configuration. Other requirements and coverage retain their own counts.
Partial source coverage, unsupported target scope and IdentityFile diagnostics
remain independent; omitted source Hosts never become saved requirements. SSH Keys
keeps its own selection, evidence and counts. Configuration conformity proves
neither private-key usability nor remote SSH authentication.

Preview displays a missing Host as Changes Planned only when the existing Core
plan permits creation/addition and operation readiness permits that change.
Conflicting Hosts are preserved. A shared blocker cannot promise a partial addition;
Preview retains prerequisites and hides matching rows under its ordinary visibility
policy. Detail grants no permission: Execute recomputes the existing selection,
snapshot, dependencies and target binding. Result retains aggregate verification.
The current `config` owner is not a permanent limit on SSH Configuration requirements;
future qualified requirements can retain independent identities and evidence in the
existing hierarchy. Match and external sources remain outside qualified coverage.
The [Protocol contract](../core/APPLICATION-INTERFACE.md#ssh-host-presentation-evidence)
owns metadata validation and privacy.

### Read-only IdentityFile dependencies

Restore Prepare assesses the already narrowed snapshot in `modules/ssh/identity_dependencies.py`.
Each selected supported Host retains its ordered references; several Hosts can
share one observation. The process-private model keeps the Host/reference relation
and bounded reasons separately from configuration conformity. Ordinary Protocol
exposes only sets of finding kinds and allowlisted reason codes, without paths,
aliases, identity metadata, counts or per-item correlation.
`locked_or_invalid_identity` means noninteractive qualification failed; it does
not establish that a protected key is damaged.

| Finding | Qualified meaning |
| --- | --- |
| `local_satisfied` | A safe local OpenSSH private/public pair was read consistently; noninteractive derivation with an empty passphrase matched its adjacent public key. |
| `selected_expected` | Explicit Secure Compare authenticated a selected identity and qualified its exact intended destination as absent, or found the exact encrypted pair there while local unlock remains unproven. This is pending evidence, never Already Matches. |
| `missing` | Both pair files, or a required parent component, were absent at a safely checked location. |
| `unresolved` | Nonportable reference, protected/unsupported/invalid identity, changed observation, ambiguous mapping, or exhausted observation budget. |
| `unsafe_target` | Unsafe path/ownership/permissions/ACL, symlink, hardlink, nonregular file, partial pair, case collision, public/private mismatch, or selected target conflict. |
| `no_file_dependency` | A lone `IdentityFile none`, or no explicit IdentityFile. Default files, agents and remote authentication remain unassessed. |

By default only explicit `~/` references are inspected under receiving HOME;
absolute references remain unresolved. An explicitly approved replacement may
name an absolute destination and is subject to the same safe-pair checks. No recursive key discovery or
basename/fingerprint search occurs. Existing explicit pairs may reside outside
`.ssh` under HOME. Local qualification reuses Secure Transfer's safe pair reader
and private destination/ACL checks, requires adjacent `.pub`, and supports OpenSSH
Ed25519, RSA and ECDSA. Protected keys are not prompted for or unlocked. Source
paths never enter subprocess arguments: derivation reads a generic file in
disposable private staging (`0700` directory, `0600` key file). Normal completion
and handled cancellation clean it up; SIGKILL or power loss can bypass cleanup
and leave protected staging behind. No target files, permissions, configuration,
agent or Keychain state are changed.

Each assessment admits at most 32 distinct portable locations, with a five-second
derivation budget and at most 4096 direct directory entries for case-collision
inspection. Unchecked references remain unresolved. Observation failures cannot
become checked absence or local satisfaction. Prepare binds private local evidence
into its ID; a fresh preparation observes again, including byte changes that leave
the public finding kind unchanged.

SSH Configuration and Secure Transfer remain independently selectable. Prepare
never unlocks `secure.age` or trusts a saved inventory as authentication. Explicit Secure Compare reuses authenticated selected identities through the live
private importer socket; Execute obtains fresh evidence from successful validated import. The complete package and mapping v1/v2 are validated
before filtering; excluded identities cannot satisfy an expected dependency.
Intended locations use the existing private destination mapping, without rewriting
references. A selected identity at a different directory does not satisfy the old
reference. Unapproved absolute references remain unresolved. Evidence is operation
local and rechecked against current local bytes; no password or authenticated
identity cache is retained. See the [Core projection](../core/APPLICATION-INTERFACE.md#ssh-identity-dependency-assessment).

For Bundle Check with SSH Configuration selected and no encrypted key component,
each matching Host counts once. An explicit portable key reference requires a safe,
stable local pair. For a passphrase-protected OpenSSH key, Check can compare the
public fingerprint and type in the key envelope with its adjacent public file
without unlocking it. This establishes reference coverage only. A missing, unsafe,
unsupported or mismatched pair retains its category diagnostic. Key comparison,
import and Git retain their independent evidence requirements.

### Explicit IdentityFile resolution and v2 Restore

`modules/ssh/restore_resolution.py` consumes the same ordered snapshot and dependency
model. The default preserves every reference. An approval binds the Bundle digest,
opaque selected Host ID, zero-based IdentityFile index, original spelling, proposed
reference and optional selected secure identity ID. A local proposal must qualify
at its exact location. A secure proposal must match the current authenticated
selected identity and its exact mapped destination; filenames alone never establish
an association. Changing Secure Transfer selection/destinations clears Desktop
approvals and invalidates Preview. Selecting SSH Configuration never grants consent.
Review/approval transport is bounded to 32 references and 64 KiB per private control
file. Review returns only missing, unresolved or unsafe selected references. A proposal
uses `approved:false` and the same qualification rules; it never authorizes publication.
Only a qualified proposal can be explicitly approved in the inline Host correction.

Prepare never unlocks a Bundle. Only an approved correction requiring a selected
identity can make configuration readiness pending on Secure Transfer. Only
authenticated Compare can qualify an absent selected identity as `selected_expected`.
Selected Secure Transfer retains its own comparison/consent requirements; Execute
imports or validates those identities before publishing SSH configuration. Unchanged
references do not require an unrelated import or approval. Only a validated successful/no-op importer
receipt plus fresh exact pair hashes can qualify a protected local key for this
operation. Failed/cancelled import cannot publish dependent SSH profiles. Imported
keys are never overwritten or rolled back because a later configuration step fails.

The prepared ID binds original/effective snapshots, selection, approvals, destination
mapping, local dependency evidence and target configuration evidence. Execute
rechecks those inputs; the domain consumer rechecks key bytes, safe paths and config
at publication. The original snapshot is a separate bounded (1 MiB), owned `0600`
file inside the private `0700` operation directory. The small execution control binds
its SHA-256 and file identity/metadata; no-follow reads revalidate both before use
and publication. Both files are created exclusively. The global control-file limit
remains 64 KiB. Import may create an absent `.ssh`, but cannot invalidate the pinned
HOME ancestry or create/change config unnoticed. Existing differing selected Hosts
remain conflicts **against the original source**, even if a proposed correction
would match them. This also blocks reapplying an old Bundle whose references differ
from a previously corrected target; no remembered consent overrides that boundary.

Qualified v2 uses the existing atomic missing-Host Merge and predecessor recovery.
Creation stages `new` in a private `.macseed-ssh-pending-*` directory, flushes it,
uses exclusive Darwin rename, then verifies bytes/identity/permissions and removes
the empty marker. Any uncertain mutation retains artifacts for manual inspection;
there is no overwrite fallback or automatic rollback. Partial sources may create or
match supported profiles while retaining unresolved coverage, but cannot merge.
Targets outside the selected version's grammar, unsafe ancestors, case collisions,
symlinks and ownership/ACL/mode problems in the configuration target stay blocked.
Unqualified approved replacements also stay blocked; unchanged key references are
advisory. Dependency observations remain freshness-bound, including advisory ones.
When publication itself creates `.ssh`, only the expected absence-binding transition
for still-absent keys beneath that pinned directory is accepted; concurrent key or
intermediate-directory changes remain failures.

Restore Verification reports effective configuration conformity independently of
the separate `ssh_identity_dependencies` result and Secure Transfer import evidence.
A verified configuration does not mean verified keys or successful authentication.
Missing/unverified original references cannot turn matching configuration into a
publication conflict. Ordinary `environment_compare` keeps local read-only dependency
coverage without unlocking `secure.age`. The separate authenticated
[Secure Check](../core/APPLICATION-INTERFACE.md#optional-protected-ssh-check) correlates
saved pairs with their configured paths in the same operation; complete saved-state
correspondence can resolve its reference warning without qualifying key usability.
Check keeps one aggregate `config` result and preserves legacy partial coverage.
No prior operation supplies authentication. [SSH clone dependencies](#ssh-dependencies-of-planned-clones)
retain their separate cryptographic and execution gates; conflicting existing Host
correction remains unsupported. The [workflow owner](../CAPTURE-RESTORE.md#ssh-environment-completion--developer-environment-closure)
tracks the remaining integration qualification.

## Selected-state consumers

Bootstrap validates Blueprint and required selected inputs before preflight/Core
checks. Empty scopes do not introduce unrelated requirements. Preview uses the
same input/selection contracts without Apply. Global Verification observes selected
results after Bootstrap/Workflow/applicable Restore. Explicit Comparison projects
existing Verification/Coverage facts without a second configuration model or target
mutation. Architectural responsibilities are in [Architecture](ARCHITECTURE.md).
