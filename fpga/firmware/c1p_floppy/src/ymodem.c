/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * ymodem: YMODEM (128-byte SOH and 1024-byte STX, CRC-16) file receiver.
 */
#include "ymodem.h"

#include <limits.h>

#define YM_SOH            0x01u
#define YM_STX            0x02u
#define YM_EOT            0x04u
#define YM_ACK            0x06u
#define YM_NAK            0x15u
#define YM_CAN            0x18u
#define YM_CRC_REQ        0x43u   /* 'C' */

#define YM_PKT_128        128u
#define YM_PKT_1024       1024u

#define YM_BYTE_TIMEOUT   1000u   /* ms per byte inside a packet */
#define YM_INIT_TIMEOUT   3000u   /* ms between 'C' probes (YMODEM spec) */
#define YM_DRAIN_TIMEOUT  50u     /* ms to flush stray bytes after an error */
#define YM_INIT_RETRIES   20u     /* ~60 s waiting for sender to start */
#define YM_MAX_RETRIES    10u     /* consecutive errors before aborting */

typedef enum
{
	PKT_OK = 0,
	PKT_TIMEOUT,
	PKT_EOT,
	PKT_CAN,
	PKT_BAD
} pkt_status_t;

static uint8_t pkt_buf[YM_PKT_1024];

/* CRC-16/XMODEM (polynomial 0x1021, initial value 0x0000). */
static uint16_t crc16_xmodem(uint8_t const *data, size_t const len)
{
	uint16_t crc = 0u;
	for (size_t i = 0u; i < len; i++)
	{
		crc ^= (uint16_t) ((uint16_t) data[i] << 8);
		for (unsigned bit = 0u; bit < 8u; bit++)
		{
			if ((crc & 0x8000u) != 0u)
			{
				crc = (uint16_t) ((crc << 1) ^ 0x1021u);
			}
			else
			{
				crc = (uint16_t) (crc << 1);
			}
		}
	}
	return crc;
}

static void drain_rx(ymodem_io_t const *const io, void *const io_ctx)
{
	uint8_t dummy = 0u;
	while (io->getc(io_ctx, &dummy, YM_DRAIN_TIMEOUT))
	{
		/* discard */
	}
}

static void send_cancel(ymodem_io_t const *const io, void *const io_ctx)
{
	io->putc(io_ctx, YM_CAN);
	io->putc(io_ctx, YM_CAN);
	io->putc(io_ctx, YM_CAN);
	drain_rx(io, io_ctx);
}

/*
 * Reads one YMODEM packet into pkt_buf.
 * On PKT_OK, *seq_out and *len_out are set to the packet sequence number and
 * payload length (128 or 1024).
 */
static pkt_status_t recv_packet(ymodem_io_t const *const io, void *const io_ctx,
		uint8_t *const seq_out, size_t *const len_out,
		uint32_t const hdr_timeout_ms)
{
	uint8_t hdr = 0u;
	if (!io->getc(io_ctx, &hdr, hdr_timeout_ms))
	{
		return PKT_TIMEOUT;
	}

	if (hdr == YM_EOT)
	{
		return PKT_EOT;
	}
	if (hdr == YM_CAN)
	{
		uint8_t second = 0u;
		if (io->getc(io_ctx, &second, YM_BYTE_TIMEOUT) && (second == YM_CAN))
		{
			return PKT_CAN;
		}
		drain_rx(io, io_ctx);
		return PKT_BAD;
	}

	size_t pkt_len = 0u;
	if (hdr == YM_SOH)
	{
		pkt_len = YM_PKT_128;
	}
	else if (hdr == YM_STX)
	{
		pkt_len = YM_PKT_1024;
	}
	else
	{
		drain_rx(io, io_ctx);
		return PKT_BAD;
	}

	uint8_t seq = 0u;
	uint8_t inv = 0u;
	if (!io->getc(io_ctx, &seq, YM_BYTE_TIMEOUT)
			|| !io->getc(io_ctx, &inv, YM_BYTE_TIMEOUT))
	{
		return PKT_BAD;
	}

	for (size_t i = 0u; i < pkt_len; i++)
	{
		if (!io->getc(io_ctx, &pkt_buf[i], YM_BYTE_TIMEOUT))
		{
			return PKT_BAD;
		}
	}

	uint8_t crc_hi = 0u;
	uint8_t crc_lo = 0u;
	if (!io->getc(io_ctx, &crc_hi, YM_BYTE_TIMEOUT)
			|| !io->getc(io_ctx, &crc_lo, YM_BYTE_TIMEOUT))
	{
		return PKT_BAD;
	}

	if ((uint8_t) (seq + inv) != 0xFFu)
	{
		drain_rx(io, io_ctx);
		return PKT_BAD;
	}

	uint16_t const expected = crc16_xmodem(pkt_buf, pkt_len);
	uint16_t const received = (uint16_t) (((uint16_t) crc_hi << 8) | crc_lo);
	if (received != expected)
	{
		drain_rx(io, io_ctx);
		return PKT_BAD;
	}

	*seq_out = seq;
	*len_out = pkt_len;
	return PKT_OK;
}

