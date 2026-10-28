// =============================================================
// IDP Prototype — ESP32-C3 SuperMini
// =============================================================
// Reads ADXL345 (accel), MAX30102 (HR/SpO2), BME280 (temp/hum/pres),
// INMP441 (sound dB), button state, and displays everything on the
// SSD1306 0.96" OLED. Buzzer beeps on button press as feedback.
// =============================================================

#include <Arduino.h>
#include <Wire.h>
#include <driver/i2s.h>

// --- Sensor / Display libraries ---
#include <Adafruit_Sensor.h>
#include <Adafruit_ADXL345_U.h>
#include <Adafruit_BME280.h>
#include <MAX30105.h>           // SparkFun MAX3010x library (works for MAX30102)
#include <Adafruit_SSD1306.h>
#include <Adafruit_GFX.h>

// =============================================================
//  PIN DEFINITIONS  (see WIRING.md for the full diagram)
// =============================================================

// --- I2C bus (shared: OLED + ADXL345 + MAX30102 + BME280) ---
#define I2C_SDA       8
#define I2C_SCL       9

// --- I2S microphone (INMP441) ---
#define I2S_WS        7   // Word-Select / LRCLK
#define I2S_SCK       5   // Bit-Clock   / BCLK
#define I2S_SD        6   // Serial-Data / DOUT

// --- Buzzer (passive, driven via LEDC PWM) ---
#define BUZZER_PIN    3

// --- Button (active LOW, internal pull-up) ---
#define BUTTON_PIN    2

// =============================================================
//  OLED
// =============================================================
#define SCREEN_W      128
#define SCREEN_H       64
#define OLED_RESET     -1        // share reset with ESP32
#define OLED_ADDR      0x3C

Adafruit_SSD1306 display(SCREEN_W, SCREEN_H, &Wire, OLED_RESET);

// =============================================================
//  ADXL345  (I2C address 0x53 default, 0x1D if SDO→VCC)
// =============================================================
Adafruit_ADXL345_Unified accel = Adafruit_ADXL345_Unified(12345);

// =============================================================
//  BME280  (I2C address 0x76 default, 0x77 if SDO→VCC)
// =============================================================
Adafruit_BME280 bme;

// =============================================================
//  MAX30102
// =============================================================
MAX30105 particleSensor;

// =============================================================
//  I2S — INMP441 microphone
// =============================================================
#define I2S_PORT      I2S_NUM_0
#define I2S_SAMPLE_RATE   16000
#define I2S_SAMPLE_BITS   32
#define I2S_BUF_LEN       256

// =============================================================
//  Globals
// =============================================================

// Accelerometer readings (m/s²)
float ax = 0, ay = 0, az = 0;

// BME280 readings
float bmeTemp     = 0;   // °C
float bmeHumidity = 0;   // %RH
float bmePressure = 0;   // hPa

// MAX30102 raw readings
uint32_t irValue  = 0;
uint32_t redValue = 0;

// Mic sound level (dB approximation)
float soundLevel_dB = 0;
float soundLevel_smooth = 0;       // displayed value

// Tuning constants for microphone
const double NOISE_GATE_RMS    = 500.0;   // RMS below this → silence (tune to your board)
const float  DB_FLOOR          = 30.0;    // minimum displayed dB (quiet room baseline)
const double DB_REF            = 100000.0; // reference RMS for 94 dB SPL (calibration)

// Button
bool buttonPressed = false;

// Display page (toggle with button)
uint8_t displayPage = 0;
#define NUM_PAGES 3

// Timing
unsigned long lastSensorRead = 0;
const unsigned long SENSOR_INTERVAL_MS = 100;   // 10 Hz sensor refresh

unsigned long lastDisplayUpdate = 0;
const unsigned long DISPLAY_INTERVAL_MS = 200;  // 5 Hz display refresh

// Debounce
unsigned long lastButtonTime = 0;
const unsigned long DEBOUNCE_MS = 250;

