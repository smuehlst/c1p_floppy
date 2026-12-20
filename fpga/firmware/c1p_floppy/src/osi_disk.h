/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * osi_disk: Raw Ohio Scientific (OSI) floppy disk image parser, 8E1
 * track-to-bitstream encoder, and bitstream-to-raw track decoder (5.25" and
 * 8", single- and double-sided).
 *
 * Transport-agnostic (no FatFs or hardware register dependencies) so it can
 * be unit-tested on the host as well as linked into the Sapphire firmware.
 *
 * Supported headerless raw byte-level track image formats (W_osi format):
 *   - 5.25" (.65d, .img): 2304 B/track (0x0900 = 9 pages),
 *     35/40/80 tracks per side, single- or double-sided.
 *   - 8"    (.65d, .img): 3072/3328/3584/3840 B/track (12..15 pages),
 *     77 tracks per side, single- or double-sided.
 *   (osiemu OSIDISKBITSTREAM .os5 containers are not parsed natively; convert
 *    them to .65d with tools/os5_to_65d.py first.)
 *
 * Bitstream output matches floppy_drive.vhd + acia6850.vhd:
 *   - 32-bit words packed LSB-first (bit 0 = earliest bit cell).
 *   - Index zone (bit_pos 0..OSI_INDEX_BITS-1) and post-index gap are idle '1'.
 *   - Bytes framed as 8E1 (1 start '0', 8 data LSB-first, even parity, 1 stop '1').
 *   - OS-65D tracks (>0 with 43 57 <bcd_trk> 58 header) are expanded with clean
 *     idle gaps before each sector ($76 <sec> <pages> <data>) and $47 $53
 *     sector trailers, matching W_osi's Expand_Track and OS-65D timing.
 */
#ifndef OSI_DISK_H
#define OSI_DISK_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define OSI_MAX_RAW_TRACK_BYTES  3840u /* 8" 15-page track (0x0F00) */
#define OSI_TRACK_BYTES_525      2304u /* 5.25" 9-page track (0x0900) */
#define OSI_INDEX_BITS           500u  /* matches floppy_drive.vhd INDEX_BITS */
#define OSI_TRACKLEN_525         25000u
#define OSI_TRACKLEN_8           41667u

/* Post-index idle gap (bits after INDEX_BITS before first byte start bit) */
#define OSI_POST_INDEX_GAP_525   125u  /* 1.0 ms at 125 kbit/s (OS-65D spec) */
#define OSI_POST_INDEX_GAP_8     250u  /* 1.0 ms at 250 kbit/s (OS-65D spec) */

/* Compact fallback inter-sector idle gap (used only if OS-65D write gaps overflow) */
#define OSI_SECTOR_GAP_525       88u   /* 8 byte-times (704 us at 125 kbit/s) */
#define OSI_SECTOR_GAP_8         176u  /* 16 byte-times (704 us at 250 kbit/s) */

/* Minimum idle tail before bit_pos wraps to index pulse */
#define OSI_TAIL_GAP_BITS        44u   /* 4 byte-times */

typedef enum
{
	OSI_DS_NONE = 0,
	OSI_DS_SIDE_SEQ = 1,        /* side 0 tracks 0..N-1, then side 1 0..N-1 */
	OSI_DS_CYL_INTERLEAVED = 2  /* (cyl 0 s0, cyl 0 s1, cyl 1 s0, ...) */
} osi_ds_layout_t;

typedef enum
{
	OSI_TRK_BLANK = 0,
	OSI_TRK_BOOT = 1,
	OSI_TRK_OS65D = 2,
	OSI_TRK_RAW = 3
} osi_track_kind_t;

typedef struct
{
	bool is_8inch;              /* false = 5.25" (phi2/8), true = 8" (phi2/4) */
	uint8_t tracks;             /* tracks per side (e.g. 35, 40, 77, 80) */
	uint8_t sides;              /* 1 or 2 */
	osi_ds_layout_t ds_layout;
	uint16_t raw_track_bytes;   /* bytes per track in raw image file */
	uint32_t bit_track_len;     /* total bit cells per revolution */
} osi_geom_t;

typedef struct
{
	osi_track_kind_t kind;
	uint8_t sectors;            /* sectors found (for OSI_TRK_OS65D) */
	uint16_t bytes_encoded;     /* 8E1 bytes emitted */
	uint32_t words_written;     /* 32-bit words emitted to track buffer */
	bool truncated;             /* true if data hit tail gap limit */
} osi_encode_stats_t;

typedef struct
{
	uint16_t bytes_decoded;     /* 8E1 bytes decoded into raw track */
	uint16_t framing_errors;    /* frames with stop bit = '0' */
	uint16_t parity_errors;     /* frames with even-parity mismatch */
	bool blank;                 /* true if no 8E1 frames found (all idle '1') */
	bool truncated;             /* true if decoded bytes exceeded raw_track_bytes */
} osi_decode_stats_t;

/* Callback to read bytes from an image at an arbitrary byte offset. */
typedef bool (*osi_read_at_fn)(void *ctx, uint32_t offset, uint8_t *buf,
		size_t len);

/* Callback to write bytes to an image at an arbitrary byte offset. */
typedef bool (*osi_write_at_fn)(void *ctx, uint32_t offset,
		uint8_t const *buf, size_t len);

/* Callback to emit one 32-bit packed bitstream word (bit 0 = earliest). */
typedef void (*osi_write_word_fn)(void *ctx, uint32_t word);

/* Callback to read the next sequential 32-bit packed bitstream word. */
typedef uint32_t (*osi_read_word_fn)(void *ctx);

/* Return even parity bit (0 or 1) so total 1-bits in (b, parity) is even. */
uint8_t osi_even_parity(uint8_t b);

/* Convert track number 0..99 to packed BCD (e.g. 12 -> 0x12). */
uint8_t osi_to_bcd(uint8_t val);

/*
 * Detect raw OSI disk image geometry from filename, file size, optional
 * overrides, and header probing via read_at (may be NULL).
 *
 * hint_8inch: -1 = auto, 0 = force 5.25", 1 = force 8"
 * hint_sides:  0 = auto, 1 = force single-sided, 2 = force double-sided
 */
bool osi_disk_detect_geom(char const *filename, uint32_t file_size,
		osi_read_at_fn read_at, void *read_ctx, int8_t hint_8inch,
		uint8_t hint_sides, osi_geom_t *out);

/* Return byte offset in the image file for (track, side). */
uint32_t osi_disk_track_offset(osi_geom_t const *geom, uint8_t track,
		uint8_t side);

/*
 * Encode one raw track into a full-revolution 8E1 bitstream, reading raw track
 * bytes sequentially via read_at starting at track_offset, and emitting
 * (geom->bit_track_len + 31) / 32 words through write_word.
 *
 * Passing read_at == NULL encodes a blank (all-idle '1') track.
 * Returns false if read_at reported an I/O error (BRAM is still padded cleanly).
 */
bool osi_disk_encode_track(osi_geom_t const *geom, uint8_t track,
		osi_read_at_fn read_at, void *read_ctx, uint32_t track_offset,
		osi_write_word_fn write_word, void *write_ctx,
		osi_encode_stats_t *stats);

/*
 * Encode a completely blank (all-idle '1') track of bit_track_len bits.
 */
void osi_disk_encode_blank(uint32_t bit_track_len,
		osi_write_word_fn write_word, void *write_ctx);

/*
 * Encode a 5.25" virtual boot Track 0 containing a 1-page ($0300) trampoline
 * that executes JMP $C800, launching the built-in LUT-ROM disk selector stub
 * when the user presses D at D/C/W/M?.
 */
void osi_disk_encode_vboot_track(osi_write_word_fn write_word, void *write_ctx);

/*
 * Decode a full-revolution 8E1 bitstream back into raw OSI track bytes and
 * write exactly geom->raw_track_bytes bytes via write_at starting at
 * track_offset (zero-padding any remainder).
 *
 * Reads bitstream words sequentially via read_word starting at bit 0, skips
 * the OSI_INDEX_BITS index zone, and decodes all 8E1 frames across
 * [OSI_INDEX_BITS, geom->bit_track_len). Streams writes in 512-byte chunks.
 * Returns false if write_at reported an I/O error.
 */
bool osi_disk_decode_track(osi_geom_t const *geom, osi_read_word_fn read_word,
		void *read_ctx, osi_write_at_fn write_at, void *write_ctx,
		uint32_t track_offset, osi_decode_stats_t *stats);

#endif /* OSI_DISK_H */
