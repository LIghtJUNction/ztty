#!/usr/bin/env python3
"""Validate SSH identity retention through real broker/worker metadata snapshots."""
import argparse
import json
from pathlib import Path
import unittest
from test_asm_sessions import BrokerTests

class Profiles(BrokerTests):
    def profile(self, **changes):
        return dict(destination='user@example.test', session='remote-main',
                    remote_bin='/home/user/bin/remote ztty',
                    control_path='/tmp/private-ssh/%C', port=2202,
                    identity='/private/key', ssh_config='/private/config', **changes)

    def test_remote_identity_survives_worker_read_info_and_list(self):
        p=self.profile()
        created=self.create(['/bin/sh','-c','printf READY; sleep 20'],_ssh=p)
        expected={'destination':p['destination'],'session':p['session']}
        self.assertEqual(created['remote'],expected)
        value=self.read_until(created,lambda r:'READY' in r['output'])
        self.assertEqual(value['remote'],expected)
        info=self.rpc(dict(op='info',session=created['uri']))
        self.assertEqual(info['remote'],expected)
        listed=self.rpc(dict(op='list'))['sessions']
        self.assertEqual(next(i for i in listed if i['uri']==created['uri'])['remote'],expected)
        for response in (created,value,info,listed):
            self.assertNotIn('/private/',json.dumps(response))

    def test_invalid_profile_is_rejected_before_child_creation(self):
        marker=self.root/'unexpected-child'
        cases=[None,[],{},self.profile()|{'port':65536},self.profile()|{'port':-1},
               self.profile()|{'session':'-bad'},self.profile()|{'session':'a'*65},
               self.profile()|{'destination':'-oProxyCommand=bad'},
               self.profile()|{'destination':'ssh://user@example.test:22'},
               self.profile()|{'control_path':'relative/%C'},
               self.profile()|{'remote_bin':'-bad'},
               self.profile()|{'remote_bin':'x\0suffix'},
               self.profile()|{'identity':'/a\x1b[31m'},
               self.profile()|{'ssh_config':'/a\u0085b'}]
        # null is explicitly the same as an absent optional profile.
        cases=cases[1:]
        before={s['uri'] for s in self.rpc({'op':'list'})['sessions']}
        for index,p in enumerate(cases):
            with self.subTest(profile=index):
                self.rpc(dict(op='create',name='bad-profile-'+str(index),cols=20,rows=4,
                    command=['/bin/touch',str(marker)],_ssh=p),error=True)
                self.assertFalse(marker.exists())
        after={s['uri'] for s in self.rpc({'op':'list'})['sessions']}
        self.assertEqual(before,after)

    def test_optional_paths_and_maximum_bounds(self):
        for p in (self.profile()|{'identity':None,'ssh_config':None,'port':0},
                  self.profile()|{'remote_bin':'/'+('r'*4095),'identity':'/'+('i'*4095),
                                  'ssh_config':'/'+('c'*4095),'session':'s'*64}):
            created=self.create(['/bin/sleep','20'],_ssh=p)
            self.assertEqual(created['remote']['session'],p['session'])
            self.assertEqual(self.rpc(dict(op='read',session=created['uri']))['remote'],created['remote'])
        for key in ('remote_bin','identity','ssh_config'):
            p=self.profile()|{key:'/'+('x'*4096)}
            self.rpc(dict(op='create',name='oversized-'+key,command=['/bin/true'],_ssh=p),error=True)

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--binary',default='build/ztty')
    parser.add_argument('--unix',action='store_true')
    args=parser.parse_args()
    Profiles.binary=str(Path(args.binary).resolve());Profiles.unix=args.unix
    suite=unittest.TestSuite(Profiles(name) for name in Profiles.__dict__ if name.startswith('test_'))
    raise SystemExit(not unittest.TextTestRunner(verbosity=2).run(suite).wasSuccessful())
