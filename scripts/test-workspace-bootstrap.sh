#!/bin/bash

set -u

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/private/tmp}/macseed-workspace.XXXXXXXX")" || exit 2
trap 'chmod -R u+rwX "$TEST_ROOT" 2>/dev/null; rm -rf "$TEST_ROOT"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cd "$PROJECT_ROOT" || exit 1

HOME="$TEST_ROOT/home"
BLUEPRINT_GENERATED_DIR="$TEST_ROOT/generated"
VERBOSE=false
BLUEPRINT_PRESENT=false
SELECTED_FOLDERS=""
SELECTED_REPOSITORIES=""
MUTATION_LOG="$TEST_ROOT/mutations.log"
TEST_FAILURES=0
export GIT_ALLOW_PROTOCOL=file

command mkdir -p "$HOME" "$BLUEPRINT_GENERATED_DIR/workspace"
: > "$MUTATION_LOG"

source modules/core/common/common.sh
source modules/core/config/config.sh
source modules/blueprint/blueprint.sh
source modules/discovery/workspace.sh
source modules/bootstrap/workspace/workspace.sh

log() { :; }
section() { :; }
detail() { :; }
info() { :; }
action() { :; }
success() { printf 'SUCCESS:%s\n' "$*"; }
warning() { printf 'WARNING:%s\n' "$*"; }
error() { printf 'ERROR:%s\n' "$*"; }

blueprint_exists() { [[ "$BLUEPRINT_PRESENT" == true ]]; }
blueprint_selected_items() {
    case "$1" in
        workspace-folders) printf '%s\n' "$SELECTED_FOLDERS" ;;
        git-repositories) printf '%s\n' "$SELECTED_REPOSITORIES" ;;
    esac
}
blueprint_item_selected() {
    [[ "$BLUEPRINT_PRESENT" != true ]] && return 0
    case "$1" in
        workspace-folders) grep -Fxq -- "$2" <<< "$SELECTED_FOLDERS" ;;
        git-repositories) grep -Fxq -- "$2" <<< "$SELECTED_REPOSITORIES" ;;
    esac
}
blueprint_generated_file() {
    case "$1" in
        workspace-folders) printf '%s\n' "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf" ;;
        git-repositories) printf '%s\n' "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf" ;;
        *) return 1 ;;
    esac
}

repository_clone() {
    printf 'clone:%s:%s\n' "$1" "$2" >> "$MUTATION_LOG"
    return 0
}
repository_checkout() {
    printf 'checkout:%s:%s\n' "$1" "$2" >> "$MUTATION_LOG"
    return 0
}
repository_verify() {
    repository_clone "$2" "$1"
}
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1" >&2; ((TEST_FAILURES++)); }
expect_status() {
    local expected="$1"
    local actual="$2"
    local label="$3"
    [[ "$actual" -eq "$expected" ]] && pass "$label" || fail "$label (expected $expected, got $actual)"
}
assert_no_mutation() {
    local label="$1"
    if [[ ! -s "$MUTATION_LOG" && ! -d "$HOME/Projects" && ! -d "$HOME/Other" ]]; then
        pass "$label"
    else
        fail "$label"
    fi
}
reset_case() {
    chmod -R u+rwX "$BLUEPRINT_GENERATED_DIR" 2>/dev/null || true
    rm -rf "$HOME/Projects" "$HOME/Other" "$BLUEPRINT_GENERATED_DIR/workspace"
    mkdir -p "$BLUEPRINT_GENERATED_DIR/workspace"
    : > "$MUTATION_LOG"
    BLUEPRINT_PRESENT=false
    SELECTED_FOLDERS=""
    SELECTED_REPOSITORIES=""
    MODULE_CHANGED=false
}
write_valid_folders() {
    printf 'Projects|workspace\nOther|user\n' > \
        "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
}
write_repository_section() {
    local identifier="$1"
    local path="$2"
    cat <<EOF
[$identifier]
NAME="$identifier"
PATH="$path"
REMOTE="git@example.com:$identifier.git"
DEFAULT_BRANCH="main"
CURRENT_BRANCH="main"
HAS_UNCOMMITTED_CHANGES="false"
HAS_VSCODE_FOLDER="false"
HAS_SETTINGS="false"
HAS_TASKS="false"
HAS_LAUNCH="false"
HAS_EXTENSIONS="false"
EOF
}
write_valid_repositories() {
    {
        write_repository_section selected-repository "$HOME/Projects/selected-repository"
        echo
        write_repository_section other-repository "$HOME/Other/other-repository"
    } > "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
}

