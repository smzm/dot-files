#!/usr/bin/env bash
set -Eeuo pipefail

# Quickshell's media widget reads real MPRIS players directly. It does not
# need playerctld's active-player proxy. This helper optionally stops the
# daemon so Quickshell does not introspect an idle playerctld proxy.

uid="$(id -u)"
if ! command -v systemctl >/dev/null 2>&1; then
    printf 'systemctl was not found; this helper can still stop a running daemon.\n'
fi

mapfile -t units < <(
    if command -v systemctl >/dev/null 2>&1; then
        {
            systemctl --user list-unit-files --no-legend --no-pager 2>/dev/null || true
            systemctl --user list-units --all --no-legend --no-pager 2>/dev/null || true
        } | awk 'tolower($1) ~ /playerctld/ {print $1}' | sort -u
    fi
)

mapfile -t pids < <(pgrep -u "$uid" -x playerctld 2>/dev/null || true)

printf 'Quickshell already filters playerctld out of media-player selection.\n'
printf 'This helper stops the separate playerctld proxy, which this shell does not need.\n\n'

if ((${#units[@]})); then
    printf 'Detected playerctld user unit(s):\n'
    printf '  %s\n' "${units[@]}"
else
    printf 'No playerctld systemd user unit was detected.\n'
fi

if ((${#pids[@]})); then
    printf '\nDetected running playerctld process(es):\n'
    for pid in "${pids[@]}"; do
        ps -p "$pid" -o pid=,args= 2>/dev/null || printf '  PID %s\n' "$pid"
    done
else
    printf '\nNo playerctld daemon process is currently running.\n'
fi

if ((${#units[@]} == 0 && ${#pids[@]} == 0)); then
    printf '\nNothing to stop. If the warning returns later, check whether another app starts playerctld on demand.\n'
    exit 0
fi

printf '\nDisabling the user unit(s) and stopping the daemon can affect other apps or media-key bindings\n'
printf 'that rely on playerctld to choose the most recently active player. Quickshell will continue\n'
printf 'to select real MPRIS players directly.\n\n'
read -r -p 'Stop playerctld and disable detected user unit(s)? [y/N] ' answer
case "$answer" in
    [yY]|[yY][eE][sS]) ;;
    *) printf 'No changes made.\n'; exit 0 ;;
esac

if ((${#units[@]})) && command -v systemctl >/dev/null 2>&1; then
    for unit in "${units[@]}"; do
        printf 'Stopping/disabling %s...\n' "$unit"
        systemctl --user disable --now "$unit" || {
            printf 'Could not disable %s automatically. Check it with: systemctl --user status %s\n' "$unit" "$unit" >&2
        }
    done
fi

# Also stop manually-started daemons that are not owned by a systemd unit.
mapfile -t pids < <(pgrep -u "$uid" -x playerctld 2>/dev/null || true)
if ((${#pids[@]})); then
    printf 'Stopping manually-started playerctld process(es)...\n'
    kill "${pids[@]}" 2>/dev/null || true
    for _ in {1..20}; do
        sleep 0.1
        mapfile -t pids < <(pgrep -u "$uid" -x playerctld 2>/dev/null || true)
        ((${#pids[@]} == 0)) && break
    done
    if ((${#pids[@]})); then
        printf 'Some playerctld process(es) did not exit; sending SIGTERM...\n' >&2
        kill -TERM "${pids[@]}" 2>/dev/null || true
    fi
fi

printf '\nDone. Restart Quickshell and check whether the NoActivePlayer warning is gone.\n'
printf 'If it returns after login, remove any manual "playerctld daemon" startup command.\n'
