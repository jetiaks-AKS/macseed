#!/bin/bash
# Local development build without distribution signing from the same sources as the Xcode target.
set -euo pipefail
cd "$(dirname "$0")"
configuration="${1:-Debug}"
usage() {
    echo 'Usage: ./build.sh [Debug|Release] [--test [--shard capture|remaining] [--list]]' >&2
    exit 2
}
case "$configuration" in Debug|Release) ;; *) usage ;; esac
if [[ $# -gt 0 ]]; then shift; fi
run_tests=false
test_shard=all
list_tests=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --test) [[ "$run_tests" == false ]] || usage; run_tests=true; shift ;;
        --shard)
            [[ $# -ge 2 && "$test_shard" == all ]] || usage
            case "$2" in capture|remaining) test_shard=$2 ;; *) usage ;; esac
            shift 2 ;;
        --list) [[ "$list_tests" == false ]] || usage; list_tests=true; shift ;;
        *) usage ;;
    esac
done
if [[ "$test_shard" != all && ( "$run_tests" != true || "$configuration" != Debug ) ]] ||
   [[ "$list_tests" == true && "$run_tests" != true ]]; then
    usage
fi
# One inventory drives execution and the optional CI summary. Counts are suite
# invocations, never assertions; compilation and execution are separate stages.
suites=(PresentationTests SettingsTests HomebrewSetupTests HomebrewPackageTests HomebrewLaunchTests DiagnosticReportTests OperationLogViewTests OperationLogTests
    CoreRuntimeTests EnvironmentStatusTests CaptureTests RestoreTests)
restore_subsets=(--final-restore-ux-only --assisted-appstore-only)
selected_suites=()
for suite in "${suites[@]}"; do
    if [[ "$test_shard" == all || ( "$test_shard" == capture && "$suite" == CaptureTests ) ||
          ( "$test_shard" == remaining && "$suite" != CaptureTests ) ]]; then
        selected_suites+=("$suite")
    fi
