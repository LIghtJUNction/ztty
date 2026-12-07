#!/usr/bin/env python3
"""Check actual exec argv and remote-shell quoting using an owned SSH driver.

The driver exercises the production CLI's exec path and executes its generated
remote command through /bin/sh. It does not impersonate an authenticated server;
the separate real-sshd acceptance suite covers transport and connection reuse.
"""
from __future__ import annotations
import argparse
import json
import os
from pathlib import Path
import shlex
import stat
import subprocess
import sys
import tempfile
import time
import signal
import unittest

ROOT = Path(__file__).resolve().parents[1]


class SshTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="za-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.capture = self.root / "argv.json"
        self.remote_capture = self.root / "remote.json"
        self.env = dict(os.environ, PATH=str(self.bin), XDG_RUNTIME_DIR=str(self.root),
                        SSH_CAPTURE=str(self.capture), REMOTE_CAPTURE=str(self.remote_capture))
        script = self.bin / "ssh"
        script.write_text("#!/usr/bin/python3\nimport json,os,shlex,sys,time\nfrom pathlib import Path\nargs=sys.argv[1:]\ncapture=Path(os.environ['SSH_CAPTURE'])\ncapture.write_text(json.dumps(args))\ncalls=capture.with_suffix('.jsonl')\nhistory=[json.loads(x) for x in calls.read_text().splitlines()] if calls.exists() else []\nwith calls.open('a') as f:f.write(json.dumps(args)+'\\n')\nwords=shlex.split(args[-1])\nif 'SSH_EXIT' in os.environ:sys.exit(int(os.environ['SSH_EXIT']))\nif 'resolve' in words:\n    number=sum('resolve' in shlex.split(x[-1]) for x in history)\n    if number and os.environ.get('SSH_PROBE_EXIT'):sys.exit(int(os.environ['SSH_PROBE_EXIT']))\n    if os.environ.get('SSH_RESOLVE_EXIT'):sys.exit(int(os.environ['SSH_RESOLVE_EXIT']))\n    identity=2 if number and os.environ.get('SSH_CHANGE_ID') else 1\n    exit_code=int(os.environ['SSH_REMOTE_EXIT']) if 'SSH_REMOTE_EXIT' in os.environ else None\n    print(json.dumps(dict(uri='ztty://mux/fixture',id=identity,created_at=123456789,\n                         broker_pid=1234,running=exit_code is None,exit_code=exit_code)))\n    sys.exit(0)\nif 'attach' in words:\n    number=sum('attach' in shlex.split(x[-1]) for x in history)\n    if os.environ.get('SSH_ATTACH_SLEEP'):\n        capture.with_suffix('.pid').write_text(str(os.getpid()))\n        time.sleep(float(os.environ['SSH_ATTACH_SLEEP']))\n    statuses=os.environ.get('SSH_ATTACH_STATUSES','0').split(',')\n    sys.exit(int(statuses[min(number,len(statuses)-1)]))\nsys.exit(0)\n")
        script.chmod(0o700)
        self.remote = self.root / "remote ztty's executable"
        self.remote.write_text("#!/usr/bin/python3\nimport json,os,sys\n"
                               "open(os.environ['REMOTE_CAPTURE'],'w').write(json.dumps(sys.argv[1:]))\n")
        self.remote.chmod(0o700)

    def calls(self):
        path=self.capture.with_suffix(".jsonl")
        return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

    def run_ssh(self, *args, code=0, env=None, timeout=5):
        value = subprocess.run([str(self.binary), "ssh", *map(str,args)], env=env or self.env,
                               capture_output=True, timeout=timeout)
        self.assertEqual(value.returncode, code, (value.returncode,value.stdout,value.stderr,args))
        return json.loads(self.capture.read_text()) if self.capture.exists() else None

    def test_exact_local_argv_private_control_directory_and_exit_status(self):
        identity = self.root / "id with ' quotes"
        config = self.root / "config with spaces"
        argv = self.run_ssh("--terminal", "-p", "2222", "-i", identity, "-F", config,
                            "--remote-bin", self.remote, "user@host_alias", "my.session")
        self.assertEqual(argv[0], "-tt")
        self.assertEqual(argv[argv.index("-i")+1],str(identity))
        self.assertEqual(argv[argv.index("-F")+1],str(config))
        self.assertEqual(argv[argv.index("-p")+1],"2222")
        self.assertIn("ControlMaster=auto",argv)
        self.assertIn("ControlPersist=60",argv)
        control = Path(argv[argv.index("-S")+1])
        self.assertEqual(control.name,"%C")
        self.assertEqual(stat.S_IMODE(control.parent.stat().st_mode),0o700)
        self.assertEqual(control.parent.stat().st_uid,os.getuid())
        self.assertEqual(argv[-2],"user@host_alias")
        self.run_ssh("--list","host",code=37,env=dict(self.env,SSH_EXIT="37"))

    def test_remote_shell_preserves_literals_and_does_not_execute_embedded_syntax(self):
        marker = self.root / "must-not-exist"
        words = ["program with spaces", "a'b", "", '"quotes"',
                 "$(touch " + str(marker) + ")", "`touch " + str(marker) + "`", "; echo nope", "中文"]
        argv = self.run_ssh("--terminal","--remote-bin",self.remote,"host","literal","--",*words)
        prepare=self.calls()[0]
        subprocess.run(["/bin/sh","-c",prepare[-1]],env=self.env,check=True,timeout=3)
        self.assertEqual(json.loads(self.remote_capture.read_text()),["mux","resolve","--terminal","literal","--",*words])
        attached=shlex.split(argv[-1])
        self.assertNotIn("--",attached)
        self.assertIn("--expected",attached)
        self.assertFalse(marker.exists())

    def test_uri_port_ipv6_and_action_selection(self):
        argv = self.run_ssh("--list","ssh://user@host:2201")
        self.assertEqual(argv[0],"-T")
        self.assertEqual(argv[-2],"user@host")
        self.assertEqual(argv[argv.index("-p")+1],"2201")
        self.assertEqual(shlex.split(argv[-1])[-2:],["mux","list"])
        argv = self.run_ssh("--close","ssh://user@[2001:db8::1]:2022","session")
        self.assertEqual(argv[-2],"user@2001:db8::1")
        self.assertEqual(shlex.split(argv[-1])[-3:],["mux","close","session"])
        argv = self.run_ssh("--terminal","--observe","[::1]","main")
        self.assertEqual(argv[-2],"::1")
        command=shlex.split(argv[-1])
        self.assertEqual(command[command.index('mux'):command.index('mux')+2],['mux','attach'])
        self.assertIn("--observe",command)
        self.assertIn("--expected",command)
        self.assertEqual(command[-1],"main")

    def test_invalid_options_are_rejected_before_exec(self):
        cases = [[],["--list","host","extra"],["--terminal","--list","host"],
                 ["--terminal","--observe","--takeover","host"],
                 ["--terminal","--observe","host","--","true"],
                 ["--terminal","--tab","other","host"],
                 ["-p","0","host"],["-p","65536","host"],["-p","1","-p","2","host"],
                 ["-p","22","ssh://host:23"],["ssh://host/path"],["user@@host"],
                 ["ssh://[nope]:22"],["-host"],["host",".."],["host","."],["host","-bad"],
                 ["--remote-bin","-evil","host"],["host","--",""],
                 ["host","--","echo","line\nbreak"],["host","--","echo","\u0085"],
                 ["host","--","echo","x"*16385]]
        for args in cases:
            with self.subTest(args=[s[:100] for s in args]):
                self.assertIsNone(self.run_ssh(*args,code=2))

    def test_insecure_or_symlink_control_directory_is_rejected(self):
        control = self.root / "ztty-ssh"
        control.mkdir(mode=0o755)
        self.assertIsNone(self.run_ssh("--list","host",code=2))
        control.rmdir()
        real = self.root / "other"
        real.mkdir(mode=0o700)
        control.symlink_to(real,target_is_directory=True)
        self.assertIsNone(self.run_ssh("--list","host",code=2))

    def test_default_remote_bootstrap_uses_path_then_home(self):
        argv = self.run_ssh("--list","host")
        self.assertEqual(shlex.split(argv[-1])[0:2],["sh","-c"])
        self.assertIn('"$HOME/.local/bin/ztty"',shlex.split(argv[-1])[2])
        argv = self.run_ssh("--list","--remote-bin","ztty","host")
        self.assertEqual(shlex.split(argv[-1])[0:2],["sh","-c"])



    def test_reconnect_pins_identity_and_never_replays_creation_command(self):
        env=dict(self.env,SSH_ATTACH_STATUSES='255,0')
        self.run_ssh('--terminal','--remote-bin',self.remote,'host','work','--','one-shot','literal',env=env)
        calls=self.calls()
        self.assertEqual(len(calls),4)
        commands=[shlex.split(c[-1]) for c in calls]
        self.assertEqual(commands[0][-3:],['--','one-shot','literal'])
        expected=None
        for command in commands[1:]:
            self.assertNotIn('one-shot',command)
            self.assertIn('--expected',command)
            identity=json.loads(command[command.index('--expected')+1])
            self.assertEqual(set(identity),{'uri','id','created_at','broker_pid'})
            if expected is None:expected=identity
            self.assertEqual(identity,expected)
        self.assertIn('BatchMode=yes',calls[-1])
        self.assertIn('ConnectTimeout=10',calls[-1])

    def test_remote_exit_255_does_not_retry(self):
        started=time.monotonic()
        self.run_ssh('--terminal','host',code=255,
                     env=dict(self.env,SSH_ATTACH_STATUSES='255',SSH_REMOTE_EXIT='255'))
        self.assertEqual(len(self.calls()),3)
        self.assertLess(time.monotonic()-started,2)

    def test_initial_authentication_failure_is_returned_once(self):
        self.run_ssh('--terminal','host',code=255,env=dict(self.env,SSH_RESOLVE_EXIT='255'))
        self.assertEqual(len(self.calls()),1)
        self.assertNotIn('BatchMode=yes',self.calls()[0])

    def test_same_name_with_changed_identity_is_rejected(self):
        self.run_ssh('--terminal','host',code=1,
                     env=dict(self.env,SSH_ATTACH_STATUSES='255',SSH_CHANGE_ID='1'))
        self.assertEqual(len(self.calls()),3)

    def test_no_reconnect_preserves_exact_transport_status(self):
        self.run_ssh('--terminal','--no-reconnect','host',code=255,
                     env=dict(self.env,SSH_ATTACH_STATUSES='255'))
        self.assertEqual(len(self.calls()),2)

    def test_observe_mode_survives_every_reconnect_stage(self):
        self.run_ssh('--terminal','--observe','host',env=dict(self.env,SSH_ATTACH_STATUSES='255,0'))
        for args in self.calls():self.assertIn('--observe',shlex.split(args[-1]))

    def test_termination_reaps_the_owned_ssh_child(self):
        child=subprocess.Popen([str(self.binary),'ssh','--terminal','host'],env=dict(self.env,SSH_ATTACH_SLEEP='30'),
                               stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        self.addCleanup(lambda:child.kill() if child.poll() is None else None)
        marker=self.capture.with_suffix('.pid')
        deadline=time.monotonic()+3
        while not marker.exists() and time.monotonic()<deadline:time.sleep(.01)
        self.assertTrue(marker.exists())
        ssh_pid=int(marker.read_text())
        child.terminate()
        child.communicate(timeout=3)
        self.assertEqual(child.returncode,128+signal.SIGTERM)
        with self.assertRaises(ProcessLookupError):os.kill(ssh_pid,0)

    def terminal_client(self, *arguments, env=None, cols=80, rows=24):
        sys.path.insert(0,str(ROOT/'tests'))
        try:
            from ssh_mux import TerminalClient
        finally:
            sys.path.pop(0)
        client=TerminalClient([self.binary,'ssh','--terminal',*arguments],env or self.env,cols,rows)
        self.addCleanup(client.stop)
        return client

    def test_initial_geometry_is_sent_before_remote_command_creation(self):
        client=self.terminal_client('host',cols=113,rows=37)
        self.assertEqual(client.wait(3),0,client.diagnostic())
        command=shlex.split(self.calls()[0][-1])
        self.assertEqual(command[command.index('--geometry')+1],'113x37')
        for args in self.calls():
            words=shlex.split(args[-1])
            self.assertIn('mux',words)
            self.assertIn('--terminal',words)

    def test_detach_cancels_backoff_without_starting_another_ssh_child(self):
        client=self.terminal_client('host',env=dict(self.env,SSH_ATTACH_STATUSES='255'))
        deadline=time.monotonic()+3
        while b'disconnected; retry' not in client.tail and time.monotonic()<deadline:client.pump(.01)
        self.assertIn(b'disconnected; retry',client.tail)
        client.send(b'\x1d')
        self.assertEqual(client.wait(3),0,client.diagnostic())
        self.assertEqual(len(self.calls()),3)

    def test_unreachable_recovery_is_bounded_and_has_real_backoff(self):
        started=time.monotonic()
        result=subprocess.run([str(self.binary),'ssh','--terminal','host'],
                              env=dict(self.env,SSH_ATTACH_STATUSES='255',SSH_PROBE_EXIT='255'),
                              capture_output=True,timeout=80)
        elapsed=time.monotonic()-started
        self.assertEqual(result.returncode,255,result.stderr)
        self.assertEqual(result.stderr.count(b'disconnected; retry '),8)
        self.assertIn(b'reconnect stopped after 8 attempts',result.stderr)
        self.assertGreaterEqual(elapsed,55)
        self.assertEqual(len(self.calls()),11)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary",type=Path,default=ROOT/"build/ztty")
    args=parser.parse_args()
    SshTests.binary=args.binary.resolve(strict=True)
    result=unittest.TextTestRunner(verbosity=2).run(unittest.defaultTestLoader.loadTestsFromTestCase(SshTests))
    return not result.wasSuccessful()


if __name__=="__main__":
    raise SystemExit(main())
