function hyprmon --description "Show compact, colorized Hyprland monitor summary"
    # TrueColor ANSI theme (R;G;B) - edit freely
    set -l c_header "1;38;2;255;121;198"   # Bold pink
    set -l c_border "38;2;115;82;128"      # Muted plum
    set -l c_focus  "1;38;2;255;105;150"   # Bold neon rose (focused port)
    set -l c_port   "38;2;189;147;249"     # Soft lavender (other ports)
    set -l c_name   "38;2;248;248;242"     # Crisp white (monitor model)
    set -l c_ok     "38;2;80;250;123"      # Soft mint (optimal Hz)
    set -l c_warn   "38;2;255;184;108"     # Warm amber (suboptimal Hz/res)
    set -l c_best   "38;2;160;150;180"     # Muted lilac (best mode)
    set -l c_dim    "38;2;138;134;156"     # Dim gray (pos, 1x scale, empty)
    set -l c_ws     "38;2;139;233;253"     # Soft cyan (workspace)
    set -l c_flags  "38;2;255;121;198"     # Pastel pink (active flags)
    set -l c_off    "38;2;255;85;85"       # Soft red (disabled / DPMS off)

    hyprctl -j monitors $argv | jq -r \
        --arg c_header "$c_header" \
        --arg c_border "$c_border" \
        --arg c_focus "$c_focus" \
        --arg c_port "$c_port" \
        --arg c_name "$c_name" \
        --arg c_ok "$c_ok" \
        --arg c_warn "$c_warn" \
        --arg c_best "$c_best" \
        --arg c_dim "$c_dim" \
        --arg c_ws "$c_ws" \
        --arg c_flags "$c_flags" \
        --arg c_off "$c_off" \
        '
        def ansi($c): "\u001b[\($c)m";
        def reset: "\u001b[0m";
        def pad($w): if ($w > length) then . + (" " * ($w - length)) else . end;
        def fmt_num: (. * 100 | round / 100);

        [
          [
            {t: "  PORT",  c: $c_header},
            {t: "MONITOR", c: $c_header},
            {t: "CURRENT", c: $c_header},
            {t: "BEST",    c: $c_header},
            {t: "POS",     c: $c_header},
            {t: "SCALE",   c: $c_header},
            {t: "WS",      c: $c_header},
            {t: "FLAGS",   c: $c_header}
          ],
          (.[] |
            (.availableModes // []
              | map(try (capture("(?<w>[0-9]+)x(?<h>[0-9]+)@(?<hz>[0-9.]+)Hz")
                | {w: (.w | tonumber), h: (.h | tonumber), hz: (.hz | tonumber)}) catch empty)
              | max_by([.w * .h, .hz])) as $best |

            (([.make, .model] | map(select(. != null and . != "")) | join(" ")) as $mm |
              if $mm != "" then $mm else .description end) as $mon |

            (($best != null) and (
              (.width != $best.w) or
              (.height != $best.h) or
              ((.refreshRate + 0.5) < $best.hz)
            )) as $subopt |

            (if .disabled then "OFF"
             else "\(.width)x\(.height)@\(.refreshRate | fmt_num)Hz" + (if $subopt then " !" else "" end)
             end) as $curr |

            (if $best then "\($best.w)x\($best.h)@\($best.hz | fmt_num)Hz" else "N/A" end) as $best_str |

            ((.activeWorkspace.id | tostring) +
              (if (.specialWorkspace.name // "") != "" then
                " (+" + (.specialWorkspace.name | sub("^special:"; "")) + ")"
              else "" end)) as $ws |

            ([
              (if .disabled then "DISABLED" else empty end),
              (if (.dpmsStatus == false or .dpmsStatus == 0) then "DPMS:OFF" else empty end),
              (if .vrr then "VRR" else empty end),
              (if (.colorManagementPreset // "" | test("hdr"; "i")) then "HDR" else empty end),
              (if (.currentFormat // "" | test("2101010")) then "10b" else empty end),
              (if (.transform // 0) != 0 then "T\(.transform)" else empty end)
            ] | if length > 0 then join(" ") else "-" end) as $flags |

            [
              {t: ((if .focused then "● " else "  " end) + .name), c: (if .disabled then $c_off elif .focused then $c_focus else $c_port end)},
              {t: $mon, c: (if .disabled then $c_dim else $c_name end)},
              {t: $curr, c: (if .disabled then $c_off elif $subopt then $c_warn else $c_ok end)},
              {t: $best_str, c: $c_best},
              {t: "\(.x)x\(.y)", c: $c_dim},
              {t: "\(.scale | fmt_num)x", c: (if .scale == 1 then $c_dim else $c_ws end)},
              {t: $ws, c: (if .disabled then $c_dim else $c_ws end)},
              {t: $flags, c: (if (.disabled or .dpmsStatus == false or .dpmsStatus == 0) then $c_off elif $flags == "-" then $c_dim else $c_flags end)}
            ]
          )
        ] as $rows |

        ($rows | transpose | map(map(.t | length) | max)) as $widths |

        (
          ($rows[0] | [range(0; length) as $i | .[$i] | ansi(.c) + (.t | pad($widths[$i])) + reset] | join("  ")),
          ([$widths[] | ansi($c_border) + ("─" * .) + reset] | join("  ")),
          ($rows[1:][] | [range(0; length) as $i | .[$i] | ansi(.c) + (.t | pad($widths[$i])) + reset] | join("  "))
        )
        '
end
