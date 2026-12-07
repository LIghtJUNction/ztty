#!/usr/bin/env python3
"""Real static exec/fork tests of the watcher's owned DATA-page discard.

The exact production fork/discard/notification code is assembled into a tiny
static executable. Test-only hooks coordinate through an independent shared
memfd, without reading reclaimed DATA. /proc/pagemap and smaps observe PTEs and
private COW memory; mincore would also report the backing file's page cache.
The original stack, argv/env strings, DATA mapping and capacities stay intact.
"""
import mmap
import os
from pathlib import Path
import re
import select
import signal
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

HEADER = r'''.include "session.inc"
.include "session_view.inc"
.include "session_workspace.inc"
.include "terminal.inc"
.weak frontend_fork_discard,x11_fork_discard,wayland_fork_discard
.weak term_graphics_event,gfx_release_control
.hidden __bss_start,_end
.weak __watch_data_pages_begin,__watch_data_pages_end
.hidden __watch_data_pages_begin,__watch_data_pages_end
.equ T_CASE,6000
.equ T_MODE,6004
.equ T_PID,6008
.equ T_STATUS,6012
.equ T_DATA_LO,6016
.equ T_DATA_HI,6024
.equ T_BEGIN,6032
.equ T_END,6040
.equ T_ADVICE,6048
.equ T_MLOCK,6056
.equ T_PROTECT,6064
.equ T_CANARY,6072
.equ T_PHASE,6080
.equ T_GATE,6084
.text
'''

BEFORE = r'''
    lea __test_data_begin(%rip),%rdi
    lea __test_data_end(%rip),%rsi
    mov %rdi,T_DATA_LO(%rbx)
    mov %rsi,T_DATA_HI(%rbx)
    # Establish a child-private COW page for every DATA-covered page. Write
    # only inside DATA; partial boundary pages remain part of the test.
    movb $0xc3,(%rdi)
    add $4096,%rdi
    and $-4096,%rdi
.Lprobe_dirty_next:
    cmp %rsi,%rdi
    jae .Lprobe_dirty_done
    movb $0xc3,(%rdi)
    add $4096,%rdi
    jmp .Lprobe_dirty_next
.Lprobe_dirty_done:
    mov __watch_data_pages_begin@GOTPCREL(%rip),%rax
    mov %rax,T_BEGIN(%rbx)
    mov __watch_data_pages_end@GOTPCREL(%rip),%rdx
    mov %rdx,T_END(%rbx)
    movq $99,T_ADVICE(%rbx)
    movq $99,T_MLOCK(%rbx)
    movq $99,T_PROTECT(%rbx)
    cmpl $1,T_CASE(%rbx)
    jne .Lprobe_before_ready
    mov %rax,%rdi
    mov %rdx,%rsi
    sub %rdi,%rsi
    mov $149,%eax
    syscall
    mov %rax,T_MLOCK(%rbx)
.Lprobe_before_ready:
    movl $1,T_PHASE(%rbx)
    mov $202,%eax
    lea T_PHASE(%rbx),%rdi
    mov $1,%esi
    mov $1,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
.Lprobe_wait_gate:
    cmpl $1,T_GATE(%rbx)
    je .Lprobe_gate_ready
    mov $202,%eax
    lea T_GATE(%rbx),%rdi
    xor %esi,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    jmp .Lprobe_wait_gate
.Lprobe_gate_ready:
'''

AFTER = r'''
    cmpl $2,T_CASE(%rbx)
    jne .Lprobe_protect_done
    mov T_BEGIN(%rbx),%rdi
    mov T_END(%rbx),%rsi
    sub %rdi,%rsi
    xor %edx,%edx
    mov $10,%eax
    syscall
    mov %rax,T_PROTECT(%rbx)
.Lprobe_protect_done:
'''