if [[ "${1:-}" == --d3-only ]]; then
    # Real Git operates only beneath this disposable HOME. No full-suite entry.
    source modules/bootstrap/workspace/repositories-helpers.sh
    source modules/core/verification/verification.sh
    source modules/verification/verification.sh
    export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
    export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
    export GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
    d3_setup() {
        D3_SERIAL=$((D3_SERIAL + 1))
        D3_ROOT="$TEST_ROOT/d3-$D3_CASE-$D3_SERIAL"
        HOME="$D3_ROOT/home"
        BLUEPRINT_GENERATED_DIR="$D3_ROOT/generated"
        MUTATION_LOG="$D3_ROOT/operations"
        export MACSEED_APPLICATION_EXECUTION=true BUNDLE_RESTORE_ACTIVE=true
        export MACSEED_ITEM_STATE_DIR="$D3_ROOT/items"
        unset MACSEED_HOMEBREW_STOP
        mkdir -p "$HOME" "$BLUEPRINT_GENERATED_DIR/workspace" "$MACSEED_ITEM_STATE_DIR"
        chmod 700 "$HOME" "$MACSEED_ITEM_STATE_DIR"
        BLUEPRINT_PRESENT=true
        SELECTED_FOLDERS=""
        SELECTED_REPOSITORIES=$'repo-a\nrepo-b'
        MODULE_CHANGED=false
        MODULES_CHECKED=0 INSTALLED_COUNT=0 SKIPPED_COUNT=0 ERROR_COUNT=0 WARNING_COUNT=0
        D3_FAULT=none
        D3_BOUNDARY=none
        D3_A="$HOME/repo-a"
        D3_B="$HOME/repo-b"
        d3_repository "$D3_A" repo-a
        d3_repository "$D3_B" repo-b
        d3_configuration
        : > "$MUTATION_LOG"
        verification_reset bootstrap
    }
    d3_repository() {
        local path="$1" name="$2"
        command git init -q -b base "$path" || return 1
        command git -C "$path" remote add origin "git@example.com:$name.git" || return 1
        printf 'base\n' > "$path/tracked"
        printf 'ignored-conflict\n' > "$path/.gitignore"
        command git -C "$path" add tracked .gitignore || return 1
        command git -C "$path" -c commit.gpgsign=false commit -qm base || return 1
        command git -C "$path" checkout -qb target || return 1
        printf 'target\n' > "$path/tracked"
        printf 'target\n' > "$path/untracked-conflict"
        printf 'target\n' > "$path/ignored-conflict"
        command git -C "$path" add tracked untracked-conflict || return 1
        command git -C "$path" add -f ignored-conflict || return 1
        command git -C "$path" -c commit.gpgsign=false commit -qm target || return 1
        command git -C "$path" checkout -q base || return 1
    }
    d3_configuration() {
        {
            write_repository_section repo-a "$D3_A" | sed 's/CURRENT_BRANCH="main"/CURRENT_BRANCH="target"/'
            write_repository_section repo-b "$D3_B" | sed 's/CURRENT_BRANCH="main"/CURRENT_BRANCH="target"/'
        } > "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
    }
    info() { printf 'info:%s\n' "$*" >> "$MUTATION_LOG"; }
    git() {
        local argument result
        for argument in "$@"; do
            if [[ "$argument" == clone ]]; then
                echo clone-refused >> "$MUTATION_LOG"
                return 1 # Never contact a real remote, even in a failed fixture.
            fi
        done
        if [[ "${1:-}" == -C && "${3:-}" == checkout ]]; then
            printf 'checkout:%s\n' "$2" >> "$MUTATION_LOG"
            if [[ "$2" == "$D3_A" ]]; then
                case "$D3_FAULT" in
                    unknown) return 1 ;;
                    abnormal) return 128 ;;
                    changed) printf 'unexpected mutation\n' > "$D3_A/tracked"; return 1 ;;
                    post-verify) return 0 ;;
                esac
            fi
            command git "$@"
            result=$?
            if [[ "$2" == "$D3_A" ]]; then
                case "$D3_BOUNDARY" in
                    stop) printf '%s\n' '{"stop":true,"scope":"idle"}' > "$MACSEED_HOMEBREW_STOP" ;;
                    unknown) printf '%s\n' '{}' > "$MACSEED_ITEM_STATE_DIR/external-tool-active.json" ;;
                esac
            fi
            return "$result"
        fi
        command git "$@"
    }
    d3_run() {
        "$@" > "$D3_ROOT/output" 2>&1
        status=$?
        output="$(cat "$D3_ROOT/output")"
    }
    d3_assert_b_blocked() {
        if grep -Fq 'info:Repository: repo-b' "$MUTATION_LOG"; then fail 'Repo B started past the safety boundary';
        else pass 'Repo B did not start'; fi
        [[ "$(command git -C "$HOME/repo-b" branch --show-current)" == base ]] || fail 'Repo B changed past the boundary'
    }
    d3_assert_failure_record() {
        local i found=false
        for ((i=0; i<${#GV_O[@]}; i+=5)); do
            if [[ "${GV_O[i+1]}" == repo-a && "${GV_O[i+2]}" == checkout && "${GV_O[i+3]}" == failure ]]; then found=true; fi
        done
        [[ "$found" == true ]] && pass 'Repo A retains a typed checkout failure' || fail 'checkout failure record lost'
    }
    d3_safe() {
        d3_setup
        printf 'private\n' > "$D3_A/untracked-conflict"
        d3_run bootstrap_workspace_repositories
        expect_status 2 "$status" 'unchanged checkout refusal allows independent Repo B, retaining Failed'
        [[ "$(command git -C "$D3_B" branch --show-current)" == target && "$MODULE_CHANGED" == true ]] ||
            fail 'independent checkout did not complete or lost Changed'
        d3_assert_failure_record
        d3_setup
        printf 'private\n' > "$D3_A/untracked-conflict"
        MACSEED_APPLICATION_EXECUTION=false BUNDLE_RESTORE_ACTIVE=false
        d3_run bootstrap_workspace_repositories
        expect_status 2 "$status" 'ordinary CLI keeps immediate failure semantics'
        d3_assert_b_blocked
    }
    d3_protected() {
        local kind before_head
        for kind in untracked ignored; do
            d3_setup
            printf 'private\000bytes\n' > "$D3_A/$kind-conflict"
            cp "$D3_A/$kind-conflict" "$D3_ROOT/protected-before"
            cp "$D3_A/.git/index" "$D3_ROOT/index-before"
            cp "$D3_A/tracked" "$D3_ROOT/tracked-before"
            before_head="$(command git -C "$D3_A" rev-parse HEAD)"
            d3_run bootstrap_workspace_repositories
            expect_status 2 "$status" "$kind conflict retains Failed"
            cmp -s "$D3_ROOT/protected-before" "$D3_A/$kind-conflict" && pass "$kind bytes preserved" || fail "$kind bytes changed"
            cmp -s "$D3_ROOT/index-before" "$D3_A/.git/index" || fail 'index bytes changed'
            cmp -s "$D3_ROOT/tracked-before" "$D3_A/tracked" || fail 'tracked bytes changed'
            [[ "$(command git -C "$D3_A" rev-parse HEAD)" == "$before_head" &&
               "$(command git -C "$D3_A" branch --show-current)" == base ]] || fail 'HEAD/branch changed'
            [[ "$(command git -C "$D3_B" branch --show-current)" == target ]] || fail 'protected refusal blocked independent work'
        done
    }
    d3_unknown() {
        local fault
        for fault in unknown abnormal changed marker; do
            d3_setup
            D3_FAULT="$fault"
            if [[ "$fault" != unknown ]]; then printf 'private\n' > "$D3_A/untracked-conflict"; fi
            if [[ "$fault" == marker ]]; then D3_FAULT=none; D3_BOUNDARY=unknown; fi
            d3_run bootstrap_workspace_repositories
            expect_status 2 "$status" "$fault checkout evidence blocks continuation"
            d3_assert_b_blocked
            if [[ "$fault" == marker ]]; then
                [[ -f "$MACSEED_ITEM_STATE_DIR/external-tool-active.json" ]] || fail 'unknown marker lost'
            fi
        done
    }
    d3_shared() {
        local topology
        for topology in linked common-alias; do
            d3_setup
            printf 'private\n' > "$D3_A/untracked-conflict"
            if [[ "$topology" == linked ]]; then
                command git -C "$D3_A" worktree add -q --detach "$HOME/linked" || return 1
            else
                ln -s "$D3_A" "$HOME/common-alias"
                D3_B="$HOME/common-alias"
                d3_configuration
            fi
            d3_run bootstrap_workspace_repositories
            expect_status 2 "$status" "$topology is not assumed independent"
            d3_assert_b_blocked
        done
    }
    d3_hard_failures() {
        local failure
        for failure in clone post-verify; do
            d3_setup
            if [[ "$failure" == clone ]]; then D3_A="$HOME/absent"; d3_configuration;
            else D3_FAULT=post-verify; fi
            d3_run bootstrap_workspace_repositories
            expect_status 2 "$status" "$failure blocks all subsequent repositories"
            d3_assert_b_blocked
        done
    }
    d3_stop() {
        local active_result
        d3_isolated_execute() ( bootstrap_workspace_repositories )
        for active_result in success failure; do
            d3_setup
            if [[ "$active_result" == failure ]]; then printf 'private\n' > "$D3_A/untracked-conflict"; fi
            export MACSEED_HOMEBREW_STOP="$D3_ROOT/stop.json"
            printf '%s\n' '{"stop":false,"scope":"idle"}' > "$MACSEED_HOMEBREW_STOP"
            chmod 600 "$MACSEED_HOMEBREW_STOP"
            D3_BOUNDARY=stop
            d3_run d3_isolated_execute
            if [[ "$active_result" == success ]]; then expect_status 132 "$status" 'Stop after successful checkout is accepted';
            else expect_status 2 "$status" 'Stop preserves the failed checkout result'; fi
            d3_assert_b_blocked
        done
    }
    d3_partial() {
        d3_setup
        d3_repository "$HOME/repo-first" repo-first || return 1
        SELECTED_REPOSITORIES=$'repo-first\nrepo-a\nrepo-b'
        {
            write_repository_section repo-first "$HOME/repo-first" | sed 's/CURRENT_BRANCH="main"/CURRENT_BRANCH="target"/'
            cat "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
        } > "$D3_ROOT/selected.conf"
        mv "$D3_ROOT/selected.conf" "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
        printf 'private\n' > "$D3_A/untracked-conflict"
        d3_run run_module Workspace bootstrap_workspace
        expect_status 2 "$status" 'partial Workspace retains Failed'
        [[ "$MODULE_CHANGED" == true && $ERROR_COUNT -eq 1 && $INSTALLED_COUNT -eq 1 ]] || fail 'partial aggregate accounting lost'
        [[ "$output" != *'SUCCESS:Workspace Bootstrap completed'* ]] || fail 'partial Workspace reported success'
        d3_assert_failure_record
        # Exercise the unchanged production Global Verification domain collector.
        verify_workspace_repositories || fail 'repository Verification collector failed'
        local i failed=false verified=false
        for ((i=0; i<${#GV_V[@]}; i+=6)); do
            [[ "${GV_V[i+1]}" != repo-a || "${GV_V[i+2]}" != branch || "${GV_V[i+3]}" != mismatch ]] || failed=true
            [[ "${GV_V[i+1]}" != repo-b || "${GV_V[i+2]}" != branch || "${GV_V[i+3]}" != verified ]] || verified=true
        done
        [[ "$failed" == true && "$verified" == true ]] && pass 'Verification retains failed A and matching B separately' || fail 'Verification evidence incomplete'
        toolkit_exit_code; status=$?
        expect_status 2 "$status" 'Verification does not erase execution failure'
    }
    d3_result=0
    d3_cases=(safe protected unknown shared hard_failures stop partial)
    if [[ -n "${2:-}" ]]; then d3_cases=("$2"); fi
    for d3_case in "${d3_cases[@]}"; do
        case "$d3_case" in safe|protected|unknown|shared|hard_failures|stop|partial) ;;
            *) echo "Unknown D3 fixture: $d3_case" >&2; exit 2 ;; esac
        ( D3_CASE="$d3_case"; D3_SERIAL=0; "d3_$d3_case" && [[ "$TEST_FAILURES" -eq 0 ]] ) || d3_result=1
    done
    exit "$d3_result"
fi

if [[ "${1:-}" == --d2-only ]]; then
    # Only disposable folder lifecycle fixtures; exit before the full suite.
    d2_setup() {
        D2_SERIAL=$((D2_SERIAL + 1))
        local case_root="$TEST_ROOT/d2-$D2_CASE-$D2_SERIAL"
        HOME="$case_root/home"
        BLUEPRINT_GENERATED_DIR="$case_root/generated"
        MUTATION_LOG="$case_root/mutations"
        export MACSEED_ITEM_STATE_DIR="$case_root/items" MACSEED_APPLICATION_EXECUTION=false
        unset MACSEED_HOMEBREW_STOP
        command mkdir -p "$HOME" "$BLUEPRINT_GENERATED_DIR/workspace" "$MACSEED_ITEM_STATE_DIR"
        chmod 700 "$HOME" "$MACSEED_ITEM_STATE_DIR"
        : > "$MUTATION_LOG"
        BLUEPRINT_PRESENT=false
        MODULE_CHANGED=false
        D2_FAIL_TARGET="$HOME/Projects/A"
        D2_FAIL_MODE=fail
        D2_BOUNDARY_TARGET=""
        D2_BOUNDARY_ACTION=stop
        write_valid_repositories
    }
    d2_folders() { printf '%s|workspace\n' "$@" > "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"; }
    d2_run() {
        "$@" > "$TEST_ROOT/d2-output" 2>&1
        status=$?
        output="$(cat "$TEST_ROOT/d2-output")"
    }
    d2_attempts() {
        local count
        count="$(grep -Fxc "mkdir:$HOME/$1" "$MUTATION_LOG" || true)"
        [[ "$count" -eq "$2" ]] && pass "$1 has $2 creation attempts" || fail "$1 has $count creation attempts"
    }
    mkdir() {
        local target="${!#}" result=0
        [[ "$target" == "$HOME"/* ]] || return 2
        printf 'mkdir:%s\n' "$target" >> "$MUTATION_LOG"
        if [[ "$target" == "$D2_FAIL_TARGET" ]]; then
            result=1
            case "$D2_FAIL_MODE" in
                partial) command mkdir -p "${target%/*}" || return 2 ;;
                uncertain)
                    command mkdir -p "${target%/*}" || return 2
                    printf 'mock conflict\n' > "$target"
                    ;;
                next-unsafe)
                    command mkdir -p "$TEST_ROOT/d2-outside" || return 2
                    ln -s "$TEST_ROOT/d2-outside" "$HOME/Other" || return 2
                    ;;
            esac
        else
            command mkdir "$@" || result=$?
        fi
        if [[ "$target" == "$D2_BOUNDARY_TARGET" ]]; then
            if [[ "$D2_BOUNDARY_ACTION" == stop ]]; then
                printf '%s\n' '{"stop":true,"scope":"idle"}' > "$MACSEED_HOMEBREW_STOP"
            else
                printf '%s\n' '{}' > "$MACSEED_ITEM_STATE_DIR/external-tool-active.json"
            fi
        fi
        return "$result"
    }
    bootstrap_workspace_repositories() { echo repositories-started >> "$MUTATION_LOG"; }

    d2_independent() {
        d2_setup
        d2_folders Projects/A Other/B
        d2_run bootstrap_workspace_folders
        expect_status 2 "$status" 'local creation failure retains Failed'
        [[ -d "$HOME/Other/B" && ! -e "$HOME/Projects/A" && "$MODULE_CHANGED" == true ]] ||
            fail 'independent folder missing or Changed lost'
        d2_attempts Projects/A 1
        d2_attempts Other/B 1
        [[ "$output" == *'ERROR:Failed to create workspace folder: Projects/A'* ]] || fail 'item error missing'
        [[ "$output" != *'SUCCESS:Workspace configuration loaded'* ]] || fail 'partial result reported complete success'
    }
    d2_dependencies() {
        d2_setup
        command mkdir -p "$HOME/Projects"
        ln -s "$HOME/Projects" "$HOME/Alias"
        d2_folders Projects/A Projects/A/Subfolder Projects/A Alias/A/Subfolder Projects/a/Subfolder Projects/AB Other/B
        d2_run bootstrap_workspace_folders
        expect_status 2 "$status" 'failed parent blocks related paths and aliases'
        d2_attempts Projects/A 1
        d2_attempts Projects/A/Subfolder 0
        d2_attempts Alias/A/Subfolder 0
        d2_attempts Projects/a/Subfolder 0
        d2_attempts Projects/AB 1
        [[ -d "$HOME/Projects/AB" && -d "$HOME/Other/B" ]] || fail 'text prefix blocked independent folders'
        [[ "$output" == *'ERROR:Skipping workspace folder after related creation failure: Projects/A/Subfolder'* ]] ||
            fail 'dependent folder diagnostic missing'
        d2_setup
        D2_FAIL_TARGET="$HOME/Projects/A/Subfolder"
        d2_folders Projects/A/Subfolder Projects/A Other/B
        d2_run bootstrap_workspace_folders
        expect_status 2 "$status" 'failed descendant blocks ancestor creation'
        d2_attempts Projects/A 0
        d2_attempts Other/B 1
    }
    d2_invalid_input() {
        local invalid
        for invalid in folder repository; do
            d2_setup
            d2_folders Projects/A Other/B
            if [[ "$invalid" == folder ]]; then
                printf '../outside|workspace\n' >> "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
            else
                printf '[broken]\nPATH=""\n' >> "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
            fi
            d2_run bootstrap_workspace
            expect_status 2 "$status" "late invalid selected $invalid input blocks Workspace"
            [[ ! -s "$MUTATION_LOG" && ! -e "$HOME/Projects" && ! -e "$HOME/Other" &&
               "$MODULE_CHANGED" == false ]] || fail 'invalid selected input reached mutation'
        done
    }
    d2_stop() {
        local boundary
        d2_isolated_execute() ( bootstrap_workspace_folders )
        for boundary in stop stop-after-error unknown; do
            d2_setup
            d2_folders Projects/A Other/B
            export MACSEED_APPLICATION_EXECUTION=true
            D2_BOUNDARY_TARGET="$HOME/Projects/A"
            if [[ "$boundary" != stop-after-error ]]; then D2_FAIL_TARGET=""; fi
            if [[ "$boundary" == unknown ]]; then
                D2_BOUNDARY_ACTION=unknown
            else
                export MACSEED_HOMEBREW_STOP="$TEST_ROOT/d2-stop.json"
                printf '%s\n' '{"stop":false,"scope":"idle"}' > "$MACSEED_HOMEBREW_STOP"
                chmod 600 "$MACSEED_HOMEBREW_STOP"
            fi
            d2_run d2_isolated_execute
            if [[ "$boundary" == stop ]]; then
                expect_status 132 "$status" 'accepted Stop prevents the next folder'
                [[ -d "$HOME/Projects/A" ]] || fail 'Stop interrupted the active folder'
            else
                expect_status 2 "$status" "$boundary preserves failure and blocks continuation"
            fi
            d2_attempts Other/B 0
            [[ ! -e "$HOME/Other" ]] || fail 'boundary allowed the next mutation'
        done
    }
    d2_partial() {
        d2_setup
        D2_FAIL_TARGET="$HOME/Projects/A/Subfolder"
        D2_FAIL_MODE=partial
        d2_folders Projects/A/Subfolder
        d2_run bootstrap_workspace_folders
        expect_status 2 "$status" 'partial failed mkdir retains failure'
        [[ -d "$HOME/Projects/A" && "$MODULE_CHANGED" == true ]] || fail 'partial mkdir lost Changed'
        d2_folders Projects/A/Subfolder Other/B
        : > "$MUTATION_LOG"
        MODULE_CHANGED=false
        d2_run bootstrap_workspace
        expect_status 2 "$status" 'partial Workspace remains Failed'
        [[ -d "$HOME/Other/B" && "$MODULE_CHANGED" == true ]] || fail 'partial Workspace lost independent success'
        [[ "$output" != *'SUCCESS:Workspace Bootstrap completed'* ]] || fail 'failed Workspace reported success'
        grep -q '^repositories-started$\|^clone:\|^checkout:' "$MUTATION_LOG" && fail 'folder failure entered repositories'
        d2_attempts Projects/A/Subfolder 1
        local mode
        for mode in uncertain next-unsafe; do
            d2_setup
            D2_FAIL_MODE="$mode"
            d2_folders Projects/A Other/B
            d2_run bootstrap_workspace_folders
            expect_status 2 "$status" "$mode filesystem state stops continuation"
            d2_attempts Other/B 0
            if [[ "$mode" == uncertain ]]; then
                [[ "$(cat "$HOME/Projects/A")" == 'mock conflict' ]] || fail 'conflicting file was changed'
            fi
        done
    }
    d2_result=0
    d2_cases=(independent dependencies invalid_input stop partial)
    if [[ -n "${2:-}" ]]; then d2_cases=("$2"); fi
    for d2_case in "${d2_cases[@]}"; do
        case "$d2_case" in
            independent|dependencies|invalid_input|stop|partial) ;;
            *) echo "Unknown D2 fixture: $d2_case" >&2; exit 2 ;;
        esac
        ( D2_CASE="$d2_case"; D2_SERIAL=0; "d2_$d2_case"; [[ "$TEST_FAILURES" -eq 0 ]] ) || d2_result=1
    done
    exit "$d2_result"
fi

# Valid no-Blueprint input retains all-inclusive behavior.
reset_case
write_valid_folders
write_valid_repositories
output="$(bootstrap_workspace)"; status=$?
expect_status 0 "$status" "valid Workspace generated state continues to work"
if [[ "$output" != *'Restoring VS Code workspace'* &&
      "$output" != *'VS Code workspace restored'* ]]; then
    pass "Workspace Bootstrap emits no false VS Code workspace restoration"
else
    fail "Workspace Bootstrap emitted false VS Code workspace restoration"
fi
if [[ -d "$HOME/Projects" && -d "$HOME/Other" &&
      "$(grep -c '^clone:' "$MUTATION_LOG")" -eq 2 ]]; then
    pass "no-Blueprint Workspace behavior remains all-inclusive"
else
    fail "no-Blueprint Workspace behavior changed"
fi

# Complete folder validation occurs before mkdir.
reset_case
printf 'Projects|invalid\n' > "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
write_valid_repositories
output="$(bootstrap_workspace 2>&1)"; status=$?
expect_status 2 "$status" "malformed folder record returns 2"
assert_no_mutation "malformed folder input causes zero Workspace mutations"
[[ "$output" != *'SUCCESS:Workspace Bootstrap completed'* ]] || fail "malformed folders emitted false Workspace success"
pass "malformed folder input emits no Workspace completion success"

reset_case
write_valid_repositories
output="$(bootstrap_workspace 2>&1)"; status=$?
expect_status 2 "$status" "missing required folder input returns 2"
assert_no_mutation "missing folder input fails before mutation"

reset_case
write_valid_folders
write_valid_repositories
chmod 000 "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
output="$(bootstrap_workspace 2>&1)"; status=$?
chmod 600 "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
expect_status 2 "$status" "unreadable required folder input returns 2"
assert_no_mutation "unreadable folder input fails before mutation"

# Complete repository validation occurs before earlier folder creation.
reset_case
write_valid_folders
printf '[broken]\nPATH="%s"\n' "$HOME/Projects/broken" > \
    "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
output="$(bootstrap_workspace 2>&1)"; status=$?
expect_status 2 "$status" "malformed repository record returns 2"
assert_no_mutation "malformed repository input blocks mkdir, clone, and checkout"
[[ "$output" != *'SUCCESS:Workspace Bootstrap completed'* ]] || fail "malformed repositories emitted false Workspace success"
pass "malformed repository input emits no Workspace completion success"

reset_case
write_valid_folders
write_valid_repositories
sed 's/HAS_SETTINGS="false"/HAS_SETTINGS="invalid"/' \
    "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf" > "$TEST_ROOT/repositories.invalid"
mv "$TEST_ROOT/repositories.invalid" "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 2 "$status" "invalid repository boolean is rejected"
assert_no_mutation "invalid repository boolean causes zero Workspace mutations"

reset_case
write_valid_folders
{
    write_repository_section duplicate "$HOME/Projects/one"
    echo
    write_repository_section duplicate "$HOME/Projects/two"
} > "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 2 "$status" "duplicate repository identifier is rejected"
assert_no_mutation "duplicate repository identifier causes zero Workspace mutations"

reset_case
write_valid_folders
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 2 "$status" "missing required repository input returns 2"
assert_no_mutation "missing repository input fails before folder mutation"

reset_case
write_valid_folders
write_valid_repositories
chmod 000 "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
bootstrap_workspace >/dev/null 2>&1; status=$?
chmod 600 "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
expect_status 2 "$status" "unreadable required repository input returns 2"
assert_no_mutation "unreadable repository input fails before folder mutation"

# Blueprint selections determine which inputs are required, not how they are parsed.
reset_case
write_valid_folders
write_valid_repositories
BLUEPRINT_PRESENT=true
SELECTED_FOLDERS="Projects"
SELECTED_REPOSITORIES="selected-repository"
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 0 "$status" "valid selected Workspace entries continue to work"
if [[ -d "$HOME/Projects" && ! -d "$HOME/Other" &&
      "$(grep -c '^clone:' "$MUTATION_LOG")" -eq 1 &&
      "$(cat "$MUTATION_LOG")" == *selected-repository* ]]; then
    pass "Blueprint Workspace filtering remains unchanged"
else
    fail "Blueprint Workspace filtering changed"
fi

reset_case
BLUEPRINT_PRESENT=true
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 0 "$status" "empty Blueprint Workspace selections preserve skip behavior"
assert_no_mutation "empty Blueprint Workspace selections do not validate or mutate"

# Actionability failures must stop all Workspace mutations, including late rows.
for bad_folder in '../outside' 'Projects/../../outside' '/outside' 'Projects|extra' $'Bad\tFolder'; do
    reset_case
    write_valid_repositories
    printf 'Projects|workspace\n%s|workspace' "$bad_folder" > "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
    bootstrap_workspace >/dev/null 2>&1; status=$?
    expect_status 2 "$status" "reject late unsafe folder: $bad_folder"
    assert_no_mutation 'late unsafe folder blocks all mutations'
done
reset_case
write_valid_repositories
printf 'Projects/Nested Folder|workspace' > "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 0 "$status" 'nested relative folder without final newline is accepted'
[[ -d "$HOME/Projects/Nested Folder" ]] || fail 'nested folder lost spaces or last line'

for invalid_field in 'PATH=""' 'REMOTE=""' 'CURRENT_BRANCH=""' 'CURRENT_BRANCH="--force"' 'CURRENT_BRANCH="bad..branch"' 'CURRENT_BRANCH="HEAD"' 'CURRENT_BRANCH="@{-1}"' 'REMOTE="-upload-pack"' 'REMOTE="https://"' 'NAME=""' "PATH=\"$HOME/../outside\"" $'REMOTE="bad\tremote"'; do
    reset_case
    write_valid_folders
    {
        write_repository_section good "$HOME/Projects/good"
        write_repository_section bad "$HOME/Other/bad" | awk -v replacement="$invalid_field" '
            BEGIN { split(replacement, fields, "=") }
            index($0, fields[1] "=") == 1 { print replacement; next }
            { print }
        '
    } > "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
    bootstrap_workspace >/dev/null 2>&1; status=$?
    expect_status 2 "$status" "reject late invalid repository field: $invalid_field"
    assert_no_mutation 'late invalid repository blocks folders and clone/checkout'
done

reset_case
write_valid_folders
write_repository_section 'repository with spaces' "$HOME/Projects/repository with spaces" > "$TEST_ROOT/spaced"
printf '%s' "$(cat "$TEST_ROOT/spaced")" > "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
BLUEPRINT_PRESENT=true
SELECTED_FOLDERS=Projects
SELECTED_REPOSITORIES='repository with spaces'
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 0 "$status" 'selected repository ID with spaces and no final newline'
[[ "$(grep -c '^clone:' "$MUTATION_LOG")" == 1 && "$(cat "$MUTATION_LOG")" == *'/repository with spaces'* ]] || fail 'repository text was split'

reset_case
write_valid_folders
write_valid_repositories
# Duplicate fields are malformed even when every required field is present.
printf 'PATH="%s"\n' "$HOME/Other/duplicate" >> "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 2 "$status" 'extra repository field rejected'
assert_no_mutation 'extra field blocks mutation'

reset_case
command mkdir -p "$TEST_ROOT/outside"
ln -s "$TEST_ROOT/outside" "$HOME/Projects"
write_valid_folders
write_valid_repositories
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 2 "$status" 'symlink escaping HOME rejected before Apply'
[[ ! -s "$MUTATION_LOG" ]] || fail 'escaping symlink reached repository mutation'

reset_case
BLUEPRINT_PRESENT=true
SELECTED_FOLDERS=Projects
write_valid_folders
printf 'malformed unrelated repositories' > "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 0 "$status" 'disabled repository scope ignores unrelated malformed input'

reset_case
BLUEPRINT_PRESENT=true
SELECTED_FOLDERS=Projects
printf 'Projects|workspace\n../unselected|workspace\n' > "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 0 "$status" 'unselected folder actionability does not expand selected scope'

for supported_remote in 'git@example.com:team/repo.git' 'ssh://git@example.com/team/repo.git' 'https://example.com/team/repo.git' '/local/source repo.git'; do
    reset_case
    write_valid_folders
    write_repository_section example "$HOME/Projects/example" | awk -v remote="$supported_remote" '
        /^REMOTE=/ { print "REMOTE=\"" remote "\""; next }
        { print }
    ' > "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
    bootstrap_workspace >/dev/null 2>&1; status=$?
    expect_status 0 "$status" "supported remote syntax: $supported_remote"
done

# Existing run_module lifecycle records validation error 2 permanently.
reset_case
write_valid_folders
printf '[broken]\n' > "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
WARNING_COUNT=0
ERROR_COUNT=0
MODULES_CHECKED=0
run_module "Workspace" bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 2 "$status" "Workspace validation failure reaches run_module"
[[ "$ERROR_COUNT" -eq 1 ]] && pass "run_module records Workspace validation error" || fail "run_module lost Workspace validation error"
later_success() { return 0; }
run_module "Later Success" later_success >/dev/null 2>&1
toolkit_exit_code; status=$?
expect_status 2 "$status" "later success cannot erase Workspace validation error"
assert_no_mutation "Workspace lifecycle failure performs zero mutations"

# W2 exercises production observation and restore decisions, mocking only Git.
source modules/bootstrap/workspace/repositories-helpers.sh
# Clone launches Git in a child process. Intercept the executable as well as
# shell observations, and reject every unexpected child command.
workspace_test_path="$PATH"
mkdir -p "$TEST_ROOT/git-bin"
cat > "$TEST_ROOT/git-bin/git" <<'GIT'
#!/bin/bash
case "$1" in
    config) [[ "$*" == 'config --no-includes --null --list' ]]; exit $? ;;
    check-ref-format) exec /usr/bin/git "$@" ;;
esac
while [[ "$1" == -c && $# -ge 2 ]]; do shift 2; done
[[ "$1" == clone ]] || exit 128
target="${!#}"
[[ "$target" == "$HOME/Projects/"* ]] || exit 128
printf 'clone:%s\n' "$target" >> "$MUTATION_LOG"
[[ "$CLONE_STATUS" -eq 0 ]] || exit "$CLONE_STATUS"
if [[ "$CLONE_CREATES_REPOSITORY" == true ]]; then /bin/mkdir -p "$target/.git"; fi
GIT
chmod 700 "$TEST_ROOT/git-bin/git"
export PATH="$TEST_ROOT/git-bin:$PATH"
export MUTATION_LOG CLONE_STATUS CLONE_CREATES_REPOSITORY
# A physical local filter declaration blocks the legacy index and checkout paths.
(
    unset -f git
    export PATH=/usr/bin:/bin
    repo="$HOME/guarded-checkout"
    /usr/bin/git init -q "$repo" || exit 1
    /usr/bin/git -C "$repo" config filter.fixture.required false || exit 1
    repository_is_clean "$repo"; [[ $? -eq 2 ]] || exit 1
    repository_checkout "$repo" other; [[ $? -eq 2 ]]
) && pass 'index and checkout reject repository-local filters' || fail 'local worktree configuration guard'
git() {
    if [[ "$1" == check-ref-format ]]; then command git "$@"; return $?; fi
    local repo_path="$2"
    if grep -Fxq "clone:$repo_path" "$MUTATION_LOG"; then
        OBSERVED_REMOTE="$CLONE_OBSERVED_REMOTE"
        [[ "$CLONE_VERIFY_MODE" == normal ]] || OBSERVATION_MODE="$CLONE_VERIFY_MODE"
    fi
    shift 2
    if [[ "$1" == config && "$2" == --local && "$3" == --no-includes && "$4" == --name-only && "$5" == --get-regexp ]]; then return 1; fi
    if [[ "$1" == -c ]]; then
        [[ "$2" == core.attributesFile=/dev/null && "$3" == -c && "$4" == core.hooksPath=/dev/null &&
           "$5" == -c && "$6" == core.fsmonitor=false ]] || return 2
        shift 6
        if [[ "$1" == -c && "$2" == submodule.recurse=false ]]; then shift 2; fi
    fi
    case "$1" in
        rev-parse) [[ "$OBSERVATION_MODE" != worktree-error ]] || return 128; echo true ;;
        remote)
            [[ "$OBSERVATION_MODE" != remote-error ]] || return 128
            if [[ "$repo_path" == */second ]]; then echo git@example.com:second.git; else echo "$OBSERVED_REMOTE"; fi
            ;;
        branch)
            [[ "$OBSERVATION_MODE" != branch-error && "$repo_path" != "$FAIL_BRANCH_PATH" ]] || return 128
            echo "$OBSERVED_BRANCH"
            ;;
        diff)
            if [[ "$*" == 'diff --no-ext-diff --no-textconv --cached --quiet' ]]; then return "$INDEX_STATUS"; fi
            return "$WORKTREE_STATUS"
            ;;
        checkout)
            [[ "$2" == --no-overwrite-ignore ]] || return 128
            printf 'checkout:%s:%s\n' "$repo_path" "$3" >> "$MUTATION_LOG"
            [[ "$CHECKOUT_STATUS" -eq 0 ]] || return "$CHECKOUT_STATUS"
            [[ "$CHECKOUT_UPDATES_BRANCH" != true ]] || OBSERVED_BRANCH="$3"
            [[ "$CHECKOUT_VERIFY_MODE" == normal ]] || OBSERVATION_MODE="$CHECKOUT_VERIFY_MODE"
            ;;
        *) return 128 ;;
    esac
}
reset_observation() {
    reset_case
    mkdir -p "$HOME/Projects/example/.git"
    OBSERVATION_MODE=normal
    OBSERVED_REMOTE='git@example.com:example.git'
    OBSERVED_BRANCH=main
    WORKTREE_STATUS=0
    INDEX_STATUS=0
    FAIL_BRANCH_PATH=""
    CLONE_STATUS=0
    CLONE_CREATES_REPOSITORY=true
    CLONE_OBSERVED_REMOTE='git@example.com:example.git'
    CLONE_VERIFY_MODE=normal
    CHECKOUT_STATUS=0
    CHECKOUT_UPDATES_BRANCH=true
    CHECKOUT_VERIFY_MODE=normal
}
for scenario in clean worktree-file empty-remote dirty staged-error dirty-and-error branch-error detached different remote-error remote-mismatch worktree-error non-git absent; do
    reset_observation
    expected=0
    expected_mutations=0
    case "$scenario" in
        worktree-file) rmdir "$HOME/Projects/example/.git"; printf 'gitdir: /mock/worktree\n' > "$HOME/Projects/example/.git" ;;
        empty-remote) OBSERVED_REMOTE=""; expected=2 ;;
        dirty) OBSERVED_BRANCH=other; WORKTREE_STATUS=1; expected=1 ;;
        staged-error) OBSERVED_BRANCH=other; INDEX_STATUS=128; expected=2 ;;
        dirty-and-error) OBSERVED_BRANCH=other; WORKTREE_STATUS=1; INDEX_STATUS=128; expected=2 ;;
        branch-error|remote-error|worktree-error) OBSERVATION_MODE="$scenario"; expected=2 ;;
        remote-mismatch) OBSERVED_REMOTE=git@example.com:other.git; expected=1 ;;
        different) OBSERVED_BRANCH=other; expected_mutations=1 ;;
        detached) OBSERVED_BRANCH=""; expected_mutations=1 ;;
        non-git) rmdir "$HOME/Projects/example/.git"; expected=1 ;;
        absent) rmdir "$HOME/Projects/example/.git" "$HOME/Projects/example"; expected_mutations=1 ;;
    esac
    repository_verify "$HOME/Projects/example" 'git@example.com:example.git' main > "$TEST_ROOT/observation-output" 2>&1
    status=$?
    expect_status "$expected" "$status" "repository observation: $scenario"
    [[ "$(wc -l < "$MUTATION_LOG" | tr -d ' ')" == "$expected_mutations" ]] || fail "$scenario made an unexpected mutation"
    if [[ "$expected_mutations" == 0 && "$MODULE_CHANGED" != false ]]; then fail "$scenario set Changed"; fi
    if [[ "$scenario" == dirty ]]; then
        [[ "$(cat "$TEST_ROOT/observation-output")" == *'uncommitted changes'* ]] || fail 'dirty state lost warning'
    fi
