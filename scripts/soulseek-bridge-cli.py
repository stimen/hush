#!/usr/bin/env python3
"""CLI test client for the Hush Nicotine+ bridge Unix-socket plugin."""

import argparse
import json
import os
import socket
import sys
import time
import uuid

DEFAULT_SOCKET_PATH = "~/.local/share/nicotine/hush_bridge.sock"
TERMINAL_ERROR_KEYWORDS = ("aborted", "cancelled", "canceled", "denied", "error", "failed")


class BridgeError(RuntimeError):
    """Raised when the bridge returns an error or communication fails."""


class BridgeClient:
    """Simple NDJSON Unix-socket client for Hush Bridge."""

    def __init__(self, sock_path, timeout=10.0):
        self.sock_path = os.path.expanduser(sock_path)
        self.timeout = timeout

    def call(self, method, params=None):
        req_id = str(uuid.uuid4())
        payload = {"id": req_id, "method": method, "params": params or {}}
        raw = (json.dumps(payload, separators=(",", ":")) + "\n").encode("utf-8")

        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(self.timeout)
        try:
            sock.connect(self.sock_path)
            sock.sendall(raw)
            rfile = sock.makefile("rb")
            line = rfile.readline()
        except FileNotFoundError as exc:
            raise BridgeError(f"Bridge socket not found: {self.sock_path}") from exc
        except OSError as exc:
            raise BridgeError(f"Failed communicating with {self.sock_path}: {exc}") from exc
        finally:
            sock.close()

        if not line:
            raise BridgeError("Bridge closed connection without responding")

        try:
            resp = json.loads(line.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise BridgeError(f"Invalid JSON response from bridge: {exc}") from exc

        if not resp.get("ok"):
            raise BridgeError(resp.get("error") or "Unknown bridge error")
        return resp.get("result")


def format_size(num_bytes):
    if num_bytes is None:
        return "?"
    size = float(num_bytes)
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if size < 1024.0 or unit == "TB":
            if unit == "B":
                return f"{int(size)} B"
            return f"{size:.1f} {unit}"
        size /= 1024.0
    return f"{int(num_bytes)} B"


def format_audio_meta(item):
    parts = []
    bit_depth = item.get("bit_depth")
    sample_rate = item.get("sample_rate")
    bitrate = item.get("bitrate")
    if bit_depth and sample_rate:
        sr_khz = sample_rate / 1000.0
        sr_str = f"{sr_khz:g}kHz"
        parts.append(f"{bit_depth}bit/{sr_str}")
    elif sample_rate:
        parts.append(f"{sample_rate / 1000.0:g}kHz")
    if bitrate:
        parts.append(f"{bitrate}kbps")
    return " ".join(parts) if parts else "-"


def cmd_status(client, _args):
    res = client.call("status")
    print(json.dumps(res, indent=2))
    return 0


def cmd_search(client, args):
    started = client.call("search", {"query": args.query})
    token = started["token"]
    print(
        f"Started search token={token} query={started['query']!r} "
        f"(transmitted={started['transmitted']!r}), waiting {args.wait:g}s..."
    )

    all_results = []
    offset = 0
    deadline = time.monotonic() + max(0.0, args.wait)

    try:
        while True:
            page = client.call(
                "search_results",
                {"token": token, "offset": offset, "limit": 500},
            )
            batch = page.get("results") or []
            if batch:
                all_results.extend(batch)
                offset = page.get("next_offset", offset + len(batch))
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            time.sleep(min(0.5, remaining))
    finally:
        try:
            client.call("stop_search", {"token": token})
        except BridgeError as exc:
            print(f"Warning: failed stopping search {token}: {exc}", file=sys.stderr)

    filtered = all_results
    if args.flac_only:
        filtered = [
            r for r in all_results if str(r.get("virtual_path", "")).lower().endswith(".flac")
        ]

    total = len(all_results)
    shown = filtered[: args.limit]
    print(
        f"Collected {total} results"
        + (f" ({len(filtered)} FLAC)" if args.flac_only else "")
        + f"; showing {len(shown)}:"
    )

    for idx, item in enumerate(shown, start=1):
        user = item.get("username", "")
        meta = format_audio_meta(item)
        size = format_size(item.get("size", 0))
        slots = "free" if item.get("free_slots") else "busy"
        queue = item.get("queue_length", 0)
        locked = " [locked]" if item.get("locked") else ""
        path = item.get("virtual_path", "")
        print(f"{idx:>3}. {user} | {meta} | {size} | q={queue} ({slots}){locked} | {path}")

    return 0


def cmd_download_file(client, args):
    params = {
        "username": args.user,
        "virtual_path": args.path,
        "size": args.size,
    }
    if args.dest:
        params["destination_dir"] = args.dest

    res = client.call("download_file", params)
    print(json.dumps(res, indent=2))

    if not args.watch:
        return 0

    key = res["key"]
    deadline = time.monotonic() + args.timeout
    last_line = None

    while time.monotonic() < deadline:
        listing = client.call("transfers", {"active_only": False})
        transfers = listing.get("transfers") or []
        match = next((t for t in transfers if t.get("key") == key), None)
        if match is None:
            print("Waiting for transfer to appear...")
        else:
            status = str(match.get("status", ""))
            pct = float(match.get("progress", 0.0)) * 100.0
            transferred = format_size(match.get("transferred_bytes", 0))
            size = format_size(match.get("size", 0))
            speed = format_size(match.get("speed", 0))
            line = f"[{status}] {pct:5.1f}% ({transferred} / {size}) {speed}/s q={match.get('queue_position', 0)}"
            if line != last_line:
                print(line)
                last_line = line

            status_lower = status.lower()
            if status_lower == "finished":
                local_path = match.get("local_path")
                if local_path:
                    print(f"Completed: {local_path}")
                return 0
            if any(word in status_lower for word in TERMINAL_ERROR_KEYWORDS):
                print(f"Transfer ended with status: {status}", file=sys.stderr)
                return 1
        time.sleep(0.5)

    print(f"Timed out waiting for transfer after {args.timeout:g}s", file=sys.stderr)
    return 1


def cmd_download_folder(client, args):
    params = {
        "username": args.user,
        "folder_path": args.folder,
    }
    if args.dest:
        params["destination_dir"] = args.dest

    res = client.call("download_folder", params)
    print(json.dumps(res, indent=2))
    return 0


def cmd_transfers(client, args):
    res = client.call("transfers", {"active_only": args.active})
    transfers = res.get("transfers") or []
    if not transfers:
        print("No transfers.")
        return 0

    for t in transfers:
        pct = float(t.get("progress", 0.0)) * 100.0
        transferred = format_size(t.get("transferred_bytes", 0))
        size = format_size(t.get("size", 0))
        speed = format_size(t.get("speed", 0))
        print(
            f"[{t.get('status')}] {pct:5.1f}% ({transferred}/{size}) {speed}/s "
            f"q={t.get('queue_position', 0)} | {t.get('username')} | {t.get('virtual_path')}"
        )
    return 0


def cmd_transfer_action(client, method, args):
    res = client.call(method, {"username": args.user, "virtual_path": args.path})
    print(json.dumps(res, indent=2))
    return 0


def build_parser():
    parser = argparse.ArgumentParser(
        description="CLI test client for the Hush Nicotine+ bridge plugin."
    )
    parser.add_argument(
        "--socket",
        default=os.environ.get("HUSH_BRIDGE_SOCKET") or DEFAULT_SOCKET_PATH,
        help=f"Path to bridge Unix socket (default: {DEFAULT_SOCKET_PATH})",
    )

    sub = parser.add_subparsers(dest="command", required=True)

    p_status = sub.add_parser("status", help="Query bridge and Nicotine+ status")
    p_status.set_defaults(func=cmd_status)

    p_search = sub.add_parser("search", help="Run a global search and print results")
    p_search.add_argument("query", help="Search query string")
    p_search.add_argument("--wait", type=float, default=5.0, help="Seconds to collect results")
    p_search.add_argument("--limit", type=int, default=20, help="Max results to display")
    p_search.add_argument("--flac-only", action="store_true", help="Only show .flac files")
    p_search.set_defaults(func=cmd_search)

    p_dl_file = sub.add_parser("download-file", help="Enqueue a single file download")
    p_dl_file.add_argument("--user", required=True, help="Soulseek username")
    p_dl_file.add_argument("--path", required=True, help="Remote virtual file path")
    p_dl_file.add_argument("--dest", default=None, help="Destination directory override")
    p_dl_file.add_argument("--size", type=int, default=0, help="Expected file size in bytes")
    p_dl_file.add_argument("--watch", action="store_true", help="Poll progress until finished")
    p_dl_file.add_argument(
        "--timeout", type=float, default=300.0, help="Watch timeout in seconds (default: 300)"
    )
    p_dl_file.set_defaults(func=cmd_download_file)

    p_dl_folder = sub.add_parser("download-folder", help="Enqueue a folder download")
    p_dl_folder.add_argument("--user", required=True, help="Soulseek username")
    p_dl_folder.add_argument("--folder", required=True, help="Remote virtual folder path")
    p_dl_folder.add_argument("--dest", default=None, help="Destination directory override")
    p_dl_folder.set_defaults(func=cmd_download_folder)

    p_transfers = sub.add_parser("transfers", help="List downloads")
    p_transfers.add_argument("--active", action="store_true", help="Exclude finished transfers")
    p_transfers.set_defaults(func=cmd_transfers)

    for cmd_name, method, help_text in (
        ("pause", "pause_download", "Pause a download"),
        ("retry", "retry_download", "Retry a download"),
        ("cancel", "cancel_download", "Cancel/clear a download"),
    ):
        p_act = sub.add_parser(cmd_name, help=help_text)
        p_act.add_argument("--user", required=True, help="Soulseek username")
        p_act.add_argument("--path", required=True, help="Remote virtual file path")
        p_act.set_defaults(func=lambda client, args, m=method: cmd_transfer_action(client, m, args))

    return parser


def main():
    parser = build_parser()
    args = parser.parse_args()
    client = BridgeClient(args.socket)
    try:
        return args.func(client, args)
    except BridgeError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
