/*
 * osi_disk: Raw Ohio Scientific (OSI) floppy disk image parser and 8E1
 * track-to-bitstream encoder.
 */
#include "osi_disk.h"

#include <string.h>

#define OS65D_HDR_SEARCH_MAX   32u  /* max bytes to scan for 43 57 <bcd> 58 */
#define OS65D_MAX_PAGES_525    9u
#define OS65D_MAX_PAGES_8      15u
#define STREAM_CHUNK_SIZE      512u /* 1 SD sector */

static uint16_t const raw_track_sizes_8[] =
{ 3584u, 3328u, 3840u, 3072u };

uint8_t osi_even_parity(uint8_t const b)
{
	uint8_t p = b ^ (uint8_t) (b >> 4);
	p ^= (uint8_t) (p >> 2);
	p ^= (uint8_t) (p >> 1);
	return p & 1u;
}

uint8_t osi_to_bcd(uint8_t const val)
{
	return (uint8_t) (((val / 10u) << 4) | (val % 10u));
}

static char ascii_lower(char const c)
{
	if ((c >= 'A') && (c <= 'Z'))
	{
		return (char) (c + ('a' - 'A'));
	}
	return c;
}

static bool has_ext_ci(char const *const name, char const *const ext)
{
	if (name == NULL)
	{
		return false;
	}
	size_t const nlen = strlen(name);
	size_t const elen = strlen(ext);
	if (nlen < elen)
	{
		return false;
	}
	char const *const tail = name + (nlen - elen);
	for (size_t i = 0u; i < elen; i++)
	{
		if (ascii_lower(tail[i]) != ascii_lower(ext[i]))
		{
			return false;
		}
	}
	return true;
}

/* Search buf[0..len-1] for OS-65D track header: 0x43 0x57 <bcd_trk> 0x58. */
static bool find_os65d_header(uint8_t const *const buf, size_t const len,
		uint8_t const track, size_t *const pos_out)
{
	if (len < 4u)
	{
		return false;
	}
	uint8_t const bcd = osi_to_bcd(track);
	size_t const limit = len - 3u;
	for (size_t i = 0u; i < limit; i++)
	{
		if ((buf[i] == 0x43u) && (buf[i + 1u] == 0x57u)
				&& (buf[i + 2u] == bcd) && (buf[i + 3u] == 0x58u))
		{
			if (pos_out != NULL)
			{
				*pos_out = i;
			}
			return true;
		}
	}
	return false;
}

/* Probe whether a raw track slot at `offset` begins with OS-65D track `trk`. */
static bool probe_os65d_track(osi_read_at_fn const read_at,
		void *const read_ctx, uint32_t const offset, uint8_t const track)
{
	if (read_at == NULL)
	{
		return false;
	}
	uint8_t hdr[OS65D_HDR_SEARCH_MAX];
	if (!read_at(read_ctx, offset, hdr, sizeof hdr))
	{
		return false;
	}
	return find_os65d_header(hdr, sizeof hdr, track, NULL);
}

static osi_ds_layout_t probe_ds_layout(osi_read_at_fn const read_at,
		void *const read_ctx, uint16_t const trk_bytes)
{
	/*
	 * In cylinder-interleaved images, slot 2 is cyl 1 side 0 (track 1) while
	 * slot 1 is cyl 0 side 1 (boot/blank). In side-sequential images, slot 1
	 * is side 0 track 1.
	 */
	bool const slot1_t1 = probe_os65d_track(read_at, read_ctx,
			(uint32_t) trk_bytes, 1u);
	bool const slot2_t1 = probe_os65d_track(read_at, read_ctx,
			(uint32_t) trk_bytes * 2u, 1u);
	if (slot2_t1 && !slot1_t1)
	{
		return OSI_DS_CYL_INTERLEAVED;
	}
	return OSI_DS_SIDE_SEQ;
}

static bool detect_8inch(uint32_t const file_size, osi_read_at_fn const read_at,
		void *const read_ctx, uint8_t const hint_sides, osi_geom_t *const out)
{
	for (size_t i = 0u;
			i < sizeof raw_track_sizes_8 / sizeof raw_track_sizes_8[0]; i++)
	{
		uint16_t const tb = raw_track_sizes_8[i];
		if ((file_size == (uint32_t) tb * 77u) && (hint_sides != 2u))
		{
			out->is_8inch = true;
			out->tracks = 77u;
			out->sides = 1u;
			out->ds_layout = OSI_DS_NONE;
			out->raw_track_bytes = tb;
			out->bit_track_len = OSI_TRACKLEN_8;
			return true;
		}
		if ((file_size == (uint32_t) tb * 154u) && (hint_sides != 1u))
		{
			out->is_8inch = true;
			out->tracks = 77u;
			out->sides = 2u;
			out->ds_layout = probe_ds_layout(read_at, read_ctx, tb);
			out->raw_track_bytes = tb;
			out->bit_track_len = OSI_TRACKLEN_8;
			return true;
		}
	}
	return false;
}

