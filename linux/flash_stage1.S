/* SPDX-License-Identifier: BSD-2-Clause
 * Stage-1 SPI flash loader for ACG525-V2 RV32 Linux.
 *
 * Loaded by LiteX BIOS flashboot() to 0x40000000. Relocates itself to
 * 0x40ee0000, zeroes the HDMI framebuffer, copies Image, DTB, OpenSBI, and
 * initramfs from memory-mapped SPI NOR into DDR3, flushes caches, and jumps
 * to OpenSBI at 0x40f00000.
 */

.section .text
.globl _start
_start:
    /* Relocate self + table (512 bytes) from 0x40000000 to 0x40ee0000. */
    li      t0, 0x40000000
    li      t1, 0x40ee0000
    li      t2, 512
1:
    lw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    addi    t2, t2, -4
    bnez    t2, 1b

    .word   0x0000500f          /* VexRiscv D-cache flush */
    .word   0x0000100f          /* fence.i (I-cache flush) */

    li      t0, 0x40ee0000
    la      t1, relocated
    la      t2, _start
    sub     t1, t1, t2
    add     t0, t0, t1
    jr      t0

relocated:
    /* Point s0 at the appended copy table right after _end_code. */
    auipc   s0, 0
    la      t1, copy_table
    la      t2, relocated
    sub     t1, t1, t2
    add     s0, s0, t1

    li      s1, 0xf0001000      /* LiteX UART base */

next_entry:
    lw      t0, 0(s0)           /* src (0 = zero-fill) */
    lw      t1, 4(s0)           /* dst */
    lw      t2, 8(s0)           /* len (bytes, multiple of 4) */
    addi    s0, s0, 12
    beqz    t2, boot_opensbi

    beqz    t0, zero_loop

copy_loop:
    lw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    addi    t2, t2, -4
    bgtz    t2, copy_loop
    j       print_dot

zero_loop:
    sw      zero, 0(t1)
    addi    t1, t1, 4
    addi    t2, t2, -4
    bgtz    t2, zero_loop

print_dot:
    lw      t4, 4(s1)           /* uart_txfull */
    bnez    t4, print_dot
    li      t4, '.'
    sw      t4, 0(s1)
    j       next_entry

boot_opensbi:
2:  lw      t4, 4(s1)
    bnez    t4, 2b
    li      t4, '\r'
    sw      t4, 0(s1)
3:  lw      t4, 4(s1)
    bnez    t4, 3b
    li      t4, '\n'
    sw      t4, 0(s1)

    .word   0x0000500f          /* VexRiscv D-cache flush */
    .word   0x0000100f          /* fence.i (I-cache flush) */

    li      t0, 0x40f00000      /* OpenSBI fw_jump.bin */
    jr      t0

.balign 4
copy_table:
    /* Appended by prepare_boot.py: {uint32 src, dst, len}..., {0, 0, 0} */
