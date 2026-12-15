/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * ymodem: YMODEM (128-byte SOH and 1024-byte STX, CRC-16) file receiver.
 *
 * Transport-agnostic: UART I/O and the file sink are provided via callbacks,
 * so the protocol core has no hardware or filesystem dependencies.
 */
#ifndef YMODEM_H
#define YMODEM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Result codes returned by ymodem_receive(). */
typedef enum
{
	YMODEM_OK = 0,          /* file received and closed cleanly */
	YMODEM_ERR_TIMEOUT,     /* no sender responded within the timeout */
	YMODEM_ERR_CANCELLED,   /* sender aborted with CAN CAN */
	YMODEM_ERR_RETRIES,     /* too many consecutive packet errors */
	YMODEM_ERR_SYNC,        /* out-of-sequence packet number */
	YMODEM_ERR_NO_FILE,     /* sender sent an empty batch (no file) */
	YMODEM_ERR_SINK         /* sink rejected open, write, or close */
} ymodem_result_t;

/* Serial transport callbacks supplied by the caller. */
typedef struct
{
	void (*putc)(void *ctx, uint8_t ch);
	bool (*getc)(void *ctx, uint8_t *out, uint32_t timeout_ms);
	void (*on_packet)(void *ctx);   /* optional progress hook, may be NULL */
} ymodem_io_t;

/* Destination callbacks supplied by the caller (e.g. FatFs). */
typedef struct
{
	bool (*open)(void *ctx, char const *name, uint32_t size,
			bool has_size);
	bool (*write)(void *ctx, uint8_t const *data, size_t len);
	bool (*close)(void *ctx, bool ok);
} ymodem_sink_t;

/*
 * Receives a single file over YMODEM into sink.
 * If bytes_received is non-NULL, stores the number of payload bytes written.
 */
ymodem_result_t ymodem_receive(ymodem_io_t const *io, void *io_ctx,
		ymodem_sink_t const *sink, void *sink_ctx,
		uint32_t *bytes_received);

/* Short text description for a result code. */
char const* ymodem_result_str(ymodem_result_t res);

#endif /* YMODEM_H */
