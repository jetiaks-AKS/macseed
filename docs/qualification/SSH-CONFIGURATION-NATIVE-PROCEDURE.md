# Mixed Native SSH Configuration acceptance

**Mixed Native recovery is deferred to Final Qualification before Alpha / Early Access.
Result: NOT RUN.** The operator accepted ordinary Native Capture and read-only
Check. On December 10, 2026 the same configuration-only Bundle was rechecked through
the Debug app’s Core and Native presentation model. All three saved Hosts matched.
The displayed totals changed from 155 Match and 1 Needs Attention to 155 Match
and 0 Needs Attention after the protected-reference correction. The Bundle used SSH
snapshot v2 and contained no encrypted key component. This result leaves the
v3–v5 Rebuild, independent post-Rebuild Check and repeat Preview open.

For the deferred gate, use one disposable macOS GUI environment, one Bundle and
one Rebuild. Record the actual app/Core revision and working-tree patch identity
with the result.

## Operator procedure

1. **Establish the baseline.** Use a disposable Mac or macOS VM with its own logged-in user, short real home (for example `/Users/qa`), working Debug app and matching Core. Disconnect shared folders, keychain sync, agent forwarding and networking. Verify the app uses this checkout and account. Require an absent `~/.ssh`, no loaded agent identities or active SSH sessions, and a private writable location for the Bundle and evidence. Stop if these conditions fail. Take a powered-off VM snapshot or equivalent disposable-machine rollback before setup. Record the baseline, UID, home and rollback identifier in a new private session manifest. A temporary shell HOME cannot establish this Native gate.
2. **Create the fixture inside the guest.** Use umask 077. Create `~/.ssh`, `conf.d` and `cm` beneath it as private directories (0700). Generate one disposable Ed25519 pair named `id_macseed_qa` with `ssh-keygen`, without adding it to an agent. Record both file digests, the public fingerprint and modes. Create the following files with mode 0600. The final newline in each file matters.

   **~/.ssh/config**

   ```sshconfig
   # preserve this prefix through Rebuild
   LogLevel ERROR
   Host qa-neighbor
       HostName neighbor.invalid
   Host *
       Compression yes
       IdentityFile ~/.ssh/id_macseed_qa
   Include conf.d/*.conf
   ```

   **~/.ssh/conf.d/10-jump.conf**

   ```sshconfig
   Host qa-jump
       HostName bastion.invalid
       User jumpuser
   ```

   **~/.ssh/conf.d/20-work.conf**

   ```sshconfig
   Host qa-work
       HostName work.invalid
       ProxyJump relay@qa-jump:2202
       Include options.conf
   Host qa-literal
       ConnectionAttempts 2
   ```

   **~/.ssh/options.conf**

   ```sshconfig
   GatewayPorts no
   LocalForward 127.0.0.1:8411 localhost:80
   DynamicForward [::1]:8412
   RemoteForward [::1]:8413 localhost:22
   ClearAllForwardings no
   ExitOnForwardFailure yes
   SessionType none
   RequestTTY no
   ControlMaster auto
   ControlPath ~/.ssh/cm/%C
   ControlPersist 5m
   ```

3. **Capture and Check.** Record local `/usr/bin/ssh -G -F "$HOME/.ssh/config" "$alias"` output for all four aliases. Use only these known fixture files. In Native Capture select the three Hosts `qa-jump`, `qa-work`, `qa-literal` and independently select the disposable SSH key. Exclude the neighbor and other domains. Save one encrypted-component Bundle and record its digest. Open it for independent Check, including the authenticated key check. Require the three saved Hosts and the selected pair to match. Verify that the Bundle carries the selected snapshot and encrypted key component and omits the fragment files and plaintext pair.
4. **Create controlled absence.** In the guest's private session directory retain the original root, fragments and pair. Replace the root with its exact byte prefix through the IdentityFile line, omitting only the Include line. Move the fixture fragments and pair out of `~/.ssh`. Leave `cm` empty. Record the new root bytes, UID, GID, mode, ACLs and xattrs, the identity of `cm`, and the neighbor's `ssh -G` output. Require the neighbor output to equal step 3. Confirm the three selected blocks and both key files are absent.
5. **Preview and Rebuild once.** Open Rebuild on the same Bundle. Select all three saved Hosts and separately enable the one SSH key at its default destination. Complete the authenticated comparison. Require joint eligibility, no blocked selected work, and no new files during Preview. Confirm with the standard Rebuild sheet and the existing import consent. Save the actual Native Result and its operation ID. Require successful import before SSH configuration publication and a verified aggregate configuration result. Check that the root starts with the exact saved prefix, metadata is preserved, and all four `ssh -G` outputs match step 3. Verify both key digests and modes, the original `cm` inode, an empty `cm`, absent fragments and the retained merge predecessor. Record the predecessor list and the post-Rebuild config and key identities and mtimes.
6. **Independent Check, no-op and cleanup.** Start a fresh Native Check of the Bundle and repeat the authenticated key comparison. Require matching selected configuration and pair, with no duplicate aggregate/Host counts. Run a fresh Rebuild Preview with the same selections. Require zero planned writes, identical file identities and mtimes, and no additional predecessor. Retain a sanitized result outside the guest with revision, operation outcomes, counts and cleanup status. Close the app and revert the disposable guest to its recorded baseline. Verify `~/.ssh` is absent again. On a mismatch, mark the gate failed or blocked and retain the guest for review. Never copy a key, Bundle passphrase or private operation log into the report.

