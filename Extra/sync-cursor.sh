#!/usr/bin/env bash
# ==============================================================================
# sync-cursor.sh
# Syncs cursor theme & size from Hyprland's EnvVars.lua across:
#   1. gsettings (GNOME/GTK runtime)
#   2. ~/.icons/default/index.theme (X11 / XWayland root fallback)
#   3. ~/.config/gtk-3.0/settings.ini (GTK3 apps)
#   4. ~/.config/gtk-4.0/settings.ini (GTK4 apps)
#   5. ~/.config/uwsm/env (UWSM session environment)
#   6. Flatpak user global overrides (xdg-data/icons:ro + XCURSOR_*)
#   7. Live compositor update via hyprctl setcursor
# ==============================================================================

set -euo pipefail

# 1. Locate EnvVars.lua
ENVVARS_FILE=""
if [ -f "$HOME/Projects/lSnozin-hyprland-dotfiles/.config/hypr/hyprland_modules/EnvVars.lua" ]; then
    ENVVARS_FILE="$HOME/Projects/lSnozin-hyprland-dotfiles/.config/hypr/hyprland_modules/EnvVars.lua"
elif [ -f "$HOME/.config/hypr/hyprland_modules/EnvVars.lua" ]; then
    ENVVARS_FILE="$HOME/.config/hypr/hyprland_modules/EnvVars.lua"
else
    echo "Error: EnvVars.lua not found!" >&2
    exit 1
fi

echo "Reading cursor settings from: $ENVVARS_FILE"

# Extract active hl.env("KEY", ...) line while ignoring Lua line & block comments
extract_env_line() {
    local var_name="$1"
    awk -v key="$var_name" '
        BEGIN { in_block = 0 }
        {
            line = $0
            if (in_block) {
                if (match(line, /\]\]/)) {
                    line = substr(line, RSTART + RLENGTH)
                    in_block = 0
                } else {
                    next
                }
            }
            while (match(line, /--\[\[/)) {
                before = substr(line, 1, RSTART - 1)
                after = substr(line, RSTART + RLENGTH)
                if (match(after, /\]\]/)) {
                    line = before substr(after, RSTART + RLENGTH)
                } else {
                    line = before
                    in_block = 1
                    break
                }
            }
            sub(/--.*/, "", line)
            if (line ~ "hl\\.env\\([[:space:]]*[\047\"]" key "[\047\"][[:space:]]*,") {
                print line
                exit
            }
        }
    ' "$ENVVARS_FILE"
}

extract_string_var() {
    local var_name="$1"
    local line
    line=$(extract_env_line "$var_name")
    if [ -n "$line" ]; then
        printf '%s\n' "$line" | sed -E "s/.*hl\.env\([[:space:]]*['\"]${var_name}['\"][[:space:]]*,[[:space:]]*['\"]([^'\"]+)['\"].*/\1/"
    fi
}

extract_number_var() {
    local var_name="$1"
    local line
    line=$(extract_env_line "$var_name")
    if [ -n "$line" ]; then
        printf '%s\n' "$line" | sed -E "s/.*hl\.env\([[:space:]]*['\"]${var_name}['\"][[:space:]]*,[[:space:]]*['\"]?([0-9]+)['\"]?.*/\1/"
    fi
}

# 2. Extract HYPRCURSOR_THEME / HYPRCURSOR_SIZE (with XCURSOR_* fallback)
THEME=$(extract_string_var "HYPRCURSOR_THEME")
if [ -z "$THEME" ]; then
    THEME=$(extract_string_var "XCURSOR_THEME")
fi

SIZE=$(extract_number_var "HYPRCURSOR_SIZE")
if [ -z "$SIZE" ]; then
    SIZE=$(extract_number_var "XCURSOR_SIZE")
fi

if [ -z "$THEME" ] || [ -z "$SIZE" ]; then
    echo "Error: Could not determine cursor theme or size from $ENVVARS_FILE" >&2
    exit 1
fi

echo "-> Detected Theme : $THEME"
echo "-> Detected Size  : $SIZE"

if [ ! -d "$HOME/.local/share/icons/$THEME" ] && [ ! -d "/usr/share/icons/$THEME" ]; then
    echo "Warning: Theme '$THEME' was not found in ~/.local/share/icons or /usr/share/icons." >&2