/*
 * Parses YMODEM block 0: NUL-terminated filename, followed by optional ASCII
 * decimal file size. Strips any directory prefix ('/' or '\\') from the name.
 */
static bool parse_header_block(uint8_t const *const buf, size_t const len,
		char const **const name_out, uint32_t *const size_out,
		bool *const has_size_out)
{
	size_t name_len = 0u;
	while ((name_len < len) && (buf[name_len] != 0u))
	{
		name_len++;
	}
	if ((name_len == 0u) || (name_len >= len))
	{
		return false;
	}

	char const *name = (char const *) buf;
	for (size_t i = 0u; i < name_len; i++)
	{
		if ((buf[i] == (uint8_t) '/') || (buf[i] == (uint8_t) '\\'))
		{
			name = (char const *) &buf[i + 1u];
		}
	}
	if (*name == '\0')
	{
		return false;
	}

	uint32_t size = 0u;
	bool has_size = false;
	size_t pos = name_len + 1u;
	while ((pos < len) && (buf[pos] >= (uint8_t) '0')
			&& (buf[pos] <= (uint8_t) '9'))
	{
		uint32_t const digit = (uint32_t) (buf[pos] - (uint8_t) '0');
		if (size > (UINT32_MAX - digit) / 10u)
		{
			return false;
		}
		size = (size * 10u) + digit;
		has_size = true;
		pos++;
	}

	*name_out = name;
	*size_out = size;
	*has_size_out = has_size;
	return true;
}

/* Completes the batch-end empty Block 0 handshake after the second EOT. */
static void recv_end_block(ymodem_io_t const *const io, void *const io_ctx)
{
	for (unsigned attempt = 0u; attempt < 3u; attempt++)
	{
		io->putc(io_ctx, YM_CRC_REQ);
		uint8_t seq = 0u;
		size_t pkt_len = 0u;
		pkt_status_t const st = recv_packet(io, io_ctx, &seq, &pkt_len,
				YM_BYTE_TIMEOUT);
		if ((st == PKT_OK) && (seq == 0u) && (pkt_buf[0] == 0u))
		{
			io->putc(io_ctx, YM_ACK);
			return;
		}
		if (st == PKT_CAN)
		{
			return;
		}
	}
}