done

for status_pair in '0 0 0' '1 0 1' '0 1 1' '128 0 2' '1 128 2'; do
    reset_observation
    read -r WORKTREE_STATUS INDEX_STATUS expected <<< "$status_pair"
    repository_is_clean "$HOME/Projects/example"; status=$?
    expect_status "$expected" "$status" "clean-state statuses: $status_pair"
done

reset_observation
chmod 000 "$HOME/Projects/example"
repository_verify "$HOME/Projects/example" 'git@example.com:example.git' main >/dev/null 2>&1; status=$?
chmod 700 "$HOME/Projects/example"
expect_status 2 "$status" 'unreadable destination is an inspection error'
[[ ! -s "$MUTATION_LOG" ]] || fail 'unreadable destination caused mutation'

reset_observation
mkdir -p "$HOME/Projects/second/.git"
{
    write_repository_section example "$HOME/Projects/example"
    write_repository_section second "$HOME/Projects/second"
} > "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
FAIL_BRANCH_PATH="$HOME/Projects/second"
bootstrap_workspace_repositories >/dev/null 2>&1; status=$?
expect_status 2 "$status" 'later inspection error propagates as module error 2'
[[ ! -s "$MUTATION_LOG" ]] || fail 'later ambiguous branch caused mutation'
BLUEPRINT_PRESENT=true
SELECTED_REPOSITORIES=example
bootstrap_workspace_repositories >/dev/null 2>&1; status=$?
expect_status 0 "$status" 'Blueprint excludes failing unselected repository'
[[ ! -s "$MUTATION_LOG" ]] || fail 'selected correct repository changed'