// =============================================================
//  Forward declarations
// =============================================================
void initI2S();
void readMicrophone();
void readADXL345();
void readBME280();
void readMAX30102();
void readButton();
void buzzFeedback();
void updateDisplay();
void drawPage0();
void drawPage1();
void drawPage2();

// =============================================================
//  SETUP
// =============================================================
void setup() {
    Serial.begin(115200);
    delay(500);
    Serial.println(F("\n[IDP-Proto] Booting..."));

    // --- Button ---
    pinMode(BUTTON_PIN, INPUT_PULLUP);

    // --- Buzzer ---
    pinMode(BUZZER_PIN, OUTPUT);
    digitalWrite(BUZZER_PIN, LOW);

    // --- I2C ---
    Wire.begin(I2C_SDA, I2C_SCL);
    Wire.setClock(400000);  // 400 kHz fast-mode

    // --- OLED ---
    if (!display.begin(SSD1306_SWITCHCAPVCC, OLED_ADDR)) {
        Serial.println(F("[OLED] FAILED — check wiring"));
    } else {
        Serial.println(F("[OLED] OK"));
    }
    display.clearDisplay();
    display.setTextSize(1);
    display.setTextColor(SSD1306_WHITE);
    display.setCursor(0, 0);
    display.println(F("IDP-Proto"));
    display.println(F("Initialising..."));
    display.display();

    // --- ADXL345 ---
    if (!accel.begin(0x53)) {
        Serial.println(F("[ADXL345] FAILED — check wiring"));
        display.println(F("ADXL345: FAIL"));
    } else {
        accel.setRange(ADXL345_RANGE_4_G);
        accel.setDataRate(ADXL345_DATARATE_100_HZ);
        Serial.println(F("[ADXL345] OK"));
        display.println(F("ADXL345: OK"));
    }
    display.display();

    // --- BME280 ---
    if (!bme.begin(0x76)) {
        Serial.println(F("[BME280] FAILED at 0x76, trying 0x77..."));
        if (!bme.begin(0x77)) {
            Serial.println(F("[BME280] FAILED — check wiring"));
            display.println(F("BME280: FAIL"));
        } else {
            Serial.println(F("[BME280] OK (0x77)"));
            display.println(F("BME280: OK"));
        }
    } else {
        Serial.println(F("[BME280] OK (0x76)"));
        display.println(F("BME280: OK"));
    }
    display.display();

    // --- MAX30102 ---
    if (!particleSensor.begin(Wire, I2C_SPEED_FAST)) {
        Serial.println(F("[MAX30102] FAILED — check wiring"));
        display.println(F("MAX30102: FAIL"));
    } else {
        // Default configuration for heart-rate / SpO2 sensing
        particleSensor.setup(
            60,     // LED brightness (0–255)
            4,      // sample average (1,2,4,8,16,32)
            2,      // LED mode: 2 = Red + IR
            100,    // sample rate (50,100,200,400,800,1000,1600,3200)
            411,    // pulse width (69,118,215,411)
            4096    // ADC range (2048,4096,8192,16384)
        );
        particleSensor.enableDIETEMPRDY(); // enable die temperature
        Serial.println(F("[MAX30102] OK"));
        display.println(F("MAX30102: OK"));
    }
    display.display();

    // --- I2S Microphone ---
    initI2S();
    Serial.println(F("[INMP441] I2S configured"));

    delay(1000);   // let the user see init status

    Serial.println(F("[IDP-Proto] Ready!\n"));
}

// =============================================================
//  LOOP
// =============================================================
void loop() {
    unsigned long now = millis();

    // --- Button (always polled) ---
    readButton();

    // --- Sensors at SENSOR_INTERVAL ---
    if (now - lastSensorRead >= SENSOR_INTERVAL_MS) {
        lastSensorRead = now;
        readADXL345();
        readBME280();
        readMAX30102();
        readMicrophone();
    }

    // --- Display at DISPLAY_INTERVAL ---
    if (now - lastDisplayUpdate >= DISPLAY_INTERVAL_MS) {
        lastDisplayUpdate = now;
        updateDisplay();
    }
}

