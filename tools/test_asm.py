#!/usr/bin/env python3
"""Exercise the assembly executable through its public CLI and real Linux PTYs."""

import argparse
import array
import fcntl
import json
import os
from pathlib import Path
import pty
import random
import select
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time
import unittest


ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "build" / "ztty"
DEFAULT_FG = 0xE8DED2
DEFAULT_BG = 0x161412


def invoke(*arguments, data=b"", timeout=8, env=None):
    return subprocess.run(
        [str(BINARY), *map(str, arguments)],
        input=data,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=timeout,
        env=env,
        check=False,
    )


def screen(data=b"", columns=12, rows=4, read_size=None):
    arguments = ["--dump-json", "--geometry", f"{columns}x{rows}"]
    if read_size is not None:
        arguments += ["--read-size", str(read_size)]
    result = invoke(*arguments, data=data)
    if result.returncode:
        raise AssertionError(
            f"dump exited {result.returncode}: {result.stderr.decode(errors='replace')}"
        )
    value = json.loads(result.stdout)
    if value["columns"] != columns or value["rows"] != rows:
        raise AssertionError(f"geometry mismatch: {value['columns']}x{value['rows']}")
    return value


def cell(value, x, y=0):
    return value["cells"][y * value["columns"] + x]


def row_text(value, y):
    result = []
    for x in range(value["columns"]):
        codepoint, first, second, _fg, _bg, _attr, width = cell(value, x, y)
        if width == 0:
            continue
        result.append(chr(codepoint or 32))
        result.extend(chr(mark) for mark in (first, second) if mark)
    return "".join(result)


