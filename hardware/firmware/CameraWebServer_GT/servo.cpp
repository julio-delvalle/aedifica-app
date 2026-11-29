#include "servo.h"

#include <Arduino.h>
#include "driver/ledc.h"

// LEDC resources, chosen explicitly (not through ledcAttach's automatic allocation):
// - camera XCLK: LEDC_LOW_SPEED_MODE, timer 0, channel 0 (esp32-camera, config.ledc_*)
// - flash LED:   ledcAttach(4, 5000, 8) -> high speed group, timer 0, channel 0 (core 3.3.12)
// The servo uses high speed timer 3 / channel 7, which neither of them touches.
static const ledc_mode_t SERVO_MODE = LEDC_HIGH_SPEED_MODE;
static const ledc_timer_t SERVO_TIMER = LEDC_TIMER_3;
static const ledc_channel_t SERVO_CHANNEL = LEDC_CHANNEL_7;
static const int SERVO_GPIO = 14;
static const uint32_t SERVO_FREQ_HZ = 50;
static const ledc_timer_bit_t SERVO_RES = LEDC_TIMER_16_BIT;
static const uint32_t SERVO_PERIOD_US = 1000000 / SERVO_FREQ_HZ;

// Nominal SG90 mapping 500-2500 us for 0-180 degrees; positions stay away from the end stops.
static const uint32_t PULSE_MIN_US = 500;
static const uint32_t PULSE_MAX_US = 2500;

static bool configured = false;
static int requested_angle = -1;
static uint32_t pulse_us = 0;

static bool allowed(int angle) {
  // Destinations since 2026-11-28 (longer tube): 60 left, 90 centre, 120 right, symmetric +/-30 deg.
  // Before: 45, 90, 130 (2026-10-29); 65, 90, 115 tried briefly on 2026-11-28.
  // 160 is a service position (tube lifted to place the cups); no piece class uses it.
  return angle == 60 || angle == 90 || angle == 120 || angle == 160;
}

static bool configure() {
  ledc_timer_config_t timer = {};
  timer.speed_mode = SERVO_MODE;
  timer.duty_resolution = SERVO_RES;
  timer.timer_num = SERVO_TIMER;
  timer.freq_hz = SERVO_FREQ_HZ;
  timer.clk_cfg = LEDC_AUTO_CLK;
  if (ledc_timer_config(&timer) != ESP_OK) {
    Serial.println("servo: timer config failed");
    return false;
  }
  ledc_channel_config_t channel = {};
  channel.gpio_num = SERVO_GPIO;
  channel.speed_mode = SERVO_MODE;
  channel.channel = SERVO_CHANNEL;
  channel.timer_sel = SERVO_TIMER;
  channel.duty = 0;
  channel.hpoint = 0;
  if (ledc_channel_config(&channel) != ESP_OK) {
    Serial.println("servo: channel config failed");
    return false;
  }
  configured = true;
  return true;
}

bool servo_set_angle(int angle_deg) {
  if (!allowed(angle_deg)) {
    return false;
  }
  if (!configured && !configure()) {
    return false;
  }
  pulse_us = PULSE_MIN_US + (uint32_t)angle_deg * (PULSE_MAX_US - PULSE_MIN_US) / 180;
  uint32_t duty = (uint32_t)(((uint64_t)pulse_us << SERVO_RES) / SERVO_PERIOD_US);
  ledc_set_duty(SERVO_MODE, SERVO_CHANNEL, duty);
  ledc_update_duty(SERVO_MODE, SERVO_CHANNEL);
  requested_angle = angle_deg;
  Serial.printf("servo: requested %d deg, pulse %u us, duty %u/65536\n", angle_deg, (unsigned)pulse_us, (unsigned)duty);
  return true;
}

void servo_off() {
  if (configured) {
    ledc_stop(SERVO_MODE, SERVO_CHANNEL, 0);
    pinMode(SERVO_GPIO, INPUT);
    configured = false;
  }
  requested_angle = -1;
  pulse_us = 0;
  Serial.println("servo: off (no pulses)");
}

int servo_requested_angle() {
  return requested_angle;
}

uint32_t servo_pulse_us() {
  return pulse_us;
}