# W3 clone and checkout mutations must complete production Verify before success.
for clone_case in success failure missing-destination worktree-error remote-error remote-mismatch; do
    reset_observation
    rmdir "$HOME/Projects/example/.git" "$HOME/Projects/example"
    expected=2
    # Hyphenated values are literal test scenario names.
    # shellcheck disable=SC2100
    case "$clone_case" in
        success) expected=0 ;;
        failure) CLONE_STATUS=128 ;;
        missing-destination) CLONE_CREATES_REPOSITORY=false ;;
        worktree-error) CLONE_VERIFY_MODE=worktree-error ;;
        remote-error) CLONE_VERIFY_MODE=remote-error ;;
        remote-mismatch) CLONE_OBSERVED_REMOTE='git@example.com:wrong.git' ;;
    esac
    repository_verify "$HOME/Projects/example" 'git@example.com:example.git' main > "$TEST_ROOT/mutation-output" 2>&1
    status=$?
    expect_status "$expected" "$status" "clone lifecycle: $clone_case"
    if [[ "$clone_case" == failure ]]; then
        [[ "$MODULE_CHANGED" == false ]] || fail 'failed clone set Changed'
    else
        [[ "$MODULE_CHANGED" == true ]] || fail "$clone_case lost retained clone mutation"
    fi
    if [[ "$expected" == 2 && "$(cat "$TEST_ROOT/mutation-output")" == *'SUCCESS:Repository cloned'* ]]; then
        fail "$clone_case reported clone success before Verify"
    fi
    if [[ "$clone_case" == success ]]; then
        : > "$MUTATION_LOG"
        MODULE_CHANGED=false
        repository_verify "$HOME/Projects/example" 'git@example.com:example.git' main >/dev/null 2>&1; status=$?
        expect_status 0 "$status" 'verified clone rerun succeeds'
        [[ ! -s "$MUTATION_LOG" && "$MODULE_CHANGED" == false ]] || fail 'verified clone rerun mutated'
    fi
