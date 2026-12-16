#!/usr/bin/env python3
"""Generate bounded, privacy-safe system health and file-org snapshots for AI analysis."""

from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from datetime import datetime, timedelta
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import subprocess
import sys
import time

HOME = Path.home()
STATE_DIR = Path(os.environ.get("XDG_STATE_HOME", HOME / ".local/state"))
CONFIG_DIR = Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config"))

METRICS_DB = STATE_DIR / "sysmetrics" / "metrics.db"
SNAPSHOT_DIR = STATE_DIR / "sys-snapshot"
KNOWN_OK_FILE = CONFIG_DIR / "sys-snapshot" / "known-ok.txt"

KEEP_SNAPSHOTS = 3
MAIN_HOME_FOLDERS = [
    "Desktop",
    "Documents",
    "Downloads",
    "Music",
    "Pictures",
    "Projects",
    "Videos",
]
ORG_SCAN_FOLDERS = [
    "Desktop",
    "Documents",
    "Downloads",
    "Music",
    "Pictures",
    "Videos",
]
SKIP_DIRS = {
    ".git",
    "node_modules",
    ".venv",
    "venv",
    "__pycache__",
    ".cache",
    ".mypy_cache",
    ".pytest_cache",
}
IGNORED_SENSOR_SUBSTRINGS = ("AUXTIN",)


def run_cmd(cmd: list[str], timeout: int = 20, c_locale: bool = True) -> tuple[int, str, str]:
    env = {**os.environ, "LC_ALL": "C"} if c_locale else None
    try:
        res = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=timeout,
            env=env,
            check=False,
        )
        return res.returncode, res.stdout.strip(), res.stderr.strip()
    except FileNotFoundError:
        return 127, "", f"command not found: {cmd[0]}"
    except subprocess.TimeoutExpired:
        return 124, "", f"timeout after {timeout}s: {' '.join(cmd)}"
    except OSError as exc:
        return 1, "", str(exc)


def fmt_bytes(num: float | int) -> str:
    val = float(num)
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if abs(val) < 1024.0:
            return f"{val:.1f} {unit}" if unit != "B" else f"{int(val)} B"
        val /= 1024.0
    return f"{val:.1f} PiB"


def fmt_ts(ts: int | float | None) -> str:
    if not ts:
        return "n/a"
    return datetime.fromtimestamp(ts).strftime("%Y-%m-%d %H:%M")


def parse_pacman_size(size_str: str) -> float:
    parts = size_str.strip().split()
    if len(parts) != 2:
        return 0.0
    try:
        val = float(parts[0].replace(",", "."))
    except ValueError:
        return 0.0
    mult = {
        "B": 1,
        "KiB": 1024,
        "MiB": 1024**2,
        "GiB": 1024**3,
        "TiB": 1024**4,
    }.get(parts[1], 1)
    return val * mult


def dir_size(path: Path, stay_on_dev: bool = True, max_entries: int = 250_000) -> int:
    if not path.exists():
        return 0
    try:
        root_dev = path.stat(follow_symlinks=False).st_dev
    except OSError:
        return 0

    total = 0
    seen = 0
    stack = [path]
    while stack:
        current = stack.pop()
        try:
            with os.scandir(current) as it:
                for entry in it:
                    seen += 1
                    if seen > max_entries:
                        return total
                    try:
                        st = entry.stat(follow_symlinks=False)
                    except OSError:
                        continue
                    if stay_on_dev and st.st_dev != root_dev:
                        continue
                    if entry.is_dir(follow_symlinks=False):
                        stack.append(Path(entry.path))
                    else:
                        total += st.st_size
        except OSError:
            continue
    return total


def ensure_known_ok() -> tuple[Path, list[str]]:
    KNOWN_OK_FILE.parent.mkdir(parents=True, exist_ok=True)
    if not KNOWN_OK_FILE.exists():
        KNOWN_OK_FILE.write_text(
            "# Add one verified-normal item per line so future reports skip false alarms.\n"
            "# Examples:\n"
            "#   config: custom-folder-name\n"
            "#   service: sysmetrics.timer\n"
            "#   process: waywallen\n",
            encoding="utf-8",
        )
    lines = [
        line.strip()
        for line in KNOWN_OK_FILE.read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.strip().startswith("#")
    ]
    return KNOWN_OK_FILE, lines


def find_previous_snapshot(prefix: str, current_path: Path) -> Path | None:
    existing = sorted(
        (p for p in SNAPSHOT_DIR.glob(f"{prefix}-*.md") if p != current_path),
        key=lambda p: p.stat().st_mtime,
        reverse=True,
    )
    return existing[0] if existing else None


def prune_snapshots(prefix: str, keep: int = KEEP_SNAPSHOTS) -> None:
    files = sorted(
        SNAPSHOT_DIR.glob(f"{prefix}-*.md"),
        key=lambda p: p.stat().st_mtime,
        reverse=True,
    )
    for old in files[keep:]:
        try:
            old.unlink()
        except OSError:
            pass


# ---------------------------------------------------------------------------
# System Health Snapshot Sections
# ---------------------------------------------------------------------------


def section_overview(days: int, prev_snap: Path | None) -> str:
    lines = ["## 1. System Overview & Maintenance State"]
    _, host, _ = run_cmd(["uname", "-n"])
    _, running_kernel, _ = run_cmd(["uname", "-r"])
    _, uptime_str, _ = run_cmd(["uptime", "-p"])

    os_name = "Unknown Linux"
    os_release = Path("/etc/os-release")
    if os_release.exists():
        for line in os_release.read_text(encoding="utf-8", errors="ignore").splitlines():
            if line.startswith("PRETTY_NAME="):
                os_name = line.split("=", 1)[1].strip().strip('"')
                break

    # Check if running kernel modules exist (pending reboot indicator)
    running_modules = Path("/usr/lib/modules") / running_kernel
    installed_kernels = sorted(
        p.name for p in Path("/usr/lib/modules").iterdir() if p.is_dir()
    ) if Path("/usr/lib/modules").exists() else []
    reboot_note = "OK (running kernel matches installed modules)"
    if not running_modules.exists():
        reboot_note = f"REBOOT PENDING (running `{running_kernel}`, installed: {', '.join(installed_kernels)})"

    # Last full system update from pacman.log
    last_upgrade = "unknown"
    pacman_log = Path("/var/log/pacman.log")
    if pacman_log.exists():
        try:
            for line in reversed(pacman_log.read_text(encoding="utf-8", errors="ignore").splitlines()):
                if "starting full system upgrade" in line:
                    last_upgrade = line.split("]", 1)[0].lstrip("[")
                    break
        except OSError:
            pass

    pending_updates = "checkupdates not installed"
    if shutil.which("checkupdates"):
        rc, out, _ = run_cmd(["checkupdates"], timeout=25)
        if rc == 0:
            upd_lines = [ln for ln in out.splitlines() if ln.strip()]
            pending_updates = f"{len(upd_lines)} official updates available"
        elif rc == 2:
            pending_updates = "0 (up to date)"
        else:
            pending_updates = f"check failed (rc={rc})"

    lines.extend([
        f"- **Generated:** {datetime.now().strftime('%Y-%m-%d %H:%M:%S')} (lookback window: {days} days)",
        f"- **Host / OS:** `{host}` — {os_name}",
        f"- **Kernel:** `{running_kernel}` — {reboot_note}",
        f"- **Uptime:** {uptime_str or 'unknown'}",
        f"- **Last full pacman upgrade:** {last_upgrade}",
        f"- **Pending official updates:** {pending_updates}",
        f"- **Previous snapshot for diffing:** `{prev_snap}`" if prev_snap else "- **Previous snapshot for diffing:** none (first run)",
    ])

    known_path, known_items = ensure_known_ok()
    lines.append(f"- **User whitelist (`{known_path}`):** {len(known_items)} entries")
    if known_items:
        lines.append("")
        lines.append("### Verified-Normal Whitelist (`known-ok.txt`)")
        for item in known_items[:50]:
            lines.append(f"- {item}")

    return "\n".join(lines)