// =============================================================
//  I2S INIT (INMP441)
// =============================================================
void initI2S() {
    i2s_config_t i2s_config = {
        .mode                 = (i2s_mode_t)(I2S_MODE_MASTER | I2S_MODE_RX),
        .sample_rate          = I2S_SAMPLE_RATE,
        .bits_per_sample      = I2S_BITS_PER_SAMPLE_32BIT,
        .channel_format       = I2S_CHANNEL_FMT_ONLY_LEFT,  // INMP441 L/R→GND = left channel
        .communication_format = I2S_COMM_FORMAT_STAND_I2S,
        .intr_alloc_flags     = ESP_INTR_FLAG_LEVEL1,
        .dma_buf_count        = 4,
        .dma_buf_len          = I2S_BUF_LEN,
        .use_apll             = false,
        .tx_desc_auto_clear   = false,
        .fixed_mclk           = 0
    };

    i2s_pin_config_t pin_config = {
        .bck_io_num   = I2S_SCK,
        .ws_io_num    = I2S_WS,
        .data_out_num = I2S_PIN_NO_CHANGE,
        .data_in_num  = I2S_SD
    };

    i2s_driver_install(I2S_PORT, &i2s_config, 0, NULL);
    i2s_set_pin(I2S_PORT, &pin_config);
    i2s_zero_dma_buffer(I2S_PORT);
}

// =============================================================
//  READ — INMP441 Microphone
//  Per-buffer DC removal + noise gate
// =============================================================
void readMicrophone() {
    int32_t samples[I2S_BUF_LEN];
    size_t bytesRead = 0;

    esp_err_t result = i2s_read(I2S_PORT, samples, sizeof(samples), &bytesRead, portMAX_DELAY);
    if (result != ESP_OK || bytesRead == 0) return;

    int sampleCount = bytesRead / sizeof(int32_t);

    // --- Step 1: Extract 24-bit values and compute buffer mean ---
    double sum = 0;
    for (int i = 0; i < sampleCount; i++) {
        samples[i] = samples[i] >> 8;  // INMP441 packs 24-bit into upper bits
        sum += samples[i];
    }
    double mean = sum / sampleCount;

    // --- Step 2: Subtract mean (DC removal) and compute RMS ---
    double sumSq = 0;
    for (int i = 0; i < sampleCount; i++) {
        double centered = (double)samples[i] - mean;
        sumSq += centered * centered;
    }
    double rms = sqrt(sumSq / sampleCount);

    // Debug: print RMS to serial so we can calibrate
    static unsigned long lastDbg = 0;
    if (millis() - lastDbg > 500) {
        lastDbg = millis();
        Serial.printf("[MIC] mean=%.0f  rms=%.1f\n", mean, rms);
    }

    // --- Step 3: Noise gate — if below threshold, treat as silence ---
    if (rms < NOISE_GATE_RMS) {
        soundLevel_dB = DB_FLOOR;
    } else {
        // Convert to dB SPL approximation (94 dB reference point)
        soundLevel_dB = 94.0 + 20.0 * log10(rms / DB_REF);
        if (soundLevel_dB < DB_FLOOR) soundLevel_dB = DB_FLOOR;
        if (soundLevel_dB > 120.0)    soundLevel_dB = 120.0;  // clamp max
    }

    soundLevel_smooth = soundLevel_dB;  // pass through unsmoothed
}

// =============================================================
//  READ — ADXL345  (acceleration in m/s²)
// =============================================================
void readADXL345() {
    sensors_event_t event;
    accel.getEvent(&event);
    ax = event.acceleration.x;
    ay = event.acceleration.y;
    az = event.acceleration.z;
}

// =============================================================
//  READ — BME280  (temperature, humidity, pressure)
// =============================================================
void readBME280() {
    bmeTemp     = bme.readTemperature();    // °C
    bmeHumidity = bme.readHumidity();       // %RH
    bmePressure = bme.readPressure() / 100.0F;  // Pa → hPa
}

// =============================================================
//  READ — MAX30102  (IR & Red raw values)
// =============================================================
void readMAX30102() {
    irValue  = particleSensor.getIR();
    redValue = particleSensor.getRed();
}

