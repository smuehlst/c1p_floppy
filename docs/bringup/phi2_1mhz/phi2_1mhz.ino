// SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
// SPDX-License-Identifier: MIT

// 1 MHz 5 V square-wave generator for c1p_floppy Phase 6 bring-up (C1P_PHI2).
//
// Uses AVR Timer1 in CTC mode to toggle OC1A in hardware with 50% duty cycle
// and zero CPU jitter:
//   f_out = F_CPU / (2 * (1 + OCR1A))
//   At F_CPU = 16 MHz, OCR1A = 7 -> f_out = 1.000000 MHz.
//
// Output pin (OC1A):
//   - Arduino Uno / Nano / Pro Mini (ATmega328P): D9
//   - Arduino Leonardo / Micro (ATmega32U4):      D9
//   - Arduino Mega 2560 (ATmega2560):             D11
//
// Connect OC1A -> c1p_floppy J1.31 (C1P_PHI2) and GND -> J1.8 / TP1 (GND).
// Hold RESET on the Arduino (or disconnect OC1A) to stop PHI2 and test the
// ~10 us T_OE_N return-to-high timeout.

#include <Arduino.h>
#include <stdint.h>

namespace {

uint32_t constexpr kTargetFreqHz = 1000000UL;

#if defined(__AVR_ATmega2560__)
uint8_t constexpr kClockOutPin = 11U;
#else
uint8_t constexpr kClockOutPin = 9U;
#endif

static_assert(F_CPU >= (2UL * kTargetFreqHz),
              "F_CPU must be at least 2 MHz to generate a 1 MHz square wave.");
static_assert((F_CPU % (2UL * kTargetFreqHz)) == 0UL,
              "F_CPU must be an exact multiple of 2 MHz for an exact 1 MHz square wave.");

uint16_t constexpr kOcr1aValue =
    static_cast<uint16_t>((F_CPU / (2UL * kTargetFreqHz)) - 1UL);

}  // namespace

void setup() {
  pinMode(kClockOutPin, OUTPUT);
  pinMode(LED_BUILTIN, OUTPUT);

  noInterrupts();
  // Stop Timer1 while configuring.
  TCCR1A = 0U;
  TCCR1B = 0U;
  TCNT1 = 0U;

  // Toggle OC1A on Compare Match (COM1A0), CTC mode with TOP = OCR1A (WGM12),
  // prescaler = 1 (CS10).
  OCR1A = kOcr1aValue;
  TCCR1A = static_cast<uint8_t>(1U << COM1A0);
  TCCR1B = static_cast<uint8_t>((1U << WGM12) | (1U << CS10));
  interrupts();

  digitalWrite(LED_BUILTIN, HIGH);
}

void loop() {
  // Waveform is generated entirely in hardware by Timer1.
}
