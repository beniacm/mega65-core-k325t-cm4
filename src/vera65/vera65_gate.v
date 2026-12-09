// vera65_gate.v - VERA's clock: clk25 through a BUFGCE (Xilinx 7-series), stopped while ce = 0.
// ce comes from a register clocked by the same clk25 (rising edge), so it meets the primitive's setup
// to the input clock; the BUFGCE (a BUFGCTRL with one input) switches glitch-free: the output stays low
// while disabled and resumes with a whole high phase.  The gated clock has the same frequency and
// phase as the ungated BUFG copy of clk25, so paths between the two domains are timed as one clock.
// Simulation (VERILATOR / ICARUS): an equivalent latch model (ce taken at the falling edge).
`default_nettype none

module vera65_gate (
    input  wire clk_in,    // MMCM output (unbuffered)
    input  wire ce,
    output wire clk_out
);
`ifdef VERA65_SIM
    reg en = 1'b1;
    always @(negedge clk_in) en <= ce;
    assign clk_out = clk_in & en;
`else
    BUFGCE gate (.I(clk_in), .CE(ce), .O(clk_out));
`endif
endmodule

`default_nettype wire
