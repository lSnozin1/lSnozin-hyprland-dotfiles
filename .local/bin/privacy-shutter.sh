#!/usr/bin/env bash
set -euo pipefail

STATE_FILE="/tmp/hypr_privacy_shutter.state"
MON1="${1:-DP-1}"
MON2="${2:-HDMI-A-1}"

if [ -f "$STATE_FILE" ]; then
    # shellcheck source=/dev/null
    . "$STATE_FILE"
    rm -f "$STATE_FILE"

    [ "${SINK_MUTED:-1}" = "0" ] && wpctl set-mute @DEFAULT_AUDIO_SINK@ 0
    [ "${SRC_MUTED:-1}" = "0" ] && wpctl set-mute @DEFAULT_AUDIO_SOURCE@ 0

    if [ -n "${WS2:-}" ]; then
        hyprctl dispatch "hl.dsp.focus({ monitor = \"$MON2\" })"
        hyprctl dispatch "hl.dsp.focus({ workspace = $WS2 })"
    fi
    if [ -n "${WS1:-}" ]; then
        hyprctl dispatch "hl.dsp.focus({ monitor = \"$MON1\" })"
        hyprctl dispatch "hl.dsp.focus({ workspace = $WS1 })"
    fi

    [ -n "${SP2:-}" ] && hyprctl dispatch "hl.dsp.focus({ monitor = \"$MON2\" })" && hyprctl dispatch "hl.dsp.workspace.toggle_special(\"$SP2\")"
    [ -n "${SP1:-}" ] && hyprctl dispatch "hl.dsp.focus({ monitor = \"$MON1\" })" && hyprctl dispatch "hl.dsp.workspace.toggle_special(\"$SP1\")"
    [ -n "${FOCUSED_MON:-}" ] && hyprctl dispatch "hl.dsp.focus({ monitor = \"$FOCUSED_MON\" })"
else
    MONITORS_JSON=$(hyprctl -j monitors)
    WS1=$(printf '%s' "$MONITORS_JSON" | jq -r --arg m "$MON1" '.[] | select(.name == $m) | .activeWorkspace.id // empty')
    WS2=$(printf '%s' "$MONITORS_JSON" | jq -r --arg m "$MON2" '.[] | select(.name == $m) | .activeWorkspace.id // empty')
    SP1=$(printf '%s' "$MONITORS_JSON" | jq -r --arg m "$MON1" '.[] | select(.name == $m) | .specialWorkspace.name // empty' | sed 's/^special://')
    SP2=$(printf '%s' "$MONITORS_JSON" | jq -r --arg m "$MON2" '.[] | select(.name == $m) | .specialWorkspace.name // empty' | sed 's/^special://')
    FOCUSED_MON=$(printf '%s' "$MONITORS_JSON" | jq -r '.[] | select(.focused == true) | .name // empty')
    SINK_MUTED=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ | grep -q '\[MUTED\]' && echo 1 || echo 0)
    SRC_MUTED=$(wpctl get-volume @DEFAULT_AUDIO_SOURCE@ | grep -q '\[MUTED\]' && echo 1 || echo 0)

    printf 'WS1=%q\nWS2=%q\nSP1=%q\nSP2=%q\nFOCUSED_MON=%q\nSINK_MUTED=%q\nSRC_MUTED=%q\n' \
        "$WS1" "$WS2" "$SP1" "$SP2" "$FOCUSED_MON" "$SINK_MUTED" "$SRC_MUTED" > "$STATE_FILE"

    wpctl set-mute @DEFAULT_AUDIO_SINK@ 1
    wpctl set-mute @DEFAULT_AUDIO_SOURCE@ 1

    [ -n "$SP2" ] && hyprctl dispatch "hl.dsp.focus({ monitor = \"$MON2\" })" && hyprctl dispatch "hl.dsp.workspace.toggle_special(\"$SP2\")"
    [ -n "$SP1" ] && hyprctl dispatch "hl.dsp.focus({ monitor = \"$MON1\" })" && hyprctl dispatch "hl.dsp.workspace.toggle_special(\"$SP1\")"

    hyprctl dispatch "hl.dsp.focus({ monitor = \"$MON2\" })"
    hyprctl dispatch "hl.dsp.focus({ workspace = 98 })"
    hyprctl dispatch "hl.dsp.focus({ monitor = \"$MON1\" })"
    hyprctl dispatch "hl.dsp.focus({ workspace = 99 })"
fi