def section_metrics_history(days: int) -> str:
    lines = [f"## 2. Thermal, Load & Hardware Telemetry ({days}-Day SQLite History + Live GPU)"]
    cutoff = int(time.time()) - (days * 86400)

    if not METRICS_DB.exists():
        lines.append(f"- Metrics database not found at `{METRICS_DB}`.")
    else:
        try:
            with sqlite3.connect(METRICS_DB, timeout=5) as conn:
                conn.row_factory = sqlite3.Row
                rows = conn.execute(
                    "SELECT * FROM samples WHERE ts >= ? ORDER BY ts ASC",
                    (cutoff,),
                ).fetchall()
        except sqlite3.Error as exc:
            rows = []
            lines.append(f"- SQLite query error: `{exc}`")

        if not rows:
            lines.append("- No samples collected in the selected window yet.")
        else:
            lines.append(
                f"- **Samples:** {len(rows)} spanning `{fmt_ts(rows[0]['ts'])}` to `{fmt_ts(rows[-1]['ts'])}`"
            )
            lines.append("")
            lines.append("| Metric | Min | Avg | Max | Peak Timestamp | Context at Peak |")
            lines.append("| :--- | ---: | ---: | ---: | :--- | :--- |")

            metric_specs = [
                ("cpu_temp_c", "CPU Temp (°C)", "cpu"),
                ("gpu_temp_c", "GPU Temp (°C)", "gpu"),
                ("storage_max_temp_c", "Storage Max (°C)", "cpu"),
                ("cpu_util_pct", "CPU Util (%)", "cpu"),
                ("gpu_util_pct", "GPU Util (%)", "gpu"),
                ("gpu_vram_mb", "GPU VRAM (MB)", "gpu"),
                ("gpu_power_w", "GPU Power (W)", "gpu"),
                ("ram_pct", "RAM Usage (%)", "ram"),
                ("swap_used_mb", "Swap Used (MB)", "ram"),
                ("psi_cpu_60", "PSI CPU avg60", "cpu"),
                ("psi_mem_60", "PSI Mem avg60", "ram"),
                ("psi_io_60", "PSI I/O avg60", "cpu"),
            ]

            for col, label, ctx_kind in metric_specs:
                valid = [r for r in rows if r[col] is not None]
                if not valid:
                    continue
                vals = [float(r[col]) for r in valid]
                peak_row = max(valid, key=lambda r: float(r[col]))
                if ctx_kind == "gpu":
                    ctx = f"GPU {peak_row['gpu_util_pct'] or 0:.0f}%, CPU {peak_row['top_cpu_proc'] or 'n/a'}"
                elif ctx_kind == "ram":
                    ctx = f"{peak_row['top_ram_proc'] or 'n/a'}"
                else:
                    ctx = f"{peak_row['top_cpu_proc'] or 'n/a'} (CPU {peak_row['cpu_util_pct'] or 0:.0f}%)"
                lines.append(
                    f"| {label} | {min(vals):.1f} | {sum(vals)/len(vals):.1f} | {max(vals):.1f} | "
                    f"{fmt_ts(peak_row['ts'])} | {ctx} |"
                )

            # Aggregate individual hwmon sensors (excluding AUXTIN and dead 0-RPM fan headers)
            sensor_vals: dict[str, list[tuple[float, int]]] = defaultdict(list)
            for row in rows:
                raw_json = row["sensors_json"]
                if not raw_json:
                    continue
                try:
                    data = json.loads(raw_json)
                except json.JSONDecodeError:
                    continue
                for key, val in data.items():
                    if any(bad in key for bad in IGNORED_SENSOR_SUBSTRINGS):
                        continue
                    if isinstance(val, (int, float)):
                        sensor_vals[key].append((float(val), int(row["ts"])))

            sensor_rows = []
            for key in sorted(sensor_vals):
                entries = sensor_vals[key]
                nums = [v for v, _ in entries]
                if key.endswith("_rpm") and max(nums) == 0:
                    continue
                peak_val, peak_ts = max(entries, key=lambda pair: pair[0])
                sensor_rows.append(
                    f"| `{key}` | {min(nums):.1f} | {sum(nums)/len(nums):.1f} | {peak_val:.1f} | {fmt_ts(peak_ts)} |"
                )

            if sensor_rows:
                lines.extend([
                    "",
                    "### Per-Sensor 14-Day Breakdown (AUXTIN & unused 0-RPM headers filtered)",
                    "| Sensor | Min | Avg | Max | Peak Timestamp |",
                    "| :--- | ---: | ---: | ---: | :--- |",
                    *sensor_rows[:25],
                ])

    # Live GPU status
    if shutil.which("nvidia-smi"):
        rc, out, _ = run_cmd([
            "nvidia-smi",
            "--query-gpu=name,driver_version,temperature.gpu,utilization.gpu,memory.used,memory.total,power.draw,fan.speed,clocks_event_reasons.active",
            "--format=csv,noheader",
        ])
        if rc != 0 or not out:
            rc, out, _ = run_cmd([
                "nvidia-smi",
                "--query-gpu=name,driver_version,temperature.gpu,utilization.gpu,memory.used,memory.total,power.draw,fan.speed",
                "--format=csv,noheader",
            ])
        if rc == 0 and out:
            lines.extend(["", "### Live NVIDIA GPU State", f"- `{out}`"])

    return "\n".join(lines)


