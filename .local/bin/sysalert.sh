#!/usr/bin/env bash
set -u
export LC_ALL=C

# ==============================================================================
# Configuration
# ==============================================================================
T2_COOLDOWN=600          # Tier 2 repeat interval in seconds (10 min)
T3_COOLDOWN=60           # Tier 3 repeat interval in seconds (1 min)
SUPPRESS_FULLSCREEN=1    # 1 = silence Tier 1 & 2 usage alerts during fullscreen/gamemode

# Thresholds: (tier1 tier2 tier3 hysteresis min_streak allow_fullscreen_suppress)
RAM_CFG=(80 90 95 7 1 1)
VRAM_CFG=(85 95 98 5 1 1)
CPU_USE_CFG=(85 92 97 7 3 1)       # 3 consecutive cycles (~60s) to ignore short spikes
CPU_TEMP_CFG=(82 87 92 4 1 0)      # Thermal alerts are never suppressed
GPU_TEMP_CFG=(80 85 90 4 1 0)

STATE_DIR="${XDG_RUNTIME_DIR:-/tmp}/sysalert_v2"
mkdir -p "$STATE_DIR"

# ==============================================================================
# Environment & Top Process Helpers (lazy-evaluated only when alerting)
# ==============================================================================
is_fullscreen_or_gaming() {
    (( SUPPRESS_FULLSCREEN == 1 )) || return 1

    # Check Hyprland true fullscreen (2 = fullscreen, 3 = fullscreen + maximize)
    if command -v hyprctl >/dev/null 2>&1; then
        local fs
        fs=$(hyprctl activewindow 2>/dev/null | awk '/^[[:space:]]*fullscreen:/ {print $2; exit}')
        if [[ "$fs" == "2" || "$fs" == "3" ]]; then
            return 0
        fi
    fi

    # Check GameMode if active (covers borderless windowed games)
    if command -v gamemoded >/dev/null 2>&1; then
        if gamemoded -s 2>/dev/null | grep -q 'is active'; then
            return 0
        fi
    fi

    return 1
}

top_ram_proc() {
    ps -eo rss=,comm= --sort=-rss 2>/dev/null | awk '
        NR == 1 {
            rss = $1
            $1 = ""
            sub(/^[[:space:]]+/, "")
            printf "%s (%.1f GiB)", $0, rss / 1048576
        }
    '
}

top_cpu_proc() {
    ps -eo pcpu=,comm= --sort=-pcpu 2>/dev/null | awk '
        NR == 1 {
            cpu = $1
            $1 = ""
            sub(/^[[:space:]]+/, "")
            printf "%s (%s%%)", $0, cpu
        }
    '
}

top_vram_proc() {
    nvidia-smi 2>/dev/null | awk '
        /Processes:/ { in_proc = 1; next }
        in_proc && /MiB[[:space:]]*\|$/ {
            gsub(/\|/, "")
            mem = $NF
            sub(/MiB$/, "", mem)
            if (mem + 0 > max) {
                start = 0
                for (i = 1; i < NF; i++) {
                    if ($i ~ /^(G|C|C\+G)$/) { start = i + 1; break }
                }
                if (start > 0 && start < NF) {
                    max = mem + 0
                    name = ""
                    for (i = start; i < NF; i++) name = (name ? name " " : "") $i
                    sub(/^.*[/\\]/, "", name)
                    top = name " (" max " MiB)"
                }
            }
        }
        END { print top }
    '
}

# ==============================================================================
# Tiered Alert State Machine
# ==============================================================================
send_notification() {
    local key="$1" tier="$2" title="$3" body="$4"
    local urgency="normal" icon="dialog-warning"

    case "$tier" in
        1) urgency="normal";   icon="dialog-information" ;;
        2) urgency="normal";   icon="dialog-warning" ;;
        3) urgency="critical"; icon="dialog-error" ;;
    esac

    notify-send \
        -a "SysAlert" \
        -u "$urgency" \
        -i "$icon" \
        -h "string:x-canonical-private-synchronous:sysalert-${key}" \
        "$title" "$body"
}