DRIVER = r'''
.globl _start
_start:
    cld
    mov %rsp,original_sp(%rip)
    lea 8(%rsp),%rax
    mov %rax,process_argv(%rip)
    mov (%rsp),%rax
    lea 16(%rsp,%rax,8),%rdx
    mov %rdx,process_env(%rip)
    mov 16(%rsp),%rsi
    xor %r8d,%r8d
.Ldriver_fd:
    movzbl (%rsi),%eax
    test %eax,%eax
    jz .Ldriver_map
    sub $48,%eax
    imul $10,%r8d,%r8d
    add %eax,%r8d
    inc %rsi
    jmp .Ldriver_fd
.Ldriver_map:
    mov $9,%eax
    xor %edi,%edi
    mov $8192,%esi
    mov $3,%edx
    mov $1,%r10d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    js .Ldriver_fail
    mov %rax,shared_map(%rip)
    mov %rax,%rbx
    mov %rax,session_registry(%rip)
    mov %rax,session_view_state+V_SLOT(%rip)
    movl $2,S_USED(%rbx)
    movq $12345,S_ID(%rbx)
    movq $12345,session_view_state+V_ID(%rip)
    mov original_sp(%rip),%rcx
    mov 24(%rcx),%rdx
    movzbl (%rdx),%eax
    sub $48,%eax
    mov %eax,T_CASE(%rbx)
    mov 32(%rcx),%rdx
    xor %eax,%eax
    cmpb $119,(%rdx)
    sete %al
    mov %eax,T_MODE(%rbx)
    mov %eax,session_workspace_model+W_ENABLED(%rip)
    mov $39,%eax
    syscall
    mov %eax,session_view_state+V_PID(%rip)
    # Real initialized file-backed DATA: force a private parent copy before
    # fork. The child dirties its own copy; both are measured independently.
    lea __test_data_begin(%rip),%rdi
    lea __test_data_end(%rip),%rcx
    sub %rdi,%rcx
    mov $0x5a,%eax
    rep stosb
.Ldriver_open:
    call session_view_watch_open
    test %rax,%rax
    js .Ldriver_fail
    mov shared_map(%rip),%rbx
    mov session_view_state+V_WATCHPID(%rip),%eax
    mov %eax,T_PID(%rbx)
.Ldriver_before_wait:
    cmpl $1,T_PHASE(%rbx)
    je .Ldriver_before_ready
    mov $202,%eax
    lea T_PHASE(%rbx),%rdi
    xor %esi,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    jmp .Ldriver_before_wait
.Ldriver_before_ready:
    call .Ldriver_canary
    mov $1,%eax
    mov $1,%edi
    lea driver_before(%rip),%rsi
    mov $1,%edx
    syscall
    xor %eax,%eax
    xor %edi,%edi
    lea driver_command(%rip),%rsi
    mov $1,%edx
    syscall
    cmp $1,%rax
    jne .Ldriver_fail
    cmpb $71,driver_command(%rip)
    jne .Ldriver_fail
    movl $1,T_GATE(%rbx)
    mov $202,%eax
    lea T_GATE(%rbx),%rdi
    mov $1,%esi
    mov $1,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    call .Ldriver_notify
.Ldriver_ack:
    call .Ldriver_canary
    mov $1,%eax
    mov $1,%edi
    lea driver_ready(%rip),%rsi
    mov $1,%edx
    syscall
.Ldriver_read:
    xor %eax,%eax
    xor %edi,%edi
    lea driver_command(%rip),%rsi
    mov $1,%edx
    syscall
    cmp $1,%rax
    jne .Ldriver_fail
    movzbl driver_command(%rip),%eax
    cmp $87,%eax
    je .Ldriver_wake_ack
    cmp $83,%eax
    je .Ldriver_stop_continue
    cmp $69,%eax
    je .Ldriver_retire
    cmp $73,%eax
    je .Ldriver_identity
    cmp $84,%eax
    je .Ldriver_terminate
    jmp .Ldriver_fail
.Ldriver_wake_ack:
    call .Ldriver_wake
    call .Ldriver_notify
    jmp .Ldriver_ack
.Ldriver_stop_continue:
    mov $62,%eax
    mov session_view_state+V_WATCHPID(%rip),%edi
    mov $19,%esi
    syscall
    mov $61,%eax
    mov session_view_state+V_WATCHPID(%rip),%edi
    lea driver_wait_status(%rip),%rsi
    mov $2,%edx
    xor %r10d,%r10d
    syscall
    cmpl $0x137f,driver_wait_status(%rip)
    jne .Ldriver_fail
    mov $62,%eax
    mov session_view_state+V_WATCHPID(%rip),%edi
    mov $18,%esi
    syscall
    jmp .Ldriver_wake_ack
.Ldriver_retire:
    mov shared_map(%rip),%rbx
    movl $0,S_USED(%rbx)
    jmp .Ldriver_wake_exit
.Ldriver_identity:
    mov shared_map(%rip),%rbx
    incq S_ID(%rbx)
.Ldriver_wake_exit:
    call .Ldriver_wake
    call .Ldriver_notify
    jmp .Ldriver_wait_exit
.Ldriver_terminate:
    mov $62,%eax
    mov session_view_state+V_WATCHPID(%rip),%edi
    mov $15,%esi
    syscall
.Ldriver_wait_exit:
    mov $61,%eax
    mov session_view_state+V_WATCHPID(%rip),%edi
    lea driver_wait_status(%rip),%rsi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    cmp $-4,%rax
    je .Ldriver_wait_exit
    test %rax,%rax
    js .Ldriver_fail
    mov shared_map(%rip),%rbx
    mov driver_wait_status(%rip),%eax
    mov %eax,T_STATUS(%rbx)
    call .Ldriver_canary
    mov $1,%eax
    mov $1,%edi
    lea driver_finished(%rip),%rsi
    mov $1,%edx
    syscall
    mov $60,%eax
    xor %edi,%edi
    syscall
    ud2
.Ldriver_wake:
    mov shared_map(%rip),%rdi
    cmpl $0,T_MODE(%rdi)
    jne .Ldriver_workspace_wake
    add $S_CHANGE,%rdi
    jmp .Ldriver_futex_wake
.Ldriver_workspace_wake:
    add $R_CHANGE,%rdi
.Ldriver_futex_wake:
    lock incl (%rdi)
    mov $202,%eax
    mov $1,%esi
    mov $0x7fffffff,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    ret
.Ldriver_notify:
    mov session_view_state+V_WATCHFD(%rip),%eax
    mov %eax,driver_poll(%rip)
    movl $1,driver_poll+4(%rip)
    mov $7,%eax
    lea driver_poll(%rip),%rdi
    mov $1,%esi
    mov $2000,%edx
    syscall
    cmp $1,%rax
    jne .Ldriver_fail
    xor %eax,%eax
    mov session_view_state+V_WATCHFD(%rip),%edi
    lea driver_byte(%rip),%rsi
    mov $1,%edx
    syscall
    cmp $1,%rax
    jne .Ldriver_fail
    cmpb $1,driver_byte(%rip)
    jne .Ldriver_fail
    ret
.Ldriver_canary:
    lea __test_data_begin(%rip),%rdi
    lea __test_data_end(%rip),%rcx
    sub %rdi,%rcx
    mov $0x5a,%eax
    repe scasb
    jne .Ldriver_fail
    mov shared_map(%rip),%rax
    movq $1,T_CANARY(%rax)
    ret
.Ldriver_fail:
    mov $60,%eax
    mov $91,%edi
    syscall
    ud2
.section .rodata
.Lvi_zero: .quad 0
.Lvi_notify: .byte 1
driver_before: .byte 66
driver_ready: .byte 82
driver_finished: .byte 88
 .section .data
__test_data_begin:
    .fill DATA_BYTES,1,165
__test_data_end:
.bss
.balign 4096
session_view_state: .skip V_SIZE
session_workspace_model: .skip W_SIZE
session_registry: .skip 8
process_argv: .skip 8
process_env: .skip 8
.Lvi_pipe: .skip 8
term_storage: .skip 8
term_screen_bytes: .skip 8
term_hist: .skip 8
term_hist_bytes: .skip 8
term_cluster_pool: .skip 8
term_links: .skip 8
session_workspace_mailbox: .skip 8
original_sp: .skip 8
shared_map: .skip 8
driver_command: .skip 1
driver_byte: .skip 1
.balign 8
driver_poll: .skip 8
driver_wait_status: .skip 4
.balign 4096
.section .note.GNU-stack,"",@progbits
'''

