/* Experimental final-link layout for the static Linux x86-64 executable.
 * Match whole objects/archives; instruction order inside each object is kept.
 * Each optional family has an independent mapping, separated by a virtual
 * guard page. No runtime page discard, remap, or dependency is introduced.
 * Use with -z max-page-size=0x1000, not for the optional plugin-worker ELF.
 */
OUTPUT_FORMAT("elf64-x86-64")
OUTPUT_ARCH(i386:x86-64)
ENTRY(_start)
PHDRS
{
  code PT_LOAD FILEHDR PHDRS FLAGS(5);
  optional_code PT_LOAD FLAGS(5);
  compound_code PT_LOAD FLAGS(5);
  image_code PT_LOAD FLAGS(5);
  unicode_ro PT_LOAD FLAGS(4);
  compound_ro PT_LOAD FLAGS(4);
  plugin_ro PT_LOAD FLAGS(4);
  mcp_ro PT_LOAD FLAGS(4);
  hot_ro PT_LOAD FLAGS(4);
  writable PT_LOAD FLAGS(6);
  stack PT_GNU_STACK FLAGS(6);
}
SECTIONS
{
  . = 0x400000 + SIZEOF_HEADERS;
  PROVIDE(__executable_start = 0x400000);
  .text : {
    /* Common entry points may live beside optional implementations. */
    *(.text.hot .text.hot.*)
    EXCLUDE_FILE (
      *mcp_cli.o *mcp_http.o *mcp_http_io.o *mcp_http_request.o
      *mcp_ids.o *mcp_reply.o *mcp_protocol.o *mcp_stdio.o
      *plugin_host.o *plugin_loader.o
      *graphics_inspect.o *graphics_io.o *graphics_query.o *graphics_sixel.o
      *session_vt.o *session_workspace_restore.o
      *session_workspace_snapshot.o *session_workspace_state.o
      *reload_io.o *ssh_cli.o *wayland.o
      *config_state.o *frontend_image.o *session_attach.o
      *session_launch_wait.o *session_metadata.o *session_read.o
      *session_terminal_frame.o *session_watch.o *session_write.o
      *libcompound-text.a:* *libimagecodecs.a:*
    ) *(.text EXCLUDE_FILE (*libsfnt.a:*) .text.*)
    *(.init) *(.fini)
  } :code

  . = ALIGN(0x1000) + 0x1000;
  .text.optional : {
    /* Whole optional functions; retain all original entry points under GC. */
    KEEP(*(.ztty.optional_text .ztty.optional_text.*))
    KEEP(*libsfnt.a:*(.text.font.cff .text.font.variation .text.font.bitmap .text.font.hint))
    KEEP(*wayland.o(.text .text.*))
    *mcp_cli.o(.text .text.*)
    *mcp_http.o(.text .text.*)
    *mcp_http_io.o(.text .text.*)
    *mcp_http_request.o(.text .text.*)
    *mcp_ids.o(.text .text.*)
    *mcp_reply.o(.text .text.*)
    *mcp_protocol.o(.text .text.*)
    *mcp_stdio.o(.text .text.*)
    *plugin_host.o(.text .text.*)
    *plugin_loader.o(.text .text.*)
    *graphics_inspect.o(.text .text.*)
    *graphics_io.o(.text .text.*)
    *graphics_query.o(.text .text.*)
    *graphics_sixel.o(.text .text.*)
    *session_vt.o(.text .text.*)
    *session_workspace_restore.o(.text .text.*)
    *session_workspace_snapshot.o(.text .text.*)
    *session_workspace_state.o(.text .text.*)
    *reload_io.o(.text .text.*)
    *ssh_cli.o(.text .text.*)
    *config_state.o(.text .text.*)
    *frontend_image.o(.text .text.*)
    *session_attach.o(.text .text.*)
    *session_launch_wait.o(.text .text.*)
    *session_metadata.o(.text .text.*)
    *session_read.o(.text .text.*)
    *session_terminal_frame.o(.text .text.*)
    *session_watch.o(.text .text.*)
    *session_write.o(.text .text.*)
  } :optional_code

  . = ALIGN(0x1000) + 0x1000;
  .text.compound : { *libcompound-text.a:*(.text .text.*) } :compound_code
  . = ALIGN(0x1000) + 0x1000;
  .text.image : { *libimagecodecs.a:*(.text .text.*) } :image_code
  PROVIDE(_etext = .);
  PROVIDE(etext = .);

  . = ALIGN(0x1000) + 0x1000;
  .rodata.cold : { *(.rodata.cold .rodata.cold.*) } :unicode_ro
  . = ALIGN(0x1000) + 0x1000;
  .rodata.compound : { *libcompound-text.a:*(.rodata .rodata.*) } :compound_ro
  . = ALIGN(0x1000) + 0x1000;
  .rodata.plugin : { *plugin_blob.o(.rodata .rodata.*) } :plugin_ro
  . = ALIGN(0x1000) + 0x1000;
  .rodata.mcp : { *mcp_schema.o(.rodata .rodata.*) } :mcp_ro
  . = ALIGN(0x1000) + 0x1000;
  .rodata (READONLY) : {
    *(.rodata .rodata.*)
    /* Static address tables are fully relocated at link time. Shared tests
     * retain their default .data.rel.ro output and runtime RELRO handling. */
    *(.data.rel.ro.checkpoint_ranges)
    *(.eh_frame .eh_frame.*)
  } :hot_ro

  . = ALIGN(0x1000) + 0x1000;
  .data : {
    *(.data .data.*)
    *(.got .got.*)
  } :writable
  /* Optional watcher ownership boundary: only full pages inside DATA. These
   * absolute symbols reserve no bytes and leave every output address intact. */
  PROVIDE_HIDDEN(__watch_data_pages_begin = (ADDR(.data) + 4095) & ~4095);
  PROVIDE_HIDDEN(__watch_data_pages_end = (ADDR(.data) + SIZEOF(.data)) & ~4095);
  PROVIDE(_edata = .);
  PROVIDE(edata = .);
  .bss (NOLOAD) : {
    __bss_start = .;
    *(.bss.hot .bss.hot.*)
    /* Include input alignment in the relative page reservation. An empty
     * extra family leaves the old location counter and layout unchanged. */
    __bss_hot_extra_begin = .;
    *(.bss.hot_extra .bss.hot_extra.*)
    __bss_hot_extra_end = .;
    . = __bss_hot_extra_begin
        + ALIGN(__bss_hot_extra_end - __bss_hot_extra_begin, 4096);
    /* Relocated state leaves deliberate holes; retain their input sections
     * under --gc-sections so every ordinary BSS page offset stays fixed. */
    KEEP(*(.bss .bss.*))
    *(COMMON)
    . = ALIGN(4096);
  } :writable
  _end = .;
  PROVIDE(end = .);
  ASSERT(__bss_start == ADDR(.bss)
         && _end == ADDR(.bss) + SIZEOF(.bss),
         "BSS discard boundaries must cover the complete BSS output")
  ASSERT(__bss_start <= __bss_hot_extra_begin
         && __bss_hot_extra_begin <= __bss_hot_extra_end
         && __bss_hot_extra_end <= _end,
         "extra hot BSS must remain inside the owned BSS boundaries")
  /DISCARD/ : { *(.note.GNU-stack) *(.comment) }
}
