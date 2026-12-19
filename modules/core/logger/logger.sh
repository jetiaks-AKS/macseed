#!/bin/bash

# One acknowledged writer per run_mode. Only this process holds file handles to
# the logs. Log storage failures never supply an operation or module exit code.
LOGGER_HELPER="${BASH_SOURCE[0]%/*}/technical.py"
LOG_DIR="logs"
if [[ "${MACSEED_APPLICATION_CAPTURE:-false}" == true && "${MACSEED_APPLICATION_EXECUTION:-false}" == true ]]; then
    LOG_DIR="${BLUEPRINT_GENERATED_DIR%/*}/logs"
fi
LOG_FILE=""
LOG_PREFIX=unknown
START_TIME=0
LOGGER_STATUS=idle
LOGGER_PID=
LOGGER_CLOSED=false
LOGGER_INTERRUPTED=false

logger_failure() {
    case "$LOGGER_STATUS" in failed_*) return 0 ;; esac
    case "$1" in
        channel|initialization|write|sync|latest|close) LOGGER_STATUS="failed_$1" ;;
        *) LOGGER_STATUS=failed_channel ;;
    esac
    printf '[WARN] Technical logging unavailable (%s)\n' "$LOGGER_STATUS" >&2
    if [[ "${MACSEED_APPLICATION_EXECUTION:-false}" == true && -n "${MACSEED_OBSERVATION_REPORT:-}" ]]; then
        python3 -I -S -B "$LOGGER_HELPER" mark </dev/null >/dev/null 2>&1 || :
    fi
    return 0
}

logger_join() {
    [[ -n "$LOGGER_PID" && "$BASH_SUBSHELL" == "$LOGGER_OWNER" ]] || return 0
    exec 70>&- 71>&-
    # An unresponsive writer may never report an ACK. Reap only our own job.
    local running
    if [[ "$LOGGER_STATUS" == failed_* ]]; then
        running="$(jobs -pr; jobs -ps)"
        if [[ $'\n'"$running"$'\n' == *$'\n'"$LOGGER_PID"$'\n'* ]]; then
            kill -KILL "$LOGGER_PID" 2>/dev/null || :
        fi
    fi
    if ! wait "$LOGGER_PID" 2>/dev/null; then logger_failure close; fi
    LOGGER_PID=
    return 0
}

logger_start() {
    local channels reply
    # Reserved only if unused, including when Core supplies extra descriptors.
    if { : <&70; } 2>/dev/null || { : <&71; } 2>/dev/null; then return 1; fi
    channels="$(mktemp -d "${TMPDIR:-/tmp}/macseed-log.XXXXXXXX")" || return 1
    if ! (umask 077; mkfifo "$channels/in" "$channels/out") ||
       [[ -L "$channels/in" || -L "$channels/out" || ! -p "$channels/in" || ! -p "$channels/out" ]] ||
       ! exec 70<>"$channels/in" 71<>"$channels/out"; then
        exec 70>&- 71>&-
        local fifo
        for fifo in "$channels/in" "$channels/out"; do
            if [[ -p "$fifo" && -O "$fifo" && ! -L "$fifo" ]]; then rm -f "$fifo"; fi
        done
        rmdir "$channels" 2>/dev/null
        return 1
    fi
    # Both ends stay open in the shell. A dead helper cannot SIGPIPE the real
    # workflow. Neither FIFO has a name by the time any record is sent.
    if ! rm -f "$channels/in" "$channels/out" || ! rmdir "$channels" ||
       [[ ! -p /dev/fd/70 || ! -p /dev/fd/71 ]]; then
        exec 70>&- 71>&-
        return 1
    fi
    LOGGER_DIRECTORY="$LOG_DIR" LOGGER_VERSION="${TOOLKIT_VERSION:-}" LOGGER_VERBOSE="${VERBOSE:-false}" \
        python3 -I -S -B "$LOGGER_HELPER" "$LOG_PREFIX" <&70 >&71 2>/dev/null &
    LOGGER_PID=$!
    LOGGER_OWNER=$BASH_SUBSHELL
    if IFS= read -r -t 3 reply <&71 &&
       [[ "$reply" =~ ^(managed/)?history/[a-z]+-[0-9_-]+-[0-9a-f]{32}\.log$ ]]; then
        LOG_FILE="$LOG_DIR/$reply"
        LOGGER_STATUS=active
        return 0
    fi
    LOGGER_START_ERROR="${reply:-channel}"
    return 1
}

