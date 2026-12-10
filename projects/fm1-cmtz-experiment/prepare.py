#!/usr/bin/env python3
"""Generate isolated Apio projects; no board access. Python stdlib + CMTZ."""
import argparse
import pathlib
import shutil
import sys
import subprocess

HERE = pathlib.Path(__file__).resolve().parent
MSFA = HERE.parent / "fm1-fm-core"
sys.path.insert(0, str(MSFA / "model"))
import msfa_model as m

def expected(v, frames):
    phases = [[0]*v for _ in range(6)]
    mask = (1<<24)-1
    for _ in range(frames):
        mod = [0]*v
        for op in range(6):
            for i in range(v):
                base = 120000 + (i<<10)
                step = base << (1 if op in (1,4) else 2 if op in (2,5) else 0)
                gain = 4194304 if op == 5 else 2097152+(i<<15)
                mod[i] = m.w32((m.sin_lookup((phases[op][i]+mod[i])&mask)*gain)>>24)
                phases[op][i] = (phases[op][i]+step)&mask
        yield from mod

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("--cmtz",type=pathlib.Path,required=True)
    ap.add_argument("--out",type=pathlib.Path,required=True)
    ap.add_argument("--voices",type=int,choices=(16,32,64),default=32)
    ap.add_argument("--frames",type=int,choices=(16,32,64,128),default=32)
    ap.add_argument("--native",action="store_true")
    ap.add_argument("--native5",action="store_true",help="handwritten control with the same 5-stage structure as the generated operator")
    ap.add_argument("--deadline",type=int,default=562,help="frame deadline in clocks incl. the restart cycle (562 = 27 MHz / 48 kHz); lower it to bracket the real frame time on the chip")
    ap.add_argument("--pll",help="IDIV:FBDIV:ODIV: clock the BIST from an rPLL (CLKOUT = 27*(FBDIV+1)/(IDIV+1) MHz, VCO = CLKOUT*ODIV in 500..1250) instead of the 27 MHz crystal; writes pll_top.v and makes it the apio top")
    ap.add_argument("--no-uart",action="store_true",help="with --pll: build the BIST without the UART report")
    args=ap.parse_args()
    sys.path.insert(0,str(args.cmtz.resolve()))
    from cmtz.compiler import compile_program
    source=(args.cmtz.resolve()/"examples"/"fm_operator.cmtz").read_text()
    packed=[((m.SINTAB[2*i]&0x3ffff)<<26)|(m.SINTAB[2*i+1]&0x3ffffff)
            for i in range(1024)]
    opts={"roms":{"sine_delta":packed}}
    result=compile_program(source,backend="verilog",
                           backend_options={**opts,"module_name":"cmtz_fm_operator"})
    assert result.ok,result.errors
    assert result.ir_program.latency==5,result.ir_program.latency
    # Compare the generated graph's Python semantics to actual MSFA, not a
    # second implementation of the compiler's fixed-point operations.
    import random
    rng=random.Random(123)
    vectors=[(0,0,0),(0xffffff,1,-(1<<27)),(0x3fff,0,(1<<27)-1)]
    vectors += [(rng.randrange(1<<24),rng.randrange(1<<24),
                 rng.randrange(-(1<<27),1<<27)) for _ in range(4096)]
    for phase,mod,gain in vectors:
        got=result.ir_program.evaluate(dict(phase=phase,modulation=mod,gain=gain))
        want=m.w32((m.sin_lookup((phase+mod)&0xffffff)*gain)>>24)
        assert got["sample_out"]==want,(phase,mod,gain,got,want)
    out=args.out.resolve()
    out.mkdir(parents=True,exist_ok=True)
    (out/"cmtz_fm_operator.v").write_text(result.backend_output["verilog_source"])
    (out/"fm_operator.cmtz").write_text(source)
    for name in ("msfa_sin.v","msfa_roms.v","bist_uart.v"):
        shutil.copyfile(MSFA/name,out/name)
    shutil.copyfile(HERE/"engine.v",out/"engine.v")
    v,f=args.voices,args.frames
    aw=(v*f-1).bit_length()
    lines=[f"module fm_expected_rom(input clk,input [{aw-1}:0] addr,output reg [31:0] data);",
           "always @(posedge clk) case(addr)"]
    lines += [f"{aw}'d{i}: data <= 32'h{x&0xffffffff:08x};" for i,x in enumerate(expected(v,f))]
    lines += ["default: data <= 0;","endcase","endmodule"]
    (out/"expected.v").write_text("\n".join(lines)+"\n")
    (out/"top.v").write_text(f"""module fm_stream_top(input clk, output [5:0] leds, output tx);
fm_stream_bist #(.V({v}),.FRAMES({f}),.USE_CMTZ({(2 if args.native5 else int(not args.native))}),.DEADLINE({args.deadline})) dut
(.clk(clk),.leds(leds),.tx(tx));
endmodule
""")
    (out/"top_tb.v").write_text(f"""`timescale 1ns/1ps
module fm_stream_top_tb;
reg clk=0;
always #5 clk=~clk;
wire [5:0] leds;
wire tx;
fm_stream_top top(.clk(clk),.leds(leds),.tx(tx));
initial begin
    wait(top.dut.done);
    @(negedge clk);
    if(top.dut.errors!==0 || top.dut.overrun!==0 || top.dut.checked!=={v*f})
        $fatal(1,"FAIL errors=%d checked=%d max_cycles=%d",top.dut.errors,top.dut.checked,top.dut.max_cycles);
    $display("PASS samples=%d max_cycles=%d",top.dut.checked,top.dut.max_cycles);
    $finish;
end
initial begin
    repeat({f*600+1000}) @(posedge clk);
    $fatal(1,"timeout");
end
endmodule
""")
    # Synthesis-only top: the engine alone (no expected ROM, no BIST counters, no UART), so its area can be reported
    # separately from the test-only resources.  The accumulator keeps every sample bit alive.
    vw=(v-1).bit_length()
    (out/"area_top.v").write_text(f"""module fm_area_top(input clk, output [5:0] leds);
reg [9:0] cnt=0;
always @(posedge clk) cnt <= (cnt==10'd599) ? 10'd0 : cnt+1'b1;
wire busy, frame_done, valid;
wire [15:0] frame_cycles;
wire [{vw-1}:0] tag;
wire signed [31:0] sample;
fm_stream_engine #(.V({v}),.USE_CMTZ({(2 if args.native5 else int(not args.native))})) engine
(.clk(clk),.start(cnt==10'd0),.busy(busy),.frame_done(frame_done),.frame_cycles(frame_cycles),
 .sample_valid(valid),.sample_tag(tag),.sample(sample));
reg [31:0] h=0;
always @(posedge clk) if(valid) h <= {{h[30:0],h[31]}} ^ sample ^ {{{32-vw}'b0,tag}};
assign leds = ~(h[5:0] ^ {{frame_done,busy,frame_cycles[3:0]}});
endmodule
""")
    apins=['IO_LOC "clk" 4;', 'IO_PORT "clk" IO_TYPE=LVCMOS33 PULL_MODE=NONE;']
    for i in range(6):
        apins += [f'IO_LOC "leds[{i}]" {15+i};',f'IO_PORT "leds[{i}]" IO_TYPE=LVCMOS33;']
    (out/"area_pins.cst").write_text("\n".join(apins)+"\n")
    topmod="fm_stream_top"
    if args.pll:
        idiv,fbdiv,odiv=[int(x) for x in args.pll.split(":")]
        topmod="fm_pll_top"
        (out/"pll_top.v").write_text(f"""`ifdef SYNTHESIZE
module fm_pll_top(input clk, output [5:0] leds, output tx);
// 27 MHz -> rPLL (CLKOUT = {27*(fbdiv+1)/(idiv+1)} MHz, VCO {27*(fbdiv+1)/(idiv+1)*odiv} MHz) -> fm_stream_bist
wire fclk, lock;
rPLL #(.FCLKIN("27"), .IDIV_SEL({idiv}), .FBDIV_SEL({fbdiv}), .ODIV_SEL({odiv}), .DEVICE("GW2A-18C")) pll (
  .CLKIN(clk), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0), .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0),
  .PSDA(4'b0), .DUTYDA(4'b0), .FDLY(4'b0), .CLKOUT(fclk), .LOCK(lock), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3());
wire [5:0] l;
fm_stream_bist #(.V({v}),.FRAMES({f}),.USE_CMTZ({(2 if args.native5 else int(not args.native))}),.DEADLINE({args.deadline}),.UART({0 if args.no_uart else 1})) dut (.clk(fclk),.leds(l),.tx(tx));
assign leds = {{l[5:1], ~lock}};   // LED0 (marker) lit only while the PLL is locked
endmodule
`endif
""")
    (out/"apio.ini").write_text(f"[env:default]\nboard = sipeed-tang-nano-20k\ntop-module = {topmod}\nconstraint-file = pins.cst\nyosys-extra-options = -noalu\n")
    pins=['IO_LOC "clk" 4;', 'IO_PORT "clk" IO_TYPE=LVCMOS33 PULL_MODE=NONE;', 'IO_LOC "tx" 69;', 'IO_PORT "tx" IO_TYPE=LVCMOS33 PULL_MODE=UP;']
    for i in range(6):
        pins += [f'IO_LOC "leds[{i}]" {15+i};',f'IO_PORT "leds[{i}]" IO_TYPE=LVCMOS33;']
    (out/"pins.cst").write_text("\n".join(pins)+"\n")
    revision=subprocess.check_output(["git","-C",str(args.cmtz),"rev-parse","HEAD"],text=True).strip()
    (out/"provenance.txt").write_text(f"cmtz={revision}\nvoices={v}\nframes={f}\nnative={args.native}\ndeadline={args.deadline}\n")
    print(out, "CMTZ revision",revision)
if __name__=="__main__":
    main()
