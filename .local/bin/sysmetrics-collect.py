#!/usr/bin/env python3
"""Collect lightweight desktop health and thermal metrics into a 14-day SQLite DB."""

from __future__ import annotations

import json
import os
import sqlite3
import subprocess
import time
from pathlib import Path

RETENTION_SECONDS = 14 * 24 * 3600
SAMPLE_INTERVAL_SEC = 0.5


def get_db_path() -> Path:
    state_home = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state"))
    db_dir = state_home / "sysmetrics"
    db_dir.mkdir(parents=True, exist_ok=True)
    return db_dir / "metrics.db"


def parse_float(value: str) -> float | None:
    cleaned = value.strip()
    if not cleaned or cleaned.startswith("["):
        return None
    try:
        return float(cleaned)
    except ValueError:
        return None


def read_cpu_totals() -> tuple[int, int]:
    with open("/proc/stat", "r", encoding="utf-8") as fh:
        parts = fh.readline().split()
    values = [int(x) for x in parts[1:]]
    idle = values[3] + (values[4] if len(values) > 4 else 0)
    return idle, sum(values)


def read_proc_snapshot() -> dict[int, tuple[str, int, int]]:
    """Return {pid: (comm, cpu_ticks, rss_pages)} from /proc."""
    my_pid = os.getpid()
    snap: dict[int, tuple[str, int, int]] = {}
    for entry in os.scandir("/proc"):
        if not entry.name.isdigit():
            continue
        pid = int(entry.name)
        if pid == my_pid:
            continue
        try:
            with open(f"/proc/{pid}/stat", "r", encoding="utf-8") as fh:
                raw = fh.read()
        except OSError:
            continue
        start = raw.find("(")
        end = raw.rfind(")")
        if start == -1 or end == -1:
            continue
        comm = raw[start + 1 : end]
        rest = raw[end + 2 :].split()
        if len(rest) <= 21:
            continue
        try:
            cpu_ticks = int(rest[11]) + int(rest[12])
            rss_pages = int(rest[21])
        except ValueError:
            continue
        snap[pid] = (comm, cpu_ticks, rss_pages)
    return snap


def collect_cpu_and_top_procs() -> tuple[float, str | None, str | None]:
    idle1, total1 = read_cpu_totals()
    procs1 = read_proc_snapshot()
    t1 = time.monotonic()

    time.sleep(SAMPLE_INTERVAL_SEC)

    idle2, total2 = read_cpu_totals()
    procs2 = read_proc_snapshot()
    elapsed = max(time.monotonic() - t1, 0.01)

    total_delta = total2 - total1
    idle_delta = idle2 - idle1
    cpu_pct = round(100.0 * (1.0 - (idle_delta / total_delta)), 1) if total_delta > 0 else 0.0

    clk_tck = os.sysconf("SC_CLK_TCK")
    cpu_count = os.cpu_count() or 1
    page_mb = os.sysconf("SC_PAGE_SIZE") / (1024.0 * 1024.0)

    cpu_by_comm: dict[str, float] = {}
    ram_by_comm: dict[str, float] = {}

    for pid, (comm, ticks2, rss_pages) in procs2.items():
        ram_by_comm[comm] = ram_by_comm.get(comm, 0.0) + (rss_pages * page_mb)
        prev = procs1.get(pid)
        if prev and prev[0] == comm:
            delta_ticks = ticks2 - prev[1]
            if delta_ticks > 0:
                pct = ((delta_ticks / clk_tck) / elapsed) * 100.0 / cpu_count
                cpu_by_comm[comm] = cpu_by_comm.get(comm, 0.0) + pct

    top_cpu = None
    if cpu_by_comm:
        name, pct = max(cpu_by_comm.items(), key=lambda kv: kv[1])
        top_cpu = f"{name} ({pct:.1f}%)" if pct >= 0.5 else "idle"

    top_ram = None
    if ram_by_comm:
        name, mb = max(ram_by_comm.items(), key=lambda kv: kv[1])
        top_ram = f"{name} ({mb:.0f}MB)"

    return cpu_pct, top_cpu, top_ram


def collect_memory() -> tuple[float | None, float | None, float | None]:
    info: dict[str, int] = {}
    with open("/proc/meminfo", "r", encoding="utf-8") as fh:
        for line in fh:
            key, _, rest = line.partition(":")
            if key in {"MemTotal", "MemAvailable", "SwapTotal", "SwapFree"}:
                info[key] = int(rest.strip().split()[0])
    mem_total = info.get("MemTotal", 0)
    mem_avail = info.get("MemAvailable", 0)
    swap_total = info.get("SwapTotal", 0)
    swap_free = info.get("SwapFree", 0)

    if mem_total <= 0:
        return None, None, None
    ram_used_mb = round((mem_total - mem_avail) / 1024.0, 1)
    ram_pct = round(((mem_total - mem_avail) / mem_total) * 100.0, 1)
    swap_used_mb = round(max(swap_total - swap_free, 0) / 1024.0, 1)
    return ram_used_mb, ram_pct, swap_used_mb


def collect_psi_avg60(resource: str) -> float | None:
    path = Path(f"/proc/pressure/{resource}")
    if not path.exists():
        return None
    try:
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.startswith("some "):
                for token in line.split():
                    if token.startswith("avg60="):
                        return float(token.split("=", 1)[1])
    except (OSError, ValueError):
        return None
    return None


