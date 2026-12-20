/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * Host unit tests for mbox_mgr transport-agnostic helpers (CRC-32, "C1PM"
 * menu header parser, disk image filename filter) and the virtual boot Track 0
 * 8E1 bitstream encoder (osi_disk_encode_vboot_track).
 *
 * Compile and run natively on the host:
 *   gcc -Wall -Wextra -DMBOX_HOST_TEST -Ifpga/firmware/c1p_floppy/src \
 *       fpga/firmware/c1p_floppy/src/osi_disk.c \
 *       fpga/firmware/c1p_floppy/src/mbox_mgr.c \
 *       fpga/firmware/c1p_floppy/tests/test_mbox.c \
 *       -o /tmp/test_mbox && /tmp/test_mbox
 */
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "mbox_mgr.h"
#include "osi_disk.h"

typedef struct
{
	uint32_t words[1024];
	size_t count;
} word_sink_t;

static void sink_write(void *const ctx, uint32_t const word)
{
	word_sink_t *const s = (word_sink_t *) ctx;
	assert(s->count < (sizeof s->words / sizeof s->words[0]));
	s->words[s->count] = word;
	s->count++;
}

static uint8_t bit_at(word_sink_t const *const s, uint32_t const pos)
{
	return (uint8_t) ((s->words[pos / 32u] >> (pos % 32u)) & 1u);
}

static void test_crc32(void)
{
	/* Standard IEEE 802.3 check value: CRC32("123456789") == 0xCBF43926 */
	uint8_t const vec[] = "123456789";
	uint32_t const full = mbox_crc32_update(0u, vec, 9u);
	assert(full == 0xCBF43926u);

	/* Incremental streaming must match single-pass CRC */
	uint32_t inc = mbox_crc32_update(0u, vec, 4u);
	inc = mbox_crc32_update(inc, vec + 4u, 5u);
	assert(inc == 0xCBF43926u);
	puts("PASS: mbox_crc32_update");
}

static void test_menu_hdr_parser(void)
{
	uint8_t hdr[MBOX_MENU_HDR_SIZE] =
	{
		'C', '1', 'P', 'M',
		0x01u, 0x00u,             /* version = 1 */
		0x00u, 0x90u,             /* load_addr = 0x9000 */
		0x80u, 0x0Au,             /* length = 2688 */
		0x00u, 0x00u,             /* reserved */
		0x26u, 0x39u, 0xF4u, 0xCBu /* crc32 */
	};

	mbox_menu_hdr_t out;
	assert(mbox_parse_menu_hdr(hdr, &out));
	assert(out.version == 1u);
	assert(out.load_addr == 0x9000u);
	assert(out.length == 2688u);
	assert(out.crc32 == 0xCBF43926u);

	/* Reject bad magic */
	uint8_t bad[MBOX_MENU_HDR_SIZE];
	memcpy(bad, hdr, sizeof bad);
	bad[0] = 0xFFu;
	assert(!mbox_parse_menu_hdr(bad, &out));

	/* Reject wrong version */
	memcpy(bad, hdr, sizeof bad);
	bad[4] = 0x02u;
	assert(!mbox_parse_menu_hdr(bad, &out));

	/* Reject wrong load address */
	memcpy(bad, hdr, sizeof bad);
	bad[7] = 0x80u;
	assert(!mbox_parse_menu_hdr(bad, &out));

	/* Reject zero length and oversized length */
	memcpy(bad, hdr, sizeof bad);
	bad[8] = 0x00u;
	bad[9] = 0x00u;
	assert(!mbox_parse_menu_hdr(bad, &out));

	memcpy(bad, hdr, sizeof bad);
	bad[8] = 0x01u;
	bad[9] = 0x0Fu; /* 3841 > 3840 */
	assert(!mbox_parse_menu_hdr(bad, &out));

	puts("PASS: mbox_parse_menu_hdr");
}

static void test_disk_image_filter(void)
{
	assert(mbox_is_disk_image_name("os65d.img"));
	assert(mbox_is_disk_image_name("GAMES.65D"));

	assert(!mbox_is_disk_image_name("boot.Os5"));
	assert(!mbox_is_disk_image_name("cpm_8in.OS8"));
	assert(!mbox_is_disk_image_name("c1p_floppy.cfg"));
	assert(!mbox_is_disk_image_name("c1p_menu.bin"));
	assert(!mbox_is_disk_image_name("._os65d.img"));
	assert(!mbox_is_disk_image_name(".img"));
	assert(!mbox_is_disk_image_name("README.txt"));
	assert(!mbox_is_disk_image_name(""));
	assert(!mbox_is_disk_image_name(NULL));

	puts("PASS: mbox_is_disk_image_name");
}

static void test_vboot_track_8e1(void)
{
	word_sink_t sink;
	memset(&sink, 0, sizeof sink);
	osi_disk_encode_vboot_track(sink_write, &sink);

	uint32_t const expected_words = (OSI_TRACKLEN_525 + 31u) / 32u;
	assert(sink.count == expected_words);

	/* Verify index + post-index gap are all idle '1' */
	for (uint32_t i = 0u; i < (OSI_INDEX_BITS + OSI_POST_INDEX_GAP_525); i++)
	{
		assert(bit_at(&sink, i) == 1u);
	}

	/* Decode 8E1 frames exactly as the C1P 6850 ACIA + $FC00 bootstrap do */
	uint8_t rx[300];
	size_t rx_count = 0u;
	uint32_t pos = OSI_INDEX_BITS;
	while (pos < OSI_TRACKLEN_525)
	{
		if (bit_at(&sink, pos) == 1u)
		{
			pos++;
			continue;
		}
		assert((OSI_TRACKLEN_525 - pos) >= 11u);
		pos++; /* start bit '0' */
		uint8_t b = 0u;
		for (uint32_t i = 0u; i < 8u; i++)
		{
			if (bit_at(&sink, pos) != 0u)
			{
				b |= (uint8_t) (1u << i);
			}
			pos++;
		}
		uint8_t const par = bit_at(&sink, pos++);
		uint8_t const stop = bit_at(&sink, pos++);
		assert(par == osi_even_parity(b));
		assert(stop == 1u);
		assert(rx_count < sizeof rx);
		rx[rx_count++] = b;
	}

	/* $FC00 reads 3-byte header + 1 page (256 bytes) = 259 bytes total */
	assert(rx_count == 259u);
	assert(rx[0] == 0x03u); /* load_hi = $03 */
	assert(rx[1] == 0x00u); /* load_lo = $00 */
	assert(rx[2] == 0x01u); /* pages   = 1   */
	assert(rx[3] == 0x4Cu); /* JMP           */
	assert(rx[4] == 0x00u); /* $00           */
	assert(rx[5] == 0xC8u); /* $C8 -> $C800  */
	for (size_t i = 6u; i < 259u; i++)
	{
		assert(rx[i] == 0x00u);
	}

	puts("PASS: osi_disk_encode_vboot_track (8E1 -> $0300 JMP $C800)");
}

int main(void)
{
	test_crc32();
	test_menu_hdr_parser();
	test_disk_image_filter();
	test_vboot_track_8e1();
	puts("All mailbox & virtual boot host tests passed!");
	return 0;
}
