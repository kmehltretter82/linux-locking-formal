#!/usr/bin/env python3
"""Run x86_64 PREEMPT_RT QEMU boots (KVM or TCG) and dump full DWARF GDB stacks on hang.

P3.5 copy of sched_switch/run_x86_qemu.py: the perf-offcpu, perf-kwork and
perf-none modes, the PERF_* lines of the guest in summary.json, and the
per-CPU offsets and &runqueues in each GDB capture (for the rq lock of a
vCPU in cfg10_hang_table.py).
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
import os
from pathlib import Path
import selectors
import signal
import shlex
import subprocess
import sys
import tempfile
import time


def capture_gdb_backtraces(vmlinux: Path, gdb_sock: Path, out_txt: Path) -> str:
    cmd = [
        "gdb", "-q", "-batch", str(vmlinux),
        "-ex", "set pagination off",
        "-ex", f"target remote {gdb_sock}",
        "-ex", "info threads",
        "-ex", "thread apply all bt",
        "-ex", "thread apply all info registers rip rsp rbp",
        "-ex", "thread apply all x/48ag $rsp",
        "-ex", "p/x __per_cpu_offset[0]",
        "-ex", "p/x __per_cpu_offset[1]",
        "-ex", "p/x &runqueues",
        "-ex", "detach",
    ]
    res = subprocess.run(cmd, capture_output=True, text=True, timeout=25)
    txt = res.stdout + ("\n--- STDERR ---\n" + res.stderr if res.stderr else "")
    out_txt.write_text(txt)
    return txt


def run_one_boot(
    run_idx: int,
    accel: str,
    bzimage: Path,
    vmlinux: Path,
    initrd: Path,
    mode: str,
    iters: int,
    dur: int,
    timeout: float,
    stall_timeout: float,
    outdir: Path,
    append_extra: str,
) -> dict:
    log_path = outdir / f"boot-{run_idx:02d}.log"
    gdb_txt_path = outdir / f"boot-{run_idx:02d}.gdb.txt"
    tmp_sock_dir = Path(tempfile.mkdtemp(prefix=f"qgdb-{run_idx}-"))
    gdb_sock = tmp_sock_dir / "gdb.sock"

    if accel == "kvm":
        accel_args = ["-accel", "kvm", "-cpu", "host"]
    else:
        accel_args = ["-accel", "tcg,thread=multi", "-cpu", "max"]

    cmdline = (
        f"console=ttyS0,115200 earlyprintk=serial,ttyS0,115200 nokaslr "
        f"rdinit=/init panic=-1 repro_mode={mode} repro_iters={iters} repro_dur={dur}"
    )
    if append_extra:
        cmdline += " " + append_extra
    cmd = [
        "qemu-system-x86_64",
        "-machine", "q35",
        *accel_args,
        "-smp", "4",
        "-m", "1024M",
        "-kernel", str(bzimage),
        "-initrd", str(initrd),
        "-append", cmdline,
        "-display", "none",
        "-monitor", "none",
        "-serial", "stdio",
        "-no-reboot",
        "-chardev", f"socket,path={gdb_sock},server=on,wait=off,id=gdb0",
        "-gdb", "chardev:gdb0",
    ]

    started = time.monotonic()
    last_output = started
    hung_reason = None
    gdb_captured = False

    proc = subprocess.Popen(
        cmd,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=True,
    )
    assert proc.stdout is not None
    os.set_blocking(proc.stdout.fileno(), False)
    sel = selectors.DefaultSelector()
    sel.register(proc.stdout, selectors.EVENT_READ)

    with log_path.open("wb") as out:
        while proc.poll() is None:
            now = time.monotonic()
            if now - started >= timeout:
                hung_reason = f"wall_timeout_{timeout}s"
                break
            if now - last_output >= stall_timeout:
                hung_reason = f"serial_silence_{stall_timeout}s"
                break
            events = sel.select(timeout=0.2)
            for key, _ in events:
                chunk = os.read(key.fd, 65536)
                if chunk:
                    out.write(chunk)
                    out.flush()
                    last_output = time.monotonic()

        if hung_reason is not None and proc.poll() is None:
            try:
                capture_gdb_backtraces(vmlinux, gdb_sock, gdb_txt_path)
                gdb_captured = True
            except Exception as exc:
                gdb_txt_path.write_text(f"GDB capture failed: {exc}\n")
            os.killpg(proc.pid, signal.SIGTERM)
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()

        while True:
            try:
                chunk = os.read(proc.stdout.fileno(), 65536)
                if not chunk:
                    break
                out.write(chunk)
            except BlockingIOError:
                break

    sel.close()
    try:
        if gdb_sock.exists():
            gdb_sock.unlink()
        tmp_sock_dir.rmdir()
    except Exception:
        pass

    elapsed = round(time.monotonic() - started, 2)
    text = log_path.read_text(errors="replace")
    has_circular = "possible circular locking dependency detected" in text
    has_invalid_wait = "Invalid wait context" in text
    has_bug = ("BUG:" in text) or ("WARNING:" in text)
    guest_done = "=== GUEST_DONE ===" in text
    repro_line = next(
        (ln for ln in text.splitlines() if ln.startswith("RV_ALLOCATOR_REPRO_RTALLOC ")),
        None,
    )
    last_heartbeat = None
    perf_lines = []
    for ln in text.splitlines():
        if ln.startswith("HEARTBEAT "):
            last_heartbeat = ln
        if ln.startswith(("PERF_OFFCPU ", "PERF_KWORK ", "=== PERF_EXIT ", "=== REPRO_EXIT ")):
            perf_lines.append(ln.strip())

    return {
        "run": run_idx,
        "elapsed_sec": elapsed,
        "returncode": proc.returncode,
        "hung_reason": hung_reason,
        "gdb_captured": gdb_captured,
        "guest_done": guest_done,
        "has_circular_lockdep": has_circular,
        "has_invalid_wait": has_invalid_wait,
        "has_bug_or_warning": has_bug,
        "last_heartbeat": last_heartbeat,
        "repro_summary": repro_line,
        "perf_lines": perf_lines,
        "log": log_path.name,
        "gdb_log": gdb_txt_path.name if gdb_captured else None,
    }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--accel", choices=["kvm", "tcg"], default="kvm")
    ap.add_argument("--variant", choices=["lockdep", "prod"], required=True)
    ap.add_argument("--mode", choices=["perf-offcpu", "perf-kwork", "perf-none"], required=True)
    ap.add_argument("--initrd", type=Path, default=None)
    ap.add_argument("--runs", type=int, default=1)
    ap.add_argument("--parallel", type=int, default=1)
    ap.add_argument("--iters", type=int, default=10000)
    ap.add_argument("--dur", type=int, default=30)
    ap.add_argument("--timeout", type=float, default=90.0)
    ap.add_argument("--stall-timeout", type=float, default=12.0)
    ap.add_argument("--artifacts", type=Path, required=True)
    ap.add_argument("--outdir", type=Path, required=True)
    ap.add_argument("--append-extra", default="", help="appended to the kernel command line")
    args = ap.parse_args()

    args.outdir.mkdir(parents=True, exist_ok=True)
    bzimage = args.artifacts / f"bzImage-{args.variant}"
    vmlinux = args.artifacts / f"vmlinux-{args.variant}"
    initrd = args.initrd or (args.artifacts / "initramfs.cpio.gz")

    results = []
    with ThreadPoolExecutor(max_workers=args.parallel) as pool:
        futs = {
            pool.submit(
                run_one_boot,
                r,
                args.accel,
                bzimage,
                vmlinux,
                initrd,
                args.mode,
                args.iters,
                args.dur,
                args.timeout,
                args.stall_timeout,
                args.outdir,
                args.append_extra,
            ): r
            for r in range(1, args.runs + 1)
        }
        for fut in as_completed(futs):
            res = fut.result()
            results.append(res)
            print(
                f"[{args.variant}/{args.mode}/{args.accel} #{res['run']:02d}] "
                f"elapsed={res['elapsed_sec']}s hung={res['hung_reason']} "
                f"circular={res['has_circular_lockdep']} invalid_wait={res['has_invalid_wait']} "
                f"done={res['guest_done']} hb={res['last_heartbeat']} repro={res['repro_summary']} "
                f"perf={' | '.join(res['perf_lines'])}",
                flush=True,
            )

    results.sort(key=lambda x: x["run"])
    (args.outdir / "command.txt").write_text(
        shlex.join(["python3", *sys.argv]) + "\n")
    (args.outdir / "summary.json").write_text(json.dumps(results, indent=2) + "\n")
    hangs = sum(1 for r in results if r["hung_reason"] is not None)
    passes = sum(1 for r in results if r["guest_done"] and r["hung_reason"] is None)
    circulars = sum(1 for r in results if r["has_circular_lockdep"])
    print(
        f"=== CAMPAIGN_SUMMARY variant={args.variant} mode={args.mode} accel={args.accel} "
        f"runs={len(results)} pass={passes} hang={hangs} circular_lockdep={circulars} ===",
        flush=True,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
