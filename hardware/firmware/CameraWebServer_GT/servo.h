#pragma once
#include <stdint.h>

// Manual SG90 control on GPIO14 for bench tests. The PWM output is configured
// only on the first explicit command: nothing moves at boot.

// Returns false for angles outside the allowed test positions.
bool servo_set_angle(int angle_deg);
// Stops the pulses (servo goes limp) and releases the pin.
void servo_off();
// Last requested angle, or -1 if none / off. Requested, not measured.
int servo_requested_angle();
uint32_t servo_pulse_us();
