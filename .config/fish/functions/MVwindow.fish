function MVwindow --description "Move, focus, and center matching Hyprland windows"
    if test (count $argv) -lt 1; or test -z "$argv[1]"
        echo "Usage: MVwindow <title> [workspace] [max_matches]"
        return 1
    end

    set -l query $argv[1]

    set -l ws_lua "'current'"
    if test (count $argv) -ge 2; and test -n "$argv[2]"
        if string match -qr '^[0-9]+$' -- $argv[2]
            set ws_lua $argv[2]
        else
            set ws_lua "'$argv[2]'"
        end
    end

    set -l limit 0
    if test (count $argv) -ge 3; and string match -qr '^[0-9]+$' -- $argv[3]
        set limit $argv[3]
    end

    set -l active_addr (hyprctl activewindow -j | python3 -c 'import sys, json; print(json.load(sys.stdin).get("address", ""))')

    set -l addrs (hyprctl clients -j | python3 -c '
import sys, json

query = sys.argv[1].lower()
active = sys.argv[2]
limit = int(sys.argv[3])

clients = json.load(sys.stdin)
matches = [
    c["address"] for c in clients
    if c.get("address") != active and query in c.get("title", "").lower()
]

if limit > 0:
    matches = matches[:limit]

print("\n".join(matches))
' "$query" "$active_addr" "$limit")

    if test -z "$addrs"
        echo "No matching windows found for: $query"
        return 1
    end

    for addr in $addrs
        hyprctl --batch "dispatch hl.dsp.window.move({ workspace = $ws_lua, window = 'address:$addr' }) ; dispatch hl.dsp.focus({ window = 'address:$addr' }) ; dispatch hl.dsp.window.center()" >/dev/null
    end
end