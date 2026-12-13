// =============================================================
// IDP Prototype — ESP32-C3 SuperMini + Pulse Atlas BLE v1
// =============================================================
// Integrates:
//   - ADXL345 (3-axis accelerometer, I2C 0x53)
//   - MAX30102 (PPG HR / HRV / SpO2 / die temp, I2C 0x57)
//   - BME280 / BMP280 (temp / humidity / pressure, I2C 0x76/0x77)
//   - INMP441 (I2S MEMS microphone, 16 kHz Left channel)
//   - SSD1306 0.96" OLED (4-page live UI + BLE pairing code, I2C 0x3C)
//   - Passive buzzer (GPIO 3) & tactile button (GPIO 2)
//   - Pulse Atlas BLE v1 GATT server (NimBLE, authenticated bonding,
//     UTC clock sync, 19-byte fragmented JSON notifications, 120-packet
//     immutable backlog queue, ACK & exponential retry backoff)
//
// Serial Monitor Commands (115200 baud):
//   p : Print device ID, 6-digit pairing passkey, mode, TX/ACK/queue stats
//   r : Ignore the next matching ACK once (for retry/duplicate testing)
//   s : Pause or resume new 5-second packet generation (retries continue)
//   d : Disconnect current BLE peer
//   m : Toggle between LIVE sensor telemetry and SYNTHETIC bench packets
// =============================================================

#include <Arduino.h>
#include <Wire.h>
#include <math.h>
#include <driver/i2s.h>
#include <Preferences.h>
#include <NimBLEDevice.h>

// --- Sensor / Display libraries ---
#include <Adafruit_Sensor.h>
#include <Adafruit_ADXL345_U.h>
#include <Adafruit_BME280.h>
#include <MAX30105.h>
#include <Adafruit_SSD1306.h>
#include <Adafruit_GFX.h>

// =============================================================
//  PIN DEFINITIONS  (see WIRING.md for full wiring)
// =============================================================
#define I2C_SDA         8
#define I2C_SCL         9

#define I2S_WS          7   // Word-Select / LRCLK
#define I2S_SCK         5   // Bit-Clock   / BCLK
#define I2S_SD          6   // Serial-Data / DOUT

#define BUZZER_PIN      3   // Passive piezo buzzer (PWM)
#define BUTTON_PIN      2   // Tactile button (active LOW, internal pull-up)

// =============================================================
//  OLED CONFIG
// =============================================================
#define SCREEN_W        128
#define SCREEN_H        64
#define OLED_RESET      -1
#define OLED_ADDR       0x3C
#define NUM_PAGES       4

Adafruit_SSD1306 display(SCREEN_W, SCREEN_H, &Wire, OLED_RESET);
Adafruit_ADXL345_Unified accel = Adafruit_ADXL345_Unified(12345);
Adafruit_BME280 bme;
MAX30105 particleSensor;

// =============================================================
//  I2S MICROPHONE CONFIG (INMP441)
// =============================================================
#define I2S_PORT        I2S_NUM_0
#define I2S_SAMPLE_RATE 16000
#define I2S_BUF_LEN     256

const double NOISE_GATE_RMS = 500.0;
const float  DB_FLOOR       = 30.0f;
const double DB_REF         = 100000.0;
const float  SNORE_DB_THRESH = 58.0f;

// =============================================================
//  PULSE ATLAS BLE v1 GATT CONSTANTS
// =============================================================
constexpr char BLE_SERVICE_UUID[] = "c0400000-bb53-41af-835a-50028bff4010";
constexpr char BLE_DATA_UUID[]    = "c0400001-bb53-41af-835a-50028bff4010";
constexpr char BLE_ACK_UUID[]     = "c0400002-bb53-41af-835a-50028bff4010";
constexpr char BLE_ID_UUID[]      = "c0400003-bb53-41af-835a-50028bff4010";

constexpr size_t   BACKLOG_CAP      = 120;    // ~10 min at 5 s cadence
constexpr uint32_t SAMPLE_PERIOD_MS = 5000;   // 5 s BLE JSON telemetry interval
constexpr uint32_t FRAG_SPACING_MS  = 35;     // 35 ms between 19-byte fragments
constexpr uint32_t UTC_MIN_EPOCH    = 1577836800UL;
constexpr uint32_t UTC_MAX_EPOCH    = 2147483647UL;

// =============================================================
//  SENSOR & UI STATE
// =============================================================
bool hasOled = false;
bool hasAdxl = false;
bool hasBme  = false;
bool hasMax  = false;

// Accelerometer
float ax = 0, ay = 0, az = 0;
float windowMaxDynAccel = 0.0f;   // Peak |mag - 9.81| in current 5 s window
const float MOVE_ACCEL_THRESH = 1.2f; // m/s^2 dynamic threshold for movement=1

// BME280 / BMP280
float bmeTemp     = NAN;
float bmeHumidity = NAN;
float bmePressure = NAN;

// MAX30102 raw & derived (25 Hz exact hardware FIFO: 100 Hz / 4x avg = 40 ms/sample)
uint32_t irValue   = 0;
uint32_t redValue  = 0;
float    maxDieTemp = NAN;
bool     fingerDetected = false;

