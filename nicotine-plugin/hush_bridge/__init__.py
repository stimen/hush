"""Hush Bridge plugin for Nicotine+ 3.3.10.

Exposes a local-only AF_UNIX NDJSON server (mode 0600) so Hush can query
status, search the Soulseek network, enqueue file/folder downloads, and
monitor/control transfers without touching the network.
"""

import json
import os
import socket
import stat
import threading
import time

import pynicotine
from pynicotine.events import events
from pynicotine.pluginsystem import BasePlugin
from pynicotine.slskmessages import FileAttribute, UserStatus, increment_token
from pynicotine.transfers import TransferStatus

BRIDGE_VERSION = "0.1.0"
DEFAULT_SOCKET_PATH = "~/.local/share/nicotine/hush_bridge.sock"
MAX_RESULTS_PER_SEARCH = 5000
MAX_REQUEST_LINE_BYTES = 1024 * 1024  # 1 MiB


class Plugin(BasePlugin):
    """Local Unix-socket JSON bridge plugin for Hush."""

    def init(self):
        self._lock = threading.Lock()
        self._searches = {}
        self._server_sock = None
        self._stop_event = threading.Event()
        self._server_thread = None
        self._sock_path = os.path.expanduser(
            os.environ.get("HUSH_BRIDGE_SOCKET") or DEFAULT_SOCKET_PATH
        )
        self._owns_socket = False
        self._event_connected = False
        self._large_folder_event_connected = False
        self._pending_folders = set()
        self._stopped = False

    def loaded_notification(self):
        with self._lock:
            self._stopped = False
            self._stop_event.clear()
            if not self._event_connected:
                events.connect("file-search-response", self._on_search_response)
                self._event_connected = True
            if not self._large_folder_event_connected:
                events.connect("download-large-folder", self._on_download_large_folder)
                self._large_folder_event_connected = True

        self._start_server()

    def disable(self):
        self._shutdown()

    def shutdown_notification(self):
        self._shutdown()

    def _shutdown(self):
        with self._lock:
            if self._stopped:
                return
            self._stopped = True
            self._stop_event.set()
            server_sock = self._server_sock
            self._server_sock = None
            server_thread = self._server_thread
            self._server_thread = None
            owns_socket = self._owns_socket
            self._owns_socket = False
            event_connected = self._event_connected
            self._event_connected = False
            large_folder_event_connected = self._large_folder_event_connected
            self._large_folder_event_connected = False

        if event_connected:
            try:
                events.disconnect("file-search-response", self._on_search_response)
            except Exception as exc:  # noqa: BLE001
                self.log(f"Hush Bridge: failed disconnecting event: {exc}")

        if large_folder_event_connected:
            try:
                events.disconnect("download-large-folder", self._on_download_large_folder)
            except Exception as exc:  # noqa: BLE001
                self.log(f"Hush Bridge: failed disconnecting large-folder event: {exc}")

        if server_sock is not None:
            try:
                server_sock.close()
            except OSError:
                pass

        if server_thread is not None and server_thread is not threading.current_thread():
            server_thread.join(timeout=2.0)

        if owns_socket:
            try:
                os.unlink(self._sock_path)
            except FileNotFoundError:
                pass
            except OSError as exc:
                self.log(f"Hush Bridge: failed unlinking socket {self._sock_path}: {exc}")

        with self._lock:
            self._searches.clear()
            self._pending_folders.clear()

    def _start_server(self):
        parent_dir = os.path.dirname(self._sock_path)
        if parent_dir:
            try:
                os.makedirs(parent_dir, exist_ok=True)
            except OSError as exc:
                self.log(f"Hush Bridge: failed creating socket directory {parent_dir}: {exc}")
                return

        # Check for an existing file/socket at the path without clobbering an active listener.
        try:
            st = os.lstat(self._sock_path)
        except FileNotFoundError:
            st = None
        except OSError as exc:
            self.log(f"Hush Bridge: failed inspecting socket path {self._sock_path}: {exc}")
            return

        if st is not None:
            if not stat.S_ISSOCK(st.st_mode):
                self.log(
                    f"Hush Bridge: refusing to overwrite non-socket file at {self._sock_path}"
                )
                return

            if self._is_socket_active(self._sock_path):
                self.log(
                    f"Hush Bridge: active listener already exists at {self._sock_path}; "
                    "not starting bridge"
                )
                return

            try:
                os.unlink(self._sock_path)
            except FileNotFoundError:
                pass
            except OSError as exc:
                self.log(f"Hush Bridge: failed removing stale socket {self._sock_path}: {exc}")
                return

        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            sock.bind(self._sock_path)
            os.chmod(self._sock_path, 0o600)
            sock.listen(8)
            sock.settimeout(0.5)
        except OSError as exc:
            sock.close()
            self.log(f"Hush Bridge: failed binding socket {self._sock_path}: {exc}")
            return

        with self._lock:
            if self._stopped:
                sock.close()
                try:
                    os.unlink(self._sock_path)
                except OSError:
                    pass
                return
            self._server_sock = sock
            self._owns_socket = True
            self._server_thread = threading.Thread(
                target=self._accept_loop,
                args=(sock,),
                name="hush-bridge-server",
                daemon=True,
            )
            self._server_thread.start()

        self.log(f"Hush Bridge listening on {self._sock_path}")

    @staticmethod
    def _is_socket_active(sock_path):
        probe = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        probe.settimeout(0.5)
        try:
            probe.connect(sock_path)
            return True
        except OSError:
            return False
        finally:
            probe.close()

    def _accept_loop(self, server_sock):
        while not self._stop_event.is_set():
            try:
                conn, _ = server_sock.accept()
            except socket.timeout:
                continue
            except OSError:
                break

            client_thread = threading.Thread(
                target=self._handle_client,
                args=(conn,),
                name="hush-bridge-client",
                daemon=True,
            )
            client_thread.start()

    def _handle_client(self, conn):
        try:
            conn.settimeout(30.0)
            with conn:
                rfile = conn.makefile("rb")
                while not self._stop_event.is_set():
                    try:
                        line = rfile.readline(MAX_REQUEST_LINE_BYTES)
                    except (socket.timeout, OSError):
                        break

                    if not line:
                        break

                    if len(line) >= MAX_REQUEST_LINE_BYTES and not line.endswith(b"\n"):
                        self._send_response(
                            conn,
                            {"id": None, "ok": False, "error": "Request line too large"},
                        )
                        break

                    raw = line.strip()
                    if not raw:
                        continue

                    try:
                        request = json.loads(raw.decode("utf-8"))
                    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
                        self._send_response(
                            conn,
                            {"id": None, "ok": False, "error": f"Invalid JSON: {exc}"},
                        )
                        continue

                    if not isinstance(request, dict):
                        self._send_response(
                            conn,
                            {"id": None, "ok": False, "error": "Request must be a JSON object"},
                        )
                        continue

                    req_id = request.get("id")
                    method = request.get("method")
                    params = request.get("params")
                    if params is None:
                        params = {}

                    if not isinstance(method, str) or not method:
                        self._send_response(
                            conn,
                            {"id": req_id, "ok": False, "error": "Missing or invalid 'method'"},
                        )
                        continue

                    if not isinstance(params, dict):
                        self._send_response(
                            conn,
                            {"id": req_id, "ok": False, "error": "'params' must be an object"},
                        )
                        continue

                    response = self._dispatch(req_id, method, params)
                    if not self._send_response(conn, response):
                        break
        except OSError:
            pass

    @staticmethod
    def _send_response(conn, payload):
        try:
            data = (json.dumps(payload, separators=(",", ":")) + "\n").encode("utf-8")
            conn.sendall(data)
            return True
        except OSError:
            return False

    def _call_main(self, fn, timeout=5.0):
        done = threading.Event()
        outcome = [None, None]

        def runner():
            try:
                outcome[0] = fn()
            except Exception as exc:  # noqa: BLE001
                outcome[1] = exc
            finally:
                done.set()

        events.invoke_main_thread(runner)
        if not done.wait(timeout=timeout):
            return None, TimeoutError(f"Main thread call timed out after {timeout}s")
        return outcome[0], outcome[1]

    def _dispatch(self, req_id, method, params):
        handlers = {
            "status": self._handle_status,
            "search": self._handle_search,
            "search_results": self._handle_search_results,
            "stop_search": self._handle_stop_search,
            "download_file": self._handle_download_file,
            "download_folder": self._handle_download_folder,
            "transfers": self._handle_transfers,
            "pause_download": self._handle_pause_download,
            "retry_download": self._handle_retry_download,
            "cancel_download": self._handle_cancel_download,
            "clear_finished": self._handle_clear_finished,
            "wishlist_list": self._handle_wishlist_list,
            "wishlist_add": self._handle_wishlist_add,
            "wishlist_remove": self._handle_wishlist_remove,
        }

        handler = handlers.get(method)
        if handler is None:
            return {"id": req_id, "ok": False, "error": f"Unknown method: {method}"}

        try:
            result = handler(params)
            return {"id": req_id, "ok": True, "result": result}
        except ValueError as exc:
            return {"id": req_id, "ok": False, "error": str(exc)}
        except Exception as exc:  # noqa: BLE001
            return {"id": req_id, "ok": False, "error": str(exc)}

    def _handle_status(self, _params):
        def query_status():
            login_status_val = self.core.users.login_status
            if login_status_val == UserStatus.ONLINE:
                login_status = "online"
            elif login_status_val == UserStatus.AWAY:
                login_status = "away"
            else:
                login_status = "offline"

            share_dbs = self.core.shares.share_dbs
            return {
                "bridge_version": BRIDGE_VERSION,
                "nicotine_version": pynicotine.__version__,
                "connected": login_status_val != UserStatus.OFFLINE,
                "login_status": login_status,
                "username": self.core.users.login_username or "",
                "sharing": {
                    "initialized": bool(self.core.shares.initialized),
                    "rescanning": bool(self.core.shares.rescanning),
                    "shared_files": len(share_dbs.get("public_files", {})),
                    "shared_folders": len(share_dbs.get("public_streams", {})),
                },
                "default_download_dir": self.core.downloads.get_default_download_folder(),
            }

        result, err = self._call_main(query_status)
        if err is not None:
            raise err
        return result

    def _handle_search(self, params):
        query = params.get("query")
        if not isinstance(query, str) or not query.strip():
            raise ValueError("'query' must be a non-empty string")
        query = query.strip()

        def start_search():
            self.core.search.token = increment_token(self.core.search.token)
            token = self.core.search.token
            search_req = self.core.search.add_search(query, mode="global")

            with self._lock:
                self._searches[token] = {
                    "query": query,
                    "results": [],
                    "created_at": time.time(),
                }

            self.core.search.do_global_search(search_req.term_transmitted)
            return {
                "token": token,
                "query": query,
                "transmitted": search_req.term_transmitted,
            }

        result, err = self._call_main(start_search)
        if err is not None:
            raise err
        return result

    def _on_search_response(self, msg):
        token = getattr(msg, "token", None)
        with self._lock:
            entry = self._searches.get(token)
            if entry is None:
                return
            current_count = len(entry["results"])
            remaining = MAX_RESULTS_PER_SEARCH - current_count
            if remaining <= 0:
                return

        parsed = []
        username = getattr(msg, "username", "")
        free_slots = bool(getattr(msg, "freeulslots", False))
        upload_speed = int(getattr(msg, "ulspeed", 0) or 0)
        queue_length = int(getattr(msg, "inqueue", 0) or 0)

        for file_list, locked in (
            (getattr(msg, "list", None), False),
            (getattr(msg, "privatelist", None), True),
        ):
            if not file_list:
                continue
            for item in file_list:
                if len(parsed) >= remaining:
                    break
                try:
                    _code, name, size, _ext, attrs = item
                except (TypeError, ValueError):
                    continue
                if not isinstance(attrs, dict):
                    attrs = {}
                parsed.append(
                    {
                        "username": username,
                        "free_slots": free_slots,
                        "upload_speed": upload_speed,
                        "queue_length": queue_length,
                        "virtual_path": name,
                        "size": int(size or 0),
                        "bitrate": attrs.get(FileAttribute.BITRATE),
                        "duration": attrs.get(FileAttribute.DURATION),
                        "vbr": (
                            bool(attrs.get(FileAttribute.VBR))
                            if FileAttribute.VBR in attrs
                            else None
                        ),
                        "sample_rate": attrs.get(FileAttribute.SAMPLE_RATE),
                        "bit_depth": attrs.get(FileAttribute.BIT_DEPTH),
                        "locked": locked,
                    }
                )
            if len(parsed) >= remaining:
                break

        if not parsed:
            return

        with self._lock:
            entry = self._searches.get(token)
            if entry is None:
                return
            space = MAX_RESULTS_PER_SEARCH - len(entry["results"])
            if space > 0:
                entry["results"].extend(parsed[:space])

    def _handle_search_results(self, params):
        token = params.get("token")
        if not isinstance(token, int) or isinstance(token, bool):
            raise ValueError("'token' must be an integer")

        offset = params.get("offset", 0)
        limit = params.get("limit", 500)
        if not isinstance(offset, int) or isinstance(offset, bool) or offset < 0:
            raise ValueError("'offset' must be a non-negative integer")
        if not isinstance(limit, int) or isinstance(limit, bool) or limit < 0:
            raise ValueError("'limit' must be a non-negative integer")

        with self._lock:
            entry = self._searches.get(token)
            if entry is None:
                raise ValueError(f"Unknown search token: {token}")
            results = entry["results"]
            total = len(results)
            page = list(results[offset : offset + limit])

        next_offset = offset + len(page)
        return {
            "token": token,
            "total": total,
            "next_offset": next_offset,
            "results": page,
        }

    def _handle_stop_search(self, params):
        token = params.get("token")
        if not isinstance(token, int) or isinstance(token, bool):
            raise ValueError("'token' must be an integer")

        def stop():
            self.core.search.remove_search(token)
            with self._lock:
                existed = self._searches.pop(token, None) is not None
            return {"token": token, "stopped": existed}

        result, err = self._call_main(stop)
        if err is not None:
            raise err
        return result

    def _handle_download_file(self, params):
        username = params.get("username")
        virtual_path = params.get("virtual_path")
        destination_dir = params.get("destination_dir")
        size = params.get("size", 0)

        if not isinstance(username, str) or not username:
            raise ValueError("'username' must be a non-empty string")
        if not isinstance(virtual_path, str) or not virtual_path:
            raise ValueError("'virtual_path' must be a non-empty string")
        if destination_dir is not None and not isinstance(destination_dir, str):
            raise ValueError("'destination_dir' must be a string")
        if not isinstance(size, int) or isinstance(size, bool) or size < 0:
            raise ValueError("'size' must be a non-negative integer")

        def enqueue():
            self.core.downloads.enqueue_download(
                username,
                virtual_path,
                folder_path=destination_dir,
                size=size,
            )
            dest = destination_dir or self.core.downloads.get_default_download_folder(username)
            return {
                "key": username + virtual_path,
                "username": username,
                "virtual_path": virtual_path,
                "destination_dir": dest,
            }

        result, err = self._call_main(enqueue)
        if err is not None:
            raise err
        return result

    def _on_download_large_folder(self, username, folder_path, num_files, callback, callback_args):
        with self._lock:
            requested = (username, folder_path) in self._pending_folders
            if requested:
                self._pending_folders.discard((username, folder_path))

        if requested and num_files <= 250 and callable(callback):
            try:
                callback(*callback_args)
            except Exception as exc:  # noqa: BLE001
                self.log(f"Hush Bridge: failed auto-confirming folder {folder_path}: {exc}")

    def _handle_download_folder(self, params):
        username = params.get("username")
        folder_path = params.get("folder_path")
        destination_dir = params.get("destination_dir")
        files = params.get("files")

        if not isinstance(username, str) or not username:
            raise ValueError("'username' must be a non-empty string")
        if not isinstance(folder_path, str) or not folder_path:
            raise ValueError("'folder_path' must be a non-empty string")
        if destination_dir is not None and not isinstance(destination_dir, str):
            raise ValueError("'destination_dir' must be a string")

        validated_files = []
        if files is not None:
            if not isinstance(files, list):
                raise ValueError("'files' must be a list")
            for entry in files:
                if not isinstance(entry, dict):
                    raise ValueError("each entry in 'files' must be an object")
                vp = entry.get("virtual_path")
                sz = entry.get("size", 0)
                if not isinstance(vp, str) or not vp:
                    raise ValueError("each file entry must have a non-empty 'virtual_path'")
                if not isinstance(sz, int) or isinstance(sz, bool) or sz < 0:
                    raise ValueError("each file entry 'size' must be a non-negative integer")
                validated_files.append({"virtual_path": vp, "size": sz})

        def enqueue():
            with self._lock:
                self._pending_folders.add((username, folder_path))

            self.core.downloads.enqueue_folder(
                username,
                folder_path,
                download_folder_path=destination_dir,
            )

            if validated_files:
                dest = self.core.downloads.get_folder_destination(
                    username,
                    folder_path,
                    download_folder_path=destination_dir,
                )
                for entry in validated_files:
                    self.core.downloads.enqueue_download(
                        username,
                        entry["virtual_path"],
                        folder_path=dest,
                        size=int(entry.get("size") or 0),
                    )
            else:
                dest = destination_dir or self.core.downloads.get_default_download_folder(username)

            return {
                "username": username,
                "folder_path": folder_path,
                "destination_dir": dest,
                "files_enqueued": len(validated_files),
            }

        result, err = self._call_main(enqueue)
        if err is not None:
            raise err
        return result

    def _handle_transfers(self, params):
        active_only = bool(params.get("active_only", False))

        def list_transfers():
            items = []
            for t in self.core.downloads.transfers.values():
                status = t.status
                if active_only and status == TransferStatus.FINISHED:
                    continue
                size = int(t.size or 0)
                transferred = int(t.current_byte_offset or 0)
                if status == TransferStatus.FINISHED:
                    progress = 1.0
                elif size > 0:
                    progress = min(1.0, max(0.0, transferred / size))
                else:
                    progress = 0.0

                items.append(
                    {
                        "key": t.username + t.virtual_path,
                        "username": t.username,
                        "virtual_path": t.virtual_path,
                        "folder_path": t.folder_path,
                        "status": status,
                        "size": size,
                        "transferred_bytes": transferred,
                        "progress": progress,
                        "speed": int(t.speed or 0),
                        "time_left": int(t.time_left or 0),
                        "queue_position": int(t.queue_position or 0),
                        "local_path": self.core.downloads.get_current_download_file_path(t),
                    }
                )
            return {"transfers": items}

        result, err = self._call_main(list_transfers)
        if err is not None:
            raise err
        return result

    def _get_transfer_and_act(self, params, action):
        username = params.get("username")
        virtual_path = params.get("virtual_path")
        if not isinstance(username, str) or not username:
            raise ValueError("'username' must be a non-empty string")
        if not isinstance(virtual_path, str) or not virtual_path:
            raise ValueError("'virtual_path' must be a non-empty string")

        key = username + virtual_path

        def perform():
            transfer = self.core.downloads.transfers.get(key)
            if transfer is None:
                raise ValueError(f"Transfer not found for {username}: {virtual_path}")
            action(transfer)
            return {"key": key, "username": username, "virtual_path": virtual_path}

        result, err = self._call_main(perform)
        if err is not None:
            raise err
        return result

    def _handle_pause_download(self, params):
        return self._get_transfer_and_act(
            params,
            lambda t: self.core.downloads.abort_downloads([t], status=TransferStatus.PAUSED),
        )

    def _handle_retry_download(self, params):
        return self._get_transfer_and_act(
            params,
            lambda t: self.core.downloads.retry_downloads([t]),
        )

    def _handle_cancel_download(self, params):
        return self._get_transfer_and_act(
            params,
            lambda t: self.core.downloads.clear_downloads([t]),
        )

    def _handle_clear_finished(self, _params):
        def clear():
            self.core.downloads.clear_downloads(statuses=[TransferStatus.FINISHED])
            return {"cleared": True}

        result, err = self._call_main(clear)
        if err is not None:
            raise err
        return result

    def _wishlist_snapshot(self):
        return {
            "items": list(self.config.sections["server"]["autosearch"]),
            "interval": int(self.core.search.wishlist_interval or 0),
        }

    def _handle_wishlist_list(self, _params):
        result, err = self._call_main(self._wishlist_snapshot)
        if err is not None:
            raise err
        return result

    def _handle_wishlist_add(self, params):
        query = params.get("query")
        if not isinstance(query, str) or not query.strip():
            raise ValueError("'query' must be a non-empty string")
        query = query.strip()

        def add():
            self.core.search.add_wish(query)
            return self._wishlist_snapshot()

        result, err = self._call_main(add)
        if err is not None:
            raise err
        return result

    def _handle_wishlist_remove(self, params):
        query = params.get("query")
        if not isinstance(query, str) or not query.strip():
            raise ValueError("'query' must be a non-empty string")
        query = query.strip()

        def remove():
            self.core.search.remove_wish(query)
            return self._wishlist_snapshot()

        result, err = self._call_main(remove)
        if err is not None:
            raise err
        return result
