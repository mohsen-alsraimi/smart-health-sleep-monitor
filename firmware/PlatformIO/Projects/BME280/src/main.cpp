#include <Arduino.h>
#include <Wire.h>
#include <Adafruit_Sensor.h>
#include <Adafruit_BME280.h>

// Define I2C pins for ESP32-C3 SuperMini
#define I2C_SDA 8
#define I2C_SCL 9

#define SEALEVELPRESSURE_HPA (1013.25)

Adafruit_BME280 bme; // I2C instance
bool sensorReady = false;
unsigned long lastRetryTime = 0;
unsigned long lastPrintTime = 0;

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
  // Try address 0x76 first (most common generic purple/blue breakout modules)
  if (bme.begin(0x76, &Wire)) {
    Serial.println("[SUCCESS] BME280 detected at address 0x76!");
    return true;
  }
  // Try address 0x77 (Adafruit breakouts / SDO pulled high)
  if (bme.begin(0x77, &Wire)) {
    Serial.println("[SUCCESS] BME280 detected at address 0x77!");
    return true;
  }
  return false;
}

void setup() {
  Serial.begin(115200);

  // Give USB CDC Serial time to attach
  delay(1500);

  Serial.println("\n==========================================");
  Serial.println("     ESP32-C3 SuperMini - BME280 Test     ");
  Serial.println("==========================================");

  // Initialize I2C bus on SuperMini pins
  Wire.begin(I2C_SDA, I2C_SCL);
  Wire.setClock(100000); // 100kHz standard speed
  Wire.setTimeOut(500);  // Avoid I2C hang

  sensorReady = tryInitSensor();
  if (sensorReady) {
    Serial.println("Sensor ready! Sampling weather data...\n");
  } else {
    Serial.println("[WARNING] BME280 not found yet. Retrying in loop...");
    scanI2C();
    Serial.println("\nWiring Checklist:");
    Serial.println("  VCC -> 3.3V");
    Serial.println("  GND -> GND");
    Serial.println("  SDA -> GPIO 8");
    Serial.println("  SCL -> GPIO 9");
    Serial.println("  Note: If I2C scan finds 0x76/0x77 but initialization fails,");
    Serial.println("  you might have a BMP280 (temperature + pressure only).");
  }
}

void loop() {
  // Retry loop if sensor was not found
  if (!sensorReady) {
    if (millis() - lastRetryTime >= 2000) {
      lastRetryTime = millis();
      Serial.println("\n[WAITING] Looking for BME280 sensor...");
      scanI2C();
      sensorReady = tryInitSensor();
      if (sensorReady) {
        Serial.println("[READY] Sensor is now connected!\n");
      }
    }
    delay(50);
    return;
  }

  // Read data every 1 second
  if (millis() - lastPrintTime >= 1000) {
    lastPrintTime = millis();

    float tempC = bme.readTemperature();
    float humidity = bme.readHumidity();
    float pressure = bme.readPressure() / 100.0F; // Convert Pa to hPa
    float altitude = bme.readAltitude(SEALEVELPRESSURE_HPA);

    // Formatted for Serial Monitor & Serial Plotter
    Serial.print("Temp(°C):");
    Serial.print(tempC, 2);
    Serial.print("\tHumidity(%):");
    Serial.print(humidity, 2);
    Serial.print("\tPressure(hPa):");
    Serial.print(pressure, 2);
    Serial.print("\tAltitude(m):");
    Serial.println(altitude, 1);
  }
}
