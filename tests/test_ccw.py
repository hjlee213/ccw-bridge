import importlib.machinery
import importlib.util
import io
import subprocess
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parent.parent
CCW_PATH = str(REPO_ROOT / "bin" / "ccw")

loader = importlib.machinery.SourceFileLoader("ccw_mod", CCW_PATH)
spec = importlib.util.spec_from_loader("ccw_mod", loader)
ccw = importlib.util.module_from_spec(spec)
loader.exec_module(ccw)


class TestCCW(unittest.TestCase):
    def test_claude_rules_conversion(self):
        self.assertEqual(ccw.claude_rules("command(npm install)"), ["Bash(npm install:*)"])
        self.assertEqual(ccw.claude_rules("write_file(src/a.py)"), ["Write(src/a.py)", "Edit(src/a.py)"])
        self.assertEqual(ccw.claude_rules("read_file(*)"), ["Read"])
        self.assertEqual(ccw.claude_rules("Bash(pytest:*)"), ["Bash(pytest:*)"])

    def test_parse_worker_status(self):
        self.assertEqual(ccw.parse_worker_status("- STATUS: DONE\n- SUMMARY: ok"), "DONE")
        self.assertEqual(ccw.parse_worker_status("**STATUS**: PARTIAL"), "PARTIAL")
        self.assertEqual(ccw.parse_worker_status("## STATUS: blocked\n"), "BLOCKED")
        self.assertIsNone(ccw.parse_worker_status("All good!"))

    def test_format_stdout_report_under_cap_and_full(self):
        txt = "- STATUS: DONE\n- SUMMARY: short"
        out, trunc = ccw.format_stdout_report(txt, "/tmp/result.md", 4000)
        self.assertFalse(trunc)
        self.assertEqual(out, txt)

        big = "x" * 6000
        out_full, trunc_full = ccw.format_stdout_report(big, "/tmp/result.md", 0)
        self.assertFalse(trunc_full)
        self.assertEqual(out_full, big)

    def test_format_stdout_report_section_aware(self):
        report = (
            "- STATUS: DONE\n"
            "- SUMMARY: " + ("summary line\n" * 60) +
            "- FILES: " + ("bin/ccw\n" * 80) +
            "- VERIFIED: pytest -q -> 10 passed\n"
            "- DECISIONS: " + ("decision detail\n" * 80) +
            "- RISKS/OPEN: none\n"
        )
        out, trunc = ccw.format_stdout_report(report, "/tmp/r.md", 1200)
        self.assertTrue(trunc)
        self.assertIn("STATUS: DONE", out)
        self.assertIn("VERIFIED: pytest -q -> 10 passed", out)
        self.assertIn("RISKS/OPEN: none", out)
        self.assertIn("/tmp/r.md", out)
        self.assertLessEqual(len(out), 1500)

    def test_format_stdout_report_head_tail_fallback(self):
        lines = [f"line {i:04d} " + ("a" * 40) for i in range(200)]
        report = "\n".join(lines)
        out, trunc = ccw.format_stdout_report(report, "/tmp/r2.md", 1000)
        self.assertTrue(trunc)
        self.assertIn("line 0000", out)
        self.assertIn("line 0199", out)
        self.assertIn("/tmp/r2.md", out)
        self.assertIn("omitted middle", out)

    def test_git_baseline_dirty_and_untracked(self):
        with tempfile.TemporaryDirectory() as td:
            def git(*args):
                subprocess.run(
                    ["git", "-C", td, *args],
                    check=True,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )

            git("init")
            git("config", "user.email", "t@example.com")
            git("config", "user.name", "Test")
            (Path(td) / "a.txt").write_text("one\ntwo\n")
            (Path(td) / "pre.txt").write_text("pre\n")
            git("add", ".")
            git("commit", "-m", "init")

            # Make repo dirty before worker starts
            (Path(td) / "pre.txt").write_text("pre-dirty\n")
            base = ccw.capture_git_baseline(td)
            self.assertTrue(base["is_git"])
            self.assertTrue(base["dirty"])

            # No changes yet -> diff=none [base=dirty]
            d0 = ccw.compute_git_diff_summary(td, base)
            self.assertEqual(d0["changed_files"], [])
            self.assertIn("none", d0["summary"])
            self.assertIn("base=dirty", d0["summary"])

            # Worker modifies a.txt and adds new.txt (leaves pre.txt untouched)
            (Path(td) / "a.txt").write_text("one\ntwo\nthree\n")
            (Path(td) / "new.txt").write_text("hello\n")
            d1 = ccw.compute_git_diff_summary(td, base)
            self.assertEqual(d1["changed_files"], ["a.txt", "new.txt"])
            self.assertNotIn("pre.txt", d1["changed_files"])
            self.assertIn("base=dirty", d1["summary"])
            self.assertIn("1 untracked", d1["summary"])
            self.assertTrue(any("a.txt (+1/-0)" in ln for ln in d1["file_lines"]))
            self.assertTrue(any("?? new.txt (new)" in ln for ln in d1["file_lines"]))

    def test_non_git_dir(self):
        with tempfile.TemporaryDirectory() as td:
            base = ccw.capture_git_baseline(td)
            self.assertFalse(base["is_git"])
            d = ccw.compute_git_diff_summary(td, base)
            self.assertIn("n/a", d["summary"])

    def test_run_verify_pass_fail_timeout(self):
        with tempfile.TemporaryDirectory() as td, tempfile.TemporaryDirectory() as state_td:
            orig_state = ccw.STATE_DIR
            ccw.STATE_DIR = Path(state_td)
            try:
                (ccw.STATE_DIR / "s1").mkdir(parents=True)
                meta = {"id": "s1", "cwd": td}

                v_pass = ccw.run_verify(meta, "echo ok && exit 0", 10, bwrap_bin=None)
                self.assertEqual(v_pass["status"], "PASS")
                self.assertEqual(v_pass["rc"], 0)
                self.assertTrue(Path(v_pass["log_path"]).exists())

                v_fail = ccw.run_verify(meta, "printf '\\033[31mBOOM\\033[0m\\n'; exit 2", 10, bwrap_bin=None)
                self.assertEqual(v_fail["status"], "FAIL")
                self.assertEqual(v_fail["rc"], 2)
                self.assertEqual(v_fail["tail"], ["BOOM"])

                v_to = ccw.run_verify(meta, "sleep 5", 1, bwrap_bin=None)
                self.assertEqual(v_to["status"], "TIMEOUT")
            finally:
                ccw.STATE_DIR = orig_state

    def test_compute_verdict(self):
        diff_ok = {"is_git": True, "changed_files": ["a.py"], "head_changed": False}
        diff_empty = {"is_git": True, "changed_files": [], "head_changed": False}
        v_pass = {"status": "PASS"}
        v_fail = {"status": "FAIL"}

        self.assertEqual(ccw.compute_verdict("work", "completed", [], "DONE", diff_ok, v_pass), "ACCEPT")
        self.assertIn("MISMATCH", ccw.compute_verdict("work", "completed", [], "DONE", diff_ok, v_fail))
        self.assertTrue(ccw.compute_verdict("work", "completed", [], "DONE", diff_ok, None).startswith("REVIEW"))
        self.assertTrue(ccw.compute_verdict("work", "completed", [], "DONE", diff_empty, v_pass).startswith("REVIEW"))
        self.assertTrue(ccw.compute_verdict("work", "completed", [], "BLOCKED", diff_ok, v_pass).startswith("RESUME"))
        self.assertIsNone(ccw.compute_verdict("chat", "completed", [], "DONE", None, None))

    def test_run_session_diff_before_verify(self):
        with tempfile.TemporaryDirectory() as td, tempfile.TemporaryDirectory() as state_td:
            subprocess.run(["git", "-C", td, "init"], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.run(["git", "-C", td, "config", "user.email", "t@e.com"], check=True)
            subprocess.run(["git", "-C", td, "config", "user.name", "T"], check=True)
            (Path(td) / "app.py").write_text("x = 1\n")
            subprocess.run(["git", "-C", td, "add", "."], check=True)
            subprocess.run(["git", "-C", td, "commit", "-m", "init"], check=True, stdout=subprocess.DEVNULL)

            orig_state = ccw.STATE_DIR
            ccw.STATE_DIR = Path(state_td)
            try:
                meta = {
                    "id": "e2e-1",
                    "backend": "claude",
                    "model": "haiku",
                    "effort": "high",
                    "mode": "work",
                    "cwd": td,
                    "claude_session_id": "cs-1",
                    "allow": [],
                    "deny": [],
                    "turns": 0,
                    "cost_usd": 0.0,
                    "status": "new",
                }

                def fake_turn(m, prompt, resume, role_prompt, log, bwrap_bin=None):
                    (Path(td) / "app.py").write_text("x = 2\n")
                    res = {
                        "result": "- STATUS: DONE\n- SUMMARY: updated x\n- FILES: app.py\n- VERIFIED: ok",
                        "num_turns": 2,
                        "duration_ms": 1200,
                        "total_cost_usd": 0.01,
                        "terminal_reason": "completed",
                    }
                    return res, None, None, "", "", 0, False

                buf = io.StringIO()
                with mock.patch.object(ccw, "find_claude", return_value="/bin/true"), \
                     mock.patch.object(ccw, "run_turn", side_effect=fake_turn), \
                     redirect_stdout(buf):
                    ccw.run_session(
                        meta,
                        "update x",
                        resume=False,
                        no_bwrap=True,
                        # Verify creates a side-effect file; must NOT appear in [ccw] diff:
                        verify_cmd="touch verify_cache.tmp && python3 -c 'import app; assert app.x == 2'",
                        verify_timeout=10,
                    )

                out = buf.getvalue()
                diff_block = "\n".join(
                    ln for ln in out.splitlines()
                    if ln.startswith("[ccw] diff:") or ln.startswith("[ccw]   ")
                )
                self.assertIn("[ccw] diff: 1 file (+1/-1)", out)
                self.assertNotIn("verify_cache.tmp", diff_block)
                self.assertIn("[ccw] verify: PASS", out)
                self.assertIn("[ccw] verdict: ACCEPT", out)
            finally:
                ccw.STATE_DIR = orig_state


if __name__ == "__main__":
    unittest.main(verbosity=2)