static const byte BPM_RATE_SIZE = 4;
float    bpmRates[BPM_RATE_SIZE] = {0};
byte     bpmRateSpot = 0;
uint32_t ppgSampleIdx  = 0;
uint32_t lastBeatIdx   = 0;
float    currentBpm    = NAN;
float    currentHrv    = NAN;   // Smoothed |IBI_n - IBI_{n-1}| in ms
float    prevIbiMs     = 0.0f;
float    currentSpo2   = NAN;

// Running AC/DC trackers for adaptive beat detection & SpO2 ratio-of-ratios
double irDc = 0.0, redDc = 0.0;
double irAc2 = 0.0, redAc2 = 0.0;
float  acHist[3] = {0, 0, 0};
float  acEnv     = 0.0f;
float  prevAc    = 0.0f;
float  prevPrevAc = 0.0f;

// Microphone
float soundLevel_dB = DB_FLOOR;
bool  windowSnoreDetected = false;

// Button & OLED page
uint8_t  displayPage    = 0;
uint32_t lastButtonTime = 0;
const uint32_t DEBOUNCE_MS = 250;

// Loop timers
uint32_t lastPpgPoll       = 0;
uint32_t lastSensorRead    = 0;
uint32_t lastDisplayUpdate = 0;
const uint32_t PPG_POLL_MS         = 15;   // ~66 Hz for MAX30102 beat detection
const uint32_t SENSOR_INTERVAL_MS  = 100;  // 10 Hz for ADXL, BME, Mic
const uint32_t DISPLAY_INTERVAL_MS = 200;  // 5 Hz OLED refresh

// =============================================================
//  BLE STATE, IMMUTABLE PACKET QUEUE & NON-BLOCKING TX
// =============================================================
Preferences prefs;
NimBLECharacteristic *dataChar = nullptr;
char     serialId[21] = {0};
uint32_t passkey      = 0;

volatile bool bleConnected = false;
volatile bool secureLink   = false;
volatile bool subscribed   = false;

struct BleCommand {
    bool isClock;
    char text[17];
};
QueueHandle_t bleCommands = nullptr;

// Immutable snapshot stored at acquisition time so retries are byte-identical
struct Packet {
    uint64_t seq;
    uint32_t ts;
    float    quality;
    bool     hasHr;
    float    hr;
    bool     hasSpo2;
    float    spo2;
    bool     hasHrv;
    float    hrv;
    bool     hasSkin;
    float    skin;
    uint8_t  movement;
    bool     hasBreathing;
    float    breathing;
    uint8_t  snoring;
    bool     synthetic;
};

Packet   backlog[BACKLOG_CAP];
size_t   qHead = 0;
size_t   qCount = 0;
uint64_t nextId = 1;

uint32_t baseUtc    = 0;
uint32_t baseMillis = 0;
uint32_t sampleDue  = 0;
uint32_t retryDue   = 0;

unsigned attempts   = 0;
unsigned totalSent  = 0;
unsigned totalAcked = 0;

bool wasReady      = false;
bool skipNextAck   = false;
bool samplingPaused = false;
bool syntheticMode = false;   // false = LIVE sensors, true = synthetic bench mode

// Non-blocking 19-byte fragment transmitter state
struct TxState {
    bool     active;
    char     json[320];
    int      len;
    int      offset;
    uint32_t nextFragMs;
} txState = {false, {0}, 0, 0, 0};

// =============================================================
//  NIMBLE CALLBACKS
// =============================================================
class ServerEvents : public NimBLEServerCallbacks {
    void onConnect(NimBLEServer*) override {
        bleConnected = true;
        Serial.printf("[BLE] Connected. Pair using passkey: %06u\n", passkey);
    }

    void onDisconnect(NimBLEServer*) override {
        bleConnected = false;
        secureLink   = false;
        subscribed   = false;
        txState.active = false;
        Serial.println(F("[BLE] Disconnected — retaining pending packets"));
        NimBLEDevice::startAdvertising();
    }

    void onAuthenticationComplete(ble_gap_conn_desc* desc) override {
        secureLink = desc->sec_state.encrypted &&
                     desc->sec_state.authenticated &&
                     desc->sec_state.bonded;
        if (!secureLink) {
            Serial.println(F("[BLE] Auth failed — disconnecting"));
            NimBLEDevice::getServer()->disconnect(desc->conn_handle);
        } else {
            Serial.println(F("TEST authenticated bond"));
        }
    }
};

class CharEvents : public NimBLECharacteristicCallbacks {
    void onRead(NimBLECharacteristic *c) override {
        auto v = c->getValue();
        Serial.printf("[BLE] Read %s len=%u -> %s\n",
                      c->getUUID().toString().c_str(), (unsigned)v.size(), v.c_str());
    }

    void onSubscribe(NimBLECharacteristic*, ble_gap_conn_desc*, uint16_t value) override {
        subscribed = (value & 1) != 0;
        Serial.printf("[BLE] Notify subscribed=%d (val=%u)\n", subscribed ? 1 : 0, value);
    }