def section_hardware_deep(include_hardware: bool) -> str:
    lines = ["## 3. Deep Hardware Health (SMART & Firmware)"]
    if not include_hardware:
        lines.append("- Skipped (re-run with `--hardware` for sudo SMART drive diagnostics and firmware check).")
        return "\n".join(lines)

    # Discover physical disks via lsblk (skip virtual/optical devices)
    virtual_prefixes = ("/dev/zram", "/dev/loop", "/dev/ram", "/dev/sr", "/dev/dm-")
    rc, lsblk_out, _ = run_cmd(["lsblk", "-dnpo", "NAME,TYPE,MODEL,SIZE"])
    disks: list[tuple[str, str]] = []
    if rc == 0:
        for ln in lsblk_out.splitlines():
            parts = ln.split(None, 2)
            if (
                len(parts) >= 2
                and parts[1] == "disk"
                and not parts[0].startswith(virtual_prefixes)
            ):
                disks.append((parts[0], parts[2] if len(parts) > 2 else ""))

    if not shutil.which("smartctl"):
        lines.append("- `smartctl` (smartmontools) not installed.")
    elif not disks:
        lines.append("- No physical disks detected via `lsblk`.")
    else:
        lines.append("### Drive SMART Health")
        for dev, desc in disks:
            rc_s, out_s, err_s = run_cmd(["sudo", "smartctl", "-H", "-A", "-j", dev], timeout=20)
            if out_s:
                try:
                    data = json.loads(out_s)
                except json.JSONDecodeError:
                    data = {}
            else:
                data = {}

            if data:
                passed = data.get("smart_status", {}).get("passed")
                status_txt = "PASSED" if passed is True else ("FAILED" if passed is False else "UNKNOWN")
                temp = data.get("temperature", {}).get("current")
                poh = data.get("power_on_time", {}).get("hours")
                nvme = data.get("nvme_smart_health_information_log", {})
                extras = []
                if nvme:
                    extras.append(f"wear={nvme.get('percentage_used', 'n/a')}%")
                    extras.append(f"media_errors={nvme.get('media_errors', 'n/a')}")
                    extras.append(f"unsafe_shutdowns={nvme.get('unsafe_shutdowns', 'n/a')}")
                    extras.append(f"avail_spare={nvme.get('available_spare', 'n/a')}%")
                ata_table = data.get("ata_smart_attributes", {}).get("table", [])
                if ata_table:
                    interesting = {
                        "Reallocated_Sector_Ct",
                        "Current_Pending_Sector",
                        "Offline_Uncorrectable",
                        "Percent_Lifetime_Remain",
                        "Wear_Leveling_Count",
                        "Reported_Uncorrect",
                        "UDMA_CRC_Error_Count",
                    }
                    for attr in ata_table:
                        if attr.get("name") in interesting:
                            raw_val = attr.get("raw", {}).get("string", attr.get("value"))
                            if attr["name"] in {"Percent_Lifetime_Remain", "Wear_Leveling_Count"}:
                                extras.append(f"{attr['name']}=val:{attr.get('value')}/raw:{raw_val}")
                            else:
                                extras.append(f"{attr['name']}={raw_val}")
                extra_str = f" | {', '.join(extras)}" if extras else ""
                lines.append(
                    f"- **`{dev}`** ({desc}): **{status_txt}** | temp={temp}°C | power_on={poh}h{extra_str}"
                )
            else:
                lines.append(f"- **`{dev}`** ({desc}): smartctl failed (rc={rc_s}: {err_s[:120]})")

    if shutil.which("fwupdmgr"):
        rc_fw, out_fw, err_fw = run_cmd(["fwupdmgr", "get-updates", "--no-unreported-check"], timeout=20)
        lines.append("")
        lines.append("### Firmware Updates (`fwupdmgr`)")
        if rc_fw == 0 and out_fw:
            trimmed = out_fw.splitlines()[:25]
            lines.append("```text")
            lines.extend(trimmed)
            lines.append("```")
        elif rc_fw == 2 or "no updates" in (out_fw + err_fw).lower() or "no upgradable" in (out_fw + err_fw).lower():
            lines.append("- No pending firmware updates reported.")
        else:
            lines.append(f"- `fwupdmgr` status (rc={rc_fw}): {(out_fw or err_fw)[:200]}")

    return "\n".join(lines)


def normalize_log_msg(msg: str) -> str:
    msg = re.sub(r"\b0x[0-9a-fA-F]+\b", "0xHEX", msg)
    msg = re.sub(r"\[\d+\]", "[PID]", msg)
    msg = re.sub(r"\b\d{4,}\b", "NUM", msg)
    return msg[:140]


def section_stability_and_logs(days: int) -> str:
    lines = [f"## 4. Stability, Crashes, Logs & Desktop Health (Last {days} Days)"]

    # Failed systemd units
    _, sys_failed, _ = run_cmd(["systemctl", "--failed", "--no-legend", "--no-pager"])
    _, usr_failed, _ = run_cmd(["systemctl", "--user", "--failed", "--no-legend", "--no-pager"])
    lines.append("### Failed `systemd` Units")
    lines.append(f"- **System failed:** {len(sys_failed.splitlines()) if sys_failed else 0}")
    if sys_failed:
        lines.extend(f"  - `{ln}`" for ln in sys_failed.splitlines()[:15])
    lines.append(f"- **User failed:** {len(usr_failed.splitlines()) if usr_failed else 0}")
    if usr_failed:
        lines.extend(f"  - `{ln}`" for ln in usr_failed.splitlines()[:15])

    # Coredumps
    lines.append("")
    lines.append(f"### Coredumps (Last {days} Days)")
    if shutil.which("coredumpctl"):
        rc_cd, out_cd, err_cd = run_cmd(
            ["coredumpctl", "list", "--since", f"{days} days ago", "--no-pager"],
            timeout=15,
        )
        if rc_cd == 0 and out_cd:
            cd_lines = out_cd.splitlines()
            lines.append("```text")
            lines.extend(cd_lines[:21])
            if len(cd_lines) > 21:
                lines.append(f"... [showing 20 of {len(cd_lines) - 1} coredumps]")
            lines.append("```")
        else:
            lines.append(f"- None ({err_cd or 'no coredumps found'}).")
    else:
        lines.append("- `coredumpctl` not installed.")

    # Deduplicated journalctl errors
    lines.append("")
    lines.append(f"### Deduplicated Journal Errors (`err..emerg`, Last {days} Days)")
    rc_j, out_j, err_j = run_cmd(
        [
            "journalctl",
            "-p",
            "err..emerg",
            "--since",
            f"{days} days ago",
            "--no-pager",
            "-o",
            "json",
            "-n",
            "4000",
        ],
        timeout=25,
    )
    if rc_j == 0 and out_j:
        counts: Counter[tuple[str, str]] = Counter()
        for ln in out_j.splitlines():
            try:
                obj = json.loads(ln)
            except json.JSONDecodeError:
                continue
            unit = (
                obj.get("_SYSTEMD_UNIT")
                or obj.get("_SYSTEMD_USER_UNIT")
                or obj.get("SYSLOG_IDENTIFIER")
                or "kernel"
            )
            msg = obj.get("MESSAGE", "")
            if isinstance(msg, list):
                msg = bytes(msg).decode("utf-8", errors="ignore")
            norm_msg = normalize_log_msg(str(msg)).strip()
            if not norm_msg:
                continue
            counts[(str(unit), norm_msg)] += 1

        total_unique = len(counts)
        lines.append(f"- Total unique error signatures sampled: **{total_unique}** (showing top 25)")
        lines.append("")
        lines.append("| Count | Unit / Source | Sample Error |")
        lines.append("| ---: | :--- | :--- |")
        for (unit, msg), cnt in counts.most_common(25):
            safe_msg = msg.replace("|", "\\|").replace("\n", " ")
            lines.append(f"| {cnt} | `{unit}` | {safe_msg} |")
    else:
        lines.append(f"- Unable to read system journal (`{err_j[:120]}`).")

    # Targeted kernel hardware / OOM / NVIDIA / FS fault scan
    lines.append("")
    lines.append(f"### Targeted Kernel Fault Scan (OOM, Thermal, NVIDIA Xid, Hardware/FS, Last {days} Days)")
    pattern = (
        r"oom-kill|Out of memory|Killed process|"
        r"thermal.*(throttl|critical|overheat|trip)|cpu.*throttl|"
        r"Xid|NVRM: (Xid|GPU|Assert|Failed|Error|RmInitAdapter)|"
        r"Hardware Error|mce:|Machine check|I/O error|link is down|resetting link|"
        r"remounting filesystem read-only|ntfs3.*dirty|EXT4-fs error|BTRFS error"
    )
    rc_k, out_k, _ = run_cmd(
        [
            "journalctl",
            "-k",
            "--since",
            f"{days} days ago",
            "--no-pager",
            "-g",
            pattern,
            "-n",
            "40",
        ],
        timeout=20,
    )
    if rc_k == 0 and out_k:
        klines = out_k.splitlines()
        lines.append(f"- Found {len(klines)} matching lines (capped at 40, showing last 20):")
        lines.append("```text")
        lines.extend(klines[-20:])
        lines.append("```")
    else:
        lines.append("- No OOM, thermal throttling, NVIDIA Xid, MCE, or filesystem I/O faults matched.")

    # Desktop & Wayland glue (portals, audio, user timers)
    lines.append("")
    lines.append("### Desktop Session Glue (Wayland Portals, Audio & User Timers)")
    _, portals, _ = run_cmd([
        "systemctl", "--user", "list-units", "xdg-desktop-portal*", "--no-legend", "--no-pager"
    ])
    if portals:
        lines.extend(f"- Portal: `{ln.strip()}`" for ln in portals.splitlines()[:6])
    _, audio_errs, _ = run_cmd([
        "journalctl", "--user", "-u", "pipewire*", "-u", "wireplumber*",
        "-p", "err..emerg", "--since", f"{days} days ago", "--no-pager", "-n", "10"
    ])
    audio_lines = [
        ln for ln in audio_errs.splitlines()
        if ln.strip() and not ln.startswith("-- ")
    ]
    lines.append(f"- PipeWire/WirePlumber errors ({days}d): {len(audio_lines)}")
    if audio_lines:
        lines.append("```text")
        lines.extend(audio_lines[-6:])
        lines.append("```")

    # Boot time
    lines.append("")
    lines.append("### Boot Performance")
    _, boot_sum, _ = run_cmd(["systemd-analyze"])
    _, boot_blame, _ = run_cmd(["systemd-analyze", "blame", "--no-pager"])
    if boot_sum:
        lines.append(f"- `{boot_sum.splitlines()[0]}`")
    if boot_blame:
        lines.append("```text")
        lines.extend(boot_blame.splitlines()[:10])
        lines.append("```")

    return "\n".join(lines)


