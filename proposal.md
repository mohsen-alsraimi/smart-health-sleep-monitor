# Multi-Sensor Health & Sleep Monitoring Smartwatch

**Project Type:** Interdisciplinary Design Project  
**Duration:** 10 Weeks  
**Team:** 4 Engineering Students  
**Disciplines:** Biomedical Engineering, Computer Engineering, Software Engineering

## 1. Problem Statement

Many health conditions and sleep disorders, such as sleep apnea, elevated resting heart rate, and poor recovery, develop gradually without obvious symptoms.

Traditional medical evaluations provide measurements during specific appointments rather than continuous long-term monitoring.

Although commercial smartwatches provide health measurements, interpreting multiple sensor readings and understanding their long-term relationships can be difficult.

**Our goal is to develop a wearable system that continuously monitors health and sleep indicators and transforms sensor measurements into understandable scores, trends, and reports.**

## 2. Proposed Solution

We propose developing a multi-sensor smartwatch that collects physiological and movement data, analyzes the measurements, and displays the results through a software dashboard.

### Hardware Sensors

| Component | Function |
|---|---|
| ESP32 | Main microcontroller |
| MAX30102 (PPG) | Heart rate, HRV, and experimental SpO₂ monitoring |
| 6-Axis IMU | Movement, activity, and sleep restlessness |
| I2S Microphone | Snoring and breathing sound monitoring |
| Temperature Sensor | Skin temperature monitoring |
| OLED Display | On-device measurements |
| LiPo Battery | Portable power supply |

### Software Features

- Real-time health monitoring.
- Daily Health Score (0–100).
- Sleep Quality Score (0–100).
- Snoring and possible breathing irregularity detection.
- Historical health and sleep graphs.
- Wireless data synchronization using Wi-Fi or Bluetooth.
- Automated daily, monthly, and yearly reports.
- Personalized wellness recommendations.

## 3. What Makes Our Smartwatch Special?

Our smartwatch integrates physiological, motion, and acoustic measurements into one customizable monitoring system.

Its main distinguishing features are:

- Unified health and sleep monitoring.
- Transparent Health and Sleep Quality Scores.
- Long-term analysis of multiple sensor measurements.
- Automated health reports.
- Customizable hardware and scoring algorithms.

## 4. Microphone Problem and Solution

**Problem:** A wrist-mounted microphone may struggle to capture breathing sounds because of wrist position, blankets, and background noise.

**Solution:** Apply audio noise filtering and combine microphone measurements with SpO₂, heart rate, and movement data to identify possible breathing irregularities.

If wrist audio quality is insufficient, a bedside microphone module may be used.

## 5. Health and Sleep Scoring Algorithms

The smartwatch will calculate two scores between 0 and 100.

Each sensor measurement will be processed and converted into a normalized component score before applying the assigned weight.

### 5.1 Daily Health Score

| Measurement | Weight |
|---|---|
| Resting Heart Rate | 30% |
| Heart Rate Variability | 25% |
| Blood Oxygen | 25% |
| Activity and Temperature | 20% |

**Formula:**

Health Score = (HR Score × 0.30) + (HRV Score × 0.25) + (SpO₂ Score × 0.25) + (Activity & Temperature Score × 0.20)

**Example:**

- HR Score = 90
- HRV Score = 80
- SpO₂ Score = 95
- Activity & Temperature Score = 75

Health Score = (90 × 0.30) + (80 × 0.25) + (95 × 0.25) + (75 × 0.20)

**Final Health Score = 85.75/100 ≈ 86/100**

### 5.2 Sleep Quality Score

| Measurement | Weight |
|---|---|
| Estimated Sleep Efficiency | 30% |
| Movement and Restlessness | 20% |
| Snoring and Breathing Indicators | 25% |
| Overnight Heart Rate and SpO₂ | 25% |

**Formula:**

Sleep Score = (Efficiency × 0.30) + (Movement × 0.20) + (Breathing × 0.25) + (Overnight Vitals × 0.25)

**Example:**

- Sleep Efficiency Score = 85
- Movement Score = 75
- Breathing Score = 65
- Overnight Vitals Score = 90

Sleep Score = (85 × 0.30) + (75 × 0.20) + (65 × 0.25) + (90 × 0.25)

**Final Sleep Score = 79.25/100 ≈ 79/100**

