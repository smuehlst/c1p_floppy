/*
 * Host unit tests for osi_disk (raw OSI geometry detection & 8E1 bitstream
 * encoding). Simulates an MC6850 ACIA 8E1 /1 receiver bit-by-bit to verify
 * parity, framing, index gap, Track 0 bootstrap, and OS-65D multi-sector
 * tracks for both 5.25" and 8" images.
 */
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "osi_disk.h"

typedef struct
{
	uint8_t const *data;
	uint32_t size;
} mem_img_t;

static bool mem_read_at(void *const ctx, uint32_t const offset,
		uint8_t *const buf, size_t const len)
{
	mem_img_t const *const img = (mem_img_t const *) ctx;
	if ((offset > img->size) || (len > (size_t) (img->size - offset)))
	{
		return false;
	}
	memcpy(buf, img->data + offset, len);
	return true;
}

typedef struct
{
	uint32_t words[2048];
	uint32_t count;
} word_buf_t;

static void wb_write(void *const ctx, uint32_t const word)
{
	word_buf_t *const wb = (word_buf_t *) ctx;
	assert(wb->count < 2048u);
	wb->words[wb->count++] = word;
}

static uint32_t get_bit(word_buf_t const *const wb, uint32_t const pos)
{
	return (wb->words[pos >> 5] >> (pos & 31u)) & 1u;
}

/*
 * Simulate MC6850 ACIA /1 8E1 receiver across [start_bit, bit_len).
 * Asserts zero framing errors and zero parity errors on every received byte.
 */
static size_t acia_decode_8e1(word_buf_t const *const wb,
		uint32_t const start_bit, uint32_t const bit_len,
		uint8_t *const out_bytes, size_t const max_bytes,
		uint32_t *const first_start_bit_out)
{
	size_t n = 0u;
	uint32_t pos = start_bit;
	bool saw_first = false;

	while (pos < bit_len)
	{
		if (get_bit(wb, pos) == 1u)
		{
			pos++;
			continue;
		}
		if (!saw_first)
		{
			saw_first = true;
			if (first_start_bit_out != NULL)
			{
				*first_start_bit_out = pos;
			}
		}
		/* Start bit = 0 at pos; need 8 data + 1 parity + 1 stop */
		assert((pos + 11u) <= bit_len);
		uint8_t b = 0u;
		uint8_t par_acc = 0u;
		for (uint32_t i = 0u; i < 8u; i++)
		{
			uint32_t const bit = get_bit(wb, pos + 1u + i);
			b |= (uint8_t) (bit << i);
			par_acc ^= (uint8_t) bit;
		}
		uint32_t const rx_par = get_bit(wb, pos + 9u);
		uint32_t const rx_stop = get_bit(wb, pos + 10u);
		assert(rx_par == par_acc); /* even parity */
		assert(rx_stop == 1u);     /* valid stop bit */

		assert(n < max_bytes);
		out_bytes[n++] = b;
		pos += 11u;
	}
	return n;
}

