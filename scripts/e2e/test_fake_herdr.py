"""假 herdr 的自測(只用標準函式庫):python3 -I scripts/e2e/test_fake_herdr.py"""
import base64
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
FAKE = os.path.join(HERE, "fake-herdr.py")


class Connection:
    def __init__(self, path):
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.settimeout(5)
        self.sock.connect(path)
        self.reader = self.sock.makefile("r", encoding="utf-8")

    def request(self, method, params=None, request_id="t:1"):
        line = json.dumps({"id": request_id, "method": method, "params": params or {}})
        self.sock.sendall((line + "\n").encode())
        return json.loads(self.reader.readline())

    def read_line(self):
        return json.loads(self.reader.readline())


class FakeHerdrServer(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.mkdtemp(prefix="fh")
        self.socket_path = os.path.join(self.directory, "herdr.sock")
        self.log_path = os.path.join(self.directory, "log.ndjson")
        self.process = subprocess.Popen(
            [sys.executable, "-I", FAKE, "serve", "--socket", self.socket_path, "--log", self.log_path])
        deadline = time.time() + 5
        while not os.path.exists(self.socket_path):
            self.assertLess(time.time(), deadline, "假 herdr 沒有開 socket")
            time.sleep(0.02)

    def tearDown(self):
        self.process.terminate()
        self.process.wait(5)

    def test_ping_reports_the_recorded_herdr_version(self):
        reply = Connection(self.socket_path).request("ping")
        self.assertEqual(reply["id"], "t:1")
        self.assertEqual(reply["result"]["type"], "pong")
        self.assertEqual(reply["result"]["version"], "0.9.5")

    def test_snapshot_lists_agents_with_claude_sessions(self):
        reply = Connection(self.socket_path).request("session.snapshot")
        panes = {pane["pane_id"]: pane for pane in reply["result"]["snapshot"]["panes"]}
        self.assertEqual(panes["w1:p6"]["agent_status"], "idle")
        self.assertEqual(panes["w1:pB"]["agent"], "claude")

    def test_snapshot_agents_carry_the_session_the_service_matches_transcripts_with(self):
        reply = Connection(self.socket_path).request("session.snapshot")
        agents = {agent["pane_id"]: agent for agent in reply["result"]["snapshot"]["agents"]}
        self.assertEqual(agents["w1:p6"]["agent_session"]["value"], "00000000-0000-0000-0000-000000000001")
        self.assertEqual(agents["w1:p6"]["agent"], "claude")

    def test_send_text_changes_the_screen_and_status_and_pushes_an_event(self):
        subscriber = Connection(self.socket_path)
        started = subscriber.request(
            "events.subscribe",
            {"subscriptions": [{"type": "pane.agent_status_changed", "pane_id": "w1:p6"}]})
        self.assertEqual(started["result"]["type"], "subscription_started")

        sent = Connection(self.socket_path).request("pane.send_text", {"pane_id": "w1:p6", "text": "你好 e2e"})
        self.assertEqual(sent["result"]["type"], "ok")

        event = subscriber.read_line()
        self.assertEqual(event["event"], "pane.agent_status_changed")
        self.assertEqual(event["data"]["pane_id"], "w1:p6")
        self.assertEqual(event["data"]["agent_status"], "working")
        screen = Connection(self.socket_path).request("pane.read", {"pane_id": "w1:p6"})
        self.assertIn("你好 e2e", screen["result"]["read"]["text"])

    def test_agent_status_subscription_without_pane_is_rejected_like_herdr(self):
        reply = Connection(self.socket_path).request(
            "events.subscribe", {"subscriptions": [{"type": "pane.agent_status_changed"}]})
        self.assertEqual(reply["error"]["code"], "invalid_request")

    def test_unknown_method_is_an_invalid_request(self):
        reply = Connection(self.socket_path).request("no.such.method")
        self.assertEqual(reply["error"]["code"], "invalid_request")


class FakeHerdrTerminal(unittest.TestCase):
    def run_cli(self, stdin_lines, target="w1:p6"):
        command = [sys.executable, "-I", FAKE, "terminal", "session", "control", target, "--cols", "40", "--rows", "12"]
        done = subprocess.run(command, input="".join(line + "\n" for line in stdin_lines), capture_output=True, text=True, timeout=10)
        return done, [json.loads(line) for line in done.stdout.splitlines()]

    def test_first_frame_is_full_and_release_closes(self):
        done, lines = self.run_cli([json.dumps({"type": "terminal.release"})])
        self.assertEqual(done.returncode, 0)
        self.assertEqual(lines[0]["type"], "terminal.frame")
        self.assertTrue(lines[0]["full"])
        self.assertEqual((lines[0]["width"], lines[0]["height"]), (40, 12))
        self.assertEqual(lines[-1], {"type": "terminal.closed", "reason": "detached"})

    def test_input_is_echoed_as_a_frame(self):
        _, lines = self.run_cli([json.dumps({"type": "terminal.input", "text": "echo-e2e"}), json.dumps({"type": "terminal.release"})])
        echoed = [base64.b64decode(line["bytes"]).decode() for line in lines if line["type"] == "terminal.frame"]
        self.assertTrue(any("echo-e2e" in text for text in echoed), echoed)

    def test_base64_bytes_input_is_echoed_as_a_frame(self):
        encoded = base64.b64encode("bytes-e2e".encode()).decode()
        _, lines = self.run_cli([json.dumps({"type": "terminal.input", "bytes": encoded}), json.dumps({"type": "terminal.release"})])
        echoed = [base64.b64decode(line["bytes"]).decode() for line in lines if line["type"] == "terminal.frame"]
        self.assertTrue(any("bytes-e2e" in text for text in echoed), echoed)


if __name__ == "__main__":
    unittest.main()
