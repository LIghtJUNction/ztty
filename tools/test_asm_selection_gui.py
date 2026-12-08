#!/usr/bin/env python3
"""Real mouse selection pixels, with optional old-image native-view reload."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import sys
import time

from asm_native_test_support import PrivateX11
from test_asm_frontend_gui import CHILD

COLS, ROWS, PAD, FIRST = 80, 18, 12, 10
FG, BG = 0xFFF3E5, 0x45382E
TEXT_FG = 0xE8DED2
URL = "https://example.invalid/search?q=alpha%20beta&lang=zh-CN#part"
TEXT = "Readable 0123456789"
TITLE = "ztty owned selection acceptance"
NAME = "selection-acceptance"


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def process(pid):
    fields = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
    return {"pid": pid, "ppid": int(fields[1]), "starttime": int(fields[19]),
            "exe_sha256": digest(f"/proc/{pid}/exe")}


def identity(info):
    return {key: info[key] for key in ("uri", "id", "created_at", "broker_pid", "pid")}


def frame_data():
    rows = [
        ("normal", b"", TEXT),
        ("dim", b"\x1b[2m", TEXT),
        ("inverse", b"\x1b[7m", TEXT),
        ("dim+inv", b"\x1b[2;7m", TEXT),
        ("literal", b"\x1b[38;2;232;222;210;48;2;22;20;18m", TEXT),
        ("other RGB", b"\x1b[38;2;1;2;3;48;2;240;100;30m", TEXT),
        ("conceal", b"", "VISIBLE "),
        ("OSC8", b"\x1b]8;;https://example.invalid/selection\x1b\\", TEXT),
        ("wide", b"", "中文"),
        ("reference", b"\x1b[38;2;255;243;229;48;2;69;56;46m", TEXT),
        ("CJK ref", b"\x1b[38;2;255;243;229;48;2;69;56;46m", "中文"),
        ("URL", b"", URL),
        ("URL ref", b"\x1b[4m", URL),
        ("inv ref", b"\x1b[38;2;22;20;18;48;2;232;222;210m", TEXT),
        ("dimiv ref", b"\x1b[38;2;11;10;9;48;2;232;222;210m", TEXT),
    ]
    data = bytearray(b"\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?25l\x1b[0m\x1b[2J\x1b[H")
    for row, (label, style, text) in enumerate(rows):
        data.extend(f"\x1b[{row + 1};1H{label:<{FIRST}}".encode())
        data.extend(style)
        data.extend(text.encode())
        if label == "conceal":
            data.extend(b"\x1b[8mHIDDEN\x1b[28m END")
        if label == "OSC8":
            data.extend(b"\x1b]8;;\x1b\\")
        data.extend(b"\x1b[0m")
    return bytes(data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", default="build/ztty", type=Path)
    parser.add_argument("--previous-binary", type=Path,
                        help="start only this fixture with an old ELF, then reload --binary")
    parser.add_argument("--xvfb", default=shutil.which("Xvfb"))
    parser.add_argument("--font-path")
    parser.add_argument("--font", default="monospace:pixelsize=24")
    parser.add_argument("--require-unix", action="store_true")
    parser.add_argument("--output", type=Path, default=Path("artifacts/asm/selection-gui"))
    args = parser.parse_args()
    assert args.xvfb, "Xvfb required"
    args.binary = args.binary.resolve(strict=True)
    initial = (args.previous_binary or args.binary).resolve(strict=True)
    args.output.mkdir(parents=True, exist_ok=True)
    target_hash = digest(args.binary)
    report = {"candidate_sha256": target_hash, "initial_sha256": digest(initial),
              "private_fixture_only": True, "checks": [], "failures": [], "ok": False}

    def check(name, condition, **details):
        entry = {"name": name, "passed": bool(condition), **details}
        report["checks"].append(entry)
        if not condition:
            report["failures"].append(name)
        print(("PASS: " if condition else "FAIL: ") + name, flush=True)
        return condition

    try:
        with PrivateX11(initial, args.xvfb, args.font_path, args.require_unix) as fx:
            # The fixture owns this file and broker; no user configuration is read.
            fx.config.write_text(
                f"font={args.font}\nrenderer=software\nforeground=#e8ded2\nbackground=#161412\n"
                "window-padding=12\nbackground-opacity=100\nbackground-blur=false\n"
                "cursor-blink=false\nselection-foreground=#fff3e5\nselection-background=#45382e\n"
            )
            # The actual ELF's opener resolves only this inert test helper.
            # It records argv and never invokes a browser or accesses the URL.
            opener_dir = fx.root / "open-bin"
            opener_dir.mkdir(mode=0o700)
            opener_log = fx.root / "opened-url.jsonl"
            opener = opener_dir / "xdg-open"
            opener.write_text(
                f"#!{sys.executable}\nimport json,sys\n"
                f"with open({str(opener_log)!r}, 'a') as output:\n"
                "    output.write(json.dumps(sys.argv[1:]) + '\\n')\n"
            )
            opener.chmod(0o700)
            fx.env["PATH"] = str(opener_dir) + os.pathsep + fx.env.get("PATH", os.defpath)
            d = fx.driver
            root = fx.root / "child"
            root.mkdir()
            child = fx.root / "child.py"
            child.write_text(CHILD)
            app = fx.launch("--backend", "x11", "--name", NAME, "--title", TITLE,
                            "--geometry", f"{COLS}x{ROWS}", "-e", sys.executable, child, root)
            d.wait(lambda: (root / "ready").exists())
            window = fx.window(TITLE)
            child_pid = int((root / "pid").read_text())
            before_info = fx.cli("info", NAME)
            before_identity = identity(before_info)
            child_before = process(child_pid)
            roles_before = {"frontend": process(app.pid),
                            "broker": process(before_info["broker_pid"]),
                            "worker": process(child_before["ppid"])}
            tty_before = os.stat(f"/proc/{child_pid}/fd/0").st_rdev
            report["before"] = {"session": before_identity, "roles": roles_before,
                                "child": child_before, "tty_rdev": tty_before}
            command_id = 0

            def output(data):
                nonlocal command_id
                command_id += 1
                pending = root / f"command-{command_id}.tmp"
                pending.write_bytes(data)
                pending.replace(root / f"command-{command_id}")
                d.wait(lambda: (root / f"done-{command_id}").exists())
                time.sleep(.12)

            def capture(name):
                from PIL import Image
                width, height, pixels = d.pixels(window)
                image = Image.new("RGB", (width, height))
                image.putdata([((v >> 16) & 255, (v >> 8) & 255, v & 255) for v in pixels])
                image.save(args.output / f"{name}.png")
                return width, height, pixels

            output(frame_data())
            capture("before-reload" if args.previous_binary else "unselected")
            if args.previous_binary:
                # Use the candidate CLI with only the fixture's private endpoint.
                fx.binary = str(args.binary)
                old_window = window
                reply = fx.cli("reload", "--binary", args.binary, timeout=40)
                check("reload transaction accepted", reply.get("reloaded") is True, reply=reply)
                window = fx.window(TITLE)
                after_info = fx.cli("info", NAME)
                child_after = process(child_pid)
                after_roles = {name: process(value["pid"]) for name, value in roles_before.items()}
                report["after"] = {"session": identity(after_info), "roles": after_roles,
                                   "child": child_after, "window_before": old_window,
                                   "window_after": window}
                intact = identity(after_info) == before_identity
                intact &= all(after_roles[name]["starttime"] == before["starttime"]
                              for name, before in roles_before.items())
                intact &= (child_after["starttime"] == child_before["starttime"]
                           and child_after["ppid"] == child_before["ppid"]
                           and os.stat(f"/proc/{child_pid}/fd/0").st_rdev == tty_before)
                check("frontend, broker, worker and PTY identities survive", intact)
                changed = all(value["exe_sha256"] == target_hash for value in after_roles.values())
                check("every native role executes the candidate image", changed, roles=after_roles)
                assert intact and changed, "native frontend executable handoff did not complete"
                previous_input = (root / "input").read_bytes()
                d.key(window, ord("z"))
                d.wait(lambda: (root / "input").read_bytes() == previous_input + b"z")
                check("same child receives keyboard input after native-view reload", True)
                output(frame_data())
                capture("after-reload-unselected")
            else:
                check("native frontend executes the candidate image",
                      process(app.pid)["exe_sha256"] == target_hash)

            width, height = d.geometry(window)
            assert (width - 2 * PAD) % COLS == 0 and (height - 2 * PAD) % ROWS == 0
            cw, ch = (width - 2 * PAD) // COLS, (height - 2 * PAD) // ROWS
            assert cw > 0 and ch > 0
            report["cell_pixels"] = [cw, ch]

            def crop(frame, row, start, columns):
                w, h, pixels = frame
                assert (w, h) == (width, height)
                x, y = PAD + start * cw, PAD + row * ch
                return [pixels[yy * w + xx] for yy in range(y, y + ch)
                        for xx in range(x, x + columns * cw)]

            def drag(row, start, end, name, reverse=False):
                lo = PAD + start * cw + max(1, cw // 4)
                hi = PAD + end * cw + max(2, 3 * cw // 4)
                x0, x1 = (hi, lo) if reverse else (lo, hi)
                y = PAD + row * ch + ch // 2
                d.mouse(window, 4, 1, x0, y)
                d.mouse(window, 6, 0, x1, y, 256)
                d.mouse(window, 5, 1, x1, y, 256)
                d.wait(lambda: d.x.XGetSelectionOwner(d.d, 1) == window)
                copied = d.copy_text(1)
                time.sleep(.12)
                return capture(name), copied

            baseline = capture("reference-frame")
            # Application-rendered selections often use SGR7 without a native
            # mouse selection. Compare before any drag can override its colors.
            for row, reference_row, label, foreground in (
                    (2, 13, "SGR7", 0x161412),
                    (3, 14, "SGR2+7", 0x0B0A09)):
                region = crop(baseline, row, FIRST, len(TEXT))
                expected = crop(baseline, reference_row, FIRST, len(TEXT))
                assert expected.count(foreground) >= 4 and expected.count(TEXT_FG) >= cw * ch, \
                    "explicit inverse-color reference did not reach actual pixels"
                check(f"{label} without mouse selection matches explicit inverse RGB",
                      region == expected,
                      foreground_pixels=region.count(foreground),
                      background_pixels=region.count(TEXT_FG),
                      differing_pixels=sum(a != b for a, b in zip(region, expected)))
            reference = crop(baseline, 9, FIRST, len(TEXT))
            assert reference.count(FG) >= 4 and reference.count(BG) >= cw * ch, \
                "explicit reference foreground/background did not reach actual pixels"
            for row, name in enumerate(("normal", "dim", "inverse", "dim-inverse", "literal-RGB", "other-RGB")):
                selected, copied = drag(row, FIRST, FIRST + len(TEXT) - 1, f"selected-{name}")
                region = crop(selected, row, FIRST, len(TEXT))
                check(f"{name}: real selection matches explicit readable RGB reference",
                      region == reference and copied == TEXT.encode(),
                      foreground_pixels=region.count(FG), background_pixels=region.count(BG),
                      differing_pixels=sum(a != b for a, b in zip(region, reference)),
                      copied=copied.decode(errors="replace"))
            selected, copied = drag(0, FIRST, FIRST + len(TEXT) - 1, "selected-reverse-drag", True)
            check("reverse drag preserves readable pixels and complete text",
                  crop(selected, 0, FIRST, len(TEXT)) == reference and copied == TEXT.encode())

            selected, copied = drag(6, FIRST, FIRST + len("VISIBLE HIDDEN END") - 1, "selected-conceal")
            visible = crop(selected, 6, FIRST, len("VISIBLE "))
            hidden = crop(selected, 6, FIRST + len("VISIBLE "), len("HIDDEN"))
            check("SGR conceal stays hidden while selected visible text remains readable",
                  visible.count(FG) >= 4 and visible.count(BG) >= cw
                  and hidden == [BG] * len(hidden),
                  visible_foreground_pixels=visible.count(FG),
                  concealed_non_background_pixels=sum(p != BG for p in hidden))

            selected, copied = drag(7, FIRST, FIRST + len(TEXT) - 1, "selected-OSC8")
            region = crop(selected, 7, FIRST, len(TEXT))
            check("OSC8 link selection has readable foreground and opaque background",
                  region.count(FG) >= 4 and region.count(BG) >= cw * ch and copied == TEXT.encode(),
                  foreground_pixels=region.count(FG), background_pixels=region.count(BG))

            cjk_reference = crop(baseline, 10, FIRST, 2)
            assert cjk_reference.count(FG) >= 4 and cjk_reference.count(BG) >= cw, \
                "CJK reference has no visible glyph; verify the installed CJK font"
            for offset, name in ((0, "leading-half"), (1, "trailing-half")):
                selected, copied = drag(8, FIRST + offset, FIRST + offset, f"selected-CJK-{name}")
                region = crop(selected, 8, FIRST, 2)
                check(f"CJK {name}: selects one complete visible wide character",
                      region == cjk_reference and copied == "中".encode(),
                      foreground_pixels=region.count(FG), background_pixels=region.count(BG),
                      differing_pixels=sum(a != b for a, b in zip(region, cjk_reference)),
                      copied=copied.decode(errors="replace"))
            assert FIRST + len(URL) <= COLS
            # Check the post-reload view's actual environment before any click
            # can reach the opener; a lost PATH must fail without opening anything.
            expected_path = os.fsencode("PATH=" + fx.env["PATH"])
            assert expected_path in Path(f"/proc/{app.pid}/environ").read_bytes().split(b"\0"), \
                "native view lost the test-only opener PATH"
            link_frame = capture("ordinary-url-underline")
            link_pixels = crop(link_frame, 11, FIRST, len(URL))
            explicit_pixels = crop(link_frame, 12, FIRST, len(URL))
            line_width = len(URL) * cw
            underline_rows = [
                y for y in range(ch)
                if all(pixel == TEXT_FG for pixel in
                       explicit_pixels[y * line_width:(y + 1) * line_width])
            ]
            check("ordinary URL underline matches the same text with explicit SGR4",
                  link_pixels == explicit_pixels and bool(underline_rows),
                  underline_rows=underline_rows,
                  differing_pixels=sum(a != b for a, b in zip(link_pixels, explicit_pixels)))

            def opened_urls():
                if not opener_log.exists():
                    return []
                value = opener_log.read_text()
                if not value.endswith("\n"):
                    return []
                return [json.loads(line) for line in value.splitlines()]

            y = PAD + 11 * ch + ch // 2
            x = PAD + FIRST * cw + max(1, cw // 4)
            d.mouse(window, 4, 1, x, y)
            d.mouse(window, 5, 1, x, y, 256)
            copied = d.copy_text(1)
            time.sleep(.12)
            check("ordinary URL left click selects text without opening it",
                  copied == b"h" and opened_urls() == [],
                  copied=copied.decode(errors="replace"), opener_argv=opened_urls())
            # Hit the query itself to prove the complete URL is resolved.
            x = PAD + (FIRST + URL.index("?") + 2) * cw + cw // 2
            d.mouse(window, 4, 1, x, y, 4)
            d.mouse(window, 5, 1, x, y, 260)
            d.wait(lambda: opened_urls())
            time.sleep(.12)
            opened = opened_urls()
            check("Ctrl-left click forwards the complete URL as one inert opener argument",
                  opened == [[URL]], opener_argv=opened)
            check("selection and link gestures stay frontend-local without mouse input to the child",
                  (root / "input").read_bytes() == (previous_input + b"z" if args.previous_binary else b""))
            report["ok"] = not report["failures"]
    except BaseException as error:
        report["error"] = f"{type(error).__name__}: {error}"
        raise
    finally:
        (args.output / "report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