static void test_geom_detection(void)
{
	osi_geom_t g;

	/* Standard 5.25" 40-track SS (92160 B) */
	assert(osi_disk_detect_geom("OS65D32.IMG", 92160u, NULL, NULL, -1, 0u, &g));
	assert(!g.is_8inch && (g.tracks == 40u) && (g.sides == 1u)
			&& (g.raw_track_bytes == 2304u) && (g.bit_track_len == 25000u));

	/* 5.25" 35-track SS (80640 B) */
	assert(osi_disk_detect_geom("OLD.65D", 80640u, NULL, NULL, -1, 0u, &g));
	assert(!g.is_8inch && (g.tracks == 35u) && (g.sides == 1u));

	/* 5.25" 80-track SS vs 40-track DS (184320 B) with header probing */
	static uint8_t img184[184320];
	memset(img184, 0, sizeof img184);
	mem_img_t mi =
	{ img184, sizeof img184 };

	/* Case A: 80-track SS (slot 1 = T01, slot 40 = T40) */
	img184[2304u + 0u] = 0x43u;
	img184[2304u + 1u] = 0x57u;
	img184[2304u + 2u] = 0x01u;
	img184[2304u + 3u] = 0x58u;
	img184[40u * 2304u + 0u] = 0x43u;
	img184[40u * 2304u + 1u] = 0x57u;
	img184[40u * 2304u + 2u] = 0x40u;
	img184[40u * 2304u + 3u] = 0x58u;
	assert(osi_disk_detect_geom("BIG80.OS5", sizeof img184, mem_read_at, &mi,
			-1, 0u, &g));
	assert(!g.is_8inch && (g.tracks == 80u) && (g.sides == 1u));

	/* Case B: 40-track DS side-sequential (slot 1 = T01, slot 41 = T01) */
	memset(img184, 0, sizeof img184);
	img184[2304u + 0u] = 0x43u;
	img184[2304u + 1u] = 0x57u;
	img184[2304u + 2u] = 0x01u;
	img184[2304u + 3u] = 0x58u;
	img184[41u * 2304u + 0u] = 0x43u;
	img184[41u * 2304u + 1u] = 0x57u;
	img184[41u * 2304u + 2u] = 0x01u;
	img184[41u * 2304u + 3u] = 0x58u;
	assert(osi_disk_detect_geom("DS40.IMG", sizeof img184, mem_read_at, &mi,
			-1, 0u, &g));
	assert(!g.is_8inch && (g.tracks == 40u) && (g.sides == 2u)
			&& (g.ds_layout == OSI_DS_SIDE_SEQ));
	assert(osi_disk_track_offset(&g, 1u, 0u) == 2304u);
	assert(osi_disk_track_offset(&g, 1u, 1u) == 41u * 2304u);

	/* Case C: 40-track DS cylinder-interleaved (slot 2 = T01) */
	memset(img184, 0, sizeof img184);
	img184[2u * 2304u + 0u] = 0x43u;
	img184[2u * 2304u + 1u] = 0x57u;
	img184[2u * 2304u + 2u] = 0x01u;
	img184[2u * 2304u + 3u] = 0x58u;
	assert(osi_disk_detect_geom("DS40I.IMG", sizeof img184, mem_read_at, &mi,
			-1, 0u, &g));
	assert(!g.is_8inch && (g.tracks == 40u) && (g.sides == 2u)
			&& (g.ds_layout == OSI_DS_CYL_INTERLEAVED));
	assert(osi_disk_track_offset(&g, 1u, 0u) == 2u * 2304u);
	assert(osi_disk_track_offset(&g, 1u, 1u) == 3u * 2304u);

	/* 8" SS variants */
	assert(osi_disk_detect_geom("DISK.OS8", 77u * 3584u, NULL, NULL, -1, 0u, &g));
	assert(g.is_8inch && (g.tracks == 77u) && (g.sides == 1u)
			&& (g.raw_track_bytes == 3584u) && (g.bit_track_len == 41667u));

	assert(osi_disk_detect_geom("DISK.IMG", 77u * 3328u, NULL, NULL, -1, 0u, &g));
	assert(g.is_8inch && (g.tracks == 77u) && (g.sides == 1u)
			&& (g.raw_track_bytes == 3328u));

	assert(osi_disk_detect_geom("DISK.IMG", 77u * 3840u, NULL, NULL, -1, 0u, &g));
	assert(g.is_8inch && (g.tracks == 77u) && (g.sides == 1u)
			&& (g.raw_track_bytes == 3840u));

	/* 8" DS variant */
	assert(osi_disk_detect_geom("DS8.OS8", 154u * 3584u, NULL, NULL, -1, 0u, &g));
	assert(g.is_8inch && (g.tracks == 77u) && (g.sides == 2u)
			&& (g.raw_track_bytes == 3584u));

	/* Invalid size rejected */
	assert(!osi_disk_detect_geom("BAD.IMG", 12345u, NULL, NULL, -1, 0u, &g));
}