    void onWrite(NimBLECharacteristic *c) override {
        std::string v = c->getValue();
        Serial.printf("[BLE] Write %s len=%u val='%s'\n",
                      c->getUUID().toString().c_str(), (unsigned)v.size(), v.c_str());
        BleCommand cmd{};
        cmd.isClock = (c->getUUID() == NimBLEUUID(BLE_ID_UUID));
        // Always keep Identity characteristic returning immutable serialId on read (exact 20 bytes, no NUL)
        if (cmd.isClock) {
            c->setValue((const uint8_t*)serialId, strlen(serialId));
        }
        const size_t expectedLen = cmd.isClock ? 10 : 16;
        if (v.size() != expectedLen) return;
        for (char ch : v) {
            bool isDigit = (ch >= '0' && ch <= '9');
            bool isLowerHex = (ch >= 'a' && ch <= 'f');
            if (!isDigit && (cmd.isClock || !isLowerHex)) return;
        }
        memcpy(cmd.text, v.data(), v.size());
        cmd.text[v.size()] = '\0';
        xQueueSend(bleCommands, &cmd, 0);
    }
};

ServerEvents serverEvents;
CharEvents   charEvents;

// =============================================================
//  FORWARD DECLARATIONS
// =============================================================
void initBLE();
void initI2S();
void pollMAX30102();
void readADXL345();
void readBME280();
void readMicrophone();
void readButton();
void buzzFeedback();
void handleSerialCommands();
void processBleCommands(uint32_t now);
void enqueueSample(uint32_t now);
void startPacketTransmit(const Packet &pkt);
void servicePacketTransmit(uint32_t now);
int  formatPacketJson(const Packet &pkt, char *out, size_t outSize);
void updateDisplay();
void drawPage0();
void drawPage1();
void drawPage2();
void drawPage3();

// =============================================================
//  SETUP
// =============================================================
void setup() {
    Serial.begin(115200);
    delay(1000);
    Serial.println(F("\n[IDP-Proto] Booting Pulse Atlas BLE v1 Firmware..."));

    pinMode(BUTTON_PIN, INPUT_PULLUP);
    pinMode(BUZZER_PIN, OUTPUT);
    digitalWrite(BUZZER_PIN, LOW);

    Wire.begin(I2C_SDA, I2C_SCL);
    Wire.setClock(400000);

    // --- OLED ---
    hasOled = display.begin(SSD1306_SWITCHCAPVCC, OLED_ADDR);
    Serial.println(hasOled ? F("[OLED] OK") : F("[OLED] FAILED"));
    if (hasOled) {
        display.clearDisplay();
        display.setTextSize(1);
        display.setTextColor(SSD1306_WHITE);
        display.setCursor(0, 0);
        display.println(F("Pulse Atlas Watch"));
        display.println(F("Initialising..."));
        display.display();
    }

    // --- ADXL345 ---
    hasAdxl = accel.begin(0x53);
    if (hasAdxl) {
        accel.setRange(ADXL345_RANGE_4_G);
        accel.setDataRate(ADXL345_DATARATE_100_HZ);
        Serial.println(F("[ADXL345] OK"));
    } else {
        Serial.println(F("[ADXL345] FAILED"));
    }
    if (hasOled) {
        display.printf("ADXL345: %s\n", hasAdxl ? "OK" : "FAIL");
        display.display();
    }

    // --- BME280 / BMP280 ---
    hasBme = bme.begin(0x76);
    if (!hasBme) {
        hasBme = bme.begin(0x77);
    }
    Serial.println(hasBme ? F("[BME/BMP280] OK") : F("[BME/BMP280] FAILED"));
    if (hasOled) {
        display.printf("BMP/BME: %s\n", hasBme ? "OK" : "FAIL");
        display.display();
    }

    // --- MAX30102 ---
    hasMax = particleSensor.begin(Wire, I2C_SPEED_FAST);
    if (hasMax) {
        particleSensor.setup(
            60,    // LED brightness (0–255)
            4,     // sample average
            2,     // Red + IR
            100,   // sample rate (Hz)
            411,   // pulse width (us)
            4096   // ADC range
        );
        particleSensor.enableDIETEMPRDY();
        Serial.println(F("[MAX30102] OK"));
    } else {
        Serial.println(F("[MAX30102] FAILED"));
    }
    if (hasOled) {
        display.printf("MAX30102: %s\n", hasMax ? "OK" : "FAIL");
        display.display();
    }

    // --- I2S Microphone ---
    initI2S();
    Serial.println(F("[INMP441] I2S OK"));

    // --- BLE GATT Server (Pulse Atlas BLE v1) ---
    initBLE();
    if (hasOled) {
        display.printf("BLE PIN: %06u\n", passkey);
        display.display();
    }

    delay(1200);
    Serial.println(F("[IDP-Proto] Ready!"));
    Serial.println(F("Keys: p=info, r=drop next ACK, s=pause/resume, d=disconnect, m=toggle LIVE/SYNTH"));
}