static bool detect_525(uint32_t const file_size, osi_read_at_fn const read_at,
		void *const read_ctx, uint8_t const hint_sides, osi_geom_t *const out)
{
	uint16_t const tb = OSI_TRACK_BYTES_525;
	if ((file_size == 0u) || ((file_size % (uint32_t) tb) != 0u))
	{
		return false;
	}

	uint32_t const total_slots = file_size / (uint32_t) tb;
	if ((total_slots == 0u) || (total_slots > 160u))
	{
		return false;
	}

	out->is_8inch = false;
	out->raw_track_bytes = tb;
	out->bit_track_len = OSI_TRACKLEN_525;

	/* Explicitly forced single-sided */
	if (hint_sides == 1u)
	{
		if (total_slots > 80u)
		{
			return false;
		}
		out->tracks = (uint8_t) total_slots;
		out->sides = 1u;
		out->ds_layout = OSI_DS_NONE;
		return true;
	}

	/* Explicitly forced double-sided */
	if (hint_sides == 2u)
	{
		if (((total_slots & 1u) != 0u) || (total_slots < 2u))
		{
			return false;
		}
		out->tracks = (uint8_t) (total_slots / 2u);
		out->sides = 2u;
		out->ds_layout = probe_ds_layout(read_at, read_ctx, tb);
		return true;
	}

	/* Auto sides */
	if (total_slots > 80u)
	{
		if ((total_slots & 1u) != 0u)
		{
			return false;
		}
		out->tracks = (uint8_t) (total_slots / 2u);
		out->sides = 2u;
		out->ds_layout = probe_ds_layout(read_at, read_ctx, tb);
		return true;
	}

	if (total_slots == 70u)
	{
		/* 2 x 35 tracks */
		out->tracks = 35u;
		out->sides = 2u;
		out->ds_layout = probe_ds_layout(read_at, read_ctx, tb);
		return true;
	}

	if (total_slots == 80u)
	{
		/*
		 * 184,320 bytes can be either 80-track single-sided (W_osi default)
		 * or 40-track double-sided. Probe OS-65D headers to distinguish.
		 */
		osi_ds_layout_t const layout = probe_ds_layout(read_at, read_ctx, tb);
		if (layout == OSI_DS_CYL_INTERLEAVED)
		{
			out->tracks = 40u;
			out->sides = 2u;
			out->ds_layout = OSI_DS_CYL_INTERLEAVED;
			return true;
		}
		bool const slot41_t1 = probe_os65d_track(read_at, read_ctx,
				41u * (uint32_t) tb, 1u);
		bool const slot40_t40 = probe_os65d_track(read_at, read_ctx,
				40u * (uint32_t) tb, 40u);
		if (slot41_t1 && !slot40_t40)
		{
			out->tracks = 40u;
			out->sides = 2u;
			out->ds_layout = OSI_DS_SIDE_SEQ;
			return true;
		}
		out->tracks = 80u;
		out->sides = 1u;
		out->ds_layout = OSI_DS_NONE;
		return true;
	}

	/* Standard 35-track (80640 B), 40-track (92160 B), or custom SS count */
	out->tracks = (uint8_t) total_slots;
	out->sides = 1u;
	out->ds_layout = OSI_DS_NONE;
	return true;
}

bool osi_disk_detect_geom(char const *const filename, uint32_t const file_size,
		osi_read_at_fn const read_at, void *const read_ctx,
		int8_t const hint_8inch, uint8_t const hint_sides,
		osi_geom_t *const out)
{
	if ((out == NULL) || (file_size == 0u))
	{
		return false;
	}

	if (hint_8inch == 1)
	{
		return detect_8inch(file_size, read_at, read_ctx, hint_sides, out);
	}
	if (hint_8inch == 0)
	{
		return detect_525(file_size, read_at, read_ctx, hint_sides, out);
	}

	/* Auto drive size: use extension as preference, then fall back */
	if (has_ext_ci(filename, ".os8"))
	{
		if (detect_8inch(file_size, read_at, read_ctx, hint_sides, out))
		{
			return true;
		}
		return detect_525(file_size, read_at, read_ctx, hint_sides, out);
	}

	if (detect_525(file_size, read_at, read_ctx, hint_sides, out))
	{
		return true;
	}
	return detect_8inch(file_size, read_at, read_ctx, hint_sides, out);
}