static void test_track0_boot_encoding(void)
{
	osi_geom_t const g =
	{ false, 40u, 1u, OSI_DS_NONE, 2304u, 25000u };

	uint8_t raw[2304];
	memset(raw, 0, sizeof raw);
	raw[0] = 0x22u; /* load high */
	raw[1] = 0x00u; /* load low */
	raw[2] = 0x08u; /* 8 pages = 2048 bytes */
	for (uint32_t i = 0u; i < 2048u; i++)
	{
		raw[3u + i] = (uint8_t) ((i * 7u + 0xA5u) & 0xFFu);
	}

	mem_img_t mi =
	{ raw, sizeof raw };
	word_buf_t wb;
	wb.count = 0u;
	osi_encode_stats_t st;
	assert(osi_disk_encode_track(&g, 0u, mem_read_at, &mi, 0u, wb_write, &wb,
			&st));

	assert(st.kind == OSI_TRK_BOOT);
	assert(!st.truncated);
	assert(st.bytes_encoded == 2051u);
	assert(st.words_written == (25000u + 31u) / 32u);
	assert(wb.count == st.words_written);

	/* Index + post-index gap must be strictly idle '1' */
	for (uint32_t b = 0u; b < OSI_INDEX_BITS + OSI_POST_INDEX_GAP_525; b++)
	{
		assert(get_bit(&wb, b) == 1u);
	}

	uint8_t rx[2400];
	uint32_t first_bit = 0u;
	size_t const n = acia_decode_8e1(&wb, OSI_INDEX_BITS, 25000u, rx,
			sizeof rx, &first_bit);
	assert(first_bit == OSI_INDEX_BITS + OSI_POST_INDEX_GAP_525);
	assert(n == 2051u);
	assert(memcmp(rx, raw, 2051u) == 0);
}

static void test_os65d_multisector_track(void)
{
	osi_geom_t const g =
	{ false, 40u, 1u, OSI_DS_NONE, 2304u, 25000u };

	/* Track 12 (BCD 0x12) with leading garbage and 8 x 1-page sectors */
	uint8_t raw[2304];
	memset(raw, 0, sizeof raw);
	size_t p = 3u; /* 3 leading zero bytes before 43 57 12 58 */
	raw[p++] = 0x43u;
	raw[p++] = 0x57u;
	raw[p++] = 0x12u;
	raw[p++] = 0x58u;
	for (uint8_t s = 1u; s <= 8u; s++)
	{
		p += 4u; /* zero gap in raw image */
		raw[p++] = 0x76u;
		raw[p++] = s;
		raw[p++] = 1u; /* 1 page */
		for (uint32_t i = 0u; i < 256u; i++)
		{
			raw[p++] = (uint8_t) (s * 16u + (i & 0x0Fu));
		}
		/* Omit 47 53 on odd sectors, include on even sectors */
		if ((s & 1u) == 0u)
		{
			raw[p++] = 0x47u;
			raw[p++] = 0x53u;
		}
	}

	mem_img_t mi =
	{ raw, sizeof raw };
	word_buf_t wb;
	wb.count = 0u;
	osi_encode_stats_t st;
	assert(osi_disk_encode_track(&g, 12u, mem_read_at, &mi, 0u, wb_write, &wb,
			&st));

	assert(st.kind == OSI_TRK_OS65D);
	assert(!st.truncated);
	assert(st.sectors == 8u);
	assert(st.bytes_encoded == (4u + 8u * (3u + 256u + 2u)));

	uint8_t rx[2400];
	uint32_t first_bit = 0u;
	size_t const n = acia_decode_8e1(&wb, OSI_INDEX_BITS, 25000u, rx,
			sizeof rx, &first_bit);
	assert(first_bit == OSI_INDEX_BITS + OSI_POST_INDEX_GAP_525);
	assert(n == st.bytes_encoded);

	/* Verify track header */
	assert((rx[0] == 0x43u) && (rx[1] == 0x57u) && (rx[2] == 0x12u)
			&& (rx[3] == 0x58u));

	/* Verify all 8 sectors and their 47 53 trailers */
	size_t rp = 4u;
	for (uint8_t s = 1u; s <= 8u; s++)
	{
		assert(rx[rp++] == 0x76u);
		assert(rx[rp++] == s);
		assert(rx[rp++] == 1u);
		for (uint32_t i = 0u; i < 256u; i++)
		{
			assert(rx[rp++] == (uint8_t) (s * 16u + (i & 0x0Fu)));
		}
		assert(rx[rp++] == 0x47u);
		assert(rx[rp++] == 0x53u);
	}
	assert(rp == n);
}