The Biomedical Engineer will help determine normalization rules, reference ranges, and suitable scoring weights. The scores are experimental wellness indicators, not medical diagnoses.

## 6. Target Users

The system is intended for individuals who want to monitor their general health indicators and sleep patterns over time.

It is especially relevant to users interested in tracking sleep quality, physical activity, resting heart rate, and possible sleep-related breathing disturbances.

## 7. System Architecture

The proposed system consists of five main layers:

1. **Sensing Layer:** PPG, IMU, microphone, and temperature sensors.
2. **Embedded Processing Layer:** ESP32 firmware, signal filtering, and data collection.
3. **Communication Layer:** Wi-Fi or Bluetooth data synchronization.
4. **Backend and Storage Layer:** Database, data processing, and report generation.
5. **Application Layer:** Dashboard, health scores, historical graphs, and reports.

**System Data Flow:**

Sensors → ESP32 → Wi-Fi/Bluetooth → Backend/Database → Dashboard → Reports

## 8. Team Roles and Responsibilities

### Biomedical Engineer
- Define physiological indicators and scoring algorithms.
- Research suitable reference ranges.
- Evaluate sensor placement and measurement quality.
- Assist with measurement validation and interpretation.

### Computer Engineer
- Design and assemble the electronic hardware.
- Connect sensors, ESP32, OLED display, and battery.
- Manage power consumption and charging circuitry.
- Design and 3D-print the smartwatch enclosure.

### Software Engineer 1 — Embedded Firmware
- Develop ESP32 firmware.
- Implement sensor data acquisition and filtering.
- Process movement, PPG signals, and audio.
- Implement on-device calculations and data buffering.

### Software Engineer 2 — Backend and Dashboard
- Implement wireless data synchronization.
- Develop the backend and database.
- Build the web/mobile dashboard.
- Implement visualizations, historical data, and automated reports.

All team members will collaborate on integration, testing, and documentation.

## 9. Testing and Evaluation

| Component | Evaluation |
|---|---|
| Heart Rate | Compare with a reference heart-rate monitor |
| SpO₂ | Compare with a fingertip pulse oximeter |
| HRV | Compare with reference interval measurements |
| IMU | Test known movement and resting conditions |
| Microphone | Evaluate snoring detection with labeled recordings |
| Temperature | Compare with a reference thermometer |
| Wireless Connection | Test data transmission reliability |
| Battery | Target at least 8 hours of overnight operation |
| Software | Verify calculations, data storage, and reports |
| Full System | Conduct end-to-end monitoring tests |

Measurement errors and technical limitations will be documented.

## 10. Privacy and User Safety

- Protect physiological data using encryption and access controls.
- Require user authentication and informed consent.
- Prefer local processing of audio recordings.
- Allow deletion of stored user data.
- Use skin-safe materials and protected battery circuitry.
- Identify unreliable or missing sensor measurements.
- Avoid presenting experimental scores as medical diagnoses.

**Disclaimer:** This smartwatch is an educational monitoring prototype and is not intended to replace professional medical diagnosis or treatment.

## 11. Project Timeline — 10 Weeks

| Week | Main Activities |
|---|---|
| 1 | Finalize proposal, architecture, and hardware selection |
| 2 | Purchase components and begin subsystem development |
| 3 | Connect sensors and develop initial firmware and dashboard |
| 4 | Implement sensor filtering and wireless data transmission |
| 5 | Develop health and sleep monitoring algorithms |
| 6 | Implement scoring algorithms and database integration |
| 7 | Integrate smartwatch firmware, backend, and dashboard |
| 8 | Complete enclosure design and automated reports |
| 9 | Test measurements, battery, and complete system |
| 10 | Resolve issues, prepare documentation, and present final prototype |

Tasks will be performed in parallel where possible.

## 12. Expected Final Product

At the end of the project, the team aims to deliver:

1. A functional wearable smartwatch prototype with integrated sensors, OLED display, and battery.
2. Embedded firmware that collects and processes physiological and motion measurements.
3. A wireless communication system connecting the smartwatch to a backend.
4. A dashboard showing current readings, health scores, and historical trends.
5. Automated daily, monthly, and yearly health reports.
6. Testing results documenting measurement reliability and system limitations.

**Final Objective:** Develop and demonstrate a complete interdisciplinary health and sleep monitoring prototype integrating wearable hardware, embedded systems, signal processing, and software development.