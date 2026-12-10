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
The subsequent optimization checkpoint remains **HOSTED NOT YET VERIFIED**.

## Reports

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
  focused local validation; optimized hosted Full CI remains unmeasured.

- [Full CI Phase 1 — 2026-11-10](FULL-CI-PHASE1-2026-11-10.md) — focused fixes,
  bounded Desktop diagnostics, native mouse-tracking correction and case scheduling;
  the configured hosted follow-up completed successfully in CI #161 as recorded above.
- [SSH Core E2E — 2026-11-10](SSH-E2E-2026-11-10.md) — partial
  qualification, focused convergence and Capture privacy follow-ups;
  positive Git-over-SSH and native/hosted gates remain open.