uint32_t osi_disk_track_offset(osi_geom_t const *const geom,
		uint8_t const track, uint8_t const side)
{
	uint32_t slot = track;
	if (geom->sides > 1u)
	{
		if (geom->ds_layout == OSI_DS_CYL_INTERLEAVED)
		{
			slot = (uint32_t) track * 2u + ((side != 0u) ? 1u : 0u);
		}
		else if (side != 0u)
		{
			slot = (uint32_t) geom->tracks + (uint32_t) track;
		}
	}
	return slot * (uint32_t) geom->raw_track_bytes;
}

/* ---- 8E1 Bitstream writer ------------------------------------------------- */

typedef struct
{
	osi_write_word_fn write_word;
	void *write_ctx;
	uint32_t word;
	uint32_t bit;
	uint32_t total_bits;
	uint32_t max_data_bits;
	uint32_t words_written;
	uint16_t bytes_encoded;
	bool truncated;
} bit_writer_t;

static void bw_init(bit_writer_t *const bw, osi_write_word_fn const write_word,
		void *const write_ctx, uint32_t const bit_track_len)
{
	bw->write_word = write_word;
	bw->write_ctx = write_ctx;
	bw->word = 0u;
	bw->bit = 0u;
	bw->total_bits = 0u;
	bw->max_data_bits = (bit_track_len > OSI_TAIL_GAP_BITS)
			? (bit_track_len - OSI_TAIL_GAP_BITS) : 0u;
	bw->words_written = 0u;
	bw->bytes_encoded = 0u;
	bw->truncated = false;
}

static void bw_push_bit(bit_writer_t *const bw, uint32_t const val)
{
	if (val != 0u)
	{
		bw->word |= (1u << bw->bit);
	}
	bw->bit++;
	bw->total_bits++;
	if (bw->bit == 32u)
	{
		bw->write_word(bw->write_ctx, bw->word);
		bw->word = 0u;
		bw->bit = 0u;
		bw->words_written++;
	}
}

static void bw_push_idle(bit_writer_t *const bw, uint32_t count)
{
	/* Fast path when word-aligned */
	while ((count > 0u) && (bw->bit != 0u))
	{
		bw_push_bit(bw, 1u);
		count--;
	}
	while (count >= 32u)
	{
		bw->write_word(bw->write_ctx, 0xFFFFFFFFu);
		bw->total_bits += 32u;
		bw->words_written++;
		count -= 32u;
	}
	while (count > 0u)
	{
		bw_push_bit(bw, 1u);
		count--;
	}
}

static bool bw_push_byte_8e1(bit_writer_t *const bw, uint8_t const byte)
{
	if ((bw->total_bits + 11u) > bw->max_data_bits)
	{
		bw->truncated = true;
		return false;
	}

	bw_push_bit(bw, 0u); /* start bit */
	for (uint32_t i = 0u; i < 8u; i++)
	{
		bw_push_bit(bw, ((uint32_t) byte >> i) & 1u);
	}
	bw_push_bit(bw, osi_even_parity(byte));
	bw_push_bit(bw, 1u); /* stop bit */
	bw->bytes_encoded++;
	return true;
}

static void bw_finish(bit_writer_t *const bw, uint32_t const bit_track_len)
{
	uint32_t const total_words = (bit_track_len + 31u) / 32u;
	if (bw->bit != 0u)
	{
		while (bw->bit != 0u)
		{
			bw_push_bit(bw, 1u);
		}
	}
	while (bw->words_written < total_words)
	{
		bw->write_word(bw->write_ctx, 0xFFFFFFFFu);
		bw->total_bits += 32u;
		bw->words_written++;
	}
}

/* ---- 512-byte streaming track reader -------------------------------------- */

typedef struct
{
	osi_read_at_fn read_at;
	void *read_ctx;
	uint32_t base_offset;
	size_t total_len;
	size_t chunk_pos;
	size_t chunk_len;
	bool io_err;
	uint8_t buf[STREAM_CHUNK_SIZE];
} track_stream_t;

static void ts_init(track_stream_t *const ts, osi_read_at_fn const read_at,
		void *const read_ctx, uint32_t const base_offset,
		size_t const total_len)
{
	ts->read_at = read_at;
	ts->read_ctx = read_ctx;
	ts->base_offset = base_offset;
	ts->total_len = total_len;
	ts->chunk_pos = 0u;
	ts->chunk_len = 0u;
	ts->io_err = false;
}