done

for checkout_case in success failure verify-mismatch verify-error detached; do
    reset_observation
    OBSERVED_BRANCH=other
    expected=2
    # Hyphenated values are literal test scenario names.
    # shellcheck disable=SC2100
    case "$checkout_case" in
        success) expected=0 ;;
        failure) CHECKOUT_STATUS=128 ;;
        verify-mismatch) CHECKOUT_UPDATES_BRANCH=false ;;
        verify-error) CHECKOUT_VERIFY_MODE=branch-error ;;
        detached) OBSERVED_BRANCH=""; expected=0 ;;
    esac
    repository_verify "$HOME/Projects/example" 'git@example.com:example.git' main > "$TEST_ROOT/mutation-output" 2>&1
    status=$?
    expect_status "$expected" "$status" "checkout lifecycle: $checkout_case"
    if [[ "$checkout_case" == failure ]]; then
        [[ "$MODULE_CHANGED" == false ]] || fail 'failed checkout set Changed'
    else
        [[ "$MODULE_CHANGED" == true ]] || fail "$checkout_case lost retained checkout mutation"
    fi
    if [[ "$expected" == 2 && "$(cat "$TEST_ROOT/mutation-output")" == *'SUCCESS:Branch restored'* ]]; then
        fail "$checkout_case reported branch success before Verify"
    fi
    if [[ "$expected" == 0 ]]; then
        : > "$MUTATION_LOG"
        MODULE_CHANGED=false
        repository_verify "$HOME/Projects/example" 'git@example.com:example.git' main >/dev/null 2>&1; status=$?
        expect_status 0 "$status" "$checkout_case branch rerun succeeds"
        [[ ! -s "$MUTATION_LOG" && "$MODULE_CHANGED" == false ]] || fail "$checkout_case branch rerun mutated"
    fi