static void test_8inch_12sector_track(void)
{
	osi_geom_t const g =
	{ true, 77u, 1u, OSI_DS_NONE, 3584u, 41667u };

	uint8_t raw[3584];
	memset(raw, 0, sizeof raw);
	size_t p = 0u;
	raw[p++] = 0x43u;
	raw[p++] = 0x57u;
	raw[p++] = 0x76u; /* track 76 in BCD */
	raw[p++] = 0x58u;
	for (uint8_t s = 1u; s <= 12u; s++)
	{
		raw[p++] = 0x76u;
		raw[p++] = s;
		raw[p++] = 1u;
		for (uint32_t i = 0u; i < 256u; i++)
		{
			raw[p++] = (uint8_t) (s ^ i);
		}
		raw[p++] = 0x47u;
		raw[p++] = 0x53u;
	}

	mem_img_t mi =
	{ raw, sizeof raw };
	word_buf_t wb;
	wb.count = 0u;
	osi_encode_stats_t st;
	assert(osi_disk_encode_track(&g, 76u, mem_read_at, &mi, 0u, wb_write, &wb,
			&st));

	assert(st.kind == OSI_TRK_OS65D);
	assert(!st.truncated);
	assert(st.sectors == 12u);
	assert(wb.count == (41667u + 31u) / 32u);

	uint8_t rx[3600];
	size_t const n = acia_decode_8e1(&wb, OSI_INDEX_BITS, 41667u, rx,
			sizeof rx, NULL);
	assert(n == st.bytes_encoded);
	assert((rx[0] == 0x43u) && (rx[1] == 0x57u) && (rx[2] == 0x76u)
			&& (rx[3] == 0x58u));
}

static void test_blank_track(void)
{
	osi_geom_t const g =
	{ false, 40u, 1u, OSI_DS_NONE, 2304u, 25000u };

	uint8_t raw[2304];
	memset(raw, 0, sizeof raw);

	mem_img_t mi =
	{ raw, sizeof raw };
	word_buf_t wb;
	wb.count = 0u;
	osi_encode_stats_t st;
	assert(osi_disk_encode_track(&g, 5u, mem_read_at, &mi, 0u, wb_write, &wb,
			&st));
	assert(st.kind == OSI_TRK_BLANK);
	assert(st.bytes_encoded == 0u);
	for (uint32_t i = 0u; i < wb.count; i++)
	{
		assert(wb.words[i] == 0xFFFFFFFFu);
	}
}

static void test_chunk_boundary_sector(void)
{
	osi_geom_t const g =
	{ false, 40u, 1u, OSI_DS_NONE, 2304u, 25000u };

	uint8_t raw[2304];
	memset(raw, 0, sizeof raw);
	raw[0] = 0x43u;
	raw[1] = 0x57u;
	raw[2] = 0x05u;
	raw[3] = 0x58u;

	/* Place a false 0x76 at offset 510, then real sector 1 starting at 511 */
	raw[510] = 0x76u;
	raw[511] = 0x76u; /* crosses 512-byte chunk boundary into [512..1023] */
	raw[512] = 0x01u; /* sector 1 */
	raw[513] = 0x02u; /* 2 pages = 512 bytes */
	for (uint32_t i = 0u; i < 512u; i++)
	{
		raw[514u + i] = (uint8_t) (0xF0u ^ (i & 0xFFu));
	}
	raw[1026] = 0x47u;
	raw[1027] = 0x53u;

	mem_img_t mi =
	{ raw, sizeof raw };
	word_buf_t wb;
	wb.count = 0u;
	osi_encode_stats_t st;
	assert(osi_disk_encode_track(&g, 5u, mem_read_at, &mi, 0u, wb_write, &wb,
			&st));
	assert(st.kind == OSI_TRK_OS65D);
	assert(!st.truncated);
	assert(st.sectors == 1u);

	uint8_t rx[2400];
	size_t const n = acia_decode_8e1(&wb, OSI_INDEX_BITS, 25000u, rx,
			sizeof rx, NULL);
	assert(n == (4u + 3u + 512u + 2u));
	assert((rx[4] == 0x76u) && (rx[5] == 0x01u) && (rx[6] == 0x02u));
	assert(memcmp(rx + 7u, raw + 514u, 512u) == 0);
	assert((rx[519] == 0x47u) && (rx[520] == 0x53u));
}