fi

# Helper to update a key inside an INI file without breaking symlinks
update_ini_key() {
    local file="$1"
    local key="$2"
    local value="$3"

    if [ ! -f "$file" ]; then
        mkdir -p "$(dirname "$file")"
        printf "[Settings]\n%s=%s\n" "$key" "$value" > "$file"
        return
    fi

    if grep -q "^[[:space:]]*${key}=" "$file"; then
        sed -i --follow-symlinks -E "s|^[[:space:]]*${key}=.*|${key}=${value}|" "$file"
    else
        if grep -q "^\[Settings\]" "$file"; then
            sed -i --follow-symlinks "/^\[Settings\]/a ${key}=${value}" "$file"
        else
            printf "\n[Settings]\n%s=%s\n" "$key" "$value" >> "$file"
        fi
    fi
}

# 3. Apply to gsettings
if command -v gsettings >/dev/null 2>&1; then
    echo "Syncing gsettings..."
    gsettings set org.gnome.desktop.interface cursor-theme "$THEME" 2>/dev/null || true
    gsettings set org.gnome.desktop.interface cursor-size "$SIZE" 2>/dev/null || true
fi

# 4. Apply to ~/.icons/default/index.theme
INDEX_THEME="$HOME/.icons/default/index.theme"
echo "Syncing $INDEX_THEME..."
if [ -f "$INDEX_THEME" ]; then
    if grep -q "^[[:space:]]*Inherits=" "$INDEX_THEME"; then
        sed -i --follow-symlinks -E "s|^[[:space:]]*Inherits=.*|Inherits=${THEME}|" "$INDEX_THEME"
    else
        printf "Inherits=%s\n" "$THEME" >> "$INDEX_THEME"
    fi
else
    mkdir -p "$(dirname "$INDEX_THEME")"
    cat <<EOF > "$INDEX_THEME"
[Icon Theme]
Name=Default
Inherits=${THEME}
EOF
fi

# 5. Apply to GTK 3.0 and GTK 4.0 settings.ini
for gtk_file in "$HOME/.config/gtk-3.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini"; do
    if [ -f "$gtk_file" ]; then
        echo "Syncing $gtk_file..."
        update_ini_key "$gtk_file" "gtk-cursor-theme-name" "$THEME"
        update_ini_key "$gtk_file" "gtk-cursor-theme-size" "$SIZE"
    fi
done

# 6. Keep ~/.config/uwsm/env in sync if present
UWSM_ENV="$HOME/.config/uwsm/env"
if [ -f "$UWSM_ENV" ]; then
    echo "Syncing $UWSM_ENV..."
    sed -i --follow-symlinks -E "s|^export HYPRCURSOR_THEME=.*|export HYPRCURSOR_THEME=\"${THEME}\"|" "$UWSM_ENV"
    sed -i --follow-symlinks -E "s|^export XCURSOR_THEME=.*|export XCURSOR_THEME=\"${THEME}\"|" "$UWSM_ENV"
    sed -i --follow-symlinks -E "s|^export HYPRCURSOR_SIZE=.*|export HYPRCURSOR_SIZE=${SIZE}|" "$UWSM_ENV"
    sed -i --follow-symlinks -E "s|^export XCURSOR_SIZE=.*|export XCURSOR_SIZE=${SIZE}|" "$UWSM_ENV"
fi

# 7. Apply to Flatpak user overrides
if command -v flatpak >/dev/null 2>&1; then
    echo "Syncing Flatpak user overrides..."
    flatpak override --user \
        --filesystem=xdg-data/icons:ro \
        --env=XCURSOR_THEME="$THEME" \
        --env=XCURSOR_SIZE="$SIZE"
fi

# 8. Apply live to Hyprland compositor
if command -v hyprctl >/dev/null 2>&1; then
    echo "Applying live with hyprctl setcursor..."
    hyprctl setcursor "$THEME" "$SIZE" 2>/dev/null || true
fi

if command -v xsetroot >/dev/null 2>&1; then
    xsetroot -cursor_name left_ptr 2>/dev/null || true
fi

echo "Done! Cursor synchronized to $THEME (size $SIZE)."
