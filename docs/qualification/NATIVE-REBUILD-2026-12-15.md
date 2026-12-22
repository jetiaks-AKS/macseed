# Mixed Native Rebuild acceptance on 2026-12-15

**PASS — operator acceptance on an existing Mac.** The operator used one
full-setup Bundle and the development app with the local corrections on
`cfacfad29c4892f67601329b618ec64fa9921c72`. VS Code stayed open throughout.
This was a real mixed Rebuild on the operator's account. The Bundle, logs,
settings and recovery evidence remain private.

## Operator observations

| Step | Observed result |
| --- | --- |
| Preview | 138 Already Match and 2 Changes Planned in Automatic Rebuild |
| Rebuild | Completed. The Homebrew formula `fastfetch` and VS Code `settings.json` both showed Verified. |
| Final Check | 157 Match, including all 19 Shell requirements |
| Repeated Preview | 156 items, Everything Already Matches, Rebuild disabled |

## Core and Native evidence

The Core Bootstrap log confirmed the formula installation and settings update.
Zsh Configuration succeeded with no Shell write. Native recorded
`already_satisfied` for Shell and 19 verified Shell requirements. The
`shell_activation_unknown` diagnostic is informational. This run establishes
declaration conformity without claiming interactive startup behavior.

Global Verification completed with **155 of 155** selected requirements
verified, zero mismatches, zero unverified requirements and zero unresolved
references. The Native Execute terminal was valid and exited successfully.
Verification and its details were complete. The bounded Operation Log marked
some details omitted and reported zero dropped events.

The ordinary Check recorded 153 matches and an unresolved SSH prerequisite.
The separate secure comparison completed successfully. The table records the
operator's final UI counts after secure comparison. Check, Preview and Global
Verification use different groupings for SSH hosts and identities. Automatic
Preview also separates manual App Store work. The repeated Prepare reported
ready with no recovery blocker.

Read-only inspection confirmed that the installed settings matched the Bundle
bytes and that the backup matched both the displaced original inode's contents
and the retained pre-exchange observation. No active settings recovery
directory remained. The previous staging failure had required separately
authorized archival of its evidence before this run.

## Boundaries

**NOT RUN in this acceptance** — automatic resolution of an observed-only
pre-exchange failure, interruption recovery, independent security qualification
and packaged clean-Mac qualification. The later [isolated recovery checks](README.md#vs-code-settings-recovery)
cover explicit recovery after a collected writer failure.
Hosted CI and the cross-domain Logging & Diagnostics Audit are
separate gates.