done
# Invalid/empty partitions must fail before building, never silently do no work.
[[ ${#selected_suites[@]} -gt 0 ]] || exit 2
stages=("$configuration app build")
if [[ "$run_tests" == true ]]; then
    if [[ "$test_shard" != capture ]]; then stages+=("BundledAgeTests (Python)"); fi
    if [[ "$configuration" == Debug ]]; then stages+=("Compile shared test sources"); fi
    for suite in "${selected_suites[@]}"; do stages+=("Compile $suite" "$suite"); done
    if [[ "$test_shard" != capture ]]; then
        for subset in "${restore_subsets[@]}"; do stages+=("RestoreTests $subset"); done
    fi
    if [[ "$configuration" == Release ]]; then stages+=("Release sample exclusion"); fi
fi
if [[ "$list_tests" == true ]]; then
    printf '%s\n' "${stages[@]}"
    exit 0
fi
stage_results=()
stage_seconds=()
stage_index=0
stage_started=0
build_started=$SECONDS

write_summary() {
    local status=$1 index
    if [[ -n "${MACSEED_DESKTOP_SUMMARY:-}" ]]; then
        {
            printf '### Desktop build/test (%s)\n\nExit status: %s. Elapsed: %s s.\n\n' "$test_shard" "$status" "$((SECONDS - build_started))"
            printf '| Stage | Result | Elapsed (s) |\n|---|---|---|\n'
            for ((index=0; index<${#stages[@]}; index++)); do
                printf '| %s | %s | %s |\n' "${stages[$index]}" "${stage_results[$index]:-not-run}" "${stage_seconds[$index]:-—}"
            done
            printf '\nAssertion counts: unknown (suite process exit status only).\n'
        } > "$MACSEED_DESKTOP_SUMMARY.tmp" || return 1
        mv "$MACSEED_DESKTOP_SUMMARY.tmp" "$MACSEED_DESKTOP_SUMMARY"
    fi
}

finish() {
    local status=$?
    trap - EXIT
    if [[ "$status" -eq 0 && "$stage_index" -ne "${#stages[@]}" ]]; then
        status=1
        printf 'FAIL: Desktop execution incomplete\n' >&2
    fi
    if [[ "${stage_results[$stage_index]:-}" == running ]]; then
        stage_results[$stage_index]=failed
        stage_seconds[$stage_index]=$((SECONDS - stage_started))
        printf 'FAIL: %s (exit %s)\n' "${stages[$stage_index]}" "$status" >&2
    fi
    write_summary "$status" || exit 1
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

run_stage() {
    stage_started=$SECONDS
    stage_results[$stage_index]=running
    # Keep the current stage and all NOT RUN stages even after hosted SIGKILL.
    write_summary running
    printf 'Running: %s\n' "${stages[$stage_index]}"
    # Keep errexit active inside build functions; do not invoke this in an if/||.
    "$@"
    stage_results[$stage_index]=passed
    stage_seconds[$stage_index]=$((SECONDS - stage_started))
    stage_index=$((stage_index + 1))
    write_summary running
}

build_app() {
    sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
    architecture="$(uname -m)"
    output_dir="$PWD/build/$configuration"
    mkdir -p "$output_dir/module-cache" "$output_dir/Macseed.app/Contents/MacOS"
    compiler_options=(-sdk "$sdk_path" -target "$architecture-apple-macosx14.0" -swift-version 5
        -module-cache-path "$output_dir/module-cache")
    if [[ "$configuration" == Debug ]]; then compiler_options+=(-D DEBUG -Onone -g); else compiler_options+=(-O); fi
    xcrun swiftc "${compiler_options[@]}" -parse-as-library Sources/*.swift -o "$output_dir/Macseed.app/Contents/MacOS/Macseed"
    cp Info.plist "$output_dir/Macseed.app/Contents/Info.plist"
    ./prepare-runtime.sh "$output_dir/Macseed.app/Contents/Resources" "$architecture"
    cp Resources/Macseed.icns "$output_dir/Macseed.app/Contents/Resources/Macseed.icns"
    /usr/bin/plutil -lint "$output_dir/Macseed.app/Contents/Info.plist"
    if [[ "$run_tests" == true ]]; then
        core_root="$(cd ../.. && pwd -P)"
        python_runtime="$(xcrun --find python3)"
    fi
}
run_stage build_app
if [[ "$run_tests" == true ]]; then
    # The unittest class prepares both pinned archives through prepare-age.py.
    # Reuse bounded execution, exact method reports and owned-process cleanup.
    if [[ "$test_shard" != capture ]]; then
        run_stage "$python_runtime" -B ../../scripts/test_runner.py \
            desktop/Macseed/Tests/BundledAgeTests.py --
    fi
    presentation_sources=()
    for source_file in Sources/*.swift; do
        if [[ "$source_file" != Sources/MacseedApp.swift ]]; then presentation_sources+=("$source_file"); fi
    done
    # Test executables and their shared support module must never use live history.
    test_compiler_options=(-D MACSEED_TESTS "${compiler_options[@]}")
    # Retain Debug assertions, debug symbols and -Onone semantics while
    # avoiding repeated frontend work within each compilation.
    if [[ "$configuration" == Debug ]]; then test_compiler_options+=(-whole-module-optimization); fi
    if [[ "$configuration" == Debug ]]; then
        # Build the common production sources once per invocation. Test bodies
        # keep internal access and Debug assertions; no persistent result cache.
        shared_tests="$output_dir/test-support"
        mkdir -p "$shared_tests"
        run_stage xcrun swiftc "${test_compiler_options[@]}" -parse-as-library -enable-testing \
            -module-name MacseedTestSupport -emit-module \
            -emit-module-path "$shared_tests/MacseedTestSupport.swiftmodule" \
            -emit-object "${presentation_sources[@]}" -o "$shared_tests/MacseedTestSupport.o"
    fi
    compile_test() {
        local suite=$1
        local artifact_sources=()
        case "$suite" in
            CaptureTests|RestoreTests|EnvironmentStatusTests|PresentationTests)
                artifact_sources=(Tests/DesktopTestArtifacts.swift) ;;
        esac
        case "$suite" in
            OperationLogTests|CoreRuntimeTests)
                # Preserve these transport/storage suites' smaller source set.
                xcrun swiftc "${test_compiler_options[@]}" -parse-as-library \
                    Sources/Core*.swift Sources/OperationLog.swift "Tests/$suite.swift" -o "$output_dir/$suite"
                ;;
            *)
                if [[ "$configuration" == Debug ]]; then
                    # Preserve #filePath and diagnostics for source-reading tests.
                    {
                        printf '@testable import MacseedTestSupport\n'
                        printf '#sourceLocation(file: "Tests/%s.swift", line: 1)\n' "$suite"
                        cat "Tests/$suite.swift"
                    } > "$shared_tests/$suite-entry.swift"
                    xcrun swiftc "${test_compiler_options[@]}" -parse-as-library -I "$shared_tests" \
                        ${artifact_sources[@]+"${artifact_sources[@]}"} "$shared_tests/$suite-entry.swift" "$shared_tests/MacseedTestSupport.o" -o "$output_dir/$suite"
                else
                    xcrun swiftc "${test_compiler_options[@]}" -parse-as-library \
                        "${presentation_sources[@]}" ${artifact_sources[@]+"${artifact_sources[@]}"} "Tests/$suite.swift" -o "$output_dir/$suite"
                fi
                ;;
        esac
    }
    for suite in "${selected_suites[@]}"; do
        run_stage compile_test "$suite"
        test_arguments=()
        case "$suite" in
            SettingsTests) test_arguments+=("$core_root" "$python_runtime" "$output_dir/Macseed.app") ;;
            CoreRuntimeTests|EnvironmentStatusTests|CaptureTests|RestoreTests) test_arguments+=("$core_root" "$python_runtime") ;;
        esac
        case "$suite" in CaptureTests|RestoreTests) test_arguments+=(--no-renders) ;; esac
        # Bash 3.2 treats an empty array as unset with nounset enabled.
        if [[ "$suite" == PresentationTests ]]; then
            # Independent of AppKit/MainActor: a stuck native call cannot starve
            # the deadline. CI #151 took 83 s; preserve the 45-minute job cap.
            run_stage "$python_runtime" ../../scripts/desktop_test_runner.py --timeout 600 \
                "$output_dir/$suite" ${test_arguments[@]+"${test_arguments[@]}"}
        elif [[ "$suite" == CaptureTests || "$suite" == RestoreTests || "$suite" == EnvironmentStatusTests ]]; then
            run_stage "$python_runtime" ../../scripts/desktop_test_runner.py \
                "$output_dir/$suite" ${test_arguments[@]+"${test_arguments[@]}"}
        else
            run_stage "$output_dir/$suite" ${test_arguments[@]+"${test_arguments[@]}"}
        fi
    done
    if [[ "$test_shard" != capture ]]; then
        for subset in "${restore_subsets[@]}"; do
            run_stage "$python_runtime" ../../scripts/desktop_test_runner.py "$output_dir/RestoreTests" "$core_root" "$python_runtime" "$subset" --no-renders
        done
    fi
    if [[ "$configuration" == Release ]]; then
        check_release_samples() {
            if /usr/bin/strings "$output_dir/Macseed.app/Contents/MacOS/Macseed" | /usr/bin/grep -E 'Demo States|Next Sample Event|Personal SSH key|SampleProvider' >/dev/null; then
                echo 'FAIL: sample UI/provider leaked into Release' >&2
                exit 1
            fi
            echo 'PASS: Release excludes sample provider and demo controls'
        }
        run_stage check_release_samples
    fi
fi
test "$stage_index" -eq "${#stages[@]}"
printf 'Built %s\n' "$output_dir/Macseed.app"