// =============================================================
//  MAIN LOOP (NON-BLOCKING COOPERATIVE SCHEDULER)
// =============================================================
void loop() {
    uint32_t now = millis();

    // 1. Always service serial commands, button, BLE control queue & fragment TX
    handleSerialCommands();
    readButton();
    processBleCommands(now);
    servicePacketTransmit(now);

    // 2. Fast PPG polling (~66 Hz) for beat detection
    if (hasMax && (now - lastPpgPoll >= PPG_POLL_MS)) {
        lastPpgPoll = now;
        pollMAX30102();
    }

    // 3. Periodic sensor acquisition (10 Hz)
    if (now - lastSensorRead >= SENSOR_INTERVAL_MS) {
        lastSensorRead = now;
        if (hasAdxl) readADXL345();
        if (hasBme)  readBME280();
        readMicrophone();
        if (hasMax)  maxDieTemp = particleSensor.readTemperature();
    }

    // 4. Enqueue a new 5-second BLE packet once UTC clock is synced
    if (baseUtc && !samplingPaused && int32_t(now - sampleDue) >= 0) {
        sampleDue = now + SAMPLE_PERIOD_MS;
        enqueueSample(now);
    }

    // 5. Transmit head packet if secure link + subscribed and not currently sending fragments
    bool ready = secureLink && subscribed;
    if (ready && qCount > 0 && !txState.active &&
        (!wasReady || attempts == 0 || int32_t(now - retryDue) >= 0)) {
        startPacketTransmit(backlog[qHead]);
    }
    wasReady = ready;

    // 6. Refresh OLED display (5 Hz)
    if (hasOled && (now - lastDisplayUpdate >= DISPLAY_INTERVAL_MS)) {
        lastDisplayUpdate = now;
        updateDisplay();
    }

    // Yield to single-core ESP32-C3 FreeRTOS / NimBLE stack
    delay(5);
}

// =============================================================
//  BLE INITIALIZATION (Pulse Atlas BLE v1)
// =============================================================
void initBLE() {
    bleCommands = xQueueCreate(8, sizeof(BleCommand));

    if (!prefs.begin("atlas-test", false)) {
        Serial.println(F("[NVS] FAILED to open Preferences"));
        abort();
    }
    uint64_t identity = prefs.getULong64("identity", 0);
    if (!identity) {
        esp_fill_random(&identity, sizeof(identity));
        if (!prefs.putULong64("identity", identity)) abort();
    }
    snprintf(serialId, sizeof(serialId), "test_%015llx", identity & 0xfffffffffffffffULL);
    nextId = prefs.getULong64("next", 1);

    NimBLEDevice::init("Pulse Atlas TEST");
    passkey = 100000 + (esp_random() % 900000);
    NimBLEDevice::setSecurityAuth(true, true, true);
    NimBLEDevice::setSecurityIOCap(BLE_HS_IO_DISPLAY_ONLY);
    NimBLEDevice::setSecurityPasskey(passkey);

    NimBLEServer *server = NimBLEDevice::createServer();
    server->setCallbacks(&serverEvents, false);

    NimBLEService *svc = server->createService(BLE_SERVICE_UUID);
    dataChar = svc->createCharacteristic(
        BLE_DATA_UUID,
        NIMBLE_PROPERTY::NOTIFY | NIMBLE_PROPERTY::READ_AUTHEN | NIMBLE_PROPERTY::READ_ENC
    );
    NimBLECharacteristic *ackChar = svc->createCharacteristic(
        BLE_ACK_UUID,
        NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_AUTHEN | NIMBLE_PROPERTY::WRITE_ENC
    );
    NimBLECharacteristic *idChar = svc->createCharacteristic(
        BLE_ID_UUID,
        NIMBLE_PROPERTY::READ  | NIMBLE_PROPERTY::READ_AUTHEN  | NIMBLE_PROPERTY::READ_ENC |
        NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_AUTHEN | NIMBLE_PROPERTY::WRITE_ENC
    );
    idChar->setValue((const uint8_t*)serialId, strlen(serialId));

    for (NimBLECharacteristic *c : {dataChar, ackChar, idChar}) {
        c->setCallbacks(&charEvents);
    }
    svc->start();

    NimBLEAdvertising *adv = NimBLEDevice::getAdvertising();
    adv->addServiceUUID(BLE_SERVICE_UUID);
    adv->setScanResponse(true);
    adv->start();

    Serial.printf("Pulse Atlas TEST %s  pairing code %06u\n", serialId, passkey);
}

// =============================================================
//  BLE COMMAND PROCESSING (UTC CLOCK & ACK)
// =============================================================
void processBleCommands(uint32_t now) {
    BleCommand cmd;
    while (xQueueReceive(bleCommands, &cmd, 0) == pdTRUE) {
        if (cmd.isClock) {
            uint64_t utc = strtoull(cmd.text, nullptr, 10);
            if (utc >= UTC_MIN_EPOCH && utc <= UTC_MAX_EPOCH) {
                if (!baseUtc) {
                    sampleDue = now;
                }
                baseUtc    = static_cast<uint32_t>(utc);
                baseMillis = now;
                Serial.printf("TEST UTC set %lu\n", (unsigned long)baseUtc);
            }
        } else if (qCount > 0 && attempts > 0 &&
                   strtoull(cmd.text, nullptr, 16) == backlog[qHead].seq) {
            if (skipNextAck) {
                skipNextAck = false;
                Serial.println(F("TEST deliberately ignoring ACK"));
                continue;
            }
            Serial.printf("TEST ACK %s\n", cmd.text);
            qHead = (qHead + 1) % BACKLOG_CAP;
            --qCount;
            ++totalAcked;
            attempts = 0;
            txState.active = false;
        }
    }
}

