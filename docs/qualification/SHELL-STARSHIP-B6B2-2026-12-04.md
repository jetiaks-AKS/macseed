# B6B.2 Starship mixed Native acceptance — December 4, 2026

**Functionally accepted** on the development patch based on `33e867e`. The operator used
the Debug app with an isolated Core runtime in the existing macOS account. The same
mixed Bundle and saved selection were used throughout. Hosted [CI #190](https://github.com/jetiaks-AKS/macseed/actions/runs/47420609546) passed on attempt 1 at `3f326ac`, qualifying the published B6B.1/B6B.2 baseline.

## Controlled Native run

Capture discovered **Initialize Starship** and **Prompt configuration** under
**Shell → Shell Integrations → Starship**. The account used the standard bare Zsh
initializer and an existing 20-byte TOML file at the default path. Both originals
and the existing Native operation store were retained before controlled removal.

| Observation | Result |
| --- | --- |
| Initial independent Check | 121 Match. |
| Independent Check after removal and the PATH conformity correction | 119 Match / 2 Missing. Only the two Starship requirements were missing. The existing PATH declaration still matched its placement and dependencies. |
| Automatic Rebuild Preview | 103 Already Match / 2 Changes Planned / 0 Needs Attention. The 16 assisted App Store requirements were included in Check and accounted for separately from the 105 automatic requirements. |
| Native Restore | Both Starship changes showed Verified. The configuration was published before its dependent target-local initialization. Result also showed one rebuild issue for the Screenshots destination. |
| Core final verification | 121 of 121 verified, including the screenshot location preference and the destination directory. |
| Repeat Preview and independent Check | The repeat Preview had zero executable changes. The subsequent independent Check returned 121 Match. |
| Exact verification and guarded cleanup | PASS. The guard verified the restored TOML bytes and mode, the qualified initialization and all surrounding startup bytes. Cleanup returned the original startup and existing TOML inodes and the original three-operation Native history. The mixed Bundle, QA operations and verified predecessors were retained privately. |

The initial post-removal Check had also reported an existing PATH declaration
Unverified. Removing the independent initializer shifted its position. The
correction qualified that position against the saved source digest and startup
dependencies before the accepted Check and Preview above.

## Screenshots Result follow-up

Native had required a `stored_preference` verification record for every macOS
Settings row. Core had supplied that predicate for the location preference and
a separate verified `directory` record for the destination. The original Result
therefore showed **2 Verified** and **1 rebuild issue** despite complete Core
verification. A focused Native fixture subsequently confirmed that the corrected
projection reports two verified changes and zero issues for this combination.
The same fixture retains attention for a mismatching or unverified directory or
an unverified preference. The corrected Result was tested locally after the real Restore.

## Reusable cleanup lessons

- Bind a cross-reboot guard to the APFS volume UUID and inode. Retain canonical path, ownership, permissions, ACL, link and content checks. Device numbers can change across mounts.
- Record tracked document IDs before startup exchanges. An exclusive move can also change the OS provenance attribute. Recognize only the evidenced transition for the exact operation-owned inode and verify the remaining metadata and bytes.
- Persist the cleanup phase before moving files. On re-entry, verify both sides of each completed move, the vacant destination for the next move and both log stores. Preserve verified publication predecessors as evidence and stop on unknown files.
- Require a successful Restore and two independent, completed post-Restore observations on the same saved scope. Check and a no-op Preview may finish in either order.

Cleanup restored the three-operation store that existed when this fixture began.
An earlier unavailable history was outside the retained evidence. The
[configuration contract](../toolkit/CONFIGURATION.md#starship-prompt-recovery-b6b2)
records the separate disposable preset, upgrade and isolated hook-activation coverage.
