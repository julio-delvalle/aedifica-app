#include <Arduino.h>
#include "esp_camera.h"
#include <WiFi.h>

// ===========================
// Select camera model in board_config.h
// ===========================
#include "board_config.h"

// ===========================
// WiFi credentials live in secrets.h (excluded from Git).
// Copy secrets.example.h to secrets.h and fill it in.
// ===========================
#include "secrets.h"
const char *ssid = WIFI_SSID;
const char *password = WIFI_PASSWORD;

// GT (OV2640) native JPEG. The frame buffer is allocated at init for GT_INIT_FRAMESIZE (largest
// size used); GT_BOOT_FRAMESIZE is the size active after boot. Smaller sizes can be selected at
// runtime with /control?var=framesize&val=N (QVGA=6, XGA=12, UXGA=15). Nothing is persisted.
#define GT_INIT_FRAMESIZE FRAMESIZE_UXGA
#define GT_BOOT_FRAMESIZE FRAMESIZE_UXGA
#define GT_JPEG_QUALITY 12   // OV2640 quantization scale (0-63, lower = better), not the software-encoder 80

void startCameraServer();
void setupLedFlash();

void setup() {
  Serial.begin(115200);
  Serial.setDebugOutput(true);
  Serial.println();
  Serial.printf("PSRAM found: %s, size: %u bytes, free: %u bytes\n",
                psramFound() ? "yes" : "no", ESP.getPsramSize(), ESP.getFreePsram());
  Serial.setDebugOutput(true);
  Serial.println();

  camera_config_t config;
  config.ledc_channel = LEDC_CHANNEL_0;
  config.ledc_timer = LEDC_TIMER_0;
  config.pin_d0 = Y2_GPIO_NUM;
  config.pin_d1 = Y3_GPIO_NUM;
  config.pin_d2 = Y4_GPIO_NUM;
  config.pin_d3 = Y5_GPIO_NUM;
  config.pin_d4 = Y6_GPIO_NUM;
  config.pin_d5 = Y7_GPIO_NUM;
  config.pin_d6 = Y8_GPIO_NUM;
  config.pin_d7 = Y9_GPIO_NUM;
  config.pin_xclk = XCLK_GPIO_NUM;
  config.pin_pclk = PCLK_GPIO_NUM;
  config.pin_vsync = VSYNC_GPIO_NUM;
  config.pin_href = HREF_GPIO_NUM;
  config.pin_sccb_sda = SIOD_GPIO_NUM;
  config.pin_sccb_scl = SIOC_GPIO_NUM;
  // GT (OV2640): the driver only waits ~20 ms after releasing PWDN before reading the ID and
  // rejects this sensor (0x106), while a raw SCCB read 50+ ms after release gives PID 0x26.
  // Power the sensor up here with margin and keep the driver from toggling PWDN again.
  pinMode(PWDN_GPIO_NUM, OUTPUT);
  digitalWrite(PWDN_GPIO_NUM, LOW);
  delay(500);
  config.pin_pwdn = -1;
  config.pin_reset = RESET_GPIO_NUM;
  config.xclk_freq_hz = 8000000;  // GT (OV2640 "TY OV2640-V1.0"): 8 MHz como su firmware original; 20 MHz da 0x106
  config.frame_size = GT_INIT_FRAMESIZE;
  config.pixel_format = PIXFORMAT_JPEG;  // OV2640 hardware JPEG
  config.grab_mode = CAMERA_GRAB_WHEN_EMPTY;
  config.fb_location = CAMERA_FB_IN_PSRAM;
  config.jpeg_quality = GT_JPEG_QUALITY;
  config.fb_count = 1;
  config.sccb_i2c_port = -1;     // unused (pin_sccb_sda set); was uninitialized
  config.jpeg_buffer_size = 0;   // 0 = driver default size for the init frame size; was uninitialized

  // if PSRAM IC present, init with UXGA resolution and higher JPEG quality
  //                      for larger pre-allocated frame buffer.
  if (config.pixel_format == PIXFORMAT_JPEG) {
    // GT: keep quality 12, fb_count 1, CAMERA_GRAB_WHEN_EMPTY (fresh frame per /capture).
    if (!psramFound()) {
      Serial.println("GT: no PSRAM, falling back to SVGA in DRAM");
      // Limit the frame size when PSRAM is not available
      config.frame_size = FRAMESIZE_SVGA;
      config.fb_location = CAMERA_FB_IN_DRAM;
    }
  } else {
    // Best option for face detection/recognition
    config.frame_size = FRAMESIZE_QVGA;  // 320x240; buffer is sized at init from this value
#if CONFIG_IDF_TARGET_ESP32S3
    config.fb_count = 2;
#endif
  }

#if defined(CAMERA_MODEL_ESP_EYE)
  pinMode(13, INPUT_PULLUP);
  pinMode(14, INPUT_PULLUP);
#endif

  // camera init
  esp_err_t err = esp_camera_init(&config);
  if (err != ESP_OK) {
    Serial.printf("Camera init failed with error 0x%x", err);
    return;
  }
  uint32_t camera_init_ms = millis();
  Serial.printf("Camera init OK at %u ms after boot\n", camera_init_ms);
  {
    sensor_t *gs = esp_camera_sensor_get();
    Serial.printf("Sensor PID=0x%02x VER=0x%02x MIDH=0x%02x MIDL=0x%02x\n", gs->id.PID, gs->id.VER, gs->id.MIDH, gs->id.MIDL);
  }

  sensor_t *s = esp_camera_sensor_get();
  // initial sensors are flipped vertically and colors are a bit saturated
  if (s->id.PID == OV3660_PID) {
    s->set_vflip(s, 1);        // flip it back
    s->set_brightness(s, 1);   // up the brightness just a bit
    s->set_saturation(s, -2);  // lower the saturation
  }
  if (config.pixel_format == PIXFORMAT_JPEG && GT_BOOT_FRAMESIZE != config.frame_size) {
    s->set_framesize(s, GT_BOOT_FRAMESIZE);
  }
  Serial.printf("GT camera: format %d, framesize %d, quality %d, fb_count %u, xclk %d Hz\n",
                (int)config.pixel_format, (int)s->status.framesize, (int)s->status.quality,
                (unsigned)config.fb_count, config.xclk_freq_hz);

#if defined(CAMERA_MODEL_M5STACK_WIDE) || defined(CAMERA_MODEL_M5STACK_ESP32CAM)
  s->set_vflip(s, 1);
  s->set_hmirror(s, 1);
#endif

#if defined(CAMERA_MODEL_ESP32S3_EYE)
  s->set_vflip(s, 1);
#endif

// Setup LED FLash if LED pin is defined in camera_pins.h
#if defined(LED_GPIO_NUM)
  setupLedFlash();
#endif

  WiFi.begin(ssid, password);
  WiFi.setSleep(false);

  Serial.print("WiFi connecting");
  while (WiFi.status() != WL_CONNECTED) {
    delay(500);
    Serial.print(".");
  }
  Serial.println("");
  Serial.println("WiFi connected");

  // Discard frames while auto exposure / white balance settle (7.5 s, kept from the HN firmware,
  // where the GC2145 needed ~6 s; not yet measured for this OV2640).
  const uint32_t CAMERA_WARMUP_MS = 7500;
  uint32_t discarded = 0;
  while (millis() - camera_init_ms < CAMERA_WARMUP_MS) {
    camera_fb_t *fb = esp_camera_fb_get();
    if (!fb) {
      Serial.println("Camera warm-up: capture failed");
      break;
    }
    if (discarded == 0) {
      Serial.printf("Camera warm-up: first frame %ux%u, %u B, format %d\n", (unsigned)fb->width,
                    (unsigned)fb->height, (unsigned)fb->len, (int)fb->format);
    }
    esp_camera_fb_return(fb);
    discarded++;
  }
  Serial.printf("Camera warm-up: %u frames discarded, done %u ms after boot\n", discarded, millis());

  startCameraServer();

  Serial.print("Camera Ready! Use 'http://");
  Serial.print(WiFi.localIP());
  Serial.println("' to connect");
}

void loop() {
  // Do nothing. Everything is done in another task by the web server
  delay(10000);
}
