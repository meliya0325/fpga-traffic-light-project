# FPGA Traffic Light Controller — VHDL Source & Simulation Package

**Course:** EE2003 Digital Design Laboratory (Academic Year 2026–2027)  
**Target Board:** Digilent Basys 3 (Xilinx Artix-7 FPGA)  
**Project Team:** Muhammed Çelik (150724029), Zeynep İstif (150724022), Öykü Bildirici (150725062), Meliha Uçar (150724058)

## Directory Structure

### src/ — Synthesizable RTL Design
- switch_led.vhd — Top-level traffic light Moore FSM, Day/Night button edge detector & mode flip-flop, countdown timer, 7-segment display multiplexer, and 2 kHz buzzer driver.
- 	ick_generation.vhd — 100 MHz to 1 Hz clock divider (clk_1hz).
- ultrasonic_sensor.vhd — HC-SR04 ultrasonic sensor controller (hc_sr04_ctrl) with 10 us trigger pulse, echo width counter, 10 cm comparator, and confirmation debounce counter.
- lcd_controller.vhd — I2C (PCF8574) + HD44780 16x2 character LCD controller (STOP!, PREPARE!, GO!). *(Note: Set TEST_LAYOUTS := false for normal traffic light messages on hardware/full-system simulation.)*

### constraints/ — Pin Constraints
- 	est_fpga.xdc — Digilent Basys 3 pin assignments (SW2, BTNC, LD[15:0], seg[6:0], n[3:0], pinled[10:0], 	rig_pin, echo_pin, SDA, SCL, clk, 
eset).

### sim/ — Vivado Simulation Testbenches & Models (Do Not Synthesize)
- 	b_hc_sr04.vhd — Unit test for ultrasonic_sensor.vhd.
- 	b_fsm.vhd — Unit test for switch_led.vhd FSM (requires sim_tick_generation.vhd + sim_stubs.vhd).
- 	b_countdown_mux.vhd — Unit test for countdown timer & 7-segment mux (requires sim_tick_generation.vhd + sim_stubs.vhd).
- 	b_buzzer.vhd — Unit test for 2 kHz continuous & periodic buzzer outputs (requires sim_tick_generation.vhd + sim_stubs.vhd).
- 	b_i2c_lcd.vhd — Unit test for lcd_controller.vhd (requires sim_lcd_i2c_model.vhd).
- 	b_full_system.vhd — Integrated full-system testbench (requires switch_led.vhd, ultrasonic_sensor.vhd, lcd_controller.vhd, sim_tick_generation.vhd, sim_lcd_i2c_model.vhd).
- sim_tick_generation.vhd, sim_stubs.vhd, sim_lcd_i2c_model.vhd — Behavioral simulation helper models.
