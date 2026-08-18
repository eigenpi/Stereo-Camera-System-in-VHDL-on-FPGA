# Stereo Camera System in VHDL on FPGA

## Description

This is a flexible stereo camera system intended to be used for 
investigating different plug-and-play disparity calculation algorithms. 
Implemented entirely in VHDL. Synthesized, placed and routed using 
Intel Altera Quartus II tool.

It offers two manual controls to the user: 

(1) baseline (distance between cameras) and 

(2) vertical offset (for image rectification). 

Implemented entirely in VHDL. Synthesized, placed and routed using Intel 
Altera Quartus II tool. Verified in hardware, on Terasic's DE1-SoC FPGA board. 
It uses two OV7670 cheap cameras.

In the current implementation, it uses a patch/window/kernel of 3x3 and explores 
a range of [1, 31] disparities. It offers two disparity calculation algorithms: 
SAD (sum of absolute difference) and Census.

![photo1 overall design](images/stereo_cam1.jpg)

## Video description

A video presentation is available on YouTube:
https://youtu.be/AvXN3mPzjkE