def collect_fish_command_counts() -> Counter[str]:
    """Read ONLY base executable names from fish history (never arguments or flags)."""
    counts: Counter[str] = Counter()
    hist_path = HOME / ".local/share/fish/fish_history"
    if not hist_path.exists():
        return counts
    try:
        for line in hist_path.read_text(encoding="utf-8", errors="ignore").splitlines():
            if line.startswith("- cmd: "):
                cmd_part = line[7:].strip()
                if not cmd_part:
                    continue
                first = cmd_part.split()[0]
                if first in {"sudo", "env", "nohup", "time"} and len(cmd_part.split()) > 1:
                    first = cmd_part.split()[1]
                base = os.path.basename(first)
                if re.fullmatch(r"[A-Za-z0-9._+-]{2,40}", base):
                    counts[base.lower()] += 1
    except OSError:
        pass
    return counts


def parse_pacman_qei() -> list[dict[str, str]]:
    rc, out, _ = run_cmd(["pacman", "-Qei"], timeout=25)
    if rc != 0 or not out:
        return []
    pkgs: list[dict[str, str]] = []
    current: dict[str, str] = {}
    for line in out.splitlines():
        if not line.strip():
            if current.get("Name"):
                pkgs.append(current)
            current = {}
            continue
        if ":" in line and not line.startswith(" "):
            k, v = line.split(":", 1)
            current[k.strip()] = v.strip()
    if current.get("Name"):
        pkgs.append(current)
    return pkgs


