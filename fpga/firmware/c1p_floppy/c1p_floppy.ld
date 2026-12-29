/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * Project-local linker script for c1p_floppy (48 KB on-chip RAM at 0xF9000000).
 *
 * Based on embedded_sw/sapphire/bsp/efinix/EfxSapphireSoc/linker/default.ld.
 * efx_soc 4.0.1 (Efinity 2026.2) only offers power-of-two LDSize values in the
 * IP Manager (32K / 64K) and caps 48 KB OCR at 32K with a 16K default stack.
 * Keeping this script in the project restores the full 48K RAM and 4 KB stack
 * and prevents IP regeneration from overwriting it.
 *
 * SPI0 flash string region (flash_str at 0x0018C000, 16 KB):
 *   Sapphire has no memory-mapped SPI flash (XIP); 0x0018C000 is NOT CPU
 *   addressable memory. Instead, the linker packs .flash_rodata strings here
 *   to compute their exact 24-bit SPI0 flash byte addresses at link time and
 *   patch them directly as immediate arguments to flash_puts_addr(). The
 *   section is placed outside the ram PT_LOAD segment (:NONE), and the
 *   makefile strips ALLOC/LOAD via objcopy after linking so neither GDB's
 *   RAM loader nor objcopy -O binary attempts to access 0x0018C000.
 */

OUTPUT_ARCH( "riscv" )

ENTRY( _start )

MEMORY
{
  ram       (wxai!r) : ORIGIN = 0xF9000000, LENGTH = 48K
  flash_str (r)      : ORIGIN = 0x0018C000, LENGTH = 16K
}

PHDRS
{
  ram PT_LOAD;
}