This procedure performs local configuration inspection. Listener availability, server-side RemoteForward exposure, master reuse, remote authentication, positive Git transport and packaged clean-Mac qualification have separate gates.

## Engineering audit and local evidence

The audit covered the accumulated SSH working tree on `develop` at `282c5427593d67cbd9453c819a1d4220adaaefa2`. Hosted CI #192 qualifies the published Shell baseline. Hosted CI #195 subsequently passed all nine jobs on the published SSH revision `90db4ed179dbdf61dbb57bfe0077eabef825f84e`. Mixed Native recovery remains deferred to Final Qualification.

| Priority | Observed condition | Correction and evidence |
|---|---|---|
| P0 | A legacy Workspace CLI clone could invoke Git with the user's unrestricted SSH configuration after recovery. | Explicit SSH clones and their Preview now qualify the same isolated client configuration used by the supervised executor. Other CLI clone routes disable implicit SSH transport. A mock Git captured executor arguments and environment. Native `ssh -G` confirmed strict host-key checking, batch mode, disabled forwarding and disabled proxy and control paths. Unsupported Include, proxy, forwarding and session settings blocked the SSH route. |
| P0 | An absent declared identity, or an authenticated key scheduled for import, could occupy a planned control directory or a possible socket filename. Directory enumeration alone could miss the conflict before the first write. | Prospective profile checks reserve identity paths. During a joint Rebuild, authenticated comparison and import check both selected destination filenames against the same digest-bound configuration. A colliding default destination blocked before import. A disjoint custom destination succeeded. |
| P1 | Safe Merge qualified a selected destination and missing jump together, but a second comparison against the old target rejected the existing destination. | Rebuild uses the prospective selected plan. Explicit IdentityFile corrections retain the original-profile conflict check. Joint repair, independent Check, neighbor preservation and no-op passed. Missing or conflicting unselected jumps still block. |
| P1 | The Workspace fixture's Git shell function did not reach a child process. Its signal trap also allowed execution to continue after removing the fixture. | The fixture now supplies a Git executable, permits only file transport and exits on interruption. The isolated suite passed. Injecting TERM returned 143 and removed the fixture. The first run was interrupted after system Git could have attempted the fixture's external address. A successful connection was not established by the evidence. |

**Compatibility and effective configuration.** Historical v1 has no required SSH capability. Bundle V1 and both protocol consumers require the exact declared capability for v2–v5. The encrypted component format and independent key selection and consent are preserved. The parser materializes the first applicable scalar, ordered identities and accumulated forwarding rules from qualified source declarations. Literal aliases can omit HostName. A narrowed destination carries comparison evidence for its single jump, including when it overrides the jump user or port. Only selected profiles can be written. Discovery reports partial coverage for unsupported source scope. Native `ssh -G` on the December 8 inert fixture produced identical effective settings for all four aliases before and after the flat-file merge. System policy, successful authentication and listener behavior require separate evidence.

**Publication and presentation.** Preview inspects receiving parents, modes, ownership, ACLs, extended attributes and control-path occupancy. Execute rechecks freshness and directory identity before exclusive creation or atomic root exchange. A retained predecessor or pending publication supports manual recovery after an uncertain outcome. Independent Check reads the result again. For Check and Preview, qualified Host evidence can replace the one aggregate configuration count. Execution and Result retain the aggregate unit. SSH Keys has its own evidence and consent. The existing Native hierarchy and final confirmation were retained.

**Local validation.** The canonical runner passed 81 distinct Python cases and four complete shell suites covering Discovery, Preview integration, Workspace Bootstrap and standalone SSH key migration. Python coverage included historical Bundle admission, Capture, selection, comparison, secure import, manual identity admission, Secure Check, Git execution and per-Host Preview accounting. The focused Swift CoreRuntime capability check passed. Supervised reruns completed after sandbox process-table access initially prevented worker reporting. Full local regression, full Native presentation rendering and live SSH/Git authentication were not run. No case deadline or CI partition policy changed.

**P2 and practical limits.** A v4/v5 target managed through Include supports a matching no-op. Missing or changed profiles on that target remain blocked because the atomic exchange and predecessor protect only the root. A fragment or the glob membership could change independently. General multi-file publication, unrestricted global policy and multi-hop recovery stay deferred. A positive Git endpoint test belongs to Developer Environment Integration. The current public MIT repository and approved Free/Pro policy are unchanged. The [configuration contract](../toolkit/CONFIGURATION.md#ssh-configuration) owns the admitted grammar and publication limits.