// =============================================================
//  ENQUEUE IMMUTABLE MEASUREMENT SNAPSHOT (EVERY 5 s)
// =============================================================
void enqueueSample(uint32_t now) {
    if (qCount == BACKLOG_CAP) {
        Serial.println(F("TEST queue full, sample skipped"));
        return;
    }
    if (!prefs.putULong64("next", nextId + 1)) {
        Serial.println(F("[NVS] Failed to persist nextId"));
        return;
    }

    Packet pkt{};
    pkt.seq       = nextId++;
    pkt.ts        = baseUtc + (now - baseMillis) / 1000;
    pkt.synthetic = syntheticMode;

    if (syntheticMode) {
        // Exact deterministic synthetic bench payload (for R6 verification)
        uint64_t n    = pkt.seq;
        pkt.quality   = 0.95f;
        pkt.hasHr     = true;
        pkt.hr        = float(60 + (n % 20));
        pkt.hasSpo2   = (n % 7) != 0;
        pkt.spo2      = 98.0f;
        pkt.hasHrv    = true;
        pkt.hrv       = float(40 + (n % 15));
        pkt.hasSkin   = true;
        pkt.skin      = 34.2f;
        pkt.movement  = uint8_t(n % 2);
        pkt.hasBreathing = true;
        pkt.breathing = 14.0f;
        pkt.snoring   = 0;
    } else {
        // Live sensor-derived telemetry (suppressed to null if unavailable/out-of-bounds)
        bool hrValid   = fingerDetected && isfinite(currentBpm)  && currentBpm >= 35.0f && currentBpm <= 220.0f;
        bool spo2Valid = fingerDetected && isfinite(currentSpo2) && currentSpo2 >= 70.0f && currentSpo2 <= 100.0f;
        bool hrvValid  = fingerDetected && isfinite(currentHrv)  && currentHrv >= 1.0f && currentHrv <= 500.0f;

        // Prefer MAX30102 die temp when finger is on sensor; otherwise BMP280 if in valid skin range
        float tempCandidate = (fingerDetected && isfinite(maxDieTemp)) ? maxDieTemp : bmeTemp;
        bool skinValid = isfinite(tempCandidate) && tempCandidate >= -10.0f && tempCandidate <= 60.0f;

        pkt.hasHr        = hrValid;
        pkt.hr           = hrValid ? currentBpm : 0.0f;
        pkt.hasSpo2      = spo2Valid;
        pkt.spo2         = spo2Valid ? currentSpo2 : 0.0f;
        pkt.hasHrv       = hrvValid;
        pkt.hrv          = hrvValid ? currentHrv : 0.0f;
        pkt.hasSkin      = skinValid;
        pkt.skin         = skinValid ? tempCandidate : 0.0f;
        pkt.movement     = (hasAdxl && windowMaxDynAccel > MOVE_ACCEL_THRESH) ? 1 : 0;
        pkt.hasBreathing = false; // Left null until respiratory-rate algorithm is validated
        pkt.breathing    = 0.0f;
        pkt.snoring      = windowSnoreDetected ? 1 : 0;

        // Packet confidence quality (0.0–1.0; >= 0.7 display/score threshold)
        if (hrValid && spo2Valid)      pkt.quality = 0.95f;
        else if (hrValid)              pkt.quality = 0.85f;
        else if (hasAdxl || skinValid) pkt.quality = 0.75f;
        else                           pkt.quality = 0.30f;
    }

    // Reset 5-second window accumulators
    windowMaxDynAccel   = 0.0f;
    windowSnoreDetected = false;

    backlog[(qHead + qCount) % BACKLOG_CAP] = pkt;
    ++qCount;
}

// =============================================================
//  JSON SERIALIZATION (Strict Pulse Atlas BLE v1 Schema)
// =============================================================
int formatPacketJson(const Packet &pkt, char *out, size_t outSize) {
    char hrBuf[16], spo2Buf[16], hrvBuf[16], skinBuf[16], breathBuf[16];

    if (pkt.hasHr)        snprintf(hrBuf,     sizeof(hrBuf),     "%.1f", pkt.hr);
    else                  strcpy(hrBuf, "null");

    if (pkt.hasSpo2)      snprintf(spo2Buf,   sizeof(spo2Buf),   "%.1f", pkt.spo2);
    else                  strcpy(spo2Buf, "null");

    if (pkt.hasHrv)       snprintf(hrvBuf,    sizeof(hrvBuf),    "%.1f", pkt.hrv);
    else                  strcpy(hrvBuf, "null");

    if (pkt.hasSkin)      snprintf(skinBuf,   sizeof(skinBuf),   "%.1f", pkt.skin);
    else                  strcpy(skinBuf, "null");

    if (pkt.hasBreathing) snprintf(breathBuf, sizeof(breathBuf), "%.1f", pkt.breathing);
    else                  strcpy(breathBuf, "null");

    return snprintf(
        out, outSize,
        "{\"v\":1,\"source\":\"test\",\"id\":\"%016llx\",\"ts\":%lu,\"quality\":%.2f,"
        "\"hr\":%s,\"spo2\":%s,\"hrv\":%s,\"skin\":%s,\"movement\":%u,\"breathing\":%s,\"snoring\":%u}",
        (unsigned long long)pkt.seq,
        (unsigned long)pkt.ts,
        pkt.quality,
        hrBuf, spo2Buf, hrvBuf, skinBuf,
        (unsigned)pkt.movement,
        breathBuf,
        (unsigned)pkt.snoring
    );
}