def section_packages_and_hygiene() -> str:
    lines = ["## 5. Packages, Unused App Hints & Arch Maintenance Hygiene"]

    _, all_pkgs_out, _ = run_cmd(["pacman", "-Qq"])
    _, foreign_out, _ = run_cmd(["pacman", "-Qmq"])
    _, orphans_out, _ = run_cmd(["pacman", "-Qttdq"])

    total_pkgs = len(all_pkgs_out.splitlines()) if all_pkgs_out else 0
    foreign_set = set(foreign_out.splitlines()) if foreign_out else set()
    orphans = orphans_out.splitlines() if orphans_out else []

    explicit_pkgs = parse_pacman_qei()
    native_explicit = [p for p in explicit_pkgs if p["Name"] not in foreign_set]
    aur_explicit = [p for p in explicit_pkgs if p["Name"] in foreign_set]

    flatpak_apps: list[str] = []
    if shutil.which("flatpak"):
        _, fp_out, _ = run_cmd(["flatpak", "list", "--app", "--columns=application,name,size"])
        if fp_out:
            flatpak_apps = fp_out.splitlines()

    lines.extend([
        f"- **Total installed packages:** {total_pkgs}",
        f"- **Explicit native packages:** {len(native_explicit)}",
        f"- **Explicit AUR/foreign packages:** {len(aur_explicit)}",
        f"- **Orphan packages (`pacman -Qttdq`):** {len(orphans)}",
        f"- **Flatpak apps:** {len(flatpak_apps)}",
    ])

    if orphans:
        lines.append(f"- **Orphans list:** `{', '.join(orphans[:50])}`" + (f" (+{len(orphans)-50} more)" if len(orphans) > 50 else ""))

    # Sort explicit packages by installed size descending so biggest apps stand out
    def fmt_pkg_list(pkgs: list[dict[str, str]], limit: int) -> list[str]:
        sorted_p = sorted(pkgs, key=lambda p: parse_pacman_size(p.get("Installed Size", "0 B")), reverse=True)
        entries = []
        for p in sorted_p[:limit]:
            size = p.get("Installed Size", "?")
            date_raw = p.get("Install Date", "")
            date_short = " ".join(date_raw.split()[:4]) if date_raw else "?"
            entries.append(f"`{p['Name']}` ({size}, {date_short})")
        if len(sorted_p) > limit:
            entries.append(f"[showing top {limit} by size of {len(sorted_p)}]")
        return entries

    lines.extend([
        "",
        "### Explicit Native Packages (Sorted by Size)",
        ", ".join(fmt_pkg_list(native_explicit, 160)),
        "",
        "### Explicit AUR / Foreign Packages (Sorted by Size)",
        ", ".join(fmt_pkg_list(aur_explicit, 80)) if aur_explicit else "- None",
    ])

    if flatpak_apps:
        lines.extend(["", "### Flatpak Apps", "```text", *flatpak_apps[:30], "```"])

    # Unused explicit app heuristics (older than 45d install, no recent config mtime, not in fish history)
    fish_cmds = collect_fish_command_counts()
    cfg_mtimes: dict[str, float] = {}
    for base in (HOME / ".config", HOME / ".local/share"):
        if base.exists():
            try:
                for entry in os.scandir(base):
                    try:
                        cfg_mtimes[entry.name.lower()] = max(
                            cfg_mtimes.get(entry.name.lower(), 0.0),
                            entry.stat(follow_symlinks=False).st_mtime,
                        )
                    except OSError:
                        pass
            except OSError:
                pass

    stale_cutoff = time.time() - (60 * 86400)
    stale_candidates: list[tuple[float, str, str]] = []
    for p in explicit_pkgs:
        name = p["Name"]
        size_b = parse_pacman_size(p.get("Installed Size", "0 B"))
        if size_b < 5 * 1024 * 1024:
            continue
        low = name.lower()
        # Skip core/driver/meta packages heuristically
        if any(tok in low for tok in ("linux", "nvidia", "mesa", "vulkan", "lib", "font", "theme", "icon", "cursor", "cachyos", "hypr", "qt", "gtk", "plasma", "kde", "xorg", "wayland", "pipewire", "gst-", "python-")):
            continue
        if fish_cmds.get(low, 0) > 0:
            continue
        matched_mtime = max(
            (mt for folder, mt in cfg_mtimes.items() if low in folder or folder in low),
            default=0.0,
        )
        if matched_mtime < stale_cutoff:
            hint = "no matching config/history" if matched_mtime == 0 else f"config untouched since {fmt_ts(matched_mtime)}"
            stale_candidates.append((size_b, name, f"{p.get('Installed Size', '?')} — {hint}"))

    stale_candidates.sort(reverse=True)
    lines.extend([
        "",
        "### Potentially Unused Larger Explicit Apps (Heuristic Hints Only)",
    ])
    if stale_candidates:
        for _, name, detail in stale_candidates[:25]:
            lines.append(f"- `{name}` ({detail})")
        if len(stale_candidates) > 25:
            lines.append(f"- [showing top 25 by size of {len(stale_candidates)} candidates]")
    else:
        lines.append("- No obvious stale large apps flagged.")

    # Arch hygiene: pacnew/pacsave, dkms, missing files, timers, broken symlinks
    lines.extend(["", "### Maintenance Hygiene"])

    pac_files: list[str] = []
    if shutil.which("pacdiff"):
        _, pd_out, _ = run_cmd(["pacdiff", "-o"], timeout=15)
        if pd_out:
            pac_files = pd_out.splitlines()
    else:
        for root, _, files in os.walk("/etc"):
            for fn in files:
                if fn.endswith((".pacnew", ".pacsave")):
                    pac_files.append(os.path.join(root, fn))
    lines.append(f"- **Unmerged `.pacnew`/`.pacsave` files:** {len(pac_files)}")
    for pf in pac_files[:15]:
        lines.append(f"  - `{pf}`")

    if shutil.which("dkms"):
        _, dkms_out, _ = run_cmd(["dkms", "status"])
        lines.append(f"- **DKMS status:** `{dkms_out.replace(chr(10), ' ; ') if dkms_out else 'no modules'}`")

    _, qk_out, qk_err = run_cmd(["pacman", "-Qkq"], timeout=30)
    missing_pkgs = [ln for ln in (qk_out + "\n" + qk_err).splitlines() if "0 missing files" not in ln and ln.strip()]
    lines.append(f"- **Package missing-file warnings (`pacman -Qkq`):** {len(missing_pkgs)}")
    for mp in missing_pkgs[:15]:
        lines.append(f"  - `{mp}`")

    # Key maintenance timers
    _, sys_timers, _ = run_cmd(["systemctl", "list-timers", "--all", "--no-legend", "--no-pager"])
    _, usr_timers, _ = run_cmd(["systemctl", "--user", "list-timers", "--all", "--no-legend", "--no-pager"])
    lines.append("- **Active System Timers (selected):**")
    if sys_timers:
        for ln in sys_timers.splitlines():
            if any(k in ln for k in ("fstrim", "paccache", "reflector", "pkgfile", "btrfs", "archlinux", "shadow", "man-db", "fwupd")):
                lines.append(f"  - `{ln.strip()}`")
    lines.append("- **User Timers:**")
    if usr_timers:
        for ln in usr_timers.splitlines()[:15]:
            lines.append(f"  - `{ln.strip()}`")
    else:
        lines.append("  - None active.")

    # Broken symlinks in user config/local dirs (skip normal runtime lockfiles & Steam runtime)
    lock_symlinks = {"lock", "SingletonLock", "SingletonCookie", "SingletonSocket"}
    broken_links: list[str] = []
    for base in (HOME / ".config", HOME / ".local/bin", HOME / ".local/share"):
        if not base.exists():
            continue
        for root, dirs, files in os.walk(base):
            dirs[:] = [
                d for d in dirs
                if d not in SKIP_DIRS and not d.startswith("steamrt") and d != "pv-runtime"
            ]
            for name in files + dirs:
                if name in lock_symlinks:
                    continue
                full = Path(root) / name
                if full.is_symlink() and not full.exists():
                    broken_links.append(str(full.relative_to(HOME)))
                    if len(broken_links) >= 40:
                        break
            if len(broken_links) >= 40:
                break
    lines.append(f"- **Broken symlinks (`~/.config`, `~/.local/bin`, `~/.local/share`):** {len(broken_links)}")
    for bl in broken_links[:25]:
        lines.append(f"  - `~/{bl}`")
    if len(broken_links) > 25:
        lines.append(f"  - [showing 25 of {len(broken_links)}+]")

    return "\n".join(lines)


