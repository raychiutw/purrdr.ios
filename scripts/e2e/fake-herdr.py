#!/usr/bin/env python3
"""端到端測試用的假 herdr(只用標準函式庫,回應形狀取自 purrdr.host fixtures/herdr-0.9.5)。

  fake-herdr.py serve --socket <路徑> [--log <檔>]            herdr 的 API socket(NDJSON,一行請求一行回應)
  fake-herdr.py terminal session control|observe <target> --cols N --rows N [--takeover]   herdr CLI 的終端機子命令

真主機服務以環境變數 HERDR_SOCKET_PATH 連 socket,並從 PATH 找名為 herdr 的執行檔(由測試放 wrapper)。
"""
import base64
import json
import os
import socketserver
import sys
import threading
import time

VERSION = "0.9.5"
PROTOCOL = 22
SESSIONS = {"w1:p6": "00000000-0000-0000-0000-000000000001", "w1:pB": "00000000-0000-0000-0000-000000000003"}
CWDS = {"w1:p6": "/Users/demo/Projects/garden-journal", "w1:pB": "/Users/demo/Projects/recipe-box"}


class World:
    """假 herdr 的狀態:各 pane 的狀態與畫面、事件訂閱。"""

    def __init__(self, log_path):
        self.lock = threading.Lock()
        self.log_path = log_path
        self.status = {"w1:p6": "idle", "w1:pB": "idle"}
        self.screen = {pane: ["❯ ready"] for pane in SESSIONS}
        self.subscribers = []

    def log(self, request):
        if self.log_path:
            with self.lock, open(self.log_path, "a", encoding="utf-8") as handle:
                handle.write(json.dumps(request, ensure_ascii=False) + "\n")

    def snapshot(self):
        panes = []
        for pane_id, session in SESSIONS.items():
            panes.append({
                "pane_id": pane_id, "terminal_id": "term_" + pane_id.replace(":", ""), "workspace_id": "w1",
                "tab_id": "w1:t" + pane_id[-1], "focused": False, "cwd": CWDS[pane_id], "foreground_cwd": CWDS[pane_id],
                "agent": "claude", "terminal_title": "✳ " + pane_id, "terminal_title_stripped": pane_id,
                "agent_status": self.status[pane_id],
                "agent_session": {"source": "herdr:claude", "agent": "claude", "kind": "id", "value": session},
                "scroll": {"offset_from_bottom": 0, "max_offset_from_bottom": 0, "viewport_rows": 32}, "revision": 1,
            })
        tabs = [{"tab_id": "w1:t" + p[-1], "workspace_id": "w1", "number": i + 1, "label": str(i + 1), "focused": False,
                 "pane_count": 1, "agent_status": self.status[p]} for i, p in enumerate(SESSIONS)]
        workspaces = [{"workspace_id": "w1", "number": 1, "label": "garden-journal", "focused": True, "pane_count": len(panes),
                       "tab_count": len(tabs), "active_tab_id": tabs[0]["tab_id"], "agent_status": "idle"}]
        layouts = [{"workspace_id": "w1", "tab_id": tab["tab_id"], "zoomed": False, "area": {"x": 0, "y": 0, "width": 164, "height": 32},
                    "focused_pane_id": pane["pane_id"],
                    "panes": [{"pane_id": pane["pane_id"], "focused": True, "rect": {"x": 0, "y": 0, "width": 164, "height": 32}}],
                    "splits": []} for tab, pane in zip(tabs, panes)]
        # agents 是 herdr 另外列出的 agent 清單:主機服務靠它比對對話紀錄的 session,app 的 Agent 列表也讀它。
        agents = [{key: pane[key] for key in ("terminal_id", "agent", "terminal_title", "terminal_title_stripped", "agent_status",
                                               "agent_session", "workspace_id", "tab_id", "pane_id", "focused", "cwd", "foreground_cwd", "revision")}
                  for pane in panes]
        return {"version": VERSION, "protocol": PROTOCOL, "focused_workspace_id": "w1", "focused_tab_id": tabs[0]["tab_id"],
                "focused_pane_id": panes[0]["pane_id"], "workspaces": workspaces, "tabs": tabs, "panes": panes, "layouts": layouts,
                "agents": agents}

    def push(self, pane_id, new_status):
        self.status[pane_id] = new_status
        line = {"event": "pane.agent_status_changed",
                "data": {"agent": "claude", "agent_status": new_status, "pane_id": pane_id, "workspace_id": "w1"}}
        for subscriber in list(self.subscribers):
            if pane_id in subscriber["panes"] or "*" in subscriber["panes"]:
                try:
                    subscriber["write"](line)
                except OSError:
                    self.subscribers.remove(subscriber)


def error(code, message):
    return {"error": {"code": code, "message": message}}