def basic_reference(data, columns, rows):
    """Small text-only oracle; no production parser or screen code is reused."""
    grid = [[" "] * columns for _ in range(rows)]
    x = y = 0
    pending_wrap = False

    def advance_row():
        nonlocal y
        y += 1
        if y == rows:
            grid.pop(0)
            grid.append([" "] * columns)
            y -= 1

    for byte in data:
        if byte == 13:
            x, pending_wrap = 0, False
        elif byte == 10:
            pending_wrap = False
            advance_row()
        elif byte == 8:
            x, pending_wrap = max(0, x - 1), False
        elif byte == 9:
            x, pending_wrap = min(columns - 1, (x // 8 + 1) * 8), False
        elif 32 <= byte <= 126:
            if pending_wrap:
                advance_row()
                x, pending_wrap = 0, False
            grid[y][x] = chr(byte)
            if x == columns - 1:
                pending_wrap = True
            else:
                x += 1
    return ["".join(row) for row in grid], [x, y]


class CoreTests(unittest.TestCase):
    def test_empty_screen_contract(self):
        value = screen(columns=7, rows=3)
        self.assertEqual(value["cursor"], [0, 0])
        self.assertEqual(value["alternate"], 0)
        self.assertEqual(len(value["cells"]), 21)
        self.assertEqual(value["lines"], [" " * 7] * 3)
        for item in value["cells"]:
            self.assertEqual(len(item), 7)
            self.assertTrue(all(isinstance(number, int) for number in item))
            self.assertIn(item[0], (0, 32))
            self.assertEqual(item[1:3], [0, 0])
            self.assertEqual(item[3:], [DEFAULT_FG, DEFAULT_BG, 0, 1])

    def test_ascii_and_plain_dump(self):
        value = screen(b"hello", columns=8, rows=2)
        self.assertEqual(value["lines"], ["hello   ", "        "])
        self.assertEqual(value["cursor"], [5, 0])
        result = invoke("--dump", "--geometry", "4x2", data=b"Hi")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, b"Hi  \n    \n")

    def test_carriage_return_linefeed_backspace_and_tab(self):
        value = screen(b"abc\rZ\nQ\bR\tT", columns=16, rows=3)
        self.assertEqual(row_text(value, 0), "Zbc" + " " * 13)
        self.assertEqual(row_text(value, 1), " R" + " " * 6 + "T" + " " * 7)
        self.assertEqual(value["cursor"], [9, 1])

    def test_nul_bell_and_delete_do_not_print(self):
        value = screen(b"A\x00\x07\x7fB")
        self.assertEqual(row_text(value, 0).rstrip(), "AB")
        self.assertEqual(value["cursor"], [2, 0])

    def test_last_column_waits_for_next_printable_character(self):
        full = screen(b"abcd", columns=4, rows=2)
        self.assertEqual(full["cursor"], [3, 0])
        self.assertEqual(full["lines"], ["abcd", "    "])
        wrapped = screen(b"abcde", columns=4, rows=2)
        self.assertEqual(wrapped["lines"], ["abcd", "e   "])
        self.assertEqual(wrapped["cursor"], [1, 1])

    def test_carriage_return_cancels_pending_wrap(self):
        value = screen(b"abcd\rX", columns=4, rows=2)
        self.assertEqual(value["lines"], ["Xbcd", "    "])
        self.assertEqual(value["cursor"], [1, 0])

    def test_full_screen_scroll(self):
        value = screen(b"1\r\n2\r\n3\r\n4", columns=5, rows=3)
        self.assertEqual(value["lines"], ["2    ", "3    ", "4    "])
        self.assertEqual(value["cursor"], [1, 2])

    def test_scroll_region_preserves_outer_rows(self):
        data = (
            b"\x1b[1;1H1\x1b[2;1H2\x1b[3;1H3\x1b[4;1H4"
            b"\x1b[2;3r\x1b[3;1H\nZ"
        )
        value = screen(data, columns=5, rows=4)
        self.assertEqual(value["lines"], ["1    ", "3    ", "Z    ", "4    "])

    def test_cursor_addressing_and_clamping(self):
        value = screen(b"\x1b[2;3HX\x1b[999;999HY", columns=6, rows=3)
        self.assertEqual(cell(value, 2, 1)[0], ord("X"))
        self.assertEqual(cell(value, 5, 2)[0], ord("Y"))
        self.assertEqual(value["cursor"], [5, 2])

    def test_relative_cursor_motion_clamps(self):
        value = screen(
            b"\x1b[2;3H\x1b[999A\x1b[999DT\x1b[999B\x1b[999CB",
            columns=6,
            rows=3,
        )
        self.assertEqual(cell(value, 0, 0)[0], ord("T"))
        self.assertEqual(cell(value, 5, 2)[0], ord("B"))

    def test_erase_line_modes_are_inclusive_and_keep_cursor(self):
        for mode, expected in ((0, "ab    "), (1, "   def"), (2, "      ")):
            with self.subTest(mode=mode):
                value = screen(
                    b"abcdef\x1b[1;3H" + f"\x1b[{mode}K".encode(),
                    columns=6,
                    rows=2,
                )
                self.assertEqual(value["lines"][0], expected)
                self.assertEqual(value["cursor"], [2, 0])

    def test_erase_display_keeps_cursor(self):
        value = screen(b"abcdef\r\nghijkl\x1b[2;3H\x1b[2J", columns=6, rows=3)
        self.assertEqual(value["lines"], ["      "] * 3)
        self.assertEqual(value["cursor"], [2, 1])

    def test_erase_display_before_and_after_cursor(self):
        data = b"\x1b[1;1H11111\x1b[2;1H22222\x1b[3;1H33333\x1b[2;3H"
        after = screen(data + b"\x1b[J", columns=5, rows=3)
        self.assertEqual(after["lines"], ["11111", "22   ", "     "])
        before = screen(data + b"\x1b[1J", columns=5, rows=3)
        self.assertEqual(before["lines"], ["     ", "   22", "33333"])

    def test_insert_delete_and_erase_characters(self):
        for command, expected in ((b"2@", "ab  cdef"), (b"2P", "abefgh  "), (b"3X", "ab   fgh")):
            with self.subTest(command=command):
                value = screen(b"abcdefgh\x1b[1;3H\x1b[" + command, columns=8, rows=2)
                self.assertEqual(value["lines"][0], expected)
                self.assertEqual(value["cursor"], [2, 0])

    def test_insert_and_delete_lines(self):
        data = b"\x1b[1;1H1\x1b[2;1H2\x1b[3;1H3\x1b[4;1H4\x1b[2;1H"
        inserted = screen(data + b"\x1b[L", columns=4, rows=4)
        self.assertEqual(inserted["lines"], ["1   ", "    ", "2   ", "3   "])
        self.assertEqual(inserted["cursor"], [0, 1])
        deleted = screen(data + b"\x1b[M", columns=4, rows=4)
        self.assertEqual(deleted["lines"], ["1   ", "3   ", "4   ", "    "])
        self.assertEqual(deleted["cursor"], [0, 1])

    def test_saved_cursor_restores_position(self):
        value = screen(b"AB\x1b7\x1b[3;2HX\x1b8C", columns=6, rows=3)
        self.assertEqual(value["lines"], ["ABC   ", "      ", " X    "])
        self.assertEqual(value["cursor"], [3, 0])

    def test_erase_uses_current_background_color(self):
        value = screen(b"abc\x1b[48;2;17;34;51m\r\x1b[K", columns=6, rows=2)
        self.assertEqual(value["lines"][0], "      ")
        for x in range(6):
            self.assertEqual(cell(value, x)[4], 0x112233)

    def test_truecolor_and_sgr_reset(self):
        value = screen(b"\x1b[38;2;17;34;51mA\x1b[48;2;68;85;102mB\x1b[0mC")
        self.assertEqual(cell(value, 0)[3:5], [0x112233, DEFAULT_BG])
        self.assertEqual(cell(value, 1)[3:5], [0x112233, 0x445566])
        self.assertEqual(cell(value, 2)[3:6], [DEFAULT_FG, DEFAULT_BG, 0])

    def test_color_defaults_can_reset_independently(self):
        value = screen(
            b"\x1b[38;2;1;2;3;48;2;4;5;6mA\x1b[39mB\x1b[49mC"
        )
        self.assertEqual(cell(value, 0)[3:5], [0x010203, 0x040506])
        self.assertEqual(cell(value, 1)[3:5], [DEFAULT_FG, 0x040506])
        self.assertEqual(cell(value, 2)[3:5], [DEFAULT_FG, DEFAULT_BG])

    def test_bold_and_underline_have_independent_resets(self):
        value = screen(b"\x1b[1mA\x1b[4mB\x1b[22mC\x1b[24mD")
        bold, both, underline, reset = (cell(value, x)[5] for x in range(4))
        self.assertNotEqual(bold, 0)
        self.assertNotEqual(underline, 0)
        self.assertEqual(both, bold | underline)
        self.assertEqual(bold & underline, 0)
        self.assertEqual(reset, 0)

    def test_alternate_screen_is_distinct(self):
        value = screen(b"primary\x1b[?1049hALT", columns=10, rows=3)
        self.assertEqual(value["alternate"], 1)
        self.assertEqual(value["lines"], ["ALT       ", "          ", "          "])

    def test_alternate_screen_restores_primary_and_cursor(self):
        value = screen(b"AB\x1b[?1049hother\x1b[?1049lC", columns=8, rows=2)
        self.assertEqual(value["alternate"], 0)
        self.assertEqual(value["lines"], ["ABC     ", "        "])
        self.assertEqual(value["cursor"], [3, 0])

    def test_private_modes_toggle_without_printing(self):
        enabled = screen(b"\x1b[?2004h\x1b[?1006h\x1b[?1h")
        self.assertEqual(enabled["modes"] & (64 | 32 | 2), 64 | 32 | 2)
        self.assertEqual(enabled["cursor"], [0, 0])
        disabled = screen(b"\x1b[?2004h\x1b[?1006h\x1b[?1h\x1b[?2004l\x1b[?1006l\x1b[?1l")
        self.assertEqual(disabled["modes"] & (64 | 32 | 2), 0)

    def test_disabled_autowrap_overwrites_last_column(self):
        value = screen(b"\x1b[?7labcdef", columns=4, rows=2)
        self.assertEqual(value["lines"], ["abcf", "    "])
        self.assertEqual(value["modes"] & 1, 0)

    def test_cjk_width_and_continuation(self):
        value = screen("A界B".encode(), columns=8, rows=2)
        self.assertEqual(cell(value, 1)[0], ord("界"))
        self.assertEqual(cell(value, 1)[6], 2)
        self.assertEqual(cell(value, 2)[6], 0)
        self.assertEqual(cell(value, 3)[0], ord("B"))
        self.assertEqual(value["cursor"], [4, 0])
        self.assertEqual(value["lines"][0], "A界B    ")

    def test_wide_character_wraps_as_one_character(self):
        value = screen("abc界".encode(), columns=4, rows=2)
        self.assertEqual(value["lines"], ["abc ", "界  "])
        self.assertEqual(value["cursor"], [2, 1])

    def test_overwriting_either_wide_half_repairs_both_cells(self):
        for column, expected in ((1, "X Z     "), (2, " XZ     ")):
            with self.subTest(column=column):
                value = screen("界Z".encode() + f"\x1b[1;{column}HX".encode(), columns=8, rows=2)
                self.assertEqual(value["lines"][0], expected)
                self.assertEqual(cell(value, 0)[6], 1)
                self.assertEqual(cell(value, 1)[6], 1)

    def test_erasing_wide_continuation_clears_whole_character(self):
        value = screen("界Z".encode() + b"\x1b[1;2H\x1b[X", columns=8, rows=2)
        self.assertEqual(value["lines"][0], "  Z     ")
        self.assertEqual(cell(value, 0)[6], 1)
        self.assertEqual(cell(value, 1)[6], 1)

    def test_combining_marks_attach_without_advancing(self):
        value = screen("e\u0301\u0308".encode())
        self.assertEqual(cell(value, 0)[:3], [ord("e"), 0x301, 0x308])
        self.assertEqual(cell(value, 0)[6], 1)
        self.assertEqual(value["cursor"], [1, 0])
        self.assertTrue(value["lines"][0].startswith("e\u0301\u0308"))

    def test_invalid_utf8_preserves_following_ascii(self):
        for data in (b"\xffA", b"\xe2A"):
            with self.subTest(data=data):
                value = screen(data)
                self.assertEqual(cell(value, 0)[0], 0xFFFD)
                self.assertEqual(cell(value, 1)[0], ord("A"))
                self.assertEqual(value["cursor"], [2, 0])

    def test_incomplete_utf8_at_eof_emits_replacement(self):
        for data in (b"\xe2", b"\xe2\x82", b"\xf0\x9f\x98"):
            with self.subTest(data=data):
                value = screen(data)
                self.assertEqual(cell(value, 0)[0], 0xFFFD)
                self.assertEqual(value["cursor"], [1, 0])

    def test_osc_title_and_json_escaping(self):
        title = 'work "quoted" \\ path'
        for terminator in (b"\x07", b"\x1b\\"):
            with self.subTest(terminator=terminator):
                value = screen(b"\x1b]2;" + title.encode() + terminator + b"Z")
                self.assertEqual(value["title"], title)
                self.assertEqual(row_text(value, 0).rstrip(), "Z")

    def test_invalid_or_truncated_title_utf8_still_emits_valid_json(self):
        for title in (b"bad\xfftitle", b"x" * 254 + "界".encode()):
            with self.subTest(title_bytes=len(title)):
                value = screen(b"\x1b]2;" + title + b"\x07Z")
                self.assertIsInstance(value["title"], str)
                value["title"].encode("utf-8", errors="strict")
                self.assertEqual(row_text(value, 0).rstrip(), "Z")

    def test_unicode_title_is_preserved(self):
        title = "终端 😀"
        value = screen(b"\x1b]2;" + title.encode() + b"\x07")
        self.assertEqual(value["title"], title)

    def test_long_title_ends_on_a_utf8_boundary(self):
        for start, end in ((b"\x1b]0;", b"\x07"), (b"\x1b]2;", b"\x1b\\")):
            for char in ("é", "界", "😀"):
                width = len(char.encode())
                for room in range(width + 1):
                    prefix = "x" * (255 - room)
                    data = start + (prefix + char + "!").encode() + end + b"Z"
                    with self.subTest(start=start, char=char, room=room):
                        value = screen(data, columns=4, rows=1, read_size=1)
                        self.assertEqual(value["title"], prefix + (char if room == width else ""))
                        self.assertEqual(value["lines"], ["Z   "])

    def test_stray_continuation_after_exact_fit_title(self):
        for start, end in ((b"\x1b]0;", b"\x07"), (b"\x1b]2;", b"\x1b\\")):
            for char in ("A", "é", "界", "😀"):
                title = "x" * (255 - len(char.encode())) + char
                with self.subTest(start=start, char=char):
                    data = start + title.encode() + b"\x80" + end + b"Z"
                    value = screen(data, columns=4, rows=1, read_size=1)
                    self.assertEqual(value["title"], title)
                    self.assertEqual(value["lines"], ["Z   "])

    def test_unknown_osc_is_consumed(self):
        value = screen(b"A\x1b]999;hidden\x1b\\B")
        self.assertEqual(row_text(value, 0).rstrip(), "AB")

    def test_oversized_osc_recovers_after_terminator(self):
        value = screen(b"\x1b]2;" + b"x" * 100000 + b"\x07Z", read_size=7)
        self.assertEqual(row_text(value, 0).rstrip(), "Z")
        self.assertLessEqual(len(value["title"].encode()), 4096)

    def test_malformed_csi_recovers_on_new_escape(self):
        for malformed in (b"\x1b[" + b"1;" * 1000, b"\x1b[" + b"9" * 10000):
            with self.subTest(length=len(malformed)):
                value = screen(malformed + b"\x1b[0m\x1b[2J\x1b[HOK", read_size=3)
                self.assertEqual(row_text(value, 0).rstrip(), "OK")
                self.assertEqual(value["cursor"], [2, 0])

    def test_parser_is_independent_of_read_boundaries(self):
        corpus = (
            b"abc\rZ\n123456789\b!\tT",
            b"\x1b[2;4H\x1b[38;2;3;90;140mRGB\x1b[0m\x1b[1K",
            "e\u0301界😀\r\nnext".encode(),
            b"main\x1b[?1049hother\x1b[?1049l+\x1b[?2004h",
            b'\x1b]2;hello "world"\\folder\x1b\\A\x1b]999;ignored\x07B',
            b"\xffA\xe2B\xf0\x9f\x98\x80\xe2\x82",
        )
        for index, data in enumerate(corpus):
            expected = screen(data, columns=13, rows=5, read_size=65536)
            for size in (1, 2, 3, 7, 31):
                with self.subTest(corpus=index, read_size=size):
                    self.assertEqual(screen(data, columns=13, rows=5, read_size=size), expected)

    def test_text_and_scrolling_match_independent_reference(self):
        rng = random.Random(0x5A7759)
        alphabet = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ 0123456789\n\r\b\t"
        for columns, rows in ((1, 1), (5, 3), (13, 7)):
            data = bytes(rng.choice(alphabet) for _ in range(1200))
            expected, cursor = basic_reference(data, columns, rows)
            with self.subTest(geometry=f"{columns}x{rows}"):
                actual = screen(data, columns=columns, rows=rows, read_size=17)
                self.assertEqual(actual["lines"], expected)
                self.assertEqual(actual["cursor"], cursor)


class PtyTests(unittest.TestCase):
    def test_child_has_three_terminal_descriptors(self):
        result = invoke("--headless", "-e", "/bin/sh", "-c", "test -t 0 && test -t 1 && test -t 2")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_stdout_and_stderr_share_pty(self):
        result = invoke("--headless", "-e", "/bin/sh", "-c", "printf out; printf err >&2")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, b"outerr")

    def test_pty_newline_processing_is_preserved(self):
        result = invoke("--headless", "-e", "/bin/sh", "-c", "printf 'first\nsecond\n'")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, b"first\r\nsecond\r\n")

    def test_child_exit_status_is_propagated(self):
        for status in (0, 7, 42):
            with self.subTest(status=status):
                result = invoke("--headless", "-e", "/bin/sh", "-c", f"printf done; exit {status}")
                self.assertEqual(result.stdout, b"done")
                self.assertEqual(result.returncode, status, result.stderr)

    def test_child_signal_status_is_propagated(self):
        result = invoke("--headless", "-e", "/bin/sh", "-c", "kill -TERM $$")
        self.assertEqual(result.returncode, 143, result.stderr)

    def test_missing_executable_returns_127(self):
        result = invoke("--headless", "-e", "/ztty-test-executable-does-not-exist")
        self.assertEqual(result.returncode, 127, result.stderr)

    def test_child_output_is_drained_after_exit(self):
        length = 262144
        code = f"import os; p=b'z'*{length}; n=0\nwhile n<len(p): n+=os.write(1,p[n:])"
        result = invoke("--headless", "-e", sys.executable, "-c", code)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(result.stdout), length)
        self.assertEqual(result.stdout, b"z" * length)

    def test_geometry_reaches_child_pty(self):
        code = (
            "import fcntl,os,struct,termios; "
            "r,c,_,_=struct.unpack('HHHH',fcntl.ioctl(0,termios.TIOCGWINSZ,b'\\0'*8)); "
            "os.write(1,f'{c}x{r}'.encode())"
        )
        result = invoke("--headless", "--geometry", "9x4", "-e", sys.executable, "-c", code)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, b"9x4")

    def test_e_consumes_all_remaining_child_arguments(self):
        result = invoke(
            "--headless", "-e", "/bin/sh", "-c", 'printf "%s" "$1"',
            "ztty-child", "--geometry",
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, b"--geometry")

    def test_relative_command_uses_path(self):
        result = invoke(
            "--headless", "-e", "sh", "-c", "printf found-via-path",
            env=os.environ | {"PATH": "/bin:/usr/bin"},
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, b"found-via-path")

    def test_empty_path_entry_uses_child_working_directory(self):
        with tempfile.TemporaryDirectory(prefix="ztty-asm-path-") as directory:
            program = Path(directory) / "ztty-test-command"
            program.write_text("#!/bin/sh\nprintf found-in-cwd\n")
            program.chmod(0o755)
            result = invoke(
                "--headless", "--cwd", directory, "-e", program.name,
                env=os.environ | {"PATH": ":/bin"},
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, b"found-in-cwd")

    def test_canonical_child_receives_piped_eof(self):
        for data in (b"with newline\n", b"without newline"):
            with self.subTest(data=data):
                result = invoke("--headless", "-e", "/bin/cat", data=data, timeout=2)
                self.assertEqual(result.returncode, 0, result.stderr)
                # PTY echo can also display the input; the child must drain and exit.
                self.assertIn(data.replace(b"\n", b"\r\n"), result.stdout)

    def test_outer_terminal_answers_query_once(self):
        code = (
            "import os,select,time,tty\n"
            "tty.setraw(0)\n"
            "os.write(1,b'\\x1b[6n')\n"
            "data=b''; deadline=time.monotonic()+1\n"
            "while time.monotonic()<deadline:\n"
            "    ready,_,_=select.select([0],[],[],max(0,deadline-time.monotonic()))\n"
            "    if not ready: break\n"
            "    chunk=os.read(0,1024)\n"
            "    if not chunk: break\n"
            "    data+=chunk\n"
            "    deadline=min(deadline,time.monotonic()+0.15)\n"
            "os.write(1,b'\\nDSR_REPLY:'+data.hex().encode()+b'\\n')\n"
        )
        master, slave = pty.openpty()
        process = None
        try:
            process = subprocess.Popen(
                [str(BINARY), "--headless", "-e", sys.executable, "-c", code],
                stdin=slave,
                stdout=slave,
                stderr=subprocess.PIPE,
                start_new_session=True,
            )
            os.close(slave)
            slave = -1
            output = bytearray()
            reply = b"\x1b[7;11R"
            answered = False
            report = None
            deadline = time.monotonic() + 2
            while time.monotonic() < deadline:
                readable, _, _ = select.select([master], [], [], 0.05)
                if not readable:
                    continue
                try:
                    chunk = os.read(master, 4096)
                except OSError as error:
                    if error.errno == 5:  # Last slave closed: Linux PTY EOF.
                        break
                    raise
                if not chunk:
                    break
                output.extend(chunk)
                if not answered and b"\x1b[6n" in output:
                    os.write(master, reply)
                    answered = True
                start = output.find(b"DSR_REPLY:")
                if start >= 0:
                    end = output.find(b"\n", start)
                    if end >= 0:
                        report = bytes(output[start + len(b"DSR_REPLY:"):end])
                        break
            self.assertTrue(answered, f"outer terminal did not receive DSR: {output!r}")
            self.assertEqual(report, reply.hex().encode(), f"duplicate or missing query reply: {output!r}")
            self.assertEqual(process.wait(timeout=2), 0)
        finally:
            if process is not None:
                if process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=2)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait(timeout=2)
                process.stderr.close()
            os.close(master)
            if slave >= 0:
                os.close(slave)

    def test_sigterm_works_while_stdout_pipe_is_full(self):
        with tempfile.TemporaryDirectory(prefix="ztty-asm-backpressure-") as directory:
            marker = Path(directory) / "child.pid"
            code = (
                "import os; "
                f"open({str(marker)!r},'w').write(str(os.getpid())); "
                "data=b'x'*65536\nwhile True: os.write(1,data)"
            )
            process = subprocess.Popen(
                [str(BINARY), "--headless", "-e", sys.executable, "-c", code],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                start_new_session=True,
            )
            child_pid = None
            writer_probe = None
            try:
                # Inspect this fixture's pipe write end without consuming output.
                # Linux pipe slots can fill before FIONREAD equals byte capacity.
                writer_probe = os.open(
                    f"/proc/{process.pid}/fd/1", os.O_WRONLY | os.O_NONBLOCK
                )
                writable = select.poll()
                writable.register(writer_probe, select.POLLOUT)
                deadline = time.monotonic() + 2
                while time.monotonic() < deadline:
                    available = array.array("i", [0])
                    fcntl.ioctl(process.stdout.fileno(), termios.FIONREAD, available)
                    if marker.exists() and available[0] > 0 and not writable.poll(0):
                        child_pid = int(marker.read_text())
                        break
                    self.assertIsNone(process.poll(), "terminal exited before the pipe filled")
                    time.sleep(0.005)
                self.assertIsNotNone(child_pid, "child did not fill its downstream pipe")
                process.send_signal(signal.SIGTERM)
                try:
                    status = process.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    self.fail("terminal ignored SIGTERM while stdout was blocked")
                self.assertEqual(status, 128 + signal.SIGTERM)
                with self.assertRaises(ProcessLookupError, msg="owned child was not reaped"):
                    os.kill(child_pid, 0)
            finally:
                # Both PIDs belong to this fixture; never signal an ambient session.
                if writer_probe is not None:
                    os.close(writer_probe)
                if process.poll() is None:
                    process.kill()
                    process.wait(timeout=2)
                if child_pid is None and marker.exists():
                    child_pid = int(marker.read_text())
                if child_pid is not None:
                    try:
                        os.killpg(child_pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                process.stdout.close()
                process.stderr.close()


class CliTests(unittest.TestCase):
    def test_help_and_version(self):
        for flag in ("--help", "--version"):
            with self.subTest(flag=flag):
                result = invoke(flag)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(b"ztty", result.stdout.lower())

    def test_invalid_geometry_is_rejected(self):
        invalid = ("0x1", "1x0", "513x1", "1x257", "1", "1x1x1", "-1x2",
                   "999999999999999999999999x2", "2x999999999999999999999", "2x2junk")
        for geometry in invalid:
            with self.subTest(geometry=geometry):
                result = invoke("--dump-json", "--geometry", geometry)
                self.assertEqual(result.returncode, 2, result.stderr)

    def test_geometry_limits_are_accepted(self):
        tiny = screen(b"X", columns=1, rows=1)
        self.assertEqual(tiny["lines"], ["X"])
        result = invoke("--dump", "--geometry", "512x256", data=b"X")
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.splitlines()
        self.assertEqual(len(lines), 256)
        self.assertTrue(all(len(line) == 512 for line in lines))
        self.assertTrue(lines[0].startswith(b"X"))

    def test_invalid_read_size_is_rejected(self):
        for size in ("0", "65537", "-1", "abc", "99999999999999999999999"):
            with self.subTest(read_size=size):
                result = invoke("--dump-json", "--read-size", size)
                self.assertEqual(result.returncode, 2, result.stderr)

    def test_unknown_and_incomplete_options_are_rejected(self):
        for arguments in (("--unknown-ztty-option",), ("--geometry",), ("--read-size",), ("--headless", "-e")):
            with self.subTest(arguments=arguments):
                self.assertEqual(invoke(*arguments).returncode, 2)

    def test_backend_option_consumes_its_value(self):
        for backend in ("terminal", "headless"):
            with self.subTest(backend=backend):
                result = invoke("--backend", backend, "-e", "/bin/sh", "-c", "printf selected")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, b"selected")
        self.assertEqual(invoke("--backend", "unknown-backend").returncode, 2)


class ElfTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.data = BINARY.read_bytes()
        if cls.data[:6] != b"\x7fELF\x02\x01":
            raise AssertionError("expected a little-endian ELF64 executable")
        header = struct.unpack_from("<HHIQQQIHHHHHH", cls.data, 16)
        cls.elf_type, cls.machine = header[:2]
        offset, stride, count = header[4], header[8], header[9]
        if stride < 56:
            raise AssertionError("invalid ELF program-header size")
        cls.segments = [
            struct.unpack_from("<IIQQQQQQ", cls.data, offset + index * stride)
            for index in range(count)
        ]

    def test_native_executable(self):
        self.assertIn(self.elf_type, (2, 3))
        self.assertEqual(self.machine, 62)
        self.assertTrue(os.access(BINARY, os.X_OK))

    def test_no_dynamic_loader_or_linked_libraries(self):
        self.assertFalse(any(segment[0] == 3 for segment in self.segments), "PT_INTERP present")
        for segment in self.segments:
            if segment[0] == 2:
                for offset in range(segment[2], segment[2] + segment[5], 16):
                    tag, _value = struct.unpack_from("<qQ", self.data, offset)
                    self.assertNotEqual(tag, 1, "DT_NEEDED library present")
                    if tag == 0:
                        break

    def test_nonexecutable_stack_and_separate_write_execute_permissions(self):
        stacks = [segment for segment in self.segments if segment[0] == 0x6474E551]
        self.assertTrue(stacks, "explicit PT_GNU_STACK required")
        self.assertTrue(all(not (segment[1] & 1) for segment in stacks), "executable stack")
        for segment in self.segments:
            if segment[0] == 1:
                self.assertNotEqual(segment[1] & 3, 3, "writable executable PT_LOAD segment")


def main():
    global BINARY
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=BINARY)
    parser.add_argument("--group", choices=("all", "core", "pty", "cli", "elf"), default="all")
    args = parser.parse_args()
    BINARY = args.binary.resolve()
    if not BINARY.is_file():
        parser.error(f"binary does not exist: {BINARY}; run asmr build first")
    groups = {"core": CoreTests, "pty": PtyTests, "cli": CliTests, "elf": ElfTests}
    suite = unittest.TestSuite()
    for name, test_class in groups.items():
        if args.group in ("all", name):
            suite.addTests(unittest.defaultTestLoader.loadTestsFromTestCase(test_class))
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    return 0 if result.wasSuccessful() else 1


if __name__ == "__main__":
    raise SystemExit(main())