init_logger() {
    [[ -z "$LOGGER_PID" ]] || return 0
    # LOG_FILE and START_TIME are consumed by sourced callers and Summary.
    # shellcheck disable=SC2034
    LOG_FILE=
    LOGGER_STATUS=opening
    LOGGER_CLOSED=false
    # shellcheck disable=SC2034
    START_TIME="$(date +%s)"
    case "$MODE" in
        --bootstrap) LOG_PREFIX=bootstrap ;;
        --discover) LOG_PREFIX=discover ;;
        --blueprint) LOG_PREFIX=blueprint ;;
        --check) LOG_PREFIX=check ;;
        --dry-run) LOG_PREFIX=preview ;;
        --compare) LOG_PREFIX=compare ;;
        --verification-internal) LOG_PREFIX=verification ;;
        *) LOG_PREFIX=unknown ;;
    esac
    # Do not let a handled signal strand a partially opened channel or join
    # the writer before it has received the terminal command.
    LOGGER_INTERRUPTED=false
    trap 'LOGGER_INTERRUPTED=true' INT TERM
    local LOGGER_START_ERROR=initialization
    if ! logger_start 2>/dev/null; then
        logger_failure "$LOGGER_START_ERROR"
        logger_join
    fi
    trap 'handle_interrupt' INT TERM
    [[ "$LOGGER_INTERRUPTED" == false ]] || handle_interrupt
    return 0
}

log() {
    [[ "$LOGGER_STATUS" == active ]] || return 0
    local LC_ALL=C reply source="${BASH_SOURCE[2]:-core}" number="${BASH_LINENO[1]:-0}"
    local value="${1:0:360}"
    source="${source##*/}"
    [[ "$source" =~ ^[a-z-]{1,32}\.sh$ ]] || source=core
    # Bounded single-line frames, each below PIPE_BUF. Storage independently
    # approves message forms and replaces private or unknown fields.
    value="${value//$'\n'/ }"
    if ! { printf 'record %s %s %s\n' "${source%.sh}" "$number" "$value" >&70 &&
           IFS= read -r -t 2 reply <&71 && [[ "$reply" == ok ]]; }; then
        logger_failure "${reply:-channel}"
        logger_join
    fi
    return 0
}

handle_interrupt() {
    trap '' INT TERM
    close_logger Interrupted
    exit 130
}

close_logger() {
    local reply status
    [[ -n "$LOGGER_PID" && "$BASH_SUBSHELL" == "$LOGGER_OWNER" ]] || return 0
    trap 'LOGGER_INTERRUPTED=true' INT TERM
    if [[ "$LOGGER_STATUS" == active ]]; then
        case "${1:-0}" in
            0) status=Completed ;;
            1) status=Warning ;;
            2) status=Failed ;;
            Interrupted|130|132) status=Interrupted ;;
            *) status=Aborted ;;
        esac
        LOGGER_STATUS=closing
        if ! { printf 'finish %s\n' "$status" >&70 &&
               IFS= read -r -t 3 reply <&71 && [[ "$reply" == closed ]]; }; then
            logger_failure "${reply:-channel}"
        fi
    fi
    logger_join
    if [[ "$LOGGER_STATUS" == closing ]]; then
        LOGGER_STATUS=closed
        # shellcheck disable=SC2034
        LOGGER_CLOSED=true
    fi
    trap 'handle_interrupt' INT TERM
    [[ "$LOGGER_INTERRUPTED" == false ]] || exit 130
    return 0
}