done

reset_observation
mkdir -p "$HOME/Projects/second/.git"
OBSERVED_BRANCH=other
CHECKOUT_STATUS=0
repository_verify "$HOME/Projects/example" 'git@example.com:example.git' main >/dev/null 2>&1
[[ "$MODULE_CHANGED" == true ]] || fail 'first successful checkout did not set Changed'
CHECKOUT_STATUS=128
OBSERVED_BRANCH=other
repository_verify "$HOME/Projects/second" 'git@example.com:second.git' main >/dev/null 2>&1; status=$?
expect_status 2 "$status" 'later checkout failure returns 2'
[[ "$MODULE_CHANGED" == true ]] || fail 'later checkout failure cleared earlier Changed'

# W4 exercises the production folder inspector and Apply/Verify lifecycle.
FOLDER_MKDIR_TARGET=""
FOLDER_MKDIR_MODE=normal
mkdir() {
    local target="${!#}"
    if [[ -n "$FOLDER_MKDIR_TARGET" && "$target" == "$FOLDER_MKDIR_TARGET" ]]; then
        printf 'mkdir:%s\n' "$target" >> "$MUTATION_LOG"
        case "$FOLDER_MKDIR_MODE" in
            fail) return 1 ;;
            wrong-type) printf 'not a directory\n' > "$target"; return 0 ;;
        esac
    fi
    command mkdir "$@"
}
reset_folder_lifecycle() {
    reset_case
    FOLDER_MKDIR_TARGET=""
    FOLDER_MKDIR_MODE=normal
    printf 'Projects|workspace\n' > "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
}