def section_storage_and_configs() -> str:
    lines = ["## 6. Storage, Folder Weights, Caches & Leftover App Configs"]

    # Mounts & disk space
    _, df_h, _ = run_cmd(["df", "-h", "-x", "tmpfs", "-x", "devtmpfs", "-x", "efivarfs", "-x", "overlay"])
    _, df_i, _ = run_cmd(["df", "-i", "-x", "tmpfs", "-x", "devtmpfs", "-x", "efivarfs", "-x", "overlay"])
    lines.extend(["### Mounted Filesystems (`df -h`)", "```text", df_h, "```"])

    # Check if any real mounts are unexpectedly read-only
    ro_mounts: list[str] = []
    if Path("/proc/mounts").exists():
        for ln in Path("/proc/mounts").read_text(encoding="utf-8", errors="ignore").splitlines():
            parts = ln.split()
            if len(parts) >= 4 and parts[0].startswith("/dev/"):
                opts = parts[3].split(",")
                if "ro" in opts:
                    ro_mounts.append(f"{parts[0]} on {parts[1]} ({parts[2]})")
    if ro_mounts:
        lines.append(f"- **WARNING — Read-only block mounts detected:** {', '.join(ro_mounts)}")
    else:
        lines.append("- All `/dev/*` mounts are read-write (no accidental read-only fallback).")

    # Check high inode usage (>=80%), skipping read-only AppImage FUSE mounts
    high_inodes = []
    for ln in df_i.splitlines()[1:]:
        if "/tmp/.mount_" in ln or ".AppImage" in ln:
            continue
        parts = ln.split()
        if len(parts) >= 5 and parts[4].endswith("%"):
            try:
                if int(parts[4].rstrip("%")) >= 80:
                    high_inodes.append(ln)
            except ValueError:
                pass
    if high_inodes:
        lines.append("- **High inode usage (>=80%):** " + " | ".join(high_inodes))

    # Main $HOME folder weights
    lines.extend([
        "",
        "### Main `$HOME` Folder Weights",
        "| Folder | Size |",
        "| :--- | ---: |",
    ])
    folder_weights = []
    for name in MAIN_HOME_FOLDERS:
        p = HOME / name
        if p.exists():
            folder_weights.append((dir_size(p), name))
    folder_weights.sort(reverse=True)
    for sz, name in folder_weights:
        lines.append(f"| `~/{name}` | {fmt_bytes(sz)} |")

    # Hidden caches & system bloat
    lines.extend(["", "### Hidden Caches & Bloat"])
    cache_targets = [
        ("Trash", HOME / ".local/share/Trash"),
        ("User ~/.cache total", HOME / ".cache"),
        ("AUR yay cache", HOME / ".cache/yay"),
        ("AUR paru cache", HOME / ".cache/paru"),
        ("pip cache", HOME / ".cache/pip"),
        ("npm cache", HOME / ".npm"),
        ("cargo cache", HOME / ".cargo"),
        ("Steam shadercache", HOME / ".local/share/Steam/steamapps/shadercache"),
        ("Steam compatdata", HOME / ".local/share/Steam/steamapps/compatdata"),
    ]
    for label, path in cache_targets:
        if path.exists():
            lines.append(f"- **{label} (`{path}`):** {fmt_bytes(dir_size(path))}")

    _, pac_cache_du, _ = run_cmd(["du", "-sh", "/var/cache/pacman/pkg"])
    if pac_cache_du:
        lines.append(f"- **Pacman package cache:** `{pac_cache_du}`")
    _, j_du, _ = run_cmd(["journalctl", "--disk-usage"])
    if j_du:
        lines.append(f"- **Journald disk usage:** {j_du}")
    if shutil.which("docker"):
        rc_dk, dk_out, _ = run_cmd(["docker", "system", "df"], timeout=10)
        if rc_dk == 0 and dk_out:
            lines.extend(["- **Docker usage:**", "```text", dk_out, "```"])

    # Top 15 inside ~/.cache
    cache_dir = HOME / ".cache"
    if cache_dir.exists():
        sub_caches = []
        try:
            for entry in os.scandir(cache_dir):
                p = Path(entry.path)
                sz = dir_size(p) if entry.is_dir(follow_symlinks=False) else entry.stat(follow_symlinks=False).st_size
                sub_caches.append((sz, entry.name))
        except OSError:
            pass
        sub_caches.sort(reverse=True)
        lines.append("- **Top `~/.cache` entries:** " + ", ".join(f"`{n}` ({fmt_bytes(s)})" for s, n in sub_caches[:15]))

    # Top 15 largest single files in $HOME
    big_files: list[tuple[int, str]] = []
    home_dev = HOME.stat().st_dev
    for root, dirs, files in os.walk(HOME):
        dirs[:] = [
            d for d in dirs
            if d not in SKIP_DIRS
            and not (root == str(HOME / ".local/share/Steam") and d == "steamapps")
        ]
        for fn in files:
            fp = Path(root) / fn
            try:
                st = fp.stat(follow_symlinks=False)
                if st.st_dev != home_dev:
                    continue
                if st.st_size >= 50 * 1024 * 1024:
                    big_files.append((st.st_size, str(fp.relative_to(HOME))))
            except OSError:
                continue
    big_files.sort(reverse=True)
    lines.extend(["", "### Largest Single Files in `$HOME` (>=50 MiB, excluding Steam game files)"])
    if big_files:
        for sz, rel in big_files[:15]:
            lines.append(f"- {fmt_bytes(sz)} — `~/{rel}`")
        if len(big_files) > 15:
            lines.append(f"- [showing top 15 of {len(big_files)} files >=50 MiB]")
    else:
        lines.append("- None found.")

    # Metadata-only audit of ~/.config, ~/.local/share, ~/.var/app
    for title, base in (
        ("`~/.config` Directory Audit (Metadata Only)", HOME / ".config"),
        ("`~/.local/share` Directory Audit (Metadata Only)", HOME / ".local/share"),
        ("`~/.var/app` Flatpak Data Audit (Metadata Only)", HOME / ".var/app"),
    ):
        if not base.exists():
            continue
        entries = []
        try:
            for entry in os.scandir(base):
                if not entry.is_dir(follow_symlinks=False):
                    continue
                p = Path(entry.path)
                try:
                    mtime = entry.stat(follow_symlinks=False).st_mtime
                except OSError:
                    mtime = 0.0
                sz = dir_size(p, max_entries=50_000)
                entries.append((entry.name, sz, mtime))
        except OSError:
            continue

        if not entries:
            continue
        lines.extend(["", f"### {title} ({len(entries)} folders total)"])
        # Show top 30 by size + oldest 15 (deduplicated) so both hogs and stale leftovers appear
        by_size = sorted(entries, key=lambda x: x[1], reverse=True)[:30]
        seen_names = {x[0] for x in by_size}
        oldest = [x for x in sorted(entries, key=lambda x: x[2]) if x[0] not in seen_names][:15]
        combined = by_size + oldest
        lines.append("| Folder | Size | Last Modified |")
        lines.append("| :--- | ---: | :--- |")
        for name, sz, mtime in combined:
            lines.append(f"| `{name}` | {fmt_bytes(sz)} | {fmt_ts(mtime)} |")
        if len(entries) > len(combined):
            lines.append(f"- [showing {len(combined)} (30 largest + 15 oldest) of {len(entries)} folders]")

    return "\n".join(lines)


