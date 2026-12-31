# Distribution & Clean-Mac E2E

**Planned — Stage 17.** A source-built development `Macseed.app` exists; a qualified
packaged, signed/notarized app and DMG do not. Current development paths use the
repository [CLI](toolkit/CLI.md) or [Desktop source build](../desktop/Macseed/README.md).
Completed UI, diagnostics and controlled real-Mac Restore checks do not replace
packaged clean-Mac qualification.

## Delivery boundary

Stage 16 implements the application's Core/runtime integration contract.
Stage 17 proves that the distributed application contains the runtime and works
outside the developer checkout.

- First provide a managed private writable Core workspace for configuration and
  logs. Integrate checkout-independent Core, Python/runtime and secure tools,
  keeping signed resources read-only and the child environment controlled.
  The current [explicit Settings recovery procedure](toolkit/CONFIGURATION.md#recovery-before-vs-code-settings-exchange)
  uses a checkout. Its development evidence does not qualify packaged recovery.
  Include `modules/core/logger/technical.py` beside `logger.sh`. The development
  runtime resolves both from the checkout. No independent packaged Core collector
  exists yet. Verify the signed inventory, writer launch with bundled Python,
  private writable placement and failure isolation without the checkout.
- Then sign nested components before the outer app with Developer ID, bind
  helper integrity to authenticated release metadata, enable Hardened Runtime
  and justify required entitlements.
- Complete notarization, stapling and DMG delivery; validate Gatekeeper after
  download and installation in Applications.
- Qualify runtime placement, dependencies, permissions, temporary state and
  secret input on supported macOS versions.
- Prove clean Apple Silicon E2E; qualify Intel runtime and workflows separately
  before claiming support.

The intended delivery is a normal `Macseed-1.0.dmg` containing `Macseed.app`,
installed by moving it to `/Applications`. The app packages its native executable,
the same shared Core implementation and required runtime/resources. No separate
user-visible Core/Python/CLI files are needed in the DMG. Internal Core/Python
paths remain undecided; the age helper location is fixed below. Desktop must not
require a repository clone, standalone
CLI installation or manual Python installation on a clean Mac. Standalone `bs`
remains independently supported for CLI/source users; Desktop does not fork Core.
Installing a Terminal command from Desktop is not a Stage 16 commitment.

Homebrew, `mas`, VS Code CLI and Git are prerequisites only for relevant selected
work according to Core. Desktop Secure Transfer uses bundled age and requires no
separate age or Homebrew installation. Other package composition and supported
architectures remain subject to qualification; signing credentials/infrastructure
are not assumed available.

## Bundled age — required for Desktop 1.0

**Development runtime qualified on arm64.** On 2026-12-10 both official Darwin
archives from the [stable age v1.4.0 release](https://github.com/FiloSottile/age/releases/tag/v1.4.0)
passed offline Sigsum verification before the new helper was executed. The
[tagged verification instructions](https://github.com/FiloSottile/age/blob/v1.4.0/SIGSUM.md)
retain the same two Ed25519 keys, `sigsum-verify` v0.13.1 and
`sigsum-generic-2025-1` witness policy as v1.3.2. The release asset digests
also matched. The [public keys and proofs](../desktop/Macseed/Dependencies/age-v1.4.0/)
are retained for independent verification. From a directory containing an
official archive and its proof, with the retained key file:

```sh
sigsum-verify -k age-sigsum-key.pub -P sigsum-generic-2025-1 \
  age-v1.4.0-darwin-arm64.tar.gz.proof < age-v1.4.0-darwin-arm64.tar.gz
```

Use the corresponding `amd64` filenames for Intel.

| Darwin artifact | Archive bytes | Archive SHA-256 | Executable bytes | Executable SHA-256 |
| --- | ---: | --- | ---: | --- |
| `age-v1.4.0-darwin-arm64.tar.gz` | 18,128,277 | `4df1e454ac5385da12332df159e74c1c834cd59aac80dc084d0dcac3a9ce4876` | 6,521,202 | `07af3c9eb6db71ff3a59ab89a08fa7af08bd80bbf4d8295b1c5fe0a61de2dc81` |
| `age-v1.4.0-darwin-amd64.tar.gz` | 19,402,088 | `1e85787809b37cd1917f67029f47f47ee9c9940545beb1f60e08ee5feac3fade` | 7,018,288 | `25b244c6fca260dd487b6374b735cee50846462a2c8a9c15c476decd275bfca4` |

Both archives have the same nine allowed entries as v1.3.2. Their uncompressed
totals are 30,730,845 and 32,928,287 bytes respectively. Both fit the existing
64 MiB archive and aggregate limits and the 16 MiB per-entry/executable limit.

The release bounds armored-line reads, rejects oversized recipient lists and
same-file stdin/output, and sanitizes plugin diagnostics. Its new key-generation
default, legacy-recipient warnings and hardware-recipient stanzas concern
key-based modes. Macseed continues to use passphrase encryption (`-p`, scrypt)
and decryption (`-d`) through its existing secret-input channel.

On 2026-12-10, production Secure Capture wrote a Bundle V1 containing a
scrypt-encrypted `secure.age` for a disposable passphrase-protected Ed25519
pair with each verified arm64 helper. Restore with the opposite version required
the Bundle password, key unlock and import consent. Both directions verified the
identity and restored the exact filenames and bytes. The target directory was
0700, the private key 0600 and the public key 0644. Both files belonged to the
fixture user. Wrong passwords and cancelled consent left the target untouched. Secure
Check rejected a changed ciphertext even with valid outer Bundle checksums.
Fixture staging returned to baseline.

On arm64 macOS 27.2.1 the canonical runner passed all nine BundledAgeTests, the
standalone SSH migration suite, four Secure Capture, six Restore and three Check
cases. The Debug app's actual helper reported v1.4.0. Native Settings inspection
and the bundled-only Capture/Preview/Restore fixture passed, including missing,
damaged and shadowed helpers, repeat Preview and diagnostic privacy. All nine jobs passed in [CI #198, attempt 2](https://github.com/jetiaks-AKS/macseed/actions/runs/48766253649/attempts/2) at `b0850d7`, closing hosted qualification for bundled age v1.4.0.

The single pin source is `modules/migration/age_runtime.py`. The archives contain
thin Mach-O executables for arm64 and x86_64 respectively; their `LC_BUILD_VERSION`
minimum is macOS 13.0. Desktop still targets macOS 14.0. Current local execution
qualification is arm64 only: verifying the Intel bytes does not qualify Intel,
Rosetta, universal packaging or the oldest supported macOS.

`prepare-runtime.sh` invokes `prepare-age.py` for one explicit target architecture.
Both the shell build and Xcode preparation use this path. It downloads a missing
archive from the fixed HTTPS release URL into ignored
`desktop/Macseed/build/Dependencies/age-v1.4.0/`; cached bytes are rehashed on every
use. A checksum mismatch fails preparation. Before publication it rejects duplicate,
extra, linked or unsafe archive entries and checks the extracted executable's hash
and architecture. Only the executable and complete upstream license are copied,
with fixed permissions; the other upstream tools/plugins are not shipped.
Sigsum/Go were used to establish the pins, not added as application or normal build
dependencies. Future pin changes require fresh upstream provenance verification.

- Executable: `Macseed.app/Contents/Helpers/age` (0755).
- Redistribution notice: `Contents/Resources/ThirdPartyNotices/age-LICENSE.txt`.
  Full upstream notice SHA-256: `afbdb4e07a359499db587ae632815809b1fc1670a92d5449af112ce9a67833a2`.
  Preserve the included age and Go BSD 3-Clause notices, conditions and disclaimers;
  do not imply endorsement. See [upstream license](https://github.com/FiloSottile/age/blob/v1.4.0/LICENSE).

Desktop supplies its explicit application path to Core through public launch
metadata. Core requires the exact helper location, rejects symlink traversal,
hardlinks, unsafe ownership/modes and nonregular files, and checks architecture
and the pinned executable bytes. It checks again after secure input before tool
execution. Desktop never falls back to PATH/Homebrew age; missing or damaged
helpers block selected secure work through existing errors while ordinary work
continues. The development app/checkout remain trusted code; this is not a claim
of signed distribution or resistance to concurrent modification by their owner.
Standalone CLI retains PATH resolution and `bundle_offer_age()` with explicit
Homebrew installation consent. No tool is downloaded or installed at application
runtime. No independent age updater exists: updates ship with Macseed releases.

`Contents/Helpers` is a [standard nested-code location](https://developer.apple.com/library/archive/technotes/tn2206/_index.html).
Stage 17 must sign the nested age executable and other nested code **before** sealing
the outer app, then qualify Developer ID, Hardened Runtime, entitlements,
notarization, stapling, DMG/Gatekeeper and clean-Mac secure workflows. Re-signing
changes executable bytes: Stage 17 must bind post-signing integrity to the verified
upstream input and release signing identity, without disabling validation. Never
modify a signed app to update age at runtime. The parser similarly requires post-signing
SHA-256/CDHash metadata and a manifest digest anchored in trusted Core release code;
regenerate these before outer-app sealing, never from a runtime executable. Its
[technical signing contract](core/SHELL-PARSER.md#build-and-focused-validation)
owns the details. Core/Python still use the development
checkout; autonomous packaging is not implemented by this checkpoint.

### Historical v1.3.2 provenance

Both Darwin archives from the [v1.3.2 release](https://github.com/FiloSottile/age/releases/tag/v1.3.2)
were authenticated on 2026-11-05 using the [v1.3.2 verification instructions](https://github.com/FiloSottile/age/blob/v1.3.2/SIGSUM.md),
the two published keys, `sigsum-verify` v0.13.1 and `sigsum-generic-2025-1`
before executing the arm64 artifact. Both archives passed the same verification
again for this compatibility checkpoint. The [v1.3.2 keys and proofs](../desktop/Macseed/Dependencies/age-v1.3.2/)
remain available.

| Official artifact | Archive SHA-256 | Extracted `age` SHA-256 |
| --- | --- | --- |
| `age-v1.3.2-darwin-arm64.tar.gz` | `e2020b073c44f692685a24d6abc378817eb81ffaaf49fd0531ef8565f767f2f5` | `4012dfc2725883beafb710894af4f599b7a94f8c8e0f51f02cc96ab8df33915e` |
| `age-v1.3.2-darwin-amd64.tar.gz` | `1d1e4bc66e1427edad7739ae7616157de0e79db8b6d2a1497d7d9925fb06a539` | `0c2fbcffab91d0af398162a8ed792e096916c8c47c3c400e303904431103f492` |

## Bundled dependency maintenance

This policy owns maintenance of bundled age and the Zsh parser:

- **age v1.4.0:** preserve the verified provenance, integrity, packaging and full
  licensing contracts [above](#bundled-age--required-for-desktop-10).
- **Zsh parser:** `konomanoasa/tree-sitter-zsh` 0.8.0, grammar commit
  `17651db6e3a413b22e148c8a57726d4b392d10f7`, with Tree-sitter runtime 0.27.2.
  [pins.json](../modules/shell/parser/vendor/pins.json) is authoritative for complete
  revisions and archive checksums; the [parser reference](core/SHELL-PARSER.md)
  owns implementation details. The dormant helper and development packaging are
  implemented. Typed Shell Core integration and release qualification remain open;
  bundling does not activate production Shell workflows.

Review upstream updates quarterly and before major Macseed releases; investigate
relevant security or compatibility fixes promptly. Never update bundled dependencies
automatically. Before changing a dependency, verify upstream provenance, licensing
and pinned source or release-artifact integrity. Rebuild reproducibly from verified
inputs and run focused compatibility, security and regression checks. Requalify
changed parser grammar/runtime behavior against the established corpus. Validate
architecture compatibility, signing and the packaged runtime as applicable.

Ship dependency updates only with a new `Macseed.app` release. Never independently
modify bundled executables inside an installed signed application. Record version
changes, qualification evidence and remaining release gates. This policy introduces
no updater or scheduled maintenance service.

## Future whole-application updates

**Approved direction; not implemented.** A future Settings **Updates** tab will
support manual **Check for Updates…**, release review and user-confirmed
installation. Background checking will be configurable; automatic installation
requires an explicit approved user preference and a safe lifecycle. The exact
framework and implementation will be selected and qualified separately after
Stage 17 distribution/signing is ready. No placeholder tab or controls exist now.

Use a signed, verified update mechanism with atomic replacement of the entire
`Macseed.app`: native Desktop, bundled Core, Python/runtime, age and other packaged
components form one release. Never independently replace signed age within an
installed app, and never update external user-managed Homebrew, Git or other tools
as part of an app update. Installation must defer until active Capture, Rebuild,
Secure Transfer and every other owned Core operation are safely finished; checking
for a release is not permission to interrupt them. Stage 17 owns final signed-code
integrity qualification; Settings diagnostics reuse that single runtime policy.

## Acceptance flow

```text
Configured Mac → Capture → private Bundle transfer
→ clean Mac → install Macseed.app → Preview / prerequisites
→ confirm Rebuild → selected Secure Restore → Verify → read-only Check → repeat/no-op
```

Run this packaged flow during [Final Comprehensive Qualification](../ROADMAP.md#current-practical-execution-order)
against the same saved environment. Also qualify missing dependencies → external installation → Check Again → new
Preview → confirmation, plus cancellation, conflicts, partial failure and retry.
Repeated identical Restore should skip matching supported state. Mock and local
Core tests do not replace packaged qualification.

Qualify private structured logs and operation/interruption Details in the signed,
notarized app. Verify Diagnostic Report sanitization, complete preview and exact
export in the packaged clean-Mac flow, including partial failure and secure
cancellation. No automatic diagnostic submission is part of qualification.

The intended first complete Desktop release is **Macseed 1.0**, with no promised
date and no rewriting of toolkit/CLI v1.x–v3.3.x history, constants or tags.
The current [Release Process](git/RELEASE-PROCESS.md) remains the repository/CLI
procedure; this document does not invent signing commands. Actions are in
[TODO](../TODO.md).