reset_folder_lifecycle
command mkdir -p "$HOME/Projects"
bootstrap_workspace_folders >/dev/null 2>&1; status=$?
expect_status 0 "$status" 'existing folder succeeds'
[[ ! -s "$MUTATION_LOG" && "$MODULE_CHANGED" == false ]] || fail 'existing folder mutated or set Changed'

reset_folder_lifecycle
FOLDER_MKDIR_TARGET="$HOME/Projects"
bootstrap_workspace_folders > "$TEST_ROOT/folder-output" 2>&1; status=$?
expect_status 0 "$status" 'absent folder is created and verified'
[[ -d "$HOME/Projects" && "$MODULE_CHANGED" == true ]] || fail 'created folder was not retained or recorded'
[[ "$(cat "$TEST_ROOT/folder-output")" == *'SUCCESS:Workspace folder created: Projects'* ]] || fail 'verified folder success missing'
: > "$MUTATION_LOG"
MODULE_CHANGED=false
bootstrap_workspace_folders >/dev/null 2>&1; status=$?
expect_status 0 "$status" 'folder rerun is idempotent'
[[ ! -s "$MUTATION_LOG" && "$MODULE_CHANGED" == false ]] || fail 'folder rerun mutated'

for folder_failure in mkdir verify; do
    reset_folder_lifecycle
    FOLDER_MKDIR_TARGET="$HOME/Projects"
    if [[ "$folder_failure" == mkdir ]]; then
        FOLDER_MKDIR_MODE=fail
    else
        FOLDER_MKDIR_MODE=wrong-type
    fi
    bootstrap_workspace_folders > "$TEST_ROOT/folder-output" 2>&1; status=$?
    expect_status 2 "$status" "folder $folder_failure failure returns 2"
    if [[ "$folder_failure" == mkdir ]]; then
        [[ "$MODULE_CHANGED" == false ]] || fail 'failed mkdir set Changed without retained creation'
    else
        [[ "$MODULE_CHANGED" == true ]] || fail 'post-mkdir mismatch lost retained mutation'
    fi
    [[ "$(cat "$TEST_ROOT/folder-output")" != *'SUCCESS:Workspace folder created'* ]] || fail "$folder_failure reported success before Verify"
done

reset_folder_lifecycle
printf 'wrong type\n' > "$HOME/Projects"
bootstrap_workspace_folders >/dev/null 2>&1; status=$?
expect_status 2 "$status" 'wrong-type existing folder path is an error'
[[ ! -s "$MUTATION_LOG" && "$MODULE_CHANGED" == false ]] || fail 'wrong-type path reached Apply'

reset_folder_lifecycle
command mkdir -p "$HOME/Projects"
chmod 000 "$HOME/Projects"
bootstrap_workspace_folders >/dev/null 2>&1; status=$?
chmod 700 "$HOME/Projects"
expect_status 2 "$status" 'folder read/access failure is an observation error'
[[ ! -s "$MUTATION_LOG" && "$MODULE_CHANGED" == false ]] || fail 'folder observation error reached Apply'

reset_folder_lifecycle
printf 'Projects|workspace\nOther|workspace\n' > "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
FOLDER_MKDIR_TARGET="$HOME/Other"
FOLDER_MKDIR_MODE=fail
bootstrap_workspace_folders >/dev/null 2>&1; status=$?
expect_status 2 "$status" 'later folder failure returns 2'
[[ -d "$HOME/Projects" && "$MODULE_CHANGED" == true ]] || fail 'later folder failure cleared earlier creation'

reset_folder_lifecycle
printf 'Projects|workspace\nOther|workspace\n' > "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
BLUEPRINT_PRESENT=true
SELECTED_FOLDERS=Projects
FOLDER_MKDIR_TARGET="$HOME/Projects"
bootstrap_workspace_folders >/dev/null 2>&1; status=$?
expect_status 0 "$status" 'Blueprint folder subset succeeds'
[[ -d "$HOME/Projects" && ! -e "$HOME/Other" ]] || fail 'Blueprint folder subset created an unselected folder'

reset_folder_lifecycle
write_valid_repositories
printf 'Projects|workspace\nOther|workspace\n' > "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
FOLDER_MKDIR_TARGET="$HOME/Other"
FOLDER_MKDIR_MODE=fail
bootstrap_workspace >/dev/null 2>&1; status=$?
expect_status 2 "$status" 'folder lifecycle error propagates through Workspace'
[[ "$MODULE_CHANGED" == true && "$(grep -c '^clone:' "$MUTATION_LOG")" == 0 ]] ||
    fail 'folder error did not retain Changed or allowed repository mutation'

# Workspace Preview reuses the W1-W4 readers and inspection helpers without Apply.
PREVIEW_ACTIONS=""
PREVIEW_WARNINGS=""
PREVIEW_ERRORS=""
action() { PREVIEW_ACTIONS="${PREVIEW_ACTIONS}${PREVIEW_ACTIONS:+|}$*"; }
warning() { PREVIEW_WARNINGS="${PREVIEW_WARNINGS}${PREVIEW_WARNINGS:+|}$*"; }
error() { PREVIEW_ERRORS="${PREVIEW_ERRORS}${PREVIEW_ERRORS:+|}$*"; }
reset_preview_messages() {
    PREVIEW_ACTIONS=""
    PREVIEW_WARNINGS=""
    PREVIEW_ERRORS=""
    : > "$MUTATION_LOG"
    MODULE_CHANGED=preserved
}

reset_folder_lifecycle
command mkdir -p "$HOME/Projects"
reset_preview_messages
preview_workspace_folders; status=$?
expect_status 0 "$status" 'Preview existing folder succeeds'
[[ -z "$PREVIEW_ACTIONS" && "$MODULE_CHANGED" == preserved && ! -s "$MUTATION_LOG" ]] ||
    fail 'Preview existing folder planned or mutated'

reset_folder_lifecycle
FOLDER_MKDIR_TARGET="$HOME/Projects"
reset_preview_messages
preview_workspace_folders; status=$?
expect_status 0 "$status" 'Preview absent folder succeeds'
[[ "$PREVIEW_ACTIONS" == "Would create workspace folder: $HOME/Projects" &&
   ! -e "$HOME/Projects" && "$MODULE_CHANGED" == preserved && ! -s "$MUTATION_LOG" ]] ||
    fail 'Preview absent folder plan or mutation is incorrect'