def section_processes_and_security() -> str:
    lines = ["## 7. Background Processes, Persistence & Security Sanity Check"]

    # Memory & swap
    _, free_out, _ = run_cmd(["free", "-h"])
    _, swap_out, _ = run_cmd(["swapon", "--show"])
    lines.extend(["### Memory & Swap", "```text", free_out])
    if swap_out:
        lines.extend(["", swap_out])
    lines.append("```")

    # Process counts, zombies, suspicious execution paths
    total_procs = 0
    zombies: list[str] = []
    suspicious_exes: list[str] = []
    for entry in os.scandir("/proc"):
        if not entry.name.isdigit():
            continue
        total_procs += 1
        pid = entry.name
        try:
            stat_txt = Path(f"/proc/{pid}/stat").read_text(encoding="utf-8", errors="ignore")
            rparen = stat_txt.rfind(")")
            comm = stat_txt[stat_txt.find("(") + 1 : rparen]
            state = stat_txt[rparen + 2 :].split()[0]
            if state == "Z":
                zombies.append(f"pid={pid} ({comm})")
        except (OSError, IndexError):
            continue
        try:
            exe = os.readlink(f"/proc/{pid}/exe")
            if (
                exe.startswith(("/tmp/", "/dev/shm/", "/var/tmp/"))
                or "/." in exe
                or exe.endswith(" (deleted)")
            ):
                suspicious_exes.append(f"pid={pid} `{comm}` -> `{exe}`")
        except OSError:
            pass

    lines.extend([
        f"- **Total processes:** {total_procs} | **Zombies:** {len(zombies)}",
    ])
    if zombies:
        lines.append(f"  - Zombies: {', '.join(zombies[:10])}")

    lines.append(f"- **Unusual binary paths (`/tmp`, `/dev/shm`, hidden, or deleted):** {len(suspicious_exes)}")
    for item in suspicious_exes[:20]:
        lines.append(f"  - {item}")

    # Top RAM & CPU processes
    _, ps_ram, _ = run_cmd(["ps", "-eo", "pid,user,pmem,rss,comm", "--sort=-rss"])
    _, ps_cpu, _ = run_cmd(["ps", "-eo", "pid,user,pcpu,comm", "--sort=-pcpu"])
    lines.extend(["", "### Top Processes by RAM (Top 12)", "```text", *ps_ram.splitlines()[:13], "```"])
    lines.extend(["", "### Top Processes by CPU (Top 10)", "```text", *ps_cpu.splitlines()[:11], "```"])

    # Network listening ports & firewall
    lines.extend(["", "### Listening Network Sockets & Firewall"])
    _, ss_out, _ = run_cmd(["ss", "-tuln"])
    if ss_out:
        ss_lines = ss_out.splitlines()
        lines.append("```text")
        lines.extend(ss_lines[:25])
        if len(ss_lines) > 25:
            lines.append(f"... [showing 24 of {len(ss_lines)-1} sockets]")
        lines.append("```")

    fw_statuses = []
    for svc in ("ufw.service", "firewalld.service", "sshd.service"):
        _, st, _ = run_cmd(["systemctl", "is-active", svc])
        _, en, _ = run_cmd(["systemctl", "is-enabled", svc])
        if st != "inactive" or en == "enabled":
            fw_statuses.append(f"`{svc}`: active={st or 'unknown'}, enabled={en or 'unknown'}")
    lines.append("- **Firewall / Remote services:** " + (", ".join(fw_statuses) if fw_statuses else "ufw/firewalld/sshd not active"))

    # Persistence: enabled services, autostart entries, crontab
    lines.extend(["", "### Persistence Vectors (Autostart, Enabled Services & Cron)"])
    _, usr_enabled, _ = run_cmd(["systemctl", "--user", "list-unit-files", "--state=enabled", "--no-legend", "--no-pager"])
    _, sys_enabled, _ = run_cmd(["systemctl", "list-unit-files", "--state=enabled", "--no-legend", "--no-pager"])

    if usr_enabled:
        lines.append("- **Enabled user units:** " + ", ".join(f"`{ln.split()[0]}`" for ln in usr_enabled.splitlines()[:30]))
    if sys_enabled:
        sys_names = [ln.split()[0] for ln in sys_enabled.splitlines() if ln.strip()]
        lines.append(f"- **Enabled system units ({len(sys_names)}):** " + ", ".join(f"`{n}`" for n in sys_names[:40]))
        if len(sys_names) > 40:
            lines.append(f"  - [showing 40 of {len(sys_names)}]")

    autostart_items: list[str] = []
    for adir in (HOME / ".config/autostart", Path("/etc/xdg/autostart")):
        if adir.exists():
            for f in sorted(adir.glob("*.desktop")):
                autostart_items.append(f"`{f}`")
    lines.append(f"- **XDG Autostart `.desktop` entries ({len(autostart_items)}):** " + (", ".join(autostart_items[:30]) if autostart_items else "none"))

    if shutil.which("crontab"):
        rc_c, cron_out, _ = run_cmd(["crontab", "-l"])
        if rc_c == 0 and cron_out:
            active_cron = [ln for ln in cron_out.splitlines() if ln.strip() and not ln.strip().startswith("#")]
            lines.append(f"- **User crontab active lines:** {len(active_cron)}")
            for ln in active_cron[:10]:
                lines.append(f"  - `{ln}`")
        else:
            lines.append("- **User crontab:** none")

    return "\n".join(lines)


def build_system_snapshot(days: int, include_hardware: bool) -> Path:
    SNAPSHOT_DIR.mkdir(parents=True, exist_ok=True)
    today = datetime.now().strftime("%Y-%m-%d")
    out_path = SNAPSHOT_DIR / f"system-snapshot-{today}.md"
    prev_snap = find_previous_snapshot("system-snapshot", out_path)

    sections = [
        f"# System Health Snapshot — {today}",
        "> Read-only telemetry dump generated by `sys-snapshot.py`. Config/personal file contents are never read.",
        section_overview(days, prev_snap),
        section_metrics_history(days),
        section_hardware_deep(include_hardware),
        section_stability_and_logs(days),
        section_packages_and_hygiene(),
        section_storage_and_configs(),
        section_processes_and_security(),
    ]
    out_path.write_text("\n\n---\n\n".join(sections) + "\n", encoding="utf-8")
    prune_snapshots("system-snapshot")
    return out_path


# ---------------------------------------------------------------------------
# File Organization Snapshot
# ---------------------------------------------------------------------------