LINKER = r'''OUTPUT_FORMAT("elf64-x86-64")
OUTPUT_ARCH(i386:x86-64)
ENTRY(_start)
PHDRS {
  code PT_LOAD FILEHDR PHDRS FLAGS(5);
  writable PT_LOAD FLAGS(6);
  stack PT_GNU_STACK FLAGS(6);
}
SECTIONS {
  . = 0x400000 + SIZEOF_HEADERS;
  .text : { *(.text .text.*) } :code
  .rodata : { *(.rodata .rodata.*) } :code
  . = ALIGN(4096) + DATA_OFFSET;
  .data : { *(.data .data.*) *(.got .got.*) } :writable
  DATA_BOUNDS
  . = ALIGN(4096);
  .bss (NOLOAD) : {
    __bss_start = .;
    *(.bss .bss.*)
    . = ALIGN(4096);
  } :writable
  _end = .;
  /DISCARD/ : { *(.note.GNU-stack) *(.comment) }
}
'''


def build(source, include, linker, folder, name, layout='full', bounds='normal', omit_advice=False):
    text = source.read_text()
    first = text.index('session_view_watch_open:\n')
    body = text[first:text.index('\nsession_view_watch_close:', first)]
    anchor = '1:  # Every owner has been released.'
    assert body.count(anchor) == 1
    body = body.replace(anchor, '1:\n'+BEFORE+'    # Every owner has been released.', 1)
    anchor = '    syscall\n.Lwatch_data_ready:\n'
    assert body.count(anchor) == 1
    body = body.replace(anchor, '    syscall\n    mov %rax,T_ADVICE(%rbx)\n.Lwatch_data_ready:\n'+AFTER, 1)
    if omit_advice:
        anchor = '    mov $28,%eax\n    syscall\n    mov %rax,T_ADVICE(%rbx)\n.Lwatch_data_ready:'
        assert body.count(anchor) == 1
        body = body.replace(anchor, '    xor %eax,%eax\n    mov %rax,T_ADVICE(%rbx)\n.Lwatch_data_ready:', 1)
    declarations = re.findall(r'^  PROVIDE_HIDDEN\(__watch_data_pages_(?:begin|end) = .*?\);$', linker.read_text(), re.M)
    assert len(declarations) == 2, 'use the real production linker expressions'
    expressions = '\n'.join(declarations)
    if bounds == 'missing':
        expressions = ''
    elif bounds == 'missing_begin':
        expressions = '\n'.join(x for x in declarations if '_end =' in x)
    elif bounds == 'missing_end':
        expressions = '\n'.join(x for x in declarations if '_begin =' in x)
    elif bounds == 'equal':
        expressions = 'PROVIDE_HIDDEN(__watch_data_pages_begin = ADDR(.data));\nPROVIDE_HIDDEN(__watch_data_pages_end = ADDR(.data));'
    elif bounds == 'reversed':
        expressions = 'PROVIDE_HIDDEN(__watch_data_pages_begin = ADDR(.data)+SIZEOF(.data));\nPROVIDE_HIDDEN(__watch_data_pages_end = ADDR(.data));'
    else:
        assert bounds == 'normal'
    offset, size = {'full': (0, 4096), 'partial': (128, 8192), 'small': (128, 512)}[layout]
    assembly = folder/(name+'.s')
    assembly.write_text(HEADER+body+DRIVER.replace('DATA_BYTES', str(size)))
    script = folder/(name+'.ld')
    script.write_text(LINKER.replace('DATA_OFFSET', str(offset)).replace('DATA_BOUNDS', expressions))
    obj, exe = folder/(name+'.o'), folder/name
    subprocess.run(['as', '--64', '--fatal-warnings', '-I', str(include), '-o', str(obj), str(assembly)], check=True)
    subprocess.run(['ld', '-static', '-nostdlib', '--build-id=none', '-z', 'noexecstack',
                    '-z', 'max-page-size=0x1000', '-T', str(script), '-o', str(exe), str(obj)], check=True)
    relocations = subprocess.check_output(['readelf', '-rW', str(exe)], text=True)
    assert 'There are no relocations' in relocations
    return exe


