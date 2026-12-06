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
        script.write_text("#!/usr/bin/python3\nimport json,os,sys\n"
                          "open(os.environ['SSH_CAPTURE'],'w').write(json.dumps(sys.argv[1:]))\n"
                          "sys.exit(int(os.environ.get('SSH_EXIT','0')))\n")
        script.chmod(0o700)
        self.remote = self.root / "remote ztty's executable"
        self.remote.write_text("#!/usr/bin/python3\nimport json,os,sys\n"
                               "open(os.environ['REMOTE_CAPTURE'],'w').write(json.dumps(sys.argv[1:]))\n")
        self.remote.chmod(0o700)

    def run_ssh(self, *args, code=0, env=None):
        value = subprocess.run([str(self.binary), "ssh", *map(str,args)], env=env or self.env,
                               capture_output=True, timeout=4)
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
        subprocess.run(["/bin/sh","-c",argv[-1]],env=self.env,check=True,timeout=3)
        self.assertEqual(json.loads(self.remote_capture.read_text()),["mux","attach","literal","--",*words])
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
        self.assertEqual(shlex.split(argv[-1])[-4:],["mux","attach","--observe","main"])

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


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary",type=Path,default=ROOT/"build/ztty")
    args=parser.parse_args()
    SshTests.binary=args.binary.resolve(strict=True)
    result=unittest.TextTestRunner(verbosity=2).run(unittest.defaultTestLoader.loadTestsFromTestCase(SshTests))
    return not result.wasSuccessful()


if __name__=="__main__":
    raise SystemExit(main())
