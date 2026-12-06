# Shell integration

Shell integration lets ztty locate prompts, distinguish typed commands from their
output, record exit status, and track the shell's working directory. It is opt-in:
source the matching file in an interactive shell or its startup configuration.
The scripts do not edit configuration files, install SSH/sudo wrappers, or run
commands on the user's behalf.

## Enable it

From the ztty checkout, use the command for the current shell:

| Shell | Command | Implementation |
| --- | --- | --- |
| Bash 4.4+ | `source /absolute/path/to/ztty/shell/ztty.bash` | PS0 execution marker and preserved PROMPT_COMMAND hooks |
| Zsh | `source /absolute/path/to/ztty/shell/ztty.zsh` | Existing precmd/preexec hook arrays plus prompt markers |
| Fish 4+ | `source /absolute/path/to/ztty/shell/ztty.fish` | Fish's native OSC 133 marks plus an independent OSC 7 hook |
| Nushell 0.94+ | `source /absolute/path/to/ztty/shell/ztty.nu` | Native `shell_integration.osc133` and `osc7` settings |

Use the same source command in a nested interactive shell that needs integration.
Bash/Zsh/Fish installation is idempotent per shell; Nushell sets only its two
native integration options. Bash's DEBUG trap, existing prompt commands, Zsh
hook functions, Fish prompt functions and Nushell hooks remain in place.
Prompt themes can change PS1 in the existing Bash/Zsh prompt hooks; ztty applies
its nonprinting markers afterwards.

Bash 4.4 introduced the PS0 hook used here. Older Bash versions, including the
system Bash on some macOS installations, receive an explicit unsupported-version
message. They remain usable as ordinary shells. Fish versions before 4 receive
the same explicit boundary. The checked-in acceptance report records exact
versions actually tested.

## Markers and working directories

The shell writes OSC 133 A before the prompt, B before command input, C before
execution, and D after completion. D may include an unsigned exit status.
Secondary A markers with `k=s` remain part of the same multiline command.
A primary prompt without a preceding D closes the previous output region with
an unknown exit status. Repeated prompt redraws do not create completed commands.

OSC 7 carries a percent-encoded file URI. Bash/Zsh/Fish preserve the shell's
hostname so a remote directory cannot silently become a local path; Nushell
uses its native URI implementation. These markers are untrusted terminal
metadata. They do not authenticate a shell, grant control, or authorize access
to a directory. A frontend must validate the URI host and decoded absolute path
before inheriting a working directory.

## Runtime and verification

The assembly terminal parses the shell markers directly. For current behavior
and regression checks see the [runtime guide](../docs/assembly.md). Run
asmr sync, asmr build --release and asmr test on Linux x86-64.
The earlier Rust model API and shell probe are preserved in
[rust-archive-20261206](https://github.com/LIghtJUNction/ztty/tree/rust-archive-20261206).
Historical cross-platform shell instructions do not imply current terminal
support for those operating systems.

## Protocol sources

- [Kitty shell integration marker protocol](https://sw.kovidgoyal.net/kitty/shell-integration/#notes-for-shell-developers)
- [GNU Bash prompt variables](https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html)
- [Zsh hook ordering and exit-status rules](https://zsh.sourceforge.io/Doc/Release/Functions.html)
- [Fish terminal compatibility](https://fishshell.com/docs/current/terminal-compatibility.html)
- [Nushell terminal integration configuration](https://www.nushell.sh/book/config_reference.html#terminal-integration)