SECTIONS
{
  __stack_size = DEFINED(__stack_size) ? __stack_size : 4096;

  .init           :
  {
    KEEP (*(SORT_NONE(.init)))
  } >ram AT>ram :ram

  .text           :
  {
    *(.text.Proc_1);
    *(.text.Proc_2);
    *(.text.Proc_3);
    *(.text.Proc_4);
    *(.text.Proc_5);
    *(.text.Proc_6);
    *(.text.Proc_7);
    *(.text.Proc_8);
    *(.text.Func_1);
    *(.text.Func_2);
    *(.text.Func_3);
    *(.text.strcpy);
    *libc.a:*(.text .text.*)
    *(.text.main);
    *(.text.unlikely .text.unlikely.*)
    *(.text.startup .text.startup.*)
    *(.text .text.*)
    *(.gnu.linkonce.t.*)
    *(.note.gnu.build-id)
  } >ram AT>ram :ram

  .fini           :
  {
    KEEP (*(SORT_NONE(.fini)))
  } >ram AT>ram :ram

  /* {length, CRC-32} of .flash_rodata (8 B). Separate output section so the
     makefile can patch it after linking via objcopy --update-section
     (computed by pack_fw.py --id); spi_flash.c verifies flash against it. */
  .flash_str_id   : ALIGN(4)
  {
    KEEP (*(.flash_str_id))
  } >ram AT>ram :ram

  PROVIDE (__etext = .);
  PROVIDE (_etext = .);
  PROVIDE (etext = .);

  . = ALIGN(4);

  .preinit_array  :
  {
    PROVIDE_HIDDEN (__preinit_array_start = .);
    KEEP (*(.preinit_array))
    PROVIDE_HIDDEN (__preinit_array_end = .);
  } >ram AT>ram :ram

  .init_array     :
  {
    PROVIDE_HIDDEN (__init_array_start = .);
    KEEP (*(SORT_BY_INIT_PRIORITY(.init_array.*) SORT_BY_INIT_PRIORITY(.ctors.*)))
    KEEP (*(.init_array EXCLUDE_FILE (*crtbegin.o *crtbegin?.o *crtend.o *crtend?.o ) .ctors))
    PROVIDE_HIDDEN (__init_array_end = .);
  } >ram AT>ram :ram

  .fini_array     :
  {
    PROVIDE_HIDDEN (__fini_array_start = .);
    KEEP (*(SORT_BY_INIT_PRIORITY(.fini_array.*) SORT_BY_INIT_PRIORITY(.dtors.*)))
    KEEP (*(.fini_array EXCLUDE_FILE (*crtbegin.o *crtbegin?.o *crtend.o *crtend?.o ) .dtors))
    PROVIDE_HIDDEN (__fini_array_end = .);
  } >ram AT>ram :ram

  .ctors          :
  {
    /* gcc uses crtbegin.o to find the start of
       the constructors, so we make sure it is
       first.  Because this is a wildcard, it
       doesn't matter if the user does not
       actually link against crtbegin.o; the
       linker won't look for a file to match a
       wildcard.  The wildcard also means that it
       doesn't matter which directory crtbegin.o
       is in.  */
    KEEP (*crtbegin.o(.ctors))
    KEEP (*crtbegin?.o(.ctors))
    /* We don't want to include the .ctor section from
       the crtend.o file until after the sorted ctors.
       The .ctor section from the crtend file contains the
       end of ctors marker and it must be last */
    KEEP (*(EXCLUDE_FILE (*crtend.o *crtend?.o ) .ctors))
    KEEP (*(SORT(.ctors.*)))
    KEEP (*(.ctors))
  } >ram AT>ram :ram

  .dtors          :
  {
    KEEP (*crtbegin.o(.dtors))
    KEEP (*crtbegin?.o(.dtors))
    KEEP (*(EXCLUDE_FILE (*crtend.o *crtend?.o ) .dtors))
    KEEP (*(SORT(.dtors.*)))
    KEEP (*(.dtors))
  } >ram AT>ram :ram

  .lalign         : ALIGN(4)
  {
    PROVIDE( _data_lma = . );
  } >ram AT>ram :ram

  .dalign         : ALIGN(4)
  {
    PROVIDE( _data = . );
  } >ram AT>ram :ram

  .data          :
  {
    *(.rdata)
    *(.rodata .rodata.*)
    *(.gnu.linkonce.r.*)
    *(.data .data.*)
    *(.gnu.linkonce.d.*)
    . = ALIGN(8);
    PROVIDE( __global_pointer$ = . + 0x7F0 );
    *(.sdata .sdata.*)
    *(.gnu.linkonce.s.*)
    . = ALIGN(8);
    *(.srodata.cst16)
    *(.srodata.cst8)
    *(.srodata.cst4)
    *(.srodata.cst2)
    *(.srodata .srodata.*)
    . += 10; /* fix for linker false error message */
  } >ram AT>ram :ram

  . = ALIGN(4);
  PROVIDE( _edata = . );
  PROVIDE( edata = . );

  PROVIDE( _fbss = . );
  PROVIDE( __bss_start = . );
  .bss            :
  {
    *(.sbss*)
    *(.gnu.linkonce.sb.*)
    *(.bss .bss.*)
    *(.gnu.linkonce.b.*)
    *(COMMON)
    . = ALIGN(4);
  } >ram AT>ram :ram

  . = ALIGN(8);
  PROVIDE( _end = . );
  PROVIDE( end = . );

  .stack  : ALIGN(16)
  {
    PROVIDE( _heap_end = . );
    . = __stack_size;
    PROVIDE( _sp = . );
	__freertos_irq_stack_top = .;
  } >ram AT>ram :ram

  /* Offloaded read-only strings residing in SPI0 internal flash at 0x18C000
     (16 KB window between the 0xBC00 bootloader firmware at 0x180000 and the
     6502 on-screen menu at 0x190000). Not mapped into CPU RAM (:NONE). */
  .flash_rodata : ALIGN(4)
  {
    PROVIDE( __flash_str_start = . );
    *(.flash_rodata .flash_rodata.*)
    PROVIDE( __flash_str_end = . );
  } >flash_str :NONE
}
