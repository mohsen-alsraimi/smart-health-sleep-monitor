#include <Arduino.h>
#include <Wire.h>
#include <Adafruit_Sensor.h>
#include <Adafruit_ADXL345_U.h>

// Define I2C pins for ESP32-C3 SuperMini
#define I2C_SDA 8
#define I2C_SCL 9

Adafruit_ADXL345_Unified accel = Adafruit_ADXL345_Unified(12345);
bool sensorReady = false;
unsigned long lastRetryTime = 0;

void scanI2C() {
  Serial.println("  Scanning I2C bus (GPIO 8 = SDA, GPIO 9 = SCL)...");
  byte count = 0;
  for (byte i = 8; i < 120; i++) {
    Wire.beginTransmission(i);
    if (Wire.endTransmission() == 0) {
      Serial.print("  -> Found I2C device at: 0x");
      if (i < 16) Serial.print("0");
      Serial.println(i, HEX);
      count++;
    }
  }
  if (count == 0) {
    Serial.println("  -> No I2C devices responded. Check 3.3V, GND, SDA, and SCL.");
  }
}

bool tryInitSensor() {
  if (accel.begin(0x53)) {
    Serial.println("[SUCCESS] ADXL345 detected at address 0x53!");
    return true;
  }
  if (accel.begin(0x1D)) {
    Serial.println("[SUCCESS] ADXL345 detected at alternate address 0x1D!");
    return true;
  }
  return false;
}

void setup() {
  // Start USB CDC Serial
  Serial.begin(115200);

  // Give USB CDC time to attach
  delay(1500);

  Serial.println("\n==========================================");
  Serial.println("     ESP32-C3 SuperMini - ADXL345 Test    ");
  Serial.println("==========================================");

  // Initialize I2C bus
  Wire.begin(I2C_SDA, I2C_SCL);
  Wire.setClock(100000); // 100kHz standard speed (more reliable for testing)
  Wire.setTimeOut(500);  // 500ms timeout to avoid freezing

  // Try initial detection
  sensorReady = tryInitSensor();
  if (sensorReady) {
    accel.setRange(ADXL345_RANGE_16_G);
    accel.setDataRate(ADXL345_DATARATE_100_HZ);
    Serial.println("Sensor configured (+/- 16G, 100Hz).\n");
  } else {
    Serial.println("[WARNING] ADXL345 not found yet. Will keep retrying in loop...");
    scanI2C();
  }
}

void loop() {
  // Always print a heartbeat message so monitor is never blank
  if (!sensorReady) {
    if (millis() - lastRetryTime >= 2000) {
      lastRetryTime = millis();
      Serial.println("\n[WAITING] Looking for ADXL345 sensor...");
      scanI2C();
      sensorReady = tryInitSensor();
      if (sensorReady) {
        accel.setRange(ADXL345_RANGE_16_G);
        accel.setDataRate(ADXL345_DATARATE_100_HZ);
        Serial.println("[READY] Sensor is now connected!\n");
      }
    }
    delay(50);
    return;
  }

  // Sensor is ready: read acceleration values
  sensors_event_t event;
  accel.getEvent(&event);

  float x = event.acceleration.x;
  float y = event.acceleration.y;
  float z = event.acceleration.z;

  float roll  = atan2(y, z) * 180.0 / PI;
  float pitch = atan2(-x, sqrt(y * y + z * z)) * 180.0 / PI;

  // Print data for Serial Monitor and Serial Plotter
  Serial.print("X:");
  Serial.print(x, 2);
  Serial.print("\tY:");
  Serial.print(y, 2);
  Serial.print("\tZ:");
  Serial.print(z, 2);
  Serial.print("\tPitch:");
  Serial.print(pitch, 1);
  Serial.print("\tRoll:");
  Serial.println(roll, 1);

  delay(100);
}
