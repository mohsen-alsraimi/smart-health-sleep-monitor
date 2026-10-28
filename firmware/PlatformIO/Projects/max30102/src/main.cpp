#include <Arduino.h>
#include <Wire.h>
#include "MAX30105.h"

// Define I2C pins for ESP32-C3 SuperMini
#define I2C_SDA 8
#define I2C_SCL 9

MAX30105 particleSensor;
bool sensorReady = false;
unsigned long lastRetryTime = 0;
unsigned long lastNoFingerPrint = 0;
const uint32_t FINGER_THRESHOLD = 50000;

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
  if (particleSensor.begin(Wire, I2C_SPEED_STANDARD)) {
    Serial.println("[SUCCESS] MAX30102 sensor detected!");
    byte ledBrightness = 60;
    byte sampleAverage = 4;
    byte ledMode = 2; // Red + IR
    int sampleRate = 400;
    int pulseWidth = 411;
    int adcRange = 4096;
    particleSensor.setup(ledBrightness, sampleAverage, ledMode, sampleRate, pulseWidth, adcRange);
    return true;
  }
  return false;
}

void setup() {
  Serial.begin(115200);

  // Allow USB CDC time to attach
  delay(1500);

  Serial.println("\n==========================================");
  Serial.println("   ESP32-C3 SuperMini - MAX30102 Test    ");
  Serial.println("==========================================");

  Wire.begin(I2C_SDA, I2C_SCL);
  Wire.setClock(100000);
  Wire.setTimeOut(500);

  sensorReady = tryInitSensor();
  if (sensorReady) {
    Serial.println("Sensor ready! Place finger gently on sensor.\n");
  } else {
    Serial.println("[WARNING] MAX30102 not found yet. Retrying in loop...");
    scanI2C();
  }
}

void loop() {
  if (!sensorReady) {
    if (millis() - lastRetryTime >= 2000) {
      lastRetryTime = millis();
      Serial.println("\n[WAITING] Looking for MAX30102 sensor...");
      scanI2C();
      sensorReady = tryInitSensor();
      if (sensorReady) {
        Serial.println("[READY] Sensor is now connected!\n");
      }
    }
    delay(50);
    return;
  }

  uint32_t irValue = particleSensor.getIR();
  uint32_t redValue = particleSensor.getRed();

  if (irValue < FINGER_THRESHOLD) {
    if (millis() - lastNoFingerPrint > 500) {
      Serial.println("Status: [No finger detected] - Place finger gently on sensor");
      lastNoFingerPrint = millis();
    }
  } else {
    Serial.print("IR:");
    Serial.print(irValue);
    Serial.print("\tRed:");
    Serial.println(redValue);
  }

  delay(20);
}