check_metric() {
    local key="$1" val="$2" title="$3" base_msg="$4" top_fn="$5"
    local t1="$6" t2="$7" t3="$8" hyst="$9" min_streak="${10}" can_suppress="${11}"

    [[ "$val" =~ ^[0-9]+$ ]] || return 0

    local state_file="$STATE_DIR/$key"
    local prev_tier=0 last_sent=0 streak=0
    if [[ -f "$state_file" ]]; then
        read -r prev_tier last_sent streak < "$state_file" || true
        [[ "$prev_tier" =~ ^[0-3]$ ]] || prev_tier=0
        [[ "$last_sent" =~ ^[0-9]+$ ]] || last_sent=0
        [[ "$streak" =~ ^[0-9]+$ ]] || streak=0
    fi

    # Debounce streak handling before entering any tier
    if (( prev_tier == 0 )); then
        if (( val >= t1 )); then
            streak=$(( streak + 1 ))
            if (( streak < min_streak )); then
                printf '%d %d %d\n' 0 0 "$streak" > "$state_file"
                return 0
            fi
        else
            (( streak > 0 )) && printf '0 0 0\n' > "$state_file"
            return 0
        fi
    fi

    # Compute raw tier from current value
    local up_tier=0
    (( val >= t1 )) && up_tier=1
    (( val >= t2 )) && up_tier=2
    (( val >= t3 )) && up_tier=3

    # Apply immediate escalation or hysteresis-gated downgrade
    local new_tier=$prev_tier
    if (( up_tier > prev_tier )); then
        new_tier=$up_tier
    elif (( up_tier < prev_tier )); then
        if (( val < t1 - hyst )); then
            new_tier=0
        elif (( prev_tier >= 2 && val < t2 - hyst )); then
            new_tier=1
        elif (( prev_tier == 3 && val < t3 - hyst )); then
            new_tier=2
        fi
    fi

    # Full reset when safely back below Tier 1 hysteresis
    if (( new_tier == 0 )); then
        printf '0 0 0\n' > "$state_file"
        return 0
    fi

    local now should_notify=0
    now=$(date +%s)

    if (( new_tier > prev_tier )); then
        should_notify=1
    elif (( new_tier == prev_tier )); then
        case "$new_tier" in
            2) (( now - last_sent >= T2_COOLDOWN )) && should_notify=1 ;;
            3) (( now - last_sent >= T3_COOLDOWN )) && should_notify=1 ;;
        esac
    fi

    # Suppress Tier 1 & 2 during fullscreen/gaming if allowed for this metric
    if (( should_notify == 1 && can_suppress == 1 && new_tier < 3 )); then
        if is_fullscreen_or_gaming; then
            should_notify=0
        fi
    fi

    if (( should_notify == 1 )); then
        local body="$base_msg"
        if [[ -n "$top_fn" ]]; then
            local top_proc
            top_proc=$("$top_fn")
            [[ -n "$top_proc" ]] && body+=$'\n'"Top: ${top_proc}"
        fi

        local tier_label=""
        case "$new_tier" in
            1) tier_label="[Notice]" ;;
            2) tier_label="[Warning]" ;;
            3) tier_label="[CRITICAL]" ;;
        esac

        send_notification "$key" "$new_tier" "${tier_label} ${title}" "$body"
        last_sent=$now
    fi

    printf '%d %d %d\n' "$new_tier" "$last_sent" "$streak" > "$state_file"
}

# ==============================================================================
# Metric Collection
# ==============================================================================

# CPU temperature (AMD Tctl)
cpu_temp=$(sensors 2>/dev/null | awk '/^Tctl:/ {print int($2); exit}')

# CPU usage (sampled over 1s)
read -r _ a1 b1 c1 d1 e1 f1 g1 _ < /proc/stat
sleep 1
read -r _ a2 b2 c2 d2 e2 f2 g2 _ < /proc/stat
idle=$(( (d2 + e2) - (d1 + e1) ))
total=$(( (a2 + b2 + c2 + d2 + e2 + f2 + g2) - (a1 + b1 + c1 + d1 + e1 + f1 + g1) ))
cpu_use=0
(( total > 0 )) && cpu_use=$(( 100 * (total - idle) / total ))

# RAM (based on "available", not "used")
read -r ram_pct ram_used_gib ram_total_gib < <(
    free -m | awk '/^Mem:/ {
        used = $2 - $7
        printf "%d %.1f %.1f\n", (used * 100) / $2, used / 1024, $2 / 1024
    }'
)

# GPU temperature & VRAM
gpu_temp="" vram_used="" vram_total="" vram_pct=""
if command -v nvidia-smi >/dev/null 2>&1; then
    IFS=', ' read -r gpu_temp vram_used vram_total < <(
        nvidia-smi --query-gpu=temperature.gpu,memory.used,memory.total \
            --format=csv,noheader,nounits 2>/dev/null | head -n 1
    )
    if [[ "$vram_used" =~ ^[0-9]+$ && "$vram_total" =~ ^[0-9]+$ && vram_total -gt 0 ]]; then
        vram_pct=$(( 100 * vram_used / vram_total ))
    fi
fi

# ==============================================================================
# Evaluate Alerts
# ==============================================================================
check_metric "cpu_temp" "$cpu_temp" "CPU hot" \
    "Temperature: ${cpu_temp}°C" "" "${CPU_TEMP_CFG[@]}"

check_metric "gpu_temp" "$gpu_temp" "GPU hot" \
    "Temperature: ${gpu_temp}°C" "" "${GPU_TEMP_CFG[@]}"

check_metric "cpu_use" "$cpu_use" "High CPU usage" \
    "${cpu_use}% sustained" "top_cpu_proc" "${CPU_USE_CFG[@]}"

check_metric "ram" "$ram_pct" "High RAM usage" \
    "${ram_pct}% in use (${ram_used_gib}/${ram_total_gib} GiB)" "top_ram_proc" "${RAM_CFG[@]}"

check_metric "vram" "$vram_pct" "High VRAM usage" \
    "${vram_pct}% in use (${vram_used}/${vram_total} MiB)" "top_vram_proc" "${VRAM_CFG[@]}"

exit 0