// =============================================================
//  NON-BLOCKING 19-BYTE FRAGMENT TRANSMITTER (35 ms SPACING)
// =============================================================
void startPacketTransmit(const Packet &pkt) {
    int len = formatPacketJson(pkt, txState.json, sizeof(txState.json));
    if (len <= 0 || size_t(len) >= sizeof(txState.json)) {
        Serial.println(F("[BLE] JSON formatting overflow"));
        return;
    }
    if (attempts == 0) {
        ++totalSent;
    }
    Serial.printf("TEST %s id=%016llx sent=%u acked=%u backlog=%u mode=%s\n",
                  attempts ? "RETRY" : "TX",
                  (unsigned long long)pkt.seq,
                  totalSent, totalAcked, (unsigned)qCount,
                  pkt.synthetic ? "SYNTH" : "LIVE");

    txState.len        = len;
    txState.offset     = 0;
    txState.nextFragMs = millis();
    txState.active     = true;
}

void servicePacketTransmit(uint32_t now) {
    if (!txState.active) return;
    if (!secureLink || !subscribed) {
        txState.active = false;
        return;
    }
    if (int32_t(now - txState.nextFragMs) < 0) return;

    uint8_t frame[20];
    int bytes = min(19, txState.len - txState.offset);
    bool isFinal = (txState.offset + bytes == txState.len);
    frame[0] = uint8_t((txState.offset / 19) | (isFinal ? 0x80 : 0x00));
    memcpy(frame + 1, txState.json + txState.offset, bytes);

    dataChar->setValue(frame, bytes + 1);
    dataChar->notify();

    txState.offset += bytes;
    if (isFinal) {
        txState.active = false;
        // Exponential backoff: 5s, 10s, 20s, 30s (capped at 30s)
        uint32_t backoff = min(30000u, 5000u << min(attempts, 3u));
        retryDue = now + backoff;
        ++attempts;
    } else {
        txState.nextFragMs = now + FRAG_SPACING_MS;
    }
}

// =============================================================
//  SERIAL BENCH COMMANDS
// =============================================================
void handleSerialCommands() {
    while (Serial.available()) {
        char c = Serial.read();
        switch (c) {
            case 'p':
                Serial.printf("TEST %s code %06u sent=%u acked=%u backlog=%u mode=%s\n",
                              serialId, passkey, totalSent, totalAcked, (unsigned)qCount,
                              syntheticMode ? "SYNTH" : "LIVE");
                break;
            case 'r':
                skipNextAck = true;
                Serial.println(F("[CMD] Will ignore next matching ACK once"));
                break;
            case 's':
                samplingPaused = !samplingPaused;
                Serial.printf("Paused=%d\n", samplingPaused ? 1 : 0);
                break;
            case 'd':
                for (auto peer : NimBLEDevice::getServer()->getPeerDevices()) {
                    NimBLEDevice::getServer()->disconnect(peer);
                }
                break;
            case 'm':
                syntheticMode = !syntheticMode;
                Serial.printf("[CMD] Telemetry mode -> %s\n", syntheticMode ? "SYNTHETIC" : "LIVE SENSORS");
                break;
            default:
                break;
        }
    }
}