class Handler(socketserver.StreamRequestHandler):
    def write(self, value):
        with self.write_lock:
            self.wfile.write((json.dumps(value, ensure_ascii=False) + "\n").encode())
            self.wfile.flush()

    def handle(self):
        self.write_lock = threading.Lock()
        world = self.server.world
        for raw in self.rfile:
            request = json.loads(raw)
            world.log(request)
            reply = self.dispatch(world, request)
            reply["id"] = request.get("id")
            self.write(reply)

    def dispatch(self, world, request):
        method, params = request.get("method"), request.get("params") or {}
        pane_id = params.get("pane_id")
        if method == "ping":
            return {"result": {"type": "pong", "version": VERSION, "protocol": PROTOCOL, "capabilities": {"health_check": True}}}
        if method == "session.snapshot":
            return {"result": {"type": "session_snapshot", "snapshot": world.snapshot()}}
        if method in ("pane.read", "pane.send_text", "pane.send_keys") and pane_id not in SESSIONS:
            return error("pane_not_found", "pane " + str(pane_id) + " not found")
        if method == "pane.read":
            text = "\n".join(world.screen[pane_id]) + "\n"
            return {"result": {"type": "pane_read", "read": {"pane_id": pane_id, "workspace_id": "w1", "source": "visible",
                                                              "format": "text", "text": text, "revision": 0, "truncated": False}}}
        if method == "pane.send_text":
            world.screen[pane_id].append(params.get("text", ""))
            world.push(pane_id, "working")
            return {"result": {"type": "ok"}}
        if method == "pane.send_keys":
            if "Enter" in (params.get("keys") or []) and world.status[pane_id] == "working":
                world.push(pane_id, "idle")
            return {"result": {"type": "ok"}}
        if method == "events.subscribe":
            panes = []
            for entry in params.get("subscriptions") or []:
                if entry.get("type") == "pane.agent_status_changed" and not entry.get("pane_id"):
                    return error("invalid_request", "invalid request: missing field `pane_id`")
                panes.append(entry.get("pane_id") or "*")
            world.subscribers.append({"panes": panes, "write": self.write})
            return {"result": {"type": "subscription_started"}}
        return error("invalid_request", "unknown variant `" + str(method) + "`")


def serve(socket_path, log_path):
    if os.path.exists(socket_path):
        os.unlink(socket_path)

    # 類別在這裡才建立:Windows 的標準函式庫沒有 UnixStreamServer,但 terminal 子命令仍要能在那裡跑。
    class Server(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
        daemon_threads = True

    server = Server(socket_path, Handler)
    server.world = World(log_path)
    server.serve_forever()


def frame(seq, columns, rows, text, full):
    return {"type": "terminal.frame", "seq": seq, "width": columns, "height": rows, "full": full, "encoding": "ansi",
            "bytes": base64.b64encode(text.encode()).decode()}


def terminal(arguments):
    """`terminal session control|observe <target> --cols N --rows N`:先送整張畫面,輸入以 frame 回聲,release 或 EOF 結束。"""
    mode, target = arguments[2], arguments[3]
    columns, rows = int(arguments[arguments.index("--cols") + 1]), int(arguments[arguments.index("--rows") + 1])
    if target not in SESSIONS:
        print("herdr: pane not found", file=sys.stderr)
        return 3
    out = sys.stdout
    seq = 1
    out.write(json.dumps(frame(seq, columns, rows, "\x1b[2J\x1b[1;1H$ ready", True)) + "\n")
    out.flush()
    if mode == "observe":
        time.sleep(3600)
        return 0
    for raw in sys.stdin:
        message = json.loads(raw)
        if message.get("type") == "terminal.release":
            break
        if message.get("type") == "terminal.input":
            seq += 1
            # herdr 的 control 輸入是 base64 的 bytes(主機服務原樣轉送);舊版錄製用 text。
            typed = base64.b64decode(message["bytes"]).decode() if "bytes" in message else message.get("text", "")
            out.write(json.dumps(frame(seq, columns, rows, typed, False), ensure_ascii=False) + "\n")
            out.flush()
    out.write(json.dumps({"type": "terminal.closed", "reason": "detached"}) + "\n")
    out.flush()
    return 0


def main(arguments):
    # herdr CLI 的全域選項 --session <名稱> 放在子命令前,這裡忽略。
    if "--session" in arguments:
        index = arguments.index("--session")
        arguments = arguments[:index] + arguments[index + 2:]
    if arguments and arguments[0] == "serve":
        socket_path = arguments[arguments.index("--socket") + 1]
        log_path = arguments[arguments.index("--log") + 1] if "--log" in arguments else None
        serve(socket_path, log_path)
        return 0
    if arguments and arguments[0] == "terminal":
        return terminal(arguments)
    print("usage: fake-herdr.py serve --socket <path> | terminal session control <target> --cols N --rows N", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
