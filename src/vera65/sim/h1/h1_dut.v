// h1_dut.v -- H1 bench: the extension's CPU side as the board top will build it.
//   CPU request (cpuclock domain, driven by the bench)  ->  one pixelclock register stage (as the
//   board top does for slow_devices)  ->  vera65_bus  ->  vera_top (unchanged VERA RTL).
// REQ_SYNC = 0 (intrinsic mode): the bench drives the request directly in the clk25 domain, no
// pixelclock stage, so the adapter's GAP alone sets the spacing (minimum-spacing sweep).
// Monitor outputs read VERA's internal "act on the access" signals (hierarchical references,
// read-only); dbg_* read its memories for the end-state check.
module h1_dut #(parameter GAP = 4, parameter STROBE = 1, parameter REQ_SYNC = 1,
                parameter RECONFIG_RESET = 1) (
    input  wire        clk25,
    input  wire        px_clk,
    input  wire        req_toggle,
    input  wire        req_we,
    input  wire  [4:0] req_a,
    input  wire  [7:0] req_d,
    output wire        rdy_toggle,
    output wire  [7:0] rdata,
    // VERA's bus as driven by the adapter (to drive the reference model with the same strobes)
    output wire        bus_read, bus_write,
    output wire  [4:0] bus_a, bus_rdaddr, bus_wraddr,
    output wire  [7:0] bus_wrdata,
    output wire  [7:0] bus_rddata,
    output wire        busy25,
    // monitor
    output wire        mon_do_read, mon_do_write,
    output wire  [4:0] mon_access_addr,
    output wire  [7:0] mon_write_data,
    // pins
    output wire        extbus_irq_n,
    output wire  [3:0] vga_r, vga_g, vga_b,
    output wire        vga_hsync, vga_vsync,
    output wire        spi_sck, spi_mosi, spi_ssel_n_sd,
    input  wire        spi_miso,
    output wire        audio_lrck, audio_bck, audio_data,
    // end state
    input  wire [14:0] dbg_vaddr,
    output wire [31:0] dbg_vram,
    input  wire  [7:0] dbg_paddr,
    output wire [15:0] dbg_pal,
    output wire [31:0] dbg_spr);

    reg        t_px = 1'b0, we_px = 1'b0;
    reg  [4:0] a_px = 5'd0;
    reg  [7:0] d_px = 8'd0;
    always @(posedge px_clk) begin
        t_px <= req_toggle; we_px <= req_we; a_px <= req_a; d_px <= req_d;
    end

    vera65_bus #(.STROBE(STROBE), .GAP(GAP), .REQ_SYNC(REQ_SYNC)) bus(
        .clk_req(px_clk),
        .req_toggle(REQ_SYNC ? t_px : req_toggle), .req_we(REQ_SYNC ? we_px : req_we),
        .req_a(REQ_SYNC ? a_px : req_a), .req_d(REQ_SYNC ? d_px : req_d),
        .rdy_toggle(rdy_toggle), .rdata(rdata),
        .clk25(clk25), .bus_read(bus_read), .bus_write(bus_write), .bus_a(bus_a),
        .bus_rdaddr(bus_rdaddr), .bus_wraddr(bus_wraddr), .bus_wrdata(bus_wrdata),
        .bus_rddata(bus_rddata), .busy25(busy25));

    vera_top #(.RECONFIG_RESET(RECONFIG_RESET)) vt(
        .clk25(clk25), .ext_reset(1'b0),
        .bus_read(bus_read), .bus_write(bus_write), .bus_a(bus_a), .bus_rdaddr(bus_rdaddr),
        .bus_wraddr(bus_wraddr), .bus_wrdata(bus_wrdata), .bus_rddata(bus_rddata),
        .extbus_irq_n(extbus_irq_n),
        .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .vga_hsync(vga_hsync), .vga_vsync(vga_vsync),
        .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(spi_miso), .spi_ssel_n_sd(spi_ssel_n_sd),
        .audio_lrck(audio_lrck), .audio_bck(audio_bck), .audio_data(audio_data),
        .fpga_reconfigure(),
        .hdmi_r(), .hdmi_g(), .hdmi_b(), .hdmi_hsync(), .hdmi_vsync(), .hdmi_de(),
        .audio_sample_l(), .audio_sample_r(), .audio_sample_strobe());

    assign mon_do_read     = vt.do_read;
    assign mon_do_write    = vt.do_write;
    assign mon_access_addr = vt.access_addr;
    assign mon_write_data  = vt.write_data;

    assign dbg_vram = {vt.vram_if.main_ram.lane[7].mem[dbg_vaddr], vt.vram_if.main_ram.lane[6].mem[dbg_vaddr],
                       vt.vram_if.main_ram.lane[5].mem[dbg_vaddr], vt.vram_if.main_ram.lane[4].mem[dbg_vaddr],
                       vt.vram_if.main_ram.lane[3].mem[dbg_vaddr], vt.vram_if.main_ram.lane[2].mem[dbg_vaddr],
                       vt.vram_if.main_ram.lane[1].mem[dbg_vaddr], vt.vram_if.main_ram.lane[0].mem[dbg_vaddr]};
    assign dbg_pal  = vt.palette_ram.mem[dbg_paddr];
    assign dbg_spr  = vt.sprite_attr_ram.mem[dbg_paddr];
endmodule
