# B6B.3 controlled Native acceptance

On December 7, 2026, the operator accepted full mixed Shell recovery and guarded cleanup on one Mac using one Bundle and one isolated runtime. The published baseline was `3f326ac`, qualified by hosted CI #190.

## Runtime qualification

Homebrew fzf 0.74.4 and zoxide 0.10.0 passed isolated interactive login and non-login startup checks with disposable data. Qualification exercised the fzf widgets, zoxide completion, the default command, `--cmd j`, `--cmd cd`, `--cmd jump`, `--no-cmd`, and the `pwd`, `prompt` and `none` hooks. Ordinary qualified Homebrew shellenv in a login profile established the provider path for login and its child. An independently launched non-login shell needs its own lookup evidence. [Supported forms and upgrade boundaries](../toolkit/CONFIGURATION.md#fzf-and-zoxide-recovery-b6b3)

## Full mixed Native recovery

| Checkpoint | Operator observation |
|---|---|
| Original Check and Preview | 125 Match, zero changes |
| Two initializers removed | 123 Match, only fzf and zoxide Missing |
| Seven Shell requirements removed | 118 Match, 7 Missing |
| Rebuild Preview | 102 Already Match, 7 Changes Planned |
| Rebuild Completed | 7 Verified |
| Independent Check | 125 Match, 0 Missing |
| Repeat Preview | 125 Everything Already Matches, zero changes, Rebuild disabled |

The successful final Prepare, Execute, independent Check and repeat Prepare records had valid terminal events, exit 0 and zero dropped events. Execute verified all 125 selected requirements. Seven were recovered and 118 already matched. The seven covered the Homebrew environment, PATH prefix, Completion, Starship configuration and all three integration initializers. The guard verified the canonical bytes across the three targets, the relative order of declarations, unrelated content and the original Bundle digest. Both sequential initializer orders, joint planning, independent selection and repeat Execute with zero writes were qualified on disposable targets.

A PATH-only Prepare initially failed when placement considered a neighboring TOML file as a startup-source anchor. The corrected planner filters eligible anchors before the source lookup. Full-cut planning also needed to evaluate selected missing declarations together against the complete source digest. A failed Execute exposed a group that could not be preserved during staging and a separate QA launcher conflict. Core now qualifies the destination group before a startup write. The session used a private launcher and retained the partial-publication evidence.

Guarded cleanup reached **CLOSED**. The original startup files, Starship configuration, launcher, history, navigation data and three original operation records matched the manifest under the approved inode-specific OS provenance exception. The original manifest, cleanup journal, operation records, screenshots, Bundle and recovery predecessors remain private. Future sessions require their own current baseline, guard inputs and rollback data. [APFS cleanup contract](SHELL-STARSHIP-B6B2-2026-12-04.md#reusable-cleanup-lessons)

## Ordinary Debug and presentation

Ordinary Capture on the restored environment showed 12 aliases (eight direct and four sourced), two functions and one script candidate. Add Script opened the existing picker. Capture and Rebuild showed all three Variables & PATH selection summaries. The operator accepted the Preview subgroup order, Check disclosures and Result accounting. The ordinary Debug Confirmation displayed the muted Shell Integrations parent status without an icon or aggregate count. Provider rows retain their own status and count.

The partial-source warning had displaced the selected alias count. Capture Confirmation now preserves the count alongside the source warning and its security guidance. The focused `PresentationTests --shell-aliases-only` check passed. The ordinary Debug executable has SHA-256 `a564a4348b892e5840ec524f6dac38651011278dbfa840beed93e7d7f4cfa099` and uses the development checkout.

## Final engineering review

A v6 placement receipt introduced a local name that shadowed the historical dependency-identity validator. A historical typed snapshot containing a non-parameter dependency reproduced the failure. Restoring the validator lookup preserved the existing identity and consent checks. Preview also requires atomic publication support on the target volume before proposing a legacy alias write or creating directories for a missing publication target. Matching content stays read-only.

Final focused checks passed for typed state, historical Bundle admission, narrowed dependency evidence, Scripts consent and target-volume preflight. Four publication cases covered an unavailable exchange, rejection before directory creation, clean-target recovery with repeat no-op and group preservation. The Capture API operation deadlines and CI partition count stayed intact. The mixed lifecycle has one assignment in the four-shard plan.

The expanded mixed case passed in 463.281 seconds with the accepted seven-item plan. Its recorded partition weight and the existing 900-second per-case ceiling are retained. The isolated historical Starship fixture returned `target_changed` once. The cause remains unknown. The independent freshness check passed, and the same predicate still gates publication.

On December 8, 2026, B6B.3 passed [hosted CI #192, attempt 5](https://github.com/jetiaks-AKS/macseed/actions/runs/47833692153/attempts/5) at `282c5427593d67cbd9453c819a1d4220adaaefa2`. This closes planned Shell functional development. Packaged clean-Mac qualification remains in Stage 17.