static bool file_read_at(void *const ctx, uint32_t const offset,
		uint8_t *const buf, size_t const len)
{
	FILE *const fp = (FILE *) ctx;
	if (fseek(fp, (long) offset, SEEK_SET) != 0)
	{
		return false;
	}
	return fread(buf, 1u, len, fp) == len;
}

static void verify_image_file(char const *const path)
{
	FILE *const fp = fopen(path, "rb");
	assert(fp != NULL);
	assert(fseek(fp, 0, SEEK_END) == 0);
	long const sz = ftell(fp);
	assert(sz > 0);

	osi_geom_t g;
	bool const ok = osi_disk_detect_geom(path, (uint32_t) sz, file_read_at, fp,
			-1, 0u, &g);
	if (!ok)
	{
		printf("SKIP %s (%ld bytes): unrecognized geometry\n", path, sz);
		fclose(fp);
		return;
	}

	uint32_t n_boot = 0u;
	uint32_t n_os65d = 0u;
	uint32_t n_raw = 0u;
	uint32_t n_blank = 0u;
	uint32_t n_trunc = 0u;
	uint32_t total_sec = 0u;

	for (uint8_t side = 0u; side < g.sides; side++)
	{
		for (uint8_t trk = 0u; trk < g.tracks; trk++)
		{
			word_buf_t wb;
			wb.count = 0u;
			osi_encode_stats_t st;
			uint32_t const off = osi_disk_track_offset(&g, trk, side);
			assert(osi_disk_encode_track(&g, trk, file_read_at, fp, off,
					wb_write, &wb, &st));

			/* Decode entire track with emulated MC6850 ACIA 8E1 */
			uint8_t rx[4096];
			size_t const n = acia_decode_8e1(&wb, OSI_INDEX_BITS,
					g.bit_track_len, rx, sizeof rx, NULL);
			assert(n == st.bytes_encoded);

			if (st.kind == OSI_TRK_BOOT)
			{
				n_boot++;
			}
			else if (st.kind == OSI_TRK_OS65D)
			{
				n_os65d++;
				total_sec += st.sectors;
			}
			else if (st.kind == OSI_TRK_RAW)
			{
				n_raw++;
			}
			else
			{
				n_blank++;
			}
			if (st.truncated)
			{
				n_trunc++;
			}
		}
	}

	printf("OK   %s: %ld B -> %s %s %utrk %uB/trk | boot=%u os65d=%u(sec=%u)"
			" raw=%u blank=%u trunc=%u\n", path, sz,
			g.is_8inch ? "8\"" : "5.25\"", (g.sides > 1u) ? "DS" : "SS",
			(unsigned) g.tracks, (unsigned) g.raw_track_bytes, n_boot, n_os65d,
			total_sec, n_raw, n_blank, n_trunc);
	fclose(fp);
}

int main(int const argc, char **const argv)
{
	test_geom_detection();
	test_track0_boot_encoding();
	test_os65d_multisector_track();
	test_8inch_12sector_track();
	test_blank_track();
	test_chunk_boundary_sector();
	printf("test_osi_disk: all unit tests passed\n");
	for (int i = 1; i < argc; i++)
	{
		verify_image_file(argv[i]);
	}
	return 0;
}
