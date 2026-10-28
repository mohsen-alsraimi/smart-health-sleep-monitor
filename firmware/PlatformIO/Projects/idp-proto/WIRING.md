# IDP-Proto — Wiring Guide

## ESP32-C3 SuperMini Pinout

> **Board**: ESP32-C3 SuperMini (LOLIN C3 Mini compatible)
> **USB**: USB-C (native USB-CDC for serial monitor)

---

## Pin Assignment Summary

| GPIO | Function         | Connected To                    | Notes                         |
|------|------------------|---------------------------------|-------------------------------|
| 8    | I2C SDA          | OLED, ADXL345, MAX30102, BME280 | Shared I2C data line          |
| 9    | I2C SCL          | OLED, ADXL345, MAX30102, BME280 | Shared I2C clock line         |
| 7    | I2S WS (LRCLK)   | INMP441 WS                      | Word Select / Left-Right Clk  |
| 5    | I2S SCK (BCLK)   | INMP441 SCK                     | Bit Clock                     |
| 6    | I2S SD (DIN)     | INMP441 SD                      | Serial Data Out from mic      |
| 3    | Buzzer           | Passive Buzzer (+)              | PWM tone output               |
| 2    | Button           | Tactile Button                  | Active LOW, internal pull-up  |

---

## I2C Bus Addresses

| Device    | I2C Address | Notes                              |
|-----------|-------------|-------------------------------------|
| SSD1306   | 0x3C        | Most 0.96" OLEDs default to 0x3C   |
| ADXL345   | 0x53        | SDO pin → GND (default 0x53)       |
| MAX30102  | 0x57        | Fixed address (not configurable)    |
| BME280    | 0x76        | SDO pin → GND (default 0x76)       |

> All four I2C devices have unique addresses — no conflicts.

---

## Detailed Wiring

### 1. SSD1306 OLED (0.96", I2C)

```
OLED         ESP32-C3 SuperMini
────         ──────────────────
VCC    ───── 3.3V
GND    ───── GND
SDA    ───── GPIO 8
SCL    ───── GPIO 9
```

### 2. ADXL345 Accelerometer (I2C)

```
ADXL345      ESP32-C3 SuperMini
───────      ──────────────────
VCC    ───── 3.3V
GND    ───── GND
SDA    ───── GPIO 8
SCL    ───── GPIO 9
SDO    ───── GND              (sets I2C address to 0x53)
CS     ───── 3.3V             (enables I2C mode, disables SPI)
```

> **Important**: Pull CS HIGH (to 3.3V) to enable I2C mode.
> Pull SDO LOW (to GND) for address 0x53, or HIGH (to 3.3V) for 0x1D.

### 3. BME280 Temperature / Humidity / Pressure (I2C)

```
BME280       ESP32-C3 SuperMini
──────       ──────────────────
VIN    ───── 3.3V
GND    ───── GND
SDA    ───── GPIO 8
SCL    ───── GPIO 9
SDO    ───── GND              (sets I2C address to 0x76)
CSB    ───── 3.3V             (enables I2C mode, disables SPI)
```

> **Important**: Pull CSB HIGH (to 3.3V) to enable I2C mode.
> SDO LOW → address 0x76 (default). SDO HIGH → address 0x77.
> The firmware tries 0x76 first, then falls back to 0x77.

### 4. MAX30102 Pulse Oximeter / Heart Rate (I2C)

```
MAX30102     ESP32-C3 SuperMini
────────     ──────────────────
VIN    ───── 3.3V
GND    ───── GND
SDA    ───── GPIO 8
SCL    ───── GPIO 9
INT    ───── (not connected)  (optional: connect to a free GPIO for interrupt mode)
```

### 5. INMP441 I2S MEMS Microphone

```
INMP441      ESP32-C3 SuperMini
───────      ──────────────────
VDD    ───── 3.3V
GND    ───── GND
WS     ───── GPIO 7           (Word Select / LRCLK)
SCK    ───── GPIO 5           (Bit Clock / BCLK)
SD     ───── GPIO 6           (Serial Data Out)
L/R    ───── GND              (LOW = Left channel — matches I2S config)
```

> **Important**: Connect L/R to GND to output on the LEFT channel.
> The code is configured for `I2S_CHANNEL_FMT_ONLY_LEFT`.

### 6. Passive Buzzer

```
Buzzer       ESP32-C3 SuperMini
──────       ──────────────────
(+)    ───── GPIO 3
(-)    ───── GND
```

> If using a bare piezo buzzer, connect directly.
> If the buzzer draws more than 12 mA, use an NPN transistor (e.g. 2N2222):
> GPIO 3 → 1kΩ resistor → Base; Collector → Buzzer(−); Buzzer(+) → 3.3V; Emitter → GND.

### 7. Tactile Push Button

```
Button       ESP32-C3 SuperMini
──────       ──────────────────
Pin 1  ───── GPIO 2
Pin 2  ───── GND
```

> The firmware enables the internal pull-up on GPIO 2.
> No external resistor needed. Press = LOW, Release = HIGH.

---

## Wiring Diagram (ASCII)

```
                         ESP32-C3 SuperMini
                        ┌─────────────────────┐
                        │      USB-C           │
                        │                      │
           Button ──────┤ GPIO2          GPIO8 ├──────┬──── SDA (OLED, ADXL, MAX, BME)
                        │                      │      │
           Buzzer+ ─────┤ GPIO3          GPIO9 ├──────┼──── SCL (OLED, ADXL, MAX, BME)
                        │                      │      │
       INMP441 WS ──────┤ GPIO7           3.3V ├──┬───┼──── VCC (all sensors)
                        │                      │  │   │
      INMP441 SCK ──────┤ GPIO5            GND ├──┼───┼──── GND (all sensors)
                        │                      │  │   │
       INMP441 SD ──────┤ GPIO6                │  │   │
                        │                      │  │   │
                        └──────────────────────┘  │   │
                                                  │   │
                    ┌─────────────────────────────┘   │
                    │  I2C Pull-ups (optional):       │
                    │  If signals are noisy, add       │
                    │  4.7kΩ from SDA to 3.3V          │
                    │  4.7kΩ from SCL to 3.3V          │
                    └─────────────────────────────────┘
```

---

## Power Notes

- **Total current**: All sensors + OLED draw roughly 60–100 mA at 3.3V.
- **USB power**: The ESP32-C3 SuperMini regulates 5V USB to 3.3V onboard. Safe to power via USB.
- **I2C pull-ups**: Most breakout boards include 10kΩ pull-ups. With 4 I2C devices on the bus,
  the combined parallel resistance is ~2.5kΩ which should be fine. If you get I2C errors,
  try removing pull-up resistors from some breakout boards or add a single pair of 4.7kΩ
  external pull-ups from SDA and SCL to 3.3V.

---

## Quick Start

1. Wire everything per the diagrams above.
2. Connect the ESP32-C3 SuperMini via USB-C.
3. In PlatformIO:
   ```bash
   cd idp-proto
   pio run -t upload
   pio device monitor
   ```
4. The OLED shows sensor initialization status, then live data.
5. **Press the button** to cycle between display pages:
   - **Page 1**: Accelerometer (X/Y/Z) + Microphone sound level (dB bar)
   - **Page 2**: BME280 — Temperature, Humidity, Pressure, Altitude
   - **Page 3**: MAX30102 IR/Red values, finger detection, die temperature
