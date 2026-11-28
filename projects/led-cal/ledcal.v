// Fixed LED patterns for calibrating a camera that reads the board LEDs (LEDs are active low: 1 = lit).
// Pattern bits are written LED5..LED0.  Names: on/off/a/b are the plain test patterns (a = LED0,2,4 lit,
// b = LED1,3,5 lit); pass and f0..f3 are the five states the fm1-fm-core self-test can show
// (LED0 lock, LED1 done, LED2 PASS, LED3 FAIL, LED4/LED5 = low two bits of the mismatch count).
module ledcal_on   (output wire [5:0] leds); assign leds = ~6'b111111; endmodule
module ledcal_off  (output wire [5:0] leds); assign leds = ~6'b000000; endmodule
module ledcal_a    (output wire [5:0] leds); assign leds = ~6'b010101; endmodule
module ledcal_b    (output wire [5:0] leds); assign leds = ~6'b101010; endmodule
module ledcal_pass (output wire [5:0] leds); assign leds = ~6'b000111; endmodule
module ledcal_f0   (output wire [5:0] leds); assign leds = ~6'b001011; endmodule
module ledcal_f1   (output wire [5:0] leds); assign leds = ~6'b011011; endmodule
module ledcal_f2   (output wire [5:0] leds); assign leds = ~6'b101011; endmodule
module ledcal_f3   (output wire [5:0] leds); assign leds = ~6'b111011; endmodule

// States of the CMTZ streaming BIST (projects/fm1-cmtz-experiment; LED0 power marker, LED1 busy, LED2 done, LED3 PASS,
// LED4 mismatch, LED5 deadline missed), written LED0 first as cpass = 101100, cdead = 101001, cboth = 101011,
// cbusy = 110000.  A mismatch with the deadline kept is 101010, the existing pattern a.
module ledcal_cpass (output wire [5:0] leds); assign leds = ~6'b001101; endmodule
module ledcal_cdead (output wire [5:0] leds); assign leds = ~6'b100101; endmodule
module ledcal_cboth (output wire [5:0] leds); assign leds = ~6'b110101; endmodule
module ledcal_cbusy (output wire [5:0] leds); assign leds = ~6'b000011; endmodule
