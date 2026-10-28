#include <Arduino.h>
#include <driver/i2s.h>

// i2s pins
#define I2S_WS  // word select 
#define I2S_SCK // serial clock
#define I2S_SD  // serial data

// i2s 
#define I2S_SAMPLE_RATE 16000 // 16kHz
#define I2S_BUFFER_SIZE 1024

void setup() {
  Serial.begin(115200);
  Serial.println("I2S microphone - graph plot");
  i2s_config_t config{
    .mode = 
  }
}

void loop() {
  // put your main code here, to run repeatedly:
}

// put function definitions here:
int myFunction(int x, int y) {
  return x + y;
}