first_preview="$PREVIEW_ACTIONS"
reset_preview_messages
preview_workspace_folders; status=$?
[[ $status -eq 0 && "$PREVIEW_ACTIONS" == "$first_preview" && ! -s "$MUTATION_LOG" ]] ||
    fail 'repeated folder Preview is unstable or mutating'

reset_folder_lifecycle
printf 'wrong type\n' > "$HOME/Projects"
reset_preview_messages
preview_workspace_folders; status=$?
expect_status 2 "$status" 'Preview wrong-type folder is an observation error'
[[ -z "$PREVIEW_ACTIONS" && ! -s "$MUTATION_LOG" ]] || fail 'wrong-type folder Preview mutated'

reset_folder_lifecycle
command mkdir -p "$HOME/Projects"
chmod 000 "$HOME/Projects"
reset_preview_messages
preview_workspace_folders; status=$?
chmod 700 "$HOME/Projects"
expect_status 2 "$status" 'Preview inaccessible folder is an observation error'
[[ -z "$PREVIEW_ACTIONS" && ! -s "$MUTATION_LOG" ]] || fail 'folder observation error Preview mutated'

for scenario in correct absent different detached dirty remote-mismatch branch-error remote-error worktree-error non-git; do
    reset_observation
    reset_preview_messages
    expected=0
    case "$scenario" in
        absent) rmdir "$HOME/Projects/example/.git" "$HOME/Projects/example" ;;
        different) OBSERVED_BRANCH=other ;;
        detached) OBSERVED_BRANCH="" ;;
        dirty) OBSERVED_BRANCH=other; WORKTREE_STATUS=1; expected=1 ;;
        remote-mismatch) OBSERVED_REMOTE=git@example.com:other.git; expected=1 ;;
        branch-error|remote-error|worktree-error) OBSERVATION_MODE="$scenario"; expected=2 ;;
        non-git) rmdir "$HOME/Projects/example/.git"; expected=1 ;;
    esac
    repository_preview example "$HOME/Projects/example" 'git@example.com:example.git' main
    status=$?
    expect_status "$expected" "$status" "repository Preview: $scenario"
    case "$scenario" in
        absent) [[ "$PREVIEW_ACTIONS" == 'Would clone repository: example' ]] || fail 'absent repository clone plan is incorrect' ;;
        different|detached) [[ "$PREVIEW_ACTIONS" == 'Would switch repository branch: example -> main' ]] || fail "$scenario branch plan is incorrect" ;;
        dirty) [[ -z "$PREVIEW_ACTIONS" && "$PREVIEW_WARNINGS" == *'uncommitted changes'* ]] || fail 'dirty repository policy changed' ;;
        remote-mismatch) [[ -z "$PREVIEW_ACTIONS" && "$PREVIEW_WARNINGS" == *'Remote does not match'* ]] || fail 'remote mismatch policy changed' ;;
        correct) [[ -z "$PREVIEW_ACTIONS" ]] || fail 'correct repository produced a plan' ;;
    esac
    [[ ! -s "$MUTATION_LOG" && "$MODULE_CHANGED" == preserved ]] || fail "$scenario Preview mutated or changed state"
done

reset_observation
mkdir -p "$HOME/Projects/second/.git"
{
    write_repository_section example "$HOME/Projects/example"
    write_repository_section second "$HOME/Projects/second"
} > "$BLUEPRINT_GENERATED_DIR/workspace/repositories.conf"
BLUEPRINT_PRESENT=true
SELECTED_REPOSITORIES=example
FAIL_BRANCH_PATH="$HOME/Projects/second"
reset_preview_messages
preview_workspace_repositories; status=$?
expect_status 0 "$status" 'repository Preview preserves Blueprint subset'
[[ -z "$PREVIEW_ACTIONS" && ! -s "$MUTATION_LOG" ]] || fail 'unselected repository was inspected or mutated'

reset_folder_lifecycle
printf 'Projects|workspace\nOther|workspace\n' > "$BLUEPRINT_GENERATED_DIR/workspace/folders.conf"
BLUEPRINT_PRESENT=true
SELECTED_FOLDERS=Projects
command mkdir -p "$HOME/Projects"
printf 'wrong type\n' > "$HOME/Other"
reset_preview_messages
preview_workspace_folders; status=$?
expect_status 0 "$status" 'folder Preview preserves Blueprint subset'
[[ -z "$PREVIEW_ACTIONS" && ! -s "$MUTATION_LOG" ]] || fail 'unselected folder was inspected or mutated'

# Real Git filesystem protection, exclusively inside disposable repositories.
(
    unset -f git mkdir
    export PATH="$workspace_test_path"
    source modules/bootstrap/workspace/repositories-helpers.sh
    export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
    export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
    export GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
    for scenario in clean tracked staged untracked-conflict ignored-conflict nonconflicting; do
        repo="$TEST_ROOT/checkout-$scenario"
        git init -q -b base "$repo" || exit 1
        git -C "$repo" remote add origin https://example.invalid/fixture.git || exit 1
        printf 'original\n' > "$repo/tracked"
        printf 'ignored-conflict\nignored-local\n' > "$repo/.gitignore"
        git -C "$repo" add tracked .gitignore || exit 1
        git -C "$repo" -c commit.gpgsign=false commit -qm base || exit 1
        git -C "$repo" checkout -qb target || exit 1
        printf 'target\n' > "$repo/tracked"
        printf 'target\n' > "$repo/untracked-conflict"
        printf 'target\n' > "$repo/ignored-conflict"
        git -C "$repo" add tracked untracked-conflict || exit 1
        git -C "$repo" add -f ignored-conflict || exit 1
        git -C "$repo" -c commit.gpgsign=false commit -qm target || exit 1
        git -C "$repo" checkout -q base || exit 1
        case "$scenario" in
            tracked|staged) printf 'private\n' > "$repo/tracked" ;;
            untracked-conflict|ignored-conflict) printf 'private\n' > "$repo/$scenario" ;;
            nonconflicting)
                printf 'private-untracked\n' > "$repo/untracked-local"
                printf 'private-ignored\n' > "$repo/ignored-local" ;;
        esac
        [[ "$scenario" != staged ]] || git -C "$repo" add tracked || exit 1
        before_index="$(git -C "$repo" ls-files --stage)"
        MODULE_CHANGED=false
        repository_verify "$repo" https://example.invalid/fixture.git target fixture >/dev/null 2>&1
        result=$?
        case "$scenario" in
            clean|nonconflicting)
                [[ $result -eq 0 && "$MODULE_CHANGED" == true && "$(git -C "$repo" branch --show-current)" == target ]] || exit 1
                repository_verify "$repo" https://example.invalid/fixture.git target fixture >/dev/null 2>&1 || exit 1
                if [[ "$scenario" == nonconflicting ]]; then
                    [[ "$(cat "$repo/untracked-local")" == private-untracked && "$(cat "$repo/ignored-local")" == private-ignored ]] || exit 1
                fi ;;
            *)
                [[ $result -ne 0 && "$MODULE_CHANGED" == false && "$(git -C "$repo" branch --show-current)" == base ]] || exit 1
                [[ "$(git -C "$repo" ls-files --stage)" == "$before_index" ]] || exit 1
                file=tracked
                [[ "$scenario" != *-conflict ]] || file="$scenario"
                [[ "$(cat "$repo/$file")" == private ]] || exit 1 ;;
        esac
        printf 'PASS: real Git checkout protects %s state\n' "$scenario"
    done
) || fail 'real Git checkout filesystem protection'

echo
if [[ $TEST_FAILURES -eq 0 ]]; then
    echo "All Workspace Bootstrap validation tests passed"
    exit 0
fi

echo "$TEST_FAILURES Workspace Bootstrap validation test(s) failed" >&2
exit 1
