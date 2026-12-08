# Remote sessions over SSH

`ztty ssh` runs a persistent ztty session on the remote host and attaches a local
view. The remote PTY and child belong to the remote broker, so a disconnected
SSH client can reconnect to the same running process. Recovery still depends
on that host, broker and session remaining available.

## Connect

Use compatible ztty builds on both hosts. The 0.8.0 client requires the remote
`mux resolve` command and expected-session identity checks. The client uses
the system OpenSSH executable and its normal SSH configuration, authentication
and host-key checks. Remote ztty is found through `PATH`, then
`$HOME/.local/bin/ztty`; `--remote-bin /absolute/path/to/ztty` selects a binary.

```sh
ztty ssh user@host work
ztty ssh --terminal user@host work
ztty ssh --terminal user@host build -- make
ztty ssh --terminal --observe user@host work
ztty ssh --terminal --no-reconnect user@host work
ztty ssh --list user@host
```

The first command opens a native window; `--terminal` uses the current terminal.
`HOST` also accepts an SSH configuration alias or `ssh://user@host:port`.
Without a session name, the name is `main`. A writable connection creates a
missing session. The optional command runs only when that session is created.
`--observe` attaches read-only to an existing session and remains read-only
after recovery. Related tabs and splits retain the connection profile and
start independent remote shells without replaying the original command.

Ctrl+] detaches an attached view while leaving the remote session running.
Use `ztty ssh --close user@host work` to terminate that session explicitly.
List and close requests run once and do not use the recovery loop.

## Recovery behavior

Automatic recovery is enabled by default. `--no-reconnect` disables it;
`--reconnect` enables it explicitly. Initial resolution runs once, so a failed
first authentication returns immediately. Only an interactive SSH exit status
of 255 enters the recovery check. The supervisor queries the pinned session to
distinguish a transport failure from a remote command that itself exited 255;
a recorded child exit ends the client with that status.

Recovery allows eight retries, delayed by **1, 2, 4, 8, 10, 10, 10 and 10 seconds**.
Each wait displays its attempt number. A later attachment lasting at least
30 seconds resets the retry budget. Recovery connections use `BatchMode=yes`,
`ConnectTimeout=10` and `ConnectionAttempts=1`, so recovery does not reopen
interactive authentication prompts. Connection checks add to the elapsed time;
the delay sequence is not a total timeout.

During a retry wait, Ctrl+] cancels recovery and Ctrl+C interrupts the client.
Input entered while disconnected is discarded. Exhausting the budget exits
the client; run `ztty ssh` again when the host is reachable. Recovery preserves
the original creation command's single execution even if it cannot complete.

Input ownership remains explicit. If the old remote attachment is still alive,
or another viewer owns input, a writable attachment reports a conflict and exits.
Use `--observe` to view it or `--takeover` to request control explicitly. The
recovery loop does not add takeover permission automatically.

The transport is SSH over TCP. Local input prediction and Mosh's roaming
transport are not implemented; recovery does not remove network round-trip
latency. A stopped broker, closed session, replaced session or restarted host
cannot be recovered as the original process.

## Session identity

The initial structured resolve records `uri`, `id`, `created_at` and
`broker_pid`. Each later query and attachment carries all four as
`--expected JSON`; the broker checks its `expected_session` request field while
holding the session lock. Recovery cannot create a missing session or attach
to a replacement that merely reused its name. The creation command is removed
from subsequent requests. The caller's terminal dimensions are passed to the
initial resolve before a new child starts.

Remote resolve and attach explicitly use terminal mode and the mux namespace.
Without `ZTTY_SOCKET`, that namespace uses `@ztty-asm-UID-mux-v1`; ordinary local
sessions use `@ztty-asm-UID`. A configured `ZTTY_SOCKET` overrides that choice.
For scripts that need an identity without a live attachment:

```sh
ztty mux resolve --geometry 100x28 work -- /bin/sh
```

The JSON result includes the identity and current session metadata. With
`--expected JSON`, resolve checks an existing session and never creates one.
It does not acquire a live input attachment.

Implementation: [SSH supervisor](../src/ssh_transport.s),
[CLI and argv](../src/ssh_cli.s), [session connection](../src/session_view_connect.s)
and [broker identity checks](../src/session_broker.s). Regression cases are in
the [owned SSH driver](../tools/test_asm_ssh.py) and
[private localhost sshd suite](../tests/ssh_mux.py).