def read_ready(process, expected):
    assert select.select([process.stdout], [], [], 4)[0], 'owned fixture timeout'
    data = os.read(process.stdout.fileno(), 1)
    assert data == expected, (data, process.poll())


def page_state(pid, pages):
    fd = os.open(f'/proc/{pid}/pagemap', os.O_RDONLY)
    try:
        result = {}
        for page in pages:
            raw = os.pread(fd, 8, page//4096*8)
            assert len(raw) == 8, 'short pagemap read'
            entry, = struct.unpack('<Q', raw)
            result[page] = {'present': bool(entry & (1 << 63)),
                            'exclusive': bool(entry & (1 << 56)),
                            'swapped': bool(entry & (1 << 62))}
        return result
    finally:
        os.close(fd)


def data_mappings(pid, pages, exe):
    found = []
    current = None
    for line in Path(f'/proc/{pid}/smaps').read_text().splitlines():
        match = re.match(r'^([0-9a-f]+)-([0-9a-f]+)\s+(\S+)\s+', line)
        if match:
            lo, hi = int(match[1], 16), int(match[2], 16)
            if any(lo <= page < hi for page in pages):
                assert str(exe) in line and match[3].endswith('p'), 'DATA must be private file-backed'
                current = {'mapping': line, 'begin': lo, 'end': hi, 'permissions': match[3]}
                found.append(current)
            else:
                current = None
        elif current is not None and ':' in line:
            key, rest = line.split(':', 1)
            if key in ('Rss', 'Pss', 'Private_Dirty', 'Private_Clean', 'Anonymous', 'Swap', 'SwapPss'):
                current[key] = int(rest.split()[0])
    assert all(any(m['begin'] <= p < m['end'] for m in found) for p in pages)
    return found


def totals(mappings):
    keys = ('Rss', 'Pss', 'Private_Dirty', 'Private_Clean', 'Anonymous', 'Swap', 'SwapPss')
    return {k: sum(m[k] for m in mappings) for k in keys}


def execute(exe, *, workspace=False, case=0, reclaimed_pages=1, exit_identity=False):
    fd = os.memfd_create('ztty-owned-watch-data', os.MFD_CLOEXEC)
    os.ftruncate(fd, 8192)
    with mmap.mmap(fd, 8192) as shared:
        environment = {'PATH': os.defpath, 'ZTTY_DATA_TEST_SENTINEL': 'kept-byte-for-byte'}
        process = subprocess.Popen([str(exe), str(fd), str(case), 'workspace' if workspace else 'single'],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            pass_fds=(fd,), start_new_session=True, env=environment)
        try:
            read_ready(process, b'B')
            pid, = struct.unpack_from('<I', shared, 6008)
            assert pid > 0 and pid != process.pid
            proc, parent = Path(f'/proc/{pid}'), Path(f'/proc/{process.pid}')
            identities = {name: parent.joinpath(name).read_bytes() for name in ('cmdline', 'environ')}
            for name, expected in identities.items():
                assert expected and proc.joinpath(name).read_bytes() == expected, name
            status = dict(line.split(':', 1) for line in proc.joinpath('status').read_text().splitlines() if ':' in line)
            assert int(status['Threads']) == 1 and int(status['SigCgt'], 16) == 0
            assert int(status['PPid']) == process.pid
            stack_before = next(line for line in proc.joinpath('maps').read_text().splitlines() if line.endswith('[stack]'))
            lo, hi, begin, end = struct.unpack_from('<QQQQ', shared, 6016)
            assert lo < hi
            pages = list(range(lo & -4096, (hi+4095) & -4096, 4096))
            before = page_state(pid, pages)
            assert all(v['present'] and v['exclusive'] and not v['swapped'] for v in before.values())
            maps_before = data_mappings(pid, pages, exe)
            memory_before = totals(maps_before)
            assert memory_before['Pss'] == len(pages)*4
            assert memory_before['Private_Dirty'] == len(pages)*4
            assert memory_before['Anonymous'] == len(pages)*4
            parent_before = totals(data_mappings(process.pid, pages, exe))
            process.stdin.write(b'G'); process.stdin.flush()
            read_ready(process, b'R')
            expected_absent = set(range(begin, end, 4096)) if reclaimed_pages else set()
            assert len(expected_absent) == reclaimed_pages
            assert not expected_absent or (begin % 4096 == end % 4096 == 0 and lo <= begin < end <= hi)
            after = page_state(pid, pages)
            assert {p for p, v in after.items() if not v['present']} == expected_absent, ('post-advice PTE', after, expected_absent)
            assert all(not v['swapped'] for v in after.values())
            maps_after = data_mappings(pid, pages, exe)
            memory_after = totals(maps_after)
            for key in ('Pss', 'Rss', 'Private_Dirty', 'Anonymous'):
                assert memory_before[key]-memory_after[key] == reclaimed_pages*4, (key, memory_before, memory_after)
            assert memory_before['Swap'] == memory_after['Swap'] == 0
            assert memory_before['SwapPss'] == memory_after['SwapPss'] == 0
            if case != 2:
                assert [m['mapping'] for m in maps_after] == [m['mapping'] for m in maps_before]
            else:
                assert struct.unpack_from('<q', shared, 6064)[0] == 0
                assert all(m['permissions'] == '---p' for m in maps_after)
                assert [(m['begin'], m['end']) for m in maps_after] == [(m['begin'], m['end']) for m in maps_before]
            advice, = struct.unpack_from('<q', shared, 6048)
            if reclaimed_pages:
                assert advice == 0
            elif case == 1:
                assert struct.unpack_from('<q', shared, 6056)[0] == 0, 'real mlock failed'
                assert advice == -22
            else:
                assert advice == 99, 'invalid/absent boundary must skip the syscall'
            for command in (b'W',)*6+(b'S',)+(b'W',)*6:
                process.stdin.write(command); process.stdin.flush()
                read_ready(process, b'R')
                assert page_state(pid, pages) == after, 'leaf refaulted DATA'
            assert totals(data_mappings(pid, pages, exe)) == memory_after
            assert totals(data_mappings(process.pid, pages, exe)) == parent_before
            assert next(line for line in proc.joinpath('maps').read_text().splitlines() if line.endswith('[stack]')) == stack_before
            for name, expected in identities.items():
                assert proc.joinpath(name).read_bytes() == expected, name
            assert struct.unpack_from('<Q', shared, 6072)[0] == 1
            command = b'T' if workspace else b'I' if exit_identity else b'E'
            process.stdin.write(command); process.stdin.flush()
            read_ready(process, b'X')
            out, err = process.communicate(timeout=4)
            assert (process.returncode, out, err) == (0, b'', b'')
            child_status, = struct.unpack_from('<I', shared, 6012)
            assert child_status == (signal.SIGTERM if workspace else 0), child_status
            return dict(case=case, workspace=workspace, pages=len(pages), reclaimed_pages=reclaimed_pages,
                        private_kib_before=memory_before['Pss'], private_kib_after=memory_after['Pss'],
                        notifications=13, parent_canary=True, identities_equal=True,
                        stack_mapping_unchanged=True, child_exit_status=child_status)
        finally:
            if process.poll() is None:
                try: os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError: pass
                process.communicate(timeout=4)
            os.close(fd)


class WatcherDataTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix='ztty-watch-data-')
        cls.addClassCleanup(cls.temp.cleanup)
        folder = Path(cls.temp.name)
        args = (ROOT/'src/session_view_io.s', ROOT/'include', ROOT/'scripts/ztty.ld', folder)
        cls.binary = build(*args, 'watcher')
        cls.partial = build(*args, 'partial', layout='partial')
        cls.small = build(*args, 'small', layout='small')
        cls.guards = {mode: build(*args, mode, bounds=mode) for mode in
                      ('missing', 'missing_begin', 'missing_end', 'equal', 'reversed')}
        cls.no_advice = build(*args, 'no-advice', omit_advice=True)

    def test_single_session_releases_private_data_and_keeps_identity(self):
        execute(self.binary)

    def test_workspace_releases_private_data_and_keeps_registry_notifications(self):
        execute(self.binary, workspace=True)

    def test_only_inward_whole_page_is_discarded(self):
        execute(self.partial)

    def test_subpage_data_keeps_its_boundary_page(self):
        execute(self.small, reclaimed_pages=0)

    def test_missing_zero_equal_and_reversed_boundaries_skip_advice(self):
        for mode, exe in self.guards.items():
            with self.subTest(bounds=mode):
                execute(exe, reclaimed_pages=0)

    def test_real_locked_page_failure_preserves_both_loops(self):
        for workspace in (False, True):
            with self.subTest(workspace=workspace):
                execute(self.binary, case=1, workspace=workspace, reclaimed_pages=0)

    def test_protected_data_is_never_read_by_either_leaf_loop(self):
        for workspace in (False, True):
            with self.subTest(workspace=workspace):
                execute(self.binary, case=2, workspace=workspace)

    def test_changed_session_identity_exits_after_data_discard(self):
        execute(self.binary, exit_identity=True)

    def test_negative_missing_advice_keeps_real_private_page(self):
        with self.assertRaisesRegex(AssertionError, 'post-advice PTE'):
            execute(self.no_advice)


if __name__ == '__main__':
    unittest.main()