def build_org_snapshot() -> Path:
    SNAPSHOT_DIR.mkdir(parents=True, exist_ok=True)
    today = datetime.now().strftime("%Y-%m-%d")
    out_path = SNAPSHOT_DIR / f"org-snapshot-{today}.md"
    prev_snap = find_previous_snapshot("org-snapshot", out_path)

    now = time.time()
    d30 = now - 30 * 86400
    d90 = now - 90 * 86400

    ext_by_folder: dict[str, Counter[str]] = defaultdict(Counter)
    total_ext: Counter[str] = Counter()
    folder_stats: dict[str, tuple[int, int]] = {}
    empty_dirs: list[str] = []
    dup_groups: dict[tuple[int, str], list[str]] = defaultdict(list)

    dl_30_ext: Counter[str] = Counter()
    dl_90_ext: Counter[str] = Counter()
    dl_30_size = 0
    dl_90_size = 0
    dl_30_cnt = 0
    dl_90_cnt = 0

    existing_folders = [f for f in ORG_SCAN_FOLDERS if (HOME / f).exists()]

    for folder in existing_folders:
        base = HOME / folder
        file_cnt = 0
        total_sz = 0
        for root, dirs, files in os.walk(base):
            dirs[:] = [d for d in dirs if d not in SKIP_DIRS and not d.startswith(".")]
            if not dirs and not files and Path(root) != base:
                empty_dirs.append(str(Path(root).relative_to(HOME)))
            for fn in files:
                if fn.startswith("."):
                    continue
                fp = Path(root) / fn
                try:
                    st = fp.stat(follow_symlinks=False)
                except OSError:
                    continue
                file_cnt += 1
                total_sz += st.st_size
                ext = fp.suffix.lower() or "(no ext)"
                ext_by_folder[folder][ext] += 1
                total_ext[ext] += 1

                if st.st_size >= 10 * 1024:
                    dup_groups[(st.st_size, ext)].append(str(fp.relative_to(HOME)))

                if folder == "Downloads":
                    if st.st_mtime < d30:
                        dl_30_cnt += 1
                        dl_30_size += st.st_size
                        dl_30_ext[ext] += 1
                    if st.st_mtime < d90:
                        dl_90_cnt += 1
                        dl_90_size += st.st_size
                        dl_90_ext[ext] += 1

        folder_stats[folder] = (file_cnt, total_sz)

    lines = [
        f"# Personal File Organization Snapshot — {today}",
        "> Filename, extension, size, and timestamp metadata ONLY. No file contents were read.",
        f"- **Generated:** {datetime.now().strftime('%Y-%m-%d %H:%M:%S')}",
        f"- **Previous org snapshot:** `{prev_snap}`" if prev_snap else "- **Previous org snapshot:** none (first run)",
        "",
        "## 1. User Folder Summary",
        "| Folder | Files | Total Size |",
        "| :--- | ---: | ---: |",
    ]
    for folder in existing_folders:
        cnt, sz = folder_stats[folder]
        lines.append(f"| `~/{folder}` | {cnt} | {fmt_bytes(sz)} |")

    # Cross-folder extension matrix
    top_exts = [ext for ext, _ in total_ext.most_common(25)]
    lines.extend([
        "",
        "## 2. Cross-Folder Extension Matrix (Top 25 Extensions)",
        "| Extension | " + " | ".join(existing_folders) + " | Total |",
        "| :--- | " + " | ".join(["---:"] * len(existing_folders)) + " | ---: |",
    ])
    for ext in top_exts:
        counts_row = [str(ext_by_folder[f].get(ext, 0) or "·") for f in existing_folders]
        lines.append(f"| `{ext}` | " + " | ".join(counts_row) + f" | {total_ext[ext]} |")

    # Downloads graveyard
    lines.extend([
        "",
        "## 3. `Downloads` Graveyard Stats",
        f"- **Older than 30 days:** {dl_30_cnt} files ({fmt_bytes(dl_30_size)}) — top exts: "
        + (", ".join(f"`{e}`:{c}" for e, c in dl_30_ext.most_common(10)) or "none"),
        f"- **Older than 90 days:** {dl_90_cnt} files ({fmt_bytes(dl_90_size)}) — top exts: "
        + (", ".join(f"`{e}`:{c}" for e, c in dl_90_ext.most_common(10)) or "none"),
    ])

    # Home-root loose non-hidden files
    loose_home = []
    for entry in sorted(os.scandir(HOME), key=lambda e: e.name.lower()):
        if entry.name.startswith("."):
            continue
        if entry.is_file(follow_symlinks=False):
            try:
                sz = entry.stat(follow_symlinks=False).st_size
            except OSError:
                sz = 0
            loose_home.append(f"`~/{entry.name}` ({fmt_bytes(sz)})")
    lines.extend([
        "",
        f"## 4. Home-Root Loose Files & Empty Folders",
        f"- **Loose non-hidden files in `~/` ({len(loose_home)}):** " + (", ".join(loose_home[:25]) if loose_home else "none"),
        f"- **Empty directories inside user folders ({len(empty_dirs)}):**",
    ])
    for ed in empty_dirs[:25]:
        lines.append(f"  - `~/{ed}`")
    if len(empty_dirs) > 25:
        lines.append(f"  - [showing 25 of {len(empty_dirs)}]")

    # Duplicate candidates (identical exact size >= 10 KiB + same extension)
    dups = sorted(
        ((sz, ext, paths) for (sz, ext), paths in dup_groups.items() if len(paths) > 1),
        key=lambda item: item[0] * len(item[2]),
        reverse=True,
    )
    lines.extend([
        "",
        f"## 5. Duplicate Candidates (Exact Same Size >=10 KiB & Extension: {len(dups)} groups)",
    ])
    if dups:
        for sz, ext, paths in dups[:25]:
            sample = " | ".join(f"`~/{p}`" for p in paths[:4])
            extra = f" (+{len(paths)-4} more)" if len(paths) > 4 else ""
            lines.append(f"- **{fmt_bytes(sz)} (`{ext}` ×{len(paths)}):** {sample}{extra}")
        if len(dups) > 25:
            lines.append(f"- [showing top 25 by wasted space of {len(dups)} groups]")
    else:
        lines.append("- No duplicate candidates detected.")

    # Depth-capped directory tree (depth 2, max 25 items per directory)
    lines.extend([
        "",
        "## 6. Bounded Folder Trees (Depth 2, Capped at 25 Entries/Dir)",
    ])
    for folder in existing_folders:
        base = HOME / folder
        lines.append(f"### `~/{folder}`")
        lines.append("```text")
        try:
            lvl1 = sorted(
                (e for e in os.scandir(base) if not e.name.startswith(".") and e.name not in SKIP_DIRS),
                key=lambda e: (not e.is_dir(follow_symlinks=False), e.name.lower()),
            )
        except OSError:
            lvl1 = []
        for entry in lvl1[:25]:
            if entry.is_dir(follow_symlinks=False):
                lines.append(f"{entry.name}/")
                try:
                    lvl2 = sorted(
                        (e for e in os.scandir(entry.path) if not e.name.startswith(".") and e.name not in SKIP_DIRS),
                        key=lambda e: (not e.is_dir(follow_symlinks=False), e.name.lower()),
                    )
                except OSError:
                    lvl2 = []
                for sub in lvl2[:20]:
                    suffix = "/" if sub.is_dir(follow_symlinks=False) else ""
                    lines.append(f"  {sub.name}{suffix}")
                if len(lvl2) > 20:
                    lines.append(f"  ... [+{len(lvl2) - 20} more]")
            else:
                lines.append(entry.name)
        if len(lvl1) > 25:
            lines.append(f"... [+{len(lvl1) - 25} more in ~/{folder}]")
        lines.append("```")

    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    prune_snapshots("org-snapshot")
    return out_path


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate read-only PC health & file-org snapshots.")
    parser.add_argument("--system", action="store_true", help="Generate system health snapshot")
    parser.add_argument("--org", action="store_true", help="Generate personal file organization snapshot")
    parser.add_argument("--all", action="store_true", help="Generate both system and org snapshots")
    parser.add_argument("--hardware", action="store_true", help="Include sudo SMART drive health and fwupdmgr check")
    parser.add_argument("--days", type=int, default=14, help="Lookback window in days (default: 14)")
    args = parser.parse_args()

    run_sys = args.system or args.all or (not args.system and not args.org)
    run_org = args.org or args.all

    if run_sys:
        t0 = time.monotonic()
        sys_path = build_system_snapshot(days=args.days, include_hardware=args.hardware)
        sz = sys_path.stat().st_size
        print(f"[system] Wrote {sys_path} ({fmt_bytes(sz)}) in {time.monotonic() - t0:.1f}s")

    if run_org:
        t0 = time.monotonic()
        org_path = build_org_snapshot()
        sz = org_path.stat().st_size
        print(f"[org]    Wrote {org_path} ({fmt_bytes(sz)}) in {time.monotonic() - t0:.1f}s")

    return 0


if __name__ == "__main__":
    sys.exit(main())