ymodem_result_t ymodem_receive(ymodem_io_t const *const io, void *const io_ctx,
		ymodem_sink_t const *const sink, void *const sink_ctx,
		uint32_t *const bytes_received)
{
	if (bytes_received != NULL)
	{
		*bytes_received = 0u;
	}

	/* Phase 1: wait for Block 0 (filename + optional size). */
	uint8_t seq = 0u;
	size_t pkt_len = 0u;
	bool got_header = false;
	for (unsigned attempt = 0u; attempt < YM_INIT_RETRIES; attempt++)
	{
		io->putc(io_ctx, YM_CRC_REQ);
		pkt_status_t const st = recv_packet(io, io_ctx, &seq, &pkt_len,
				YM_INIT_TIMEOUT);
		if (st == PKT_TIMEOUT)
		{
			continue;
		}
		if (st == PKT_CAN)
		{
			return YMODEM_ERR_CANCELLED;
		}
		if ((st == PKT_OK) && (seq == 0u))
		{
			got_header = true;
			break;
		}
	}
	if (!got_header)
	{
		return YMODEM_ERR_TIMEOUT;
	}

	if (pkt_buf[0] == 0u)
	{
		io->putc(io_ctx, YM_ACK);
		return YMODEM_ERR_NO_FILE;
	}

	char const *name = NULL;
	uint32_t file_size = 0u;
	bool has_size = false;
	if (!parse_header_block(pkt_buf, pkt_len, &name, &file_size, &has_size))
	{
		send_cancel(io, io_ctx);
		return YMODEM_ERR_SYNC;
	}

	if (!sink->open(sink_ctx, name, file_size, has_size))
	{
		send_cancel(io, io_ctx);
		return YMODEM_ERR_SINK;
	}

	/* Acknowledge Block 0 and request Block 1 in CRC mode. */
	io->putc(io_ctx, YM_ACK);
	io->putc(io_ctx, YM_CRC_REQ);

	/* Phase 2: receive data packets until EOT. */
	uint8_t expected_seq = 1u;
	bool waiting_first = true;
	bool got_first_eot = false;
	unsigned retries = 0u;
	uint32_t total = 0u;
	uint32_t remaining = file_size;

	for (;;)
	{
		pkt_status_t const st = recv_packet(io, io_ctx, &seq, &pkt_len,
				YM_BYTE_TIMEOUT);

		if (st == PKT_CAN)
		{
			sink->close(sink_ctx, false);
			return YMODEM_ERR_CANCELLED;
		}

		if (st == PKT_EOT)
		{
			if (!got_first_eot)
			{
				got_first_eot = true;
				io->putc(io_ctx, YM_NAK);
				continue;
			}
			io->putc(io_ctx, YM_ACK);
			recv_end_block(io, io_ctx);
			bool const closed = sink->close(sink_ctx, true);
			if (bytes_received != NULL)
			{
				*bytes_received = total;
			}
			return closed ? YMODEM_OK : YMODEM_ERR_SINK;
		}

		if ((st == PKT_TIMEOUT) || (st == PKT_BAD))
		{
			retries++;
			if (retries > YM_MAX_RETRIES)
			{
				send_cancel(io, io_ctx);
				sink->close(sink_ctx, false);
				return YMODEM_ERR_RETRIES;
			}
			io->putc(io_ctx, waiting_first ? YM_CRC_REQ : YM_NAK);
			continue;
		}

		/* PKT_OK */
		if (got_first_eot && (seq == 0u) && (pkt_buf[0] == 0u))
		{
			/* Sender already moved to the batch-end empty Block 0. */
			io->putc(io_ctx, YM_ACK);
			bool const closed = sink->close(sink_ctx, true);
			if (bytes_received != NULL)
			{
				*bytes_received = total;
			}
			return closed ? YMODEM_OK : YMODEM_ERR_SINK;
		}
		if ((seq == 0u) && waiting_first)
		{
			/*
			 * Duplicate Block 0 (e.g. sender saw queued 'C' bytes as NAKs).
			 * Do not emit another ACK+'C' here, or the extra ACK stays in
			 * the pipeline and desynchronizes EOT; if the sender truly missed
			 * our ACK+'C', the timeout handler will re-prompt.
			 */
			continue;
		}
		if (seq == (uint8_t) (expected_seq - 1u))
		{
			/* Duplicate of the previous packet: re-ACK without re-writing. */
			io->putc(io_ctx, YM_ACK);
			continue;
		}
		if (seq != expected_seq)
		{
			send_cancel(io, io_ctx);
			sink->close(sink_ctx, false);
			return YMODEM_ERR_SYNC;
		}

		retries = 0u;
		waiting_first = false;
		got_first_eot = false;

		size_t write_len = pkt_len;
		if (has_size)
		{
			if (write_len > remaining)
			{
				write_len = remaining;
			}
		}

		if (write_len > 0u)
		{
			if (!sink->write(sink_ctx, pkt_buf, write_len))
			{
				send_cancel(io, io_ctx);
				sink->close(sink_ctx, false);
				return YMODEM_ERR_SINK;
			}
			total += (uint32_t) write_len;
			if (has_size)
			{
				remaining -= (uint32_t) write_len;
			}
		}

		expected_seq++;
		if (io->on_packet != NULL)
		{
			io->on_packet(io_ctx);
		}
		io->putc(io_ctx, YM_ACK);
	}
}

char const* ymodem_result_str(ymodem_result_t const res)
{
	switch (res)
	{
	case YMODEM_OK:
		return "OK";
	case YMODEM_ERR_TIMEOUT:
		return "timeout waiting for sender";
	case YMODEM_ERR_CANCELLED:
		return "cancelled by sender";
	case YMODEM_ERR_RETRIES:
		return "too many errors";
	case YMODEM_ERR_SYNC:
		return "protocol sync error";
	case YMODEM_ERR_NO_FILE:
		return "empty batch";
	case YMODEM_ERR_SINK:
		return "file I/O error";
	default:
		return "unknown error";
	}
}