static bool ts_load(track_stream_t *const ts, size_t const pos)
{
	if ((pos >= ts->total_len) || ts->io_err)
	{
		return false;
	}
	if ((pos >= ts->chunk_pos) && (pos < (ts->chunk_pos + ts->chunk_len)))
	{
		return true;
	}
	size_t const rem = ts->total_len - pos;
	size_t const want = (rem < STREAM_CHUNK_SIZE) ? rem : STREAM_CHUNK_SIZE;
	if (!ts->read_at(ts->read_ctx, ts->base_offset + (uint32_t) pos, ts->buf,
			want))
	{
		ts->io_err = true;
		ts->chunk_len = 0u;
		return false;
	}
	ts->chunk_pos = pos;
	ts->chunk_len = want;
	return true;
}

static uint8_t ts_byte(track_stream_t *const ts, size_t const pos)
{
	if (!ts_load(ts, pos))
	{
		return 0u;
	}
	return ts->buf[pos - ts->chunk_pos];
}

static bool ts_range_all_zero(track_stream_t *const ts, size_t const start,
		size_t const end)
{
	for (size_t i = start; i < end; i++)
	{
		uint8_t const b = ts_byte(ts, i);
		if (ts->io_err)
		{
			return false;
		}
		if (b != 0u)
		{
			return false;
		}
	}
	return true;
}

void osi_disk_encode_blank(uint32_t const bit_track_len,
		osi_write_word_fn const write_word, void *const write_ctx)
{
	uint32_t const total_words = (bit_track_len + 31u) / 32u;
	for (uint32_t i = 0u; i < total_words; i++)
	{
		write_word(write_ctx, 0xFFFFFFFFu);
	}
}

