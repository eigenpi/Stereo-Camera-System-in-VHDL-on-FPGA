// cristinel.ababei; may.2026
// this Arduino sketch represents the Firmware to run on the Arduino Pro Mini (5V)
// used as the main MCU board on the PCB board designed to control the two linear actuators
// on which the two OV7670 cameras are mounted - in the stero camera system project.
// it uses two stepper motors with DRV8825 drivers;
// control their rotation at constant speed in one direction
// or the other using two push-buttons for each stepper;
// for simplicity, I use of the popular AccelStepper library:
// https://www.airspayce.com/mikem/arduino/AccelStepper/classAccelStepper.html

#include <AccelStepper.h>

// pins of Arduino Pro Mini to use for Left (or "A") stepper motor
#define PIN_STEP_A 2
#define PIN_DIR_A  3
// pins of Arduino Pro Mini to use for Right (or "B") stepper motor
#define PIN_STEP_B 4
#define PIN_DIR_B  5

// two buttons for controlling Left stepper
#define PIN_BUTTON_A_CLOCK 6
#define PIN_BUTTON_A_COUNTER_CLOCK 7
// two buttons for controlling Right stepper
#define PIN_BUTTON_B_CLOCK 8
#define PIN_BUTTON_B_COUNTER_CLOCK 9

// we will use a constant speed for both steppers;
// the steppers are configured to work in 1/4 microstepping mode;
// that is, a full 360 degree rotation takes 800 steps;
// speed is how many steps we want per second;
const int stepper_speed = 1600;

// creates 2 instances/objects of AccelStepper
// motor interface type: 1 = DRIVER, with Step and Direction pins
AccelStepper stepper_a(AccelStepper::DRIVER, PIN_STEP_A, PIN_DIR_A);
AccelStepper stepper_b(AccelStepper::DRIVER, PIN_STEP_B, PIN_DIR_B);

///////////////////////////////////////////////////////////////////////////////
//
// setup
//
///////////////////////////////////////////////////////////////////////////////

void setup() 
{
  // (1) set pins connected to push buttons as Input;
  pinMode(PIN_BUTTON_A_CLOCK, INPUT_PULLUP);
  pinMode(PIN_BUTTON_A_COUNTER_CLOCK, INPUT_PULLUP);
  pinMode(PIN_BUTTON_B_CLOCK, INPUT_PULLUP);
  pinMode(PIN_BUTTON_B_COUNTER_CLOCK, INPUT_PULLUP);
  
  // (2) configure AccelStepper instances;
  stepper_a.setMaxSpeed(2000); // Set maximum speed value for the stepper to 1000
  stepper_a.setAcceleration(500); // Set acceleration value for the stepper to 500
  stepper_a.setCurrentPosition(0); // Set the current position to 0 steps
  
  stepper_b.setMaxSpeed(2000);
  stepper_b.setAcceleration(500);
  stepper_b.setCurrentPosition(0);
}

///////////////////////////////////////////////////////////////////////////////
//
// loop main
//
///////////////////////////////////////////////////////////////////////////////

void loop() 
{
  // Check buttons of Left motor: Clockwise
  if (digitalRead(PIN_BUTTON_A_CLOCK) == LOW) { // Clockwise
    stepper_a.setSpeed( -stepper_speed);
    stepper_a.runSpeed(); // step motor at constant speed previously set by setSpeed();
  } 
  else if (digitalRead(PIN_BUTTON_A_COUNTER_CLOCK) == LOW) { // Counter-Clockwise
    stepper_a.setSpeed( +stepper_speed);
    stepper_a.runSpeed(); // step motor at constant speed previously set by setSpeed();
  }
  
  // Check buttons of Right motor: Clockwise
  if (digitalRead(PIN_BUTTON_B_CLOCK) == LOW) { // Clockwise
    stepper_b.setSpeed( stepper_speed);
    stepper_b.runSpeed(); // step motor at constant speed previously set by setSpeed();
  } 
  else if (digitalRead(PIN_BUTTON_B_COUNTER_CLOCK) == LOW) { // Counter-Clockwise
    stepper_b.setSpeed( -stepper_speed);
    stepper_b.runSpeed(); // step motor at constant speed previously set by setSpeed();
  }
}