def collect_hwmon() -> tuple[float | None, float | None, str]:
    sensors: dict[str, float | int] = {}
    cpu_candidates: list[tuple[int, float]] = []
    storage_temps: list[float] = []

    hwmon_root = Path("/sys/class/hwmon")
    if hwmon_root.exists():
        for dev in sorted(hwmon_root.glob("hwmon*")):
            name_file = dev / "name"
            if not name_file.exists():
                continue
            chip = name_file.read_text(encoding="utf-8").strip()

            for temp_file in sorted(dev.glob("temp*_input")):
                prefix = temp_file.name.removesuffix("_input")
                label_file = dev / f"{prefix}_label"
                label = label_file.read_text(encoding="utf-8").strip() if label_file.exists() else prefix
                try:
                    temp_c = round(int(temp_file.read_text(encoding="utf-8").strip()) / 1000.0, 1)
                except (OSError, ValueError):
                    continue
                if temp_c <= 0.0 or temp_c > 150.0:
                    continue

                sensors[f"{chip}:{label}_c"] = temp_c

                low_chip = chip.lower()
                low_label = label.lower()
                if low_chip in {"k10temp", "zenpower"}:
                    priority = 0 if low_label in {"tdie", "tctl"} else 1
                    cpu_candidates.append((priority, temp_c))
                elif low_chip == "coretemp" and "package" in low_label:
                    cpu_candidates.append((0, temp_c))
                elif "cpu" in low_label or "tctl" in low_label:
                    cpu_candidates.append((2, temp_c))

                if low_chip.startswith("nvme") or low_chip == "drivetemp":
                    storage_temps.append(temp_c)

            for fan_file in sorted(dev.glob("fan*_input")):
                prefix = fan_file.name.removesuffix("_input")
                label_file = dev / f"{prefix}_label"
                label = label_file.read_text(encoding="utf-8").strip() if label_file.exists() else prefix
                try:
                    rpm = int(fan_file.read_text(encoding="utf-8").strip())
                except (OSError, ValueError):
                    continue
                if rpm >= 0:
                    sensors[f"{chip}:{label}_rpm"] = rpm

    cpu_temp_c = min(cpu_candidates, key=lambda item: item[0])[1] if cpu_candidates else None
    storage_max_temp_c = max(storage_temps) if storage_temps else None
    return cpu_temp_c, storage_max_temp_c, json.dumps(sensors, separators=(",", ":"), sort_keys=True)


def collect_nvidia() -> tuple[float | None, float | None, float | None, float | None, float | None]:
    cmd = [
        "nvidia-smi",
        "--query-gpu=temperature.gpu,utilization.gpu,memory.used,power.draw,fan.speed",
        "--format=csv,noheader,nounits",
    ]
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=5, check=True)
    except (OSError, subprocess.SubprocessError):
        return None, None, None, None, None

    first_line = res.stdout.strip().splitlines()[0] if res.stdout.strip() else ""
    parts = [p.strip() for p in first_line.split(",")]
    if len(parts) < 5:
        return None, None, None, None, None
    return (
        parse_float(parts[0]),
        parse_float(parts[1]),
        parse_float(parts[2]),
        parse_float(parts[3]),
        parse_float(parts[4]),
    )


def init_db(conn: sqlite3.Connection) -> None:
    conn.execute("PRAGMA auto_vacuum = INCREMENTAL;")
    conn.execute("PRAGMA journal_mode = WAL;")
    conn.execute("PRAGMA synchronous = NORMAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS samples (
            ts INTEGER PRIMARY KEY,
            cpu_util_pct REAL,
            load_1m REAL,
            cpu_temp_c REAL,
            gpu_temp_c REAL,
            gpu_util_pct REAL,
            gpu_vram_mb REAL,
            gpu_power_w REAL,
            gpu_fan_pct REAL,
            storage_max_temp_c REAL,
            ram_used_mb REAL,
            ram_pct REAL,
            swap_used_mb REAL,
            psi_cpu_60 REAL,
            psi_mem_60 REAL,
            psi_io_60 REAL,
            top_cpu_proc TEXT,
            top_ram_proc TEXT,
            sensors_json TEXT
        );
        """
    )


def main() -> None:
    now = int(time.time())
    load_1m = round(os.getloadavg()[0], 2)
    cpu_util_pct, top_cpu_proc, top_ram_proc = collect_cpu_and_top_procs()
    ram_used_mb, ram_pct, swap_used_mb = collect_memory()
    psi_cpu_60 = collect_psi_avg60("cpu")
    psi_mem_60 = collect_psi_avg60("memory")
    psi_io_60 = collect_psi_avg60("io")
    cpu_temp_c, storage_max_temp_c, sensors_json = collect_hwmon()
    gpu_temp_c, gpu_util_pct, gpu_vram_mb, gpu_power_w, gpu_fan_pct = collect_nvidia()

    db_path = get_db_path()
    with sqlite3.connect(db_path, timeout=10) as conn:
        init_db(conn)
        conn.execute(
            """
            INSERT OR REPLACE INTO samples (
                ts, cpu_util_pct, load_1m, cpu_temp_c,
                gpu_temp_c, gpu_util_pct, gpu_vram_mb, gpu_power_w, gpu_fan_pct,
                storage_max_temp_c, ram_used_mb, ram_pct, swap_used_mb,
                psi_cpu_60, psi_mem_60, psi_io_60,
                top_cpu_proc, top_ram_proc, sensors_json
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                now,
                cpu_util_pct,
                load_1m,
                cpu_temp_c,
                gpu_temp_c,
                gpu_util_pct,
                gpu_vram_mb,
                gpu_power_w,
                gpu_fan_pct,
                storage_max_temp_c,
                ram_used_mb,
                ram_pct,
                swap_used_mb,
                psi_cpu_60,
                psi_mem_60,
                psi_io_60,
                top_cpu_proc,
                top_ram_proc,
                sensors_json,
            ),
        )
        conn.execute("DELETE FROM samples WHERE ts < ?", (now - RETENTION_SECONDS,))
        conn.execute("PRAGMA incremental_vacuum(50);")


if __name__ == "__main__":
    main()