bool osi_disk_encode_track(osi_geom_t const *const geom, uint8_t const track,
		osi_read_at_fn const read_at, void *const read_ctx,
		uint32_t const track_offset, osi_write_word_fn const write_word,
		void *const write_ctx, osi_encode_stats_t *const stats)
{
	osi_encode_stats_t local_stats;
	memset(&local_stats, 0, sizeof local_stats);

	uint32_t const bit_len = geom->bit_track_len;
	size_t const raw_len = geom->raw_track_bytes;

	if ((read_at == NULL) || (raw_len == 0u))
	{
		osi_disk_encode_blank(bit_len, write_word, write_ctx);
		local_stats.kind = OSI_TRK_BLANK;
		local_stats.words_written = (bit_len + 31u) / 32u;
		if (stats != NULL)
		{
			*stats = local_stats;
		}
		return true;
	}

	track_stream_t ts;
	ts_init(&ts, read_at, read_ctx, track_offset, raw_len);

	if (!ts_load(&ts, 0u))
	{
		osi_disk_encode_blank(bit_len, write_word, write_ctx);
		local_stats.kind = OSI_TRK_BLANK;
		local_stats.words_written = (bit_len + 31u) / 32u;
		if (stats != NULL)
		{
			*stats = local_stats;
		}
		return false;
	}

	/* Fast blank-track check: only scans further chunks if chunk 0 is zero */
	if (ts_range_all_zero(&ts, 0u, raw_len))
	{
		osi_disk_encode_blank(bit_len, write_word, write_ctx);
		local_stats.kind = OSI_TRK_BLANK;
		local_stats.words_written = (bit_len + 31u) / 32u;
		if (stats != NULL)
		{
			*stats = local_stats;
		}
		return !ts.io_err;
	}
	if (ts.io_err)
	{
		osi_disk_encode_blank(bit_len, write_word, write_ctx);
		local_stats.kind = OSI_TRK_BLANK;
		local_stats.words_written = (bit_len + 31u) / 32u;
		if (stats != NULL)
		{
			*stats = local_stats;
		}
		return false;
	}

	bit_writer_t bw;
	bw_init(&bw, write_word, write_ctx, bit_len);

	uint32_t const post_idx = geom->is_8inch
			? OSI_POST_INDEX_GAP_8 : OSI_POST_INDEX_GAP_525;
	uint32_t const sec_gap = geom->is_8inch
			? OSI_SECTOR_GAP_8 : OSI_SECTOR_GAP_525;
	uint8_t const max_pages = geom->is_8inch
			? OS65D_MAX_PAGES_8 : OS65D_MAX_PAGES_525;

	/* Index hole + post-index idle mark gap */
	bw_push_idle(&bw, OSI_INDEX_BITS + post_idx);

	if (track == 0u)
	{
		/*
		 * Track 0 (boot track): load_hi, load_lo, page_count, then
		 * page_count * 256 bytes. Emit trailing bytes only if non-zero.
		 */
		local_stats.kind = OSI_TRK_BOOT;
		uint8_t const pages = (raw_len >= 3u) ? ts_byte(&ts, 2u) : 0u;
		size_t boot_len = raw_len;
		bool has_boot_len = false;
		if ((pages >= 1u) && (pages <= max_pages))
		{
			size_t const cand = 3u + (size_t) pages * 256u;
			if (cand <= raw_len)
			{
				boot_len = cand;
				has_boot_len = true;
			}
		}

		for (size_t i = 0u; i < boot_len; i++)
		{
			uint8_t const b = ts_byte(&ts, i);
			if (ts.io_err || !bw_push_byte_8e1(&bw, b))
			{
				break;
			}
		}

		if (has_boot_len && !ts.io_err && (boot_len < raw_len)
				&& !ts_range_all_zero(&ts, boot_len, raw_len))
		{
			for (size_t i = boot_len; i < raw_len; i++)
			{
				uint8_t const b = ts_byte(&ts, i);
				if (ts.io_err || !bw_push_byte_8e1(&bw, b))
				{
					break;
				}
			}
		}
	}
	else
	{
		uint8_t hdr[OS65D_HDR_SEARCH_MAX];
		size_t const search_len = (raw_len < sizeof hdr) ? raw_len : sizeof hdr;
		for (size_t i = 0u; i < search_len; i++)
		{
			hdr[i] = ts_byte(&ts, i);
		}

		size_t hdr_pos = 0u;
		if (!ts.io_err && find_os65d_header(hdr, search_len, track, &hdr_pos))
		{
			/*
			 * OS-65D data track: emit 4-byte track header, then expand each
			 * sequential sector ($76 <sec> <pages> <data>) with an idle mark
			 * gap before it and a $47 $53 trailer after it.
			 */
			local_stats.kind = OSI_TRK_OS65D;
			for (size_t i = 0u; i < 4u; i++)
			{
				bw_push_byte_8e1(&bw, hdr[hdr_pos + i]);
			}

			size_t p = hdr_pos + 4u;
			uint8_t expected_sec = 1u;
			while (!ts.io_err && ((p + 3u) <= raw_len))
			{
				uint8_t const b0 = ts_byte(&ts, p);
				if (b0 == 0x76u)
				{
					uint8_t const b1 = ts_byte(&ts, p + 1u);
					uint8_t const pages = ts_byte(&ts, p + 2u);
					size_t const sec_bytes = 3u + (size_t) pages * 256u;
					if (!ts.io_err && (b1 == expected_sec) && (pages >= 1u)
							&& (pages <= max_pages)
							&& ((p + sec_bytes) <= raw_len))
					{
						if ((bw.total_bits + sec_gap
								+ (uint32_t) (sec_bytes + 2u) * 11u)
								> bw.max_data_bits)
						{
							bw.truncated = true;
							break;
						}
						bw_push_idle(&bw, sec_gap);
						bw_push_byte_8e1(&bw, b0);
						bw_push_byte_8e1(&bw, b1);
						bw_push_byte_8e1(&bw, pages);
						for (size_t i = 3u; i < sec_bytes; i++)
						{
							uint8_t const d = ts_byte(&ts, p + i);
							if (ts.io_err)
							{
								break;
							}
							bw_push_byte_8e1(&bw, d);
						}
						if (ts.io_err)
						{
							break;
						}
						bw_push_byte_8e1(&bw, 0x47u);
						bw_push_byte_8e1(&bw, 0x53u);
						local_stats.sectors++;

						p += sec_bytes;
						if (((p + 2u) <= raw_len) && (ts_byte(&ts, p) == 0x47u)
								&& (ts_byte(&ts, p + 1u) == 0x53u))
						{
							p += 2u;
						}
						expected_sec++;
						continue;
					}
				}
				p++;
			}
		}
		else if (!ts.io_err)
		{
			/* Non-OS-65D track (e.g. HexDOS / custom): stream raw bytes */
			local_stats.kind = OSI_TRK_RAW;
			for (size_t i = 0u; i < raw_len; i++)
			{
				uint8_t const b = ts_byte(&ts, i);
				if (ts.io_err || !bw_push_byte_8e1(&bw, b))
				{
					break;
				}
			}
		}
	}

	bw_finish(&bw, bit_len);
	local_stats.bytes_encoded = bw.bytes_encoded;
	local_stats.words_written = bw.words_written;
	local_stats.truncated = bw.truncated;
	if (stats != NULL)
	{
		*stats = local_stats;
	}
	return !ts.io_err;
}