// =============================================================
//  READ — Button  (active LOW, debounced, cycles display page)
// =============================================================
void readButton() {
    if (digitalRead(BUTTON_PIN) == LOW) {
        unsigned long now = millis();
        if (now - lastButtonTime > DEBOUNCE_MS) {
            lastButtonTime = now;
            buttonPressed = true;
            displayPage = (displayPage + 1) % NUM_PAGES;
            buzzFeedback();
            Serial.printf("[BTN] Page → %d\n", displayPage);
        }
    } else {
        buttonPressed = false;
    }
}

// =============================================================
//  BUZZER — short beep for button feedback
// =============================================================
void buzzFeedback() {
    tone(BUZZER_PIN, 2000, 80);  // 2 kHz, 80 ms
}

// =============================================================
//  DISPLAY — route to the active page
// =============================================================
void updateDisplay() {
    display.clearDisplay();

    switch (displayPage) {
        case 0:  drawPage0(); break;
        case 1:  drawPage1(); break;
        case 2:  drawPage2(); break;
    }

    display.display();
}

// =============================================================
//  PAGE 0 — Accelerometer + Sound Level
// =============================================================
void drawPage0() {
    display.setTextSize(1);

    // --- Header ---
    display.setCursor(0, 0);
    display.print(F("== ACCEL + MIC  [1/3]"));

    // --- Accelerometer ---
    display.setCursor(0, 12);
    display.printf("Ax: %+7.2f m/s2", ax);
    display.setCursor(0, 22);
    display.printf("Ay: %+7.2f m/s2", ay);
    display.setCursor(0, 32);
    display.printf("Az: %+7.2f m/s2", az);

    // --- Sound level ---
    display.setCursor(0, 46);
    display.printf("Sound: %.1f dB", soundLevel_smooth);

    // --- Visual bar for sound (30–120 dB range) ---
    float barFrac = (soundLevel_smooth - DB_FLOOR) / (120.0 - DB_FLOOR);
    int barW = constrain((int)(barFrac * (SCREEN_W - 4)), 0, SCREEN_W - 4);
    display.drawRect(0, 56, SCREEN_W, 8, SSD1306_WHITE);
    display.fillRect(2, 58, barW, 4, SSD1306_WHITE);
}

// =============================================================
//  PAGE 1 — BME280 (Environment)
// =============================================================
void drawPage1() {
    display.setTextSize(1);

    // --- Header ---
    display.setCursor(0, 0);
    display.print(F("== ENVIRONMENT  [2/3]"));

    // --- Temperature ---
    display.setCursor(0, 14);
    display.printf("Temp: %.1f C", bmeTemp);

    // --- Humidity ---
    display.setCursor(0, 26);
    display.printf("Hum:  %.1f %%", bmeHumidity);

    // --- Pressure ---
    display.setCursor(0, 38);
    display.printf("Pres: %.1f hPa", bmePressure);

    // --- Altitude estimate (standard atmosphere) ---
    float altitude = bme.readAltitude(1013.25);
    display.setCursor(0, 52);
    display.printf("Alt:  %.1f m", altitude);
}

// =============================================================
//  PAGE 2 — MAX30102 (HR sensor)
// =============================================================
void drawPage2() {
    display.setTextSize(1);

    // --- Header ---
    display.setCursor(0, 0);
    display.print(F("== HR SENSOR    [3/3]"));

    // --- MAX30102 ---
    display.setCursor(0, 12);
    display.printf("IR:  %lu", (unsigned long)irValue);
    display.setCursor(0, 22);
    display.printf("Red: %lu", (unsigned long)redValue);

    // --- Finger detection ---
    display.setCursor(0, 34);
    if (irValue > 50000) {
        display.print(F("Finger: DETECTED"));
    } else {
        display.print(F("Finger: NONE"));
        display.setCursor(0, 44);
        display.print(F("Place finger on sensor"));
    }

    // --- Die temperature ---
    float tempC = particleSensor.readTemperature();
    display.setCursor(0, 54);
    display.printf("Die Temp: %.1f C", tempC);
}
