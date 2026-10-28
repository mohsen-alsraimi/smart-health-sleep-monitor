#include <Arduino.h>

#define RGB_PIN 48

// Helper function to calculate RGB values from a single color-wheel position (0-255)
void setWheelColor(byte wheelPos)
{
  wheelPos = 255 - wheelPos;
  if (wheelPos < 85)
  {
    neopixelWrite(RGB_PIN, 255 - wheelPos * 3, 0, wheelPos * 3);
  }
  else if (wheelPos < 170)
  {
    wheelPos -= 85;
    neopixelWrite(RGB_PIN, 0, wheelPos * 3, 255 - wheelPos * 3);
  }
  else
  {
    wheelPos -= 170;
    neopixelWrite(RGB_PIN, wheelPos * 3, 255 - wheelPos * 3, 0);
  }
}

void setup()
{
  Serial.begin(115200);
}

void loop()
{
  // Cycle smoothly through all 256 colors on the color wheel
  for (int i = 0; i < 256; i++)
  {
    setWheelColor(i);
    delay(20); // Speed of the rainbow cycle
  }
}