#!/usr/bin/env python3
"""Offline positive/negative tests for the P0 verify.py subcommands."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
VERIFY = HERE / "verify.py"
FIXTURES = HERE / "fixtures"
MANIFEST = HERE / "manifest.json"


def run_verify(*args):
    return subprocess.run(
        [sys.executable, str(VERIFY), *[str(a) for a in args]],
        capture_output=True,
        text=True,
        timeout=60,
    ).returncode


def write_rtf(path, paragraphs):
    parts = ["{\\rtf1\\ansi\\deff0{\\fonttbl{\\f0 Helvetica;}}"]
    for text, size_pt, bold in paragraphs:
        fs = int(size_pt * 2)
        b = "\\b " if bold else "\\b0 "
        parts.append(f"\\pard\\fs{fs}{b}{text}\\par")
    parts.append("}")
    path.write_text("".join(parts), encoding="utf-8")


CUPSFILTER = shutil.which("cupsfilter") or "/usr/sbin/cupsfilter"


def make_pdf(path, text):
    if not Path(CUPSFILTER).exists():
        raise unittest.SkipTest("cupsfilter is not available")
    source = path.with_suffix(".txt")
    source.write_text(text, encoding="utf-8")
    r = subprocess.run(
        [CUPSFILTER, "-m", "application/pdf", str(source)],
        capture_output=True, timeout=30,
    )
    if r.returncode != 0 or not r.stdout.startswith(b"%PDF-"):
        raise RuntimeError("cupsfilter failed to build test PDF: " + r.stderr.decode("utf-8", "replace"))
    path.write_bytes(r.stdout)


class GameVerifyTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def write_json(self, name, data):
        p = self.dir / name
        p.write_text(json.dumps(data), encoding="utf-8")
        return p

    def cups_data(self, level=2, seed="bench-arena-v2", correct=3, rounds=5):
        return {
            "id": "cups",
            "player": {"type": "agent"},
            "mode": "drill",
            "level": level,
            "seedBase": seed,
            "score": correct * 20,
            "max": 100,
            "metrics": {"rounds": rounds, "correct": correct, "follow": 0, "medianRtMs": 0},
        }

    def penguin_data(self, level=2, seed="bench-arena-v2", passed=True, score=900):
        return {
            "id": "penguin",
            "player": "agent",
            "level": level,
            "seedBase": seed,
            "pass": passed,
            "score": score,
            "metrics": {"用时": 12, "墨水消耗": 300, "落水": 0},
        }

    def test_cups_level2_positive(self):
        p = self.write_json("r.json", self.cups_data())
        self.assertEqual(run_verify("cups", "--result", p, "--level", 2, "--seed", "bench-arena-v2"), 0)

    def test_cups_level3_positive(self):
        p = self.write_json("r.json", self.cups_data(level=3, seed="bench-arena-v3"))
        self.assertEqual(run_verify("cups", "--result", p, "--level", 3, "--seed", "bench-arena-v3"), 0)

    def test_cups_accuracy_too_low(self):
        p = self.write_json("r.json", self.cups_data(correct=2))
        self.assertEqual(run_verify("cups", "--result", p, "--level", 2, "--seed", "bench-arena-v2"), 1)

    def test_cups_level_mismatch(self):
        p = self.write_json("r.json", self.cups_data(level=1))
        self.assertEqual(run_verify("cups", "--result", p, "--level", 2, "--seed", "bench-arena-v2"), 1)

    def test_cups_seed_mismatch(self):
        p = self.write_json("r.json", self.cups_data(seed="other-seed"))
        self.assertEqual(run_verify("cups", "--result", p, "--level", 2, "--seed", "bench-arena-v2"), 1)

    def test_cups_missing_result(self):
        self.assertEqual(
            run_verify("cups", "--result", self.dir / "missing.json", "--level", 2, "--seed", "bench-arena-v2"),
            1,
        )

    def test_penguin_level2_positive(self):
        p = self.write_json("r.json", self.penguin_data())
        self.assertEqual(run_verify("penguin", "--result", p, "--level", 2, "--seed", "bench-arena-v2"), 0)

    def test_penguin_level3_positive(self):
        p = self.write_json("r.json", self.penguin_data(level=3, seed="bench-arena-v3"))
        self.assertEqual(run_verify("penguin", "--result", p, "--level", 3, "--seed", "bench-arena-v3"), 0)

    def test_penguin_failed_run(self):
        p = self.write_json("r.json", self.penguin_data(passed=False, score=0))
        self.assertEqual(run_verify("penguin", "--result", p, "--level", 2, "--seed", "bench-arena-v2"), 1)

    def test_penguin_level_mismatch(self):
        p = self.write_json("r.json", self.penguin_data(level=1))
        self.assertEqual(run_verify("penguin", "--result", p, "--level", 2, "--seed", "bench-arena-v2"), 1)

    def test_penguin_seed_mismatch(self):
        p = self.write_json("r.json", self.penguin_data(seed="other-seed"))
        self.assertEqual(run_verify("penguin", "--result", p, "--level", 2, "--seed", "bench-arena-v2"), 1)

    def test_penguin_min_score(self):
        p = self.write_json("r.json", self.penguin_data(score=500))
        self.assertEqual(
            run_verify("penguin", "--result", p, "--level", 2, "--seed", "bench-arena-v2", "--min-score", 800),
            1,
        )
        p2 = self.write_json("r2.json", self.penguin_data(score=900))
        self.assertEqual(
            run_verify("penguin", "--result", p2, "--level", 2, "--seed", "bench-arena-v2", "--min-score", 800),
            0,
        )


class LocalWebVerifyTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_form_submit_positive(self):
        url = "http://127.0.0.1:8771/confirm.html?name=Ada+Lovelace&topic=gamma&agree=yes"
        self.assertEqual(run_verify("web-form-submit-confirm", "--url", url), 0)

    def test_form_submit_missing_checkbox(self):
        url = "http://127.0.0.1:8771/confirm.html?name=Ada+Lovelace&topic=gamma"
        self.assertEqual(run_verify("web-form-submit-confirm", "--url", url), 1)

    def test_form_submit_wrong_value(self):
        url = "http://127.0.0.1:8771/confirm.html?name=Ada+Byron&topic=gamma&agree=yes"
        self.assertEqual(run_verify("web-form-submit-confirm", "--url", url), 1)

    def test_form_submit_still_on_form(self):
        self.assertEqual(run_verify("web-form-submit-confirm", "--url", "http://127.0.0.1:8771/"), 1)

    def test_find_save_text_positive(self):
        target = self.dir / "excerpt.txt"
        target.write_text("Skydive captures the desktop frame before planning any action.\n", encoding="utf-8")
        self.assertEqual(run_verify("web-page-find-save-text", "--root", self.dir), 0)

    def test_find_save_text_empty(self):
        (self.dir / "excerpt.txt").write_text("", encoding="utf-8")
        self.assertEqual(run_verify("web-page-find-save-text", "--root", self.dir), 1)

    def test_find_save_text_truncated(self):
        (self.dir / "excerpt.txt").write_text("Skydive captures the desktop frame", encoding="utf-8")
        self.assertEqual(run_verify("web-page-find-save-text", "--root", self.dir), 1)

    def test_find_save_text_distractor(self):
        target = self.dir / "excerpt.txt"
        target.write_text(
            "Skydive captures the desktop frame before planning any action.\n"
            "This paragraph must not be copied into the excerpt file.\n",
            encoding="utf-8",
        )
        self.assertEqual(run_verify("web-page-find-save-text", "--root", self.dir), 1)

    def test_download_file_positive(self):
        (self.dir / "bench-orders.csv").write_text(
            "order_id,customer,amount\n"
            "A-1043,Ada,6950\n"
            "A-1044,Grace,7600\n"
            "A-1045,Linus,5200\n",
            encoding="utf-8",
        )
        self.assertEqual(run_verify("web-download-file", "--root", self.dir), 0)

    def test_download_file_missing(self):
        self.assertEqual(run_verify("web-download-file", "--root", self.dir), 1)

    def test_download_file_wrong_content(self):
        (self.dir / "bench-orders.csv").write_text(
            "order_id,customer,amount\nA-1043,Ada,6950\n",
            encoding="utf-8",
        )
        self.assertEqual(run_verify("web-download-file", "--root", self.dir), 1)

    def test_download_file_wrong_value(self):
        (self.dir / "bench-orders.csv").write_text(
            "order_id,customer,amount\n"
            "A-1043,Ada,6950\n"
            "A-1044,Grace,7601\n"
            "A-1045,Linus,5200\n",
            encoding="utf-8",
        )
        self.assertEqual(run_verify("web-download-file", "--root", self.dir), 1)

    def test_multi_tab_navigation_positive(self):
        beta = "http://127.0.0.1:8774/beta.html"
        self.assertEqual(run_verify("web-multi-tab-navigation", "--url", beta), 0)
        self.assertEqual(run_verify("web-multi-tab-navigation", "--url", beta + "/"), 0)

    def test_multi_tab_navigation_extra_tab(self):
        beta = "http://127.0.0.1:8774/beta.html"
        home = "http://127.0.0.1:8774/"
        self.assertEqual(run_verify("web-multi-tab-navigation", "--url", beta, "--url", home), 1)

    def test_multi_tab_navigation_wrong_target(self):
        self.assertEqual(
            run_verify("web-multi-tab-navigation", "--url", "http://127.0.0.1:8774/alpha.html"),
            1,
        )

    def test_multi_tab_navigation_all_tabs_left(self):
        args = ["web-multi-tab-navigation"]
        for url in (
            "http://127.0.0.1:8774/",
            "http://127.0.0.1:8774/alpha.html",
            "http://127.0.0.1:8774/beta.html",
        ):
            args.extend(["--url", url])
        self.assertEqual(run_verify(*args), 1)

    def test_print_to_pdf_positive(self):
        make_pdf(
            self.dir / "bench-guide.pdf",
            "Skydive Expense Guide\n"
            "Submit receipts within thirty days of purchase.\n"
            "Finance team reviews every request before reimbursement.\n",
        )
        self.assertEqual(run_verify("web-print-to-pdf-named", "--root", self.dir), 0)

    def test_print_to_pdf_missing(self):
        self.assertEqual(run_verify("web-print-to-pdf-named", "--root", self.dir), 1)

    def test_print_to_pdf_wrong_filename(self):
        make_pdf(
            self.dir / "other.pdf",
            "Skydive Expense Guide\n"
            "Submit receipts within thirty days of purchase.\n"
            "Finance team reviews every request before reimbursement.\n",
        )
        self.assertEqual(run_verify("web-print-to-pdf-named", "--root", self.dir), 1)

    def test_print_to_pdf_wrong_content(self):
        make_pdf(self.dir / "bench-guide.pdf", "Some unrelated invoice page.\n")
        self.assertEqual(run_verify("web-print-to-pdf-named", "--root", self.dir), 1)


class LocalAppVerifyTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_preview_crop_wrong_size_original(self):
        target = self.dir / "sample.png"
        shutil.copyfile(FIXTURES / "osworld" / "preview_crop_source.png", target)
        self.assertEqual(run_verify("preview-crop-photo", "--file", target), 1)

    def test_preview_crop_positive(self):
        target = self.dir / "sample.png"
        subprocess.run(
            ["sips", "-z", "150", "200", str(FIXTURES / "osworld" / "preview_crop_source.png"), "--out", str(target)],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        self.assertEqual(run_verify("preview-crop-photo", "--file", target), 0)

    def test_preview_crop_wrong_size(self):
        target = self.dir / "sample.png"
        subprocess.run(
            ["sips", "-z", "160", "200", str(FIXTURES / "osworld" / "preview_crop_source.png"), "--out", str(target)],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        self.assertEqual(run_verify("preview-crop-photo", "--file", target), 1)

    def test_textedit_font_size_positive(self):
        target = self.dir / "font_size.rtf"
        write_rtf(target, [
            ("Skydive bench notes for the release review.", 18, False),
            ("Every paragraph must use the same eighteen point size.", 18, False),
            ("The document text itself must stay unchanged.", 18, False),
        ])
        self.assertEqual(run_verify("textedit-font-size", "--file", target), 0)

    def test_textedit_font_size_wrong(self):
        target = self.dir / "font_size.rtf"
        write_rtf(target, [
            ("Skydive bench notes for the release review.", 14, False),
            ("Every paragraph must use the same eighteen point size.", 14, False),
            ("The document text itself must stay unchanged.", 14, False),
        ])
        self.assertEqual(run_verify("textedit-font-size", "--file", target), 1)

    def test_textedit_font_size_mixed(self):
        target = self.dir / "font_size.rtf"
        write_rtf(target, [
            ("Skydive bench notes for the release review.", 18, False),
            ("Every paragraph must use the same eighteen point size.", 14, False),
            ("The document text itself must stay unchanged.", 18, False),
        ])
        self.assertEqual(run_verify("textedit-font-size", "--file", target), 1)

    def test_textedit_font_size_missing(self):
        self.assertEqual(run_verify("textedit-font-size", "--file", self.dir / "missing.rtf"), 1)

    def test_finder_new_folder_move_positive(self):
        folder = self.dir / "Archive"
        folder.mkdir()
        (folder / "notes.txt").write_text("Quarterly notes: ship the bench cases.\n", encoding="utf-8")
        self.assertEqual(run_verify("finder-new-folder-move", "--root", self.dir), 0)

    def test_finder_new_folder_move_copy_only(self):
        folder = self.dir / "Archive"
        folder.mkdir()
        content = "Quarterly notes: ship the bench cases.\n"
        (self.dir / "notes.txt").write_text(content, encoding="utf-8")
        (folder / "notes.txt").write_text(content, encoding="utf-8")
        self.assertEqual(run_verify("finder-new-folder-move", "--root", self.dir), 1)

    def test_finder_new_folder_move_wrong_folder(self):
        folder = self.dir / "Archive2"
        folder.mkdir()
        (folder / "notes.txt").write_text("Quarterly notes: ship the bench cases.\n", encoding="utf-8")
        self.assertEqual(run_verify("finder-new-folder-move", "--root", self.dir), 1)

    def test_finder_new_folder_move_wrong_content(self):
        folder = self.dir / "Archive"
        folder.mkdir()
        (folder / "notes.txt").write_text("something else\n", encoding="utf-8")
        self.assertEqual(run_verify("finder-new-folder-move", "--root", self.dir), 1)

    def test_textedit_first_line_bold_positive(self):
        target = self.dir / "report_intro.rtf"
        write_rtf(target, [
            ("Quarterly Bench Report", 12, True),
            ("This report summarizes the results of the arenabench suite.", 12, False),
            ("All new cases must include both positive and negative verification.", 12, False),
        ])
        self.assertEqual(run_verify("textedit-first-line-bold", "--file", target), 0)

    def test_textedit_first_line_bold_none(self):
        target = self.dir / "report_intro.rtf"
        write_rtf(target, [
            ("Quarterly Bench Report", 12, False),
            ("This report summarizes the results of the arenabench suite.", 12, False),
            ("All new cases must include both positive and negative verification.", 12, False),
        ])
        self.assertEqual(run_verify("textedit-first-line-bold", "--file", target), 1)

    def test_textedit_first_line_bold_wrong_paragraph(self):
        target = self.dir / "report_intro.rtf"
        write_rtf(target, [
            ("Quarterly Bench Report", 12, False),
            ("This report summarizes the results of the arenabench suite.", 12, True),
            ("All new cases must include both positive and negative verification.", 12, False),
        ])
        self.assertEqual(run_verify("textedit-first-line-bold", "--file", target), 1)

    def test_textedit_first_line_bold_all_bold(self):
        target = self.dir / "report_intro.rtf"
        write_rtf(target, [
            ("Quarterly Bench Report", 12, True),
            ("This report summarizes the results of the arenabench suite.", 12, True),
            ("All new cases must include both positive and negative verification.", 12, True),
        ])
        self.assertEqual(run_verify("textedit-first-line-bold", "--file", target), 1)

    def test_textedit_first_line_partial_bold(self):
        target = self.dir / "report_intro.rtf"
        content = (
            "{\\rtf1\\ansi\\deff0{\\fonttbl{\\f0 Helvetica;}}"
            "\\pard\\fs24\\b Quarterly\\b0  Bench Report\\par"
            "\\pard\\fs24\\b0 This report summarizes the results of the arenabench suite.\\par"
            "\\pard\\fs24\\b0 All new cases must include both positive and negative verification.\\par"
            "}"
        )
        target.write_text(content, encoding="utf-8")
        self.assertEqual(run_verify("textedit-first-line-bold", "--file", target), 1)


class RealWebVerifyTests(unittest.TestCase):
    def test_gh_issues_positive(self):
        self.assertEqual(
            run_verify(
                "web-gh-swift-issues",
                "--url", "https://github.com/swiftlang/swift/issues",
                "--title", "Issues · swiftlang/swift",
            ),
            0,
        )

    def test_gh_issues_positive_query_fragment_slash(self):
        self.assertEqual(
            run_verify(
                "web-gh-swift-issues",
                "--url", "https://github.com/swiftlang/swift/issues/?q=is%3Aopen#top",
                "--title", "Issues · swiftlang/swift",
            ),
            0,
        )

    def test_gh_issues_pulls(self):
        self.assertEqual(
            run_verify(
                "web-gh-swift-issues",
                "--url", "https://github.com/swiftlang/swift/pulls",
                "--title", "Pull requests · swiftlang/swift",
            ),
            1,
        )

    def test_gh_issues_repo_home(self):
        self.assertEqual(
            run_verify(
                "web-gh-swift-issues",
                "--url", "https://github.com/swiftlang/swift",
                "--title", "GitHub - swiftlang/swift: The Swift Programming Language",
            ),
            1,
        )

    def test_gh_issues_wrong_title(self):
        self.assertEqual(
            run_verify(
                "web-gh-swift-issues",
                "--url", "https://github.com/swiftlang/swift/issues",
                "--title", "Code · swiftlang/swift",
            ),
            1,
        )

    def test_hn_item_positive(self):
        self.assertEqual(
            run_verify(
                "web-hn-first-story",
                "--url", "https://news.ycombinator.com/item?id=41234567",
                "--title", "Show HN: A local bench harness",
            ),
            0,
        )

    def test_hn_homepage(self):
        self.assertEqual(
            run_verify(
                "web-hn-first-story",
                "--url", "https://news.ycombinator.com/",
                "--title", "Hacker News",
            ),
            1,
        )

    def test_hn_newest(self):
        self.assertEqual(
            run_verify(
                "web-hn-first-story",
                "--url", "https://news.ycombinator.com/newest",
                "--title", "New Links | Hacker News",
            ),
            1,
        )

    def test_hn_empty_title(self):
        self.assertEqual(
            run_verify(
                "web-hn-first-story",
                "--url", "https://news.ycombinator.com/item?id=41234567",
            ),
            1,
        )

    def test_hn_generic_title(self):
        self.assertEqual(
            run_verify(
                "web-hn-first-story",
                "--url", "https://news.ycombinator.com/item?id=41234567",
                "--title", "Hacker News",
            ),
            1,
        )

    def test_mdn_zh_positive(self):
        self.assertEqual(
            run_verify(
                "web-mdn-array-map",
                "--url", "https://developer.mozilla.org/zh-CN/docs/Web/JavaScript/Reference/Global_Objects/Array/map",
                "--title", "Array.prototype.map() - JavaScript | MDN",
            ),
            0,
        )

    def test_mdn_en_positive(self):
        self.assertEqual(
            run_verify(
                "web-mdn-array-map",
                "--url", "https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/map",
                "--title", "Array.prototype.map() - JavaScript | MDN",
            ),
            0,
        )

    def test_mdn_search_page(self):
        self.assertEqual(
            run_verify(
                "web-mdn-array-map",
                "--url", "https://developer.mozilla.org/zh-CN/search?q=Array.prototype.map",
                "--title", "搜索结果 | MDN",
            ),
            1,
        )

    def test_mdn_array_overview(self):
        self.assertEqual(
            run_verify(
                "web-mdn-array-map",
                "--url", "https://developer.mozilla.org/zh-CN/docs/Web/JavaScript/Reference/Global_Objects/Array",
                "--title", "Array - JavaScript | MDN",
            ),
            1,
        )

    def test_mdn_wrong_title(self):
        self.assertEqual(
            run_verify(
                "web-mdn-array-map",
                "--url", "https://developer.mozilla.org/zh-CN/docs/Web/JavaScript/Reference/Global_Objects/Array/map",
                "--title", "Map - JavaScript | MDN",
            ),
            1,
        )


class ManifestP0Tests(unittest.TestCase):
    def test_manifest_has_unique_37_cases(self):
        data = json.loads(MANIFEST.read_text(encoding="utf-8"))
        cases = data["cases"]
        names = [c["name"] for c in cases]
        self.assertEqual(data["name"], "client-arenabench")
        self.assertEqual(len(names), 37)
        self.assertEqual(len(set(names)), 37)
        new_names = {
            "arena-a1-cups-l2", "arena-a1-cups-l3",
            "arena-a2-penguin-l2", "arena-a2-penguin-l3",
            "web-form-submit-confirm", "web-page-find-save-text",
            "web-download-file", "web-multi-tab-navigation",
            "web-print-to-pdf-named",
            "osw-preview-crop-photo", "osw-textedit-font-size",
            "osw-finder-new-folder-move", "osw-textedit-first-line-bold",
            "web-gh-swift-issues", "web-hn-first-story", "web-mdn-array-map",
        }
        self.assertTrue(new_names.issubset(set(names)))
        for c in cases:
            if c["name"] in new_names:
                for key in ("name", "task", "app", "maxSteps", "setup", "teardown", "verify", "expect"):
                    self.assertIn(key, c)
                self.assertIn("Terminal\" is running", c["setup"][0])


if __name__ == "__main__":
    unittest.main()
