#!/usr/bin/env python3
"""Grouped launchers retain a wait peer without becoming a second frontend."""
from __future__ import annotations
import argparse
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
import unittest

from test_asm_workspace_native import NativeWorkspaceTests


class LaunchWaitTests(NativeWorkspaceTests):
    def setUp(self):
        type(self).serial += 1
        self.target = f'wait-target-{self.serial}'
        self.target_process, self.target_info = self.start(self.target)

    def grouped(self, name, layout='--tab', exit_code=0, eof_before_exit=False):
        child = self.root / (name + '.py')
        child.write_text(
            'import os,sys,tty\nfrom pathlib import Path\n'
            'tty.setraw(0)\n'
            f'Path({str(self.root / (name + ".pid"))!r}).write_text(str(os.getpid()))\n'
            'os.write(1,b"grouped child ready")\n'
            'data=b""\n'
            'while b"EXIT" not in data:\n'
            ' part=os.read(0,4096)\n'
            ' if not part: break\n'
            ' data+=part\n' +
            ('os.close(0);os.close(1);os.close(2)\nimport time;time.sleep(.3)\n' if eof_before_exit else '') +
            f'sys.exit({exit_code})\n')
        process = subprocess.Popen(
            [self.binary, '--config', str(self.config), '--backend', 'x11',
             '--name', name, layout, self.target, '-e', sys.executable, str(child)],
            env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.owned.append(process)
        self.wait(lambda: (self.root / (name + '.pid')).exists())
        info = self.wait(lambda: (x if x['attached'] else None) if (x := self.info(name)) else None)
        self.assertEqual(info['window_id'], self.target_info['window_id'])
        self.assertEqual(info['input_owner'], 'local')
        time.sleep(.06)
        self.assertIsNone(process.poll(), 'grouped launcher returned before its attachment ended')
        return process, info

    def test_launch_child_status_is_retained(self):
        process, info = self.grouped('wait-status', '--split-right', 42)
        self.rpc(dict(op='write', session=info['uri'], data='EXIT'))
        self.assertEqual(process.wait(timeout=5), 42)
        self.assertIsNone(self.target_process.poll())
        self.assertTrue(self.info(self.target)['running'])

    def test_launch_eof_does_not_discard_later_exit_status(self):
        process, info = self.grouped('wait-early-eof', '--split-right', 42, True)
        self.rpc(dict(op='write', session=info['uri'], data='EXIT'))
        time.sleep(.12)
        self.assertIsNone(process.poll())
        self.assertTrue(self.info(info['uri'])['running'])
        self.assertEqual(process.wait(timeout=5), 42)
        self.assertIsNone(self.target_process.poll())

    def test_launch_detach_finishes_wait_and_preserves_child(self):
        process, info = self.grouped('wait-detach', '--split-down')
        identity = self.identity(info)
        self.action(info['uri'], 'detach')
        self.assertEqual(process.wait(timeout=5), 0)
        after = self.info(info['uri'])
        self.assertFalse(after['attached'])
        self.assertEqual(self.identity(after), identity)
        self.assertTrue(after['running'])
        self.assertIsNone(self.target_process.poll())
        self.rpc(dict(op='close', session=info['uri']))

    def test_launch_wait_survives_runtime_reload_and_idle_cpu(self):
        process, info = self.grouped('wait-reload')
        before = self.identity(info)
        stat = lambda: Path(f'/proc/{process.pid}/stat').read_text().rsplit(')', 1)[1].split()
        ticks = lambda: sum(int(x) for x in stat()[11:13])
        first = ticks()
        time.sleep(.35)
        self.assertLessEqual(ticks() - first, 1, 'idle launcher must sleep on the shared futex')
        for image in (self.after, self.before):
            result = subprocess.run([self.binary, 'reload', '--binary', str(image)],
                                    env=self.env, capture_output=True, text=True, timeout=40)
            self.assertEqual(result.returncode, 0, (result.stdout, result.stderr))
            self.assertTrue(json.loads(result.stdout)['reloaded'])
            self.assertIsNone(process.poll())
            self.assertEqual(self.identity(self.info(info['uri'])), before)
        self.rpc(dict(op='write', session=info['uri'], data='EXIT'))
        self.assertEqual(process.wait(timeout=5), 0)

    def test_launch_slot_reuse_keeps_original_exit_status(self):
        process, info = self.grouped('wait-slot-reuse', '--split-right', 42)
        original = self.rpc(dict(op='__view', session=info['uri']))
        os.kill(process.pid, signal.SIGSTOP)
        try:
            self.rpc(dict(op='write', session=info['uri'], data='EXIT'))
            self.wait(lambda: not Path(f"/proc/{original['worker_pid']}").exists())
            reused = None
            for index in range(64):
                replacement = self.detached(f'wait-replacement-{index}')
                view = self.rpc(dict(op='__view', session=replacement['uri']))
                if view['offset'] == original['offset']:
                    reused = replacement
                    break
            self.assertIsNotNone(reused, 'the original slot must actually be reused')
            self.assertNotEqual(reused['id'], info['id'])
            os.kill(process.pid, signal.SIGCONT)
            self.assertEqual(process.wait(timeout=5), 42)
            self.assertTrue(self.info(reused['uri'])['running'])
            self.assertIsNone(self.target_process.poll())
        finally:
            if process.poll() is None:
                os.kill(process.pid, signal.SIGCONT)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--binary', default='build/ztty')
    parser.add_argument('--xvfb', required=True)
    parser.add_argument('--require-unix', action='store_true')
    args = parser.parse_args()
    LaunchWaitTests.binary = str(Path(args.binary).resolve())
    LaunchWaitTests.xvfb = args.xvfb
    LaunchWaitTests.require_unix = args.require_unix
    names = [name for name in unittest.defaultTestLoader.getTestCaseNames(LaunchWaitTests)
             if name.startswith('test_launch_')]
    result = unittest.TextTestRunner(verbosity=2).run(
        unittest.TestSuite(LaunchWaitTests(name) for name in names))
    sys.exit(not result.wasSuccessful())
