// vera65_bus.v - the CPU side of the VERA-compatible extension (MEGA65 core, QMTech K325T).
//
// Connects one request / ready toggle handshake (the MEGA65 slow-device protocol: the requester
// flips req_toggle and holds req_we / req_a / req_d until rdy_toggle equals req_toggle) to VERA's
// bus (vera_top: strobe levels + held address / data, VERA's own 3-flip-flop synchroniser acts on
// the falling strobe).  VERA itself is unchanged; everything that touches it is clocked by clk25.
//
// clk25 side, per access:
//   accept   (edge A): strobe on; write: wraddr / wrdata taken; read: rdaddr and the live read
//            address taken.  A write is acknowledged here (posted: its payload is already held).
//   edge A+STROBE   : strobe off; a read samples VERA's read mux now (before VERA acts on it,
//            as the X16's CPU latches the data bus at the end of PHI2) and is acknowledged.
//   VERA acts on the access 3 clk25 after the strobe falls (bus_*_r synchroniser in top.v), and
//   some accesses start multi-clock work (VRAM fetch, FX).  The next strobe of either kind is
//   started no earlier than GAP clk25 after the previous strobe fell, whatever the requester
//   does: this is the spacing that keeps a write from being misdirected (doc: vera_port.md,
//   "back-to-back writes") and a read from seeing a stale value.
//
// Clock crossings: req_toggle -> clk25 through 2 flip-flops (REQ_SYNC = 1), the payload is used
// only after the synchronised toggle changed (held by the requester); the acknowledge toggle ->
// clk_req through 2 flip-flops, rd data registered in clk25 before the toggle and taken in clk_req
// only after it.  REQ_SYNC = 0: req_toggle is already in the clk25 domain (test benches only).
`default_nettype none

module vera65_bus #(
    parameter integer STROBE   = 1,   // clk25 periods the strobe stays on (>= 1)
    parameter integer GAP      = 12,  // min clk25 periods from a strobe's fall to the next strobe (H1: 12)
    parameter integer REQ_SYNC = 1
) (
    // requester side (clk_req; the board top: pixelclock)
    input  wire       clk_req,
    input  wire       req_toggle,
    input  wire       req_we,
    input  wire [4:0] req_a,
    input  wire [7:0] req_d,
    output reg        rdy_toggle = 1'b0,
    output reg  [7:0] rdata      = 8'h00,

    // VERA side (clk25)
    input  wire       clk25,
    output reg        bus_read   = 1'b0,
    output reg        bus_write  = 1'b0,
    output reg  [4:0] bus_a      = 5'd0,
    output reg  [4:0] bus_rdaddr = 5'd0,
    output reg  [4:0] bus_wraddr = 5'd0,
    output reg  [7:0] bus_wrdata = 8'd0,
    input  wire [7:0] bus_rddata,
    output wire       busy25          // test: an access is on the bus or in its gap
);
    // ---------------------------------------------------------------- clk25 side
    (* ASYNC_REG = "TRUE" *) reg [1:0] req_s = 2'b00;
    wire req_now = REQ_SYNC ? req_s[1] : req_toggle;
    reg        req_done  = 1'b0;     // toggle value of the last accepted request
    reg        ack25     = 1'b0;     // acknowledge toggle (clk25)
    reg  [7:0] rdata25   = 8'h00;
    reg        on        = 1'b0;     // strobe on
    reg        is_read   = 1'b0;
    reg  [7:0] cnt       = 8'd0;     // strobe length, then the gap

    assign busy25 = on || cnt != 0;

    always @(posedge clk25) begin
        req_s <= {req_s[0], req_toggle};
        if (on) begin
            if (cnt <= 1) begin
                on        <= 1'b0;
                bus_read  <= 1'b0;
                bus_write <= 1'b0;
                cnt       <= GAP - 1;
                if (is_read) begin
                    rdata25 <= bus_rddata;
                    ack25   <= req_done;
                end
            end else
                cnt <= cnt - 1;
        end else if (cnt != 0) begin
            cnt <= cnt - 1;
        end else if (req_now != req_done) begin
            req_done <= req_now;
            on       <= 1'b1;
            cnt      <= STROBE;
            is_read  <= !req_we;
            if (req_we) begin
                bus_write  <= 1'b1;
                bus_wraddr <= req_a;
                bus_wrdata <= req_d;
                ack25      <= req_now;          // posted write
            end else begin
                bus_read   <= 1'b1;
                bus_rdaddr <= req_a;
                bus_a      <= req_a;
            end
        end
    end

    // ---------------------------------------------------------------- requester side
    (* ASYNC_REG = "TRUE" *) reg [1:0] ack_s = 2'b00;
    always @(posedge clk_req) begin
        ack_s <= {ack_s[0], ack25};
        if (ack_s[1] != rdy_toggle) begin
            rdy_toggle <= ack_s[1];
            rdata      <= rdata25;
        end
    end
endmodule

`default_nettype wire