// =============================================================
//  I2S INIT & READ (INMP441)
// =============================================================
void initI2S() {
    i2s_config_t i2s_config = {
        .mode                 = (i2s_mode_t)(I2S_MODE_MASTER | I2S_MODE_RX),
        .sample_rate          = I2S_SAMPLE_RATE,
        .bits_per_sample      = I2S_BITS_PER_SAMPLE_32BIT,
        .channel_format       = I2S_CHANNEL_FMT_ONLY_LEFT,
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

void readMicrophone() {
    int32_t samples[I2S_BUF_LEN];
    size_t bytesRead = 0;

    // Short timeout (20 ticks) so I2S never stalls BLE or PPG loop
    esp_err_t result = i2s_read(I2S_PORT, samples, sizeof(samples), &bytesRead, 20);
    if (result != ESP_OK || bytesRead == 0) return;

    int sampleCount = bytesRead / sizeof(int32_t);
    double sum = 0;
    for (int i = 0; i < sampleCount; i++) {
        samples[i] >>= 8;
        sum += samples[i];
    }
    double mean = sum / sampleCount;

    double sumSq = 0;
    for (int i = 0; i < sampleCount; i++) {
        double centered = (double)samples[i] - mean;
        sumSq += centered * centered;
    }
    double rms = sqrt(sumSq / sampleCount);

    if (rms < NOISE_GATE_RMS) {
        soundLevel_dB = DB_FLOOR;
    } else {
        soundLevel_dB = 94.0f + 20.0f * log10f((float)(rms / DB_REF));
        if (soundLevel_dB < DB_FLOOR) soundLevel_dB = DB_FLOOR;
        if (soundLevel_dB > 120.0f)   soundLevel_dB = 120.0f;
    }

    if (soundLevel_dB >= SNORE_DB_THRESH) {
        windowSnoreDetected = true;
    }
}

// =============================================================
//  SENSOR READS — ADXL345, BME280, MAX30102
// =============================================================
void readADXL345() {
    sensors_event_t event;
    accel.getEvent(&event);
    ax = event.acceleration.x;
    ay = event.acceleration.y;
    az = event.acceleration.z;

    float mag = sqrtf(ax * ax + ay * ay + az * az);
    float dyn = fabsf(mag - 9.81f);
    if (dyn > windowMaxDynAccel) {
        windowMaxDynAccel = dyn;
    }
}

void readBME280() {
    bmeTemp     = bme.readTemperature();
    bmeHumidity = bme.readHumidity();
    bmePressure = bme.readPressure() / 100.0f;
}

void pollMAX30102() {
    particleSensor.check();  // Pull new samples from MAX30102 hardware FIFO

    while (particleSensor.available()) {
        irValue  = particleSensor.getFIFOIR();
        redValue = particleSensor.getFIFORed();
        particleSensor.nextSample();
        ++ppgSampleIdx;

        if (irValue < 50000) {
            fingerDetected = false;
            currentBpm  = NAN;
            currentHrv  = NAN;
            currentSpo2 = NAN;
            lastBeatIdx = 0;
            prevIbiMs   = 0.0f;
            irDc = redDc = irAc2 = redAc2 = 0.0;
            acEnv = prevAc = prevPrevAc = 0.0f;
            memset(acHist, 0, sizeof(acHist));
            memset(bpmRates, 0, sizeof(bpmRates));
            continue;
        }

        fingerDetected = true;

        // 1. DC baseline removal & AC RMS for SpO2 ratio-of-ratios
        if (irDc == 0.0) {
            irDc  = (double)irValue;
            redDc = (double)redValue;
            continue;
        }
        irDc  = 0.92 * irDc  + 0.08 * (double)irValue;
        redDc = 0.92 * redDc + 0.08 * (double)redValue;

        double irDiff  = (double)irValue  - irDc;
        double redDiff = (double)redValue - redDc;
        irAc2  = 0.95 * irAc2  + 0.05 * (irDiff * irDiff);
        redAc2 = 0.95 * redAc2 + 0.05 * (redDiff * redDiff);

        if (irDc > 1.0 && redDc > 1.0 && irAc2 > 1.0 && redAc2 > 1.0) {
            double R = (sqrt(redAc2) / redDc) / (sqrt(irAc2) / irDc);
            float estSpo2 = (float)(110.0 - 25.0 * R);
            if (estSpo2 >= 70.0f && estSpo2 <= 100.0f) {
                currentSpo2 = isfinite(currentSpo2) ? (0.85f * currentSpo2 + 0.15f * estSpo2) : estSpo2;
            }
        }

        // 2. 3-point smoothed AC signal + adaptive envelope peak detector (25 Hz = 40 ms/sample)
        acHist[0] = acHist[1];
        acHist[1] = acHist[2];
        acHist[2] = (float)irDiff;
        float acSmooth = (acHist[0] + acHist[1] + acHist[2]) / 3.0f;

        float absAc = fabsf(acSmooth);
        acEnv = (absAc > acEnv) ? (0.5f * acEnv + 0.5f * absAc) : (0.97f * acEnv);
        float thresh = fmaxf(15.0f, 0.35f * acEnv);

        // Local peak at prevAc (1 sample ago) with >= 320 ms refractory period (8 samples @ 25 Hz)
        bool isLocalPeak = (prevAc > prevPrevAc) && (prevAc >= acSmooth) && (prevAc > thresh);
        uint32_t samplesSinceBeat = (lastBeatIdx > 0) ? (ppgSampleIdx - lastBeatIdx) : 100;

        if (isLocalPeak && samplesSinceBeat >= 8) {
            if (lastBeatIdx > 0 && samplesSinceBeat <= 45) { // 40–187 BPM (320–1800 ms)
                float ibiMs = samplesSinceBeat * 40.0f;
                float bpm   = 60000.0f / ibiMs;
                if (bpm >= 40.0f && bpm <= 190.0f) {
                    bpmRates[bpmRateSpot++] = bpm;
                    bpmRateSpot %= BPM_RATE_SIZE;

                    float sum = 0.0f;
                    int validCnt = 0;
                    for (byte i = 0; i < BPM_RATE_SIZE; i++) {
                        if (bpmRates[i] > 0.0f) {
                            sum += bpmRates[i];
                            validCnt++;
                        }
                    }
                    if (validCnt > 0) {
                        currentBpm = sum / validCnt;
                    }

                    if (prevIbiMs > 0.0f) {
                        float diffMs = fabsf(ibiMs - prevIbiMs);
                        if (diffMs <= 300.0f) {
                            currentHrv = isfinite(currentHrv) ? (0.7f * currentHrv + 0.3f * diffMs) : diffMs;
                        }
                    }
                    prevIbiMs = ibiMs;
                }
            }
            lastBeatIdx = ppgSampleIdx;
        }

        prevPrevAc = prevAc;
        prevAc     = acSmooth;
    }
}

// =============================================================
//  BUTTON & BUZZER
// =============================================================
void readButton() {
    if (digitalRead(BUTTON_PIN) == LOW) {
        uint32_t now = millis();
        if (now - lastButtonTime > DEBOUNCE_MS) {
            lastButtonTime = now;
            displayPage = (displayPage + 1) % NUM_PAGES;
            buzzFeedback();
            Serial.printf("[BTN] Page -> %u\n", displayPage + 1);
        }
    }
}

void buzzFeedback() {
    tone(BUZZER_PIN, 2000, 80);
}

// =============================================================
//  OLED DISPLAY PAGES (1–4)
// =============================================================
void updateDisplay() {
    display.clearDisplay();
    display.setTextSize(1);
    display.setTextColor(SSD1306_WHITE);

    switch (displayPage) {
        case 0: drawPage0(); break;
        case 1: drawPage1(); break;
        case 2: drawPage2(); break;
        case 3: drawPage3(); break;
    }
    display.display();
}

void drawPage0() {
    display.setCursor(0, 0);
    display.print(F("== ACCEL + MIC  [1/4]"));
    display.setCursor(0, 12);
    display.printf("Ax:%+6.2f  Ay:%+6.2f", ax, ay);
    display.setCursor(0, 22);
    display.printf("Az:%+6.2f  %s", az, (windowMaxDynAccel > MOVE_ACCEL_THRESH) ? "MOVE" : "REST");
    display.setCursor(0, 36);
    display.printf("Sound: %.1f dB", soundLevel_dB);

    float barFrac = (soundLevel_dB - DB_FLOOR) / (120.0f - DB_FLOOR);
    int barW = constrain((int)(barFrac * (SCREEN_W - 4)), 0, SCREEN_W - 4);
    display.drawRect(0, 50, SCREEN_W, 10, SSD1306_WHITE);
    display.fillRect(2, 52, barW, 6, SSD1306_WHITE);
}

void drawPage1() {
    display.setCursor(0, 0);
    display.print(F("== ENVIRONMENT  [2/4]"));
    display.setCursor(0, 14);
    if (hasBme && isfinite(bmeTemp)) display.printf("Temp: %.1f C", bmeTemp);
    else                             display.print(F("Temp: --"));
    display.setCursor(0, 26);
    if (hasBme && isfinite(bmeHumidity)) display.printf("Hum:  %.1f %%", bmeHumidity);
    else                                 display.print(F("Hum:  --"));
    display.setCursor(0, 38);
    if (hasBme && isfinite(bmePressure)) display.printf("Pres: %.1f hPa", bmePressure);
    else                                 display.print(F("Pres: --"));
    display.setCursor(0, 52);
    if (hasBme && isfinite(bmePressure)) display.printf("Alt:  %.1f m", bme.readAltitude(1013.25));
    else                                 display.print(F("Alt:  --"));
}

void drawPage2() {
    display.setCursor(0, 0);
    display.print(F("== HR / SpO2    [3/4]"));
    display.setCursor(0, 14);
    if (fingerDetected && isfinite(currentBpm))  display.printf("HR:   %.0f BPM", currentBpm);
    else                                         display.print(F("HR:   --"));
    display.setCursor(0, 26);
    if (fingerDetected && isfinite(currentSpo2)) display.printf("SpO2: %.1f %%", currentSpo2);
    else                                         display.print(F("SpO2: --"));
    display.setCursor(0, 38);
    display.print(fingerDetected ? F("Finger: DETECTED") : F("Finger: NONE"));
    display.setCursor(0, 52);
    if (hasMax && isfinite(maxDieTemp)) display.printf("Die Temp: %.1f C", maxDieTemp);
    else                                display.print(F("Die Temp: --"));
}

void drawPage3() {
    display.setCursor(0, 0);
    display.print(F("== BLE STATUS   [4/4]"));
    display.setCursor(0, 12);
    const char *st = "ADV";
    if (secureLink && subscribed) st = baseUtc ? "STREAM" : "WAIT UTC";
    else if (secureLink)          st = "BONDED";
    else if (bleConnected)        st = "PAIRING";
    display.printf("Link: %s (%s)", st, syntheticMode ? "SYN" : "LIV");

    display.setCursor(0, 24);
    display.printf("PIN:  %06u", passkey);
    display.setCursor(0, 36);
    display.printf("TX:%u ACK:%u Q:%u", totalSent, totalAcked, (unsigned)qCount);
    display.setCursor(0, 50);
    display.printf("ID: ..%s", serialId + strlen(serialId) - 10);
}
