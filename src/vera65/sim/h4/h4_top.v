// h4_top.v -- H4 bench wrapper (turbo access mode): vera65_ext as the board top instantiates it, with
// read-only probes (hierarchical references) for h4.cpp: VERA's act signals (monitor), the gate, the
// turbo queue, VERA's picture, end state (video RAM, palette, sprite attributes, registers).
module h4_top #(parameter integer T_N_W = 2, T_N_R = 4, T_N_FX = 9, T_N_CTRL = 2, T_N_SPI = 2) (
    input  wire        clk_px, clk25, clk27, clk_cpu,
    input  wire        enable_cpu, reset_n_cpu,
    input  wire        cpu_req_toggle,
    input  wire [27:0] cpu_req_addr,
    input  wire        px_req_toggle, px_req_write,
    input  wire [27:0] px_req_addr,
    input  wire  [7:0] px_req_wdata,
    output wire        sd_req_toggle,
    input  wire        sd_rdy_toggle,
    input  wire  [7:0] sd_rdata,
    output wire        cpu_rdy_toggle,
    output wire  [7:0] cpu_rdata,
    input  wire        vin_de, vin_hs, vin_vs,
    input  wire  [7:0] vin_r, vin_g, vin_b,
    output wire        vout_de, vout_hs, vout_vs,
    output wire  [7:0] vout_r, vout_g, vout_b,
    input  wire        sample_toggle,
    output wire signed [19:0] aud_l, aud_r,
    output wire        irq_n,
    // probes
    output wire        p_gen,                 // VERA's clock passes the next rising clk25 edge
    output wire [23:0] p_gcnt,
    output wire        p_do_read, p_do_write,
    output wire  [4:0] p_access_addr,
    output wire  [7:0] p_write_data,
    output wire        p_vreset,              // VERA's internal reset
    output wire        p_tact, p_tsel, p_turbo, p_idle, p_full, p_busy,
    output wire  [2:0] p_wait_for,
    output wire        p_spi_txstart, p_spi_busy,
    output wire  [3:0] p_vr, p_vg, p_vb,
    output wire        p_vde, p_vvs,
    output wire        p_rnd_req,             // a renderer requests a VRAM slot
    input  wire [14:0] dbg_vaddr,
    output wire [31:0] dbg_vram,
    input  wire  [7:0] dbg_paddr,
    output wire [15:0] dbg_pal,
    output wire [31:0] dbg_spr,
    output wire [511:0] dbg_regs
);
    vera65_ext #(.T_N_W(T_N_W), .T_N_R(T_N_R), .T_N_FX(T_N_FX), .T_N_CTRL(T_N_CTRL), .T_N_SPI(T_N_SPI)) ext(
        .clk_px(clk_px), .clk25_mmcm(clk25), .clk25(clk25), .clk27(clk27), .clk_cpu(clk_cpu),
        .enable_cpu(enable_cpu), .reset_n_cpu(reset_n_cpu),
        .cpu_req_toggle(cpu_req_toggle), .cpu_req_addr(cpu_req_addr),
        .px_req_toggle(px_req_toggle), .px_req_write(px_req_write), .px_req_addr(px_req_addr),
        .px_req_wdata(px_req_wdata), .sd_req_toggle(sd_req_toggle), .sd_rdy_toggle(sd_rdy_toggle),
        .sd_rdata(sd_rdata), .cpu_rdy_toggle(cpu_rdy_toggle), .cpu_rdata(cpu_rdata),
        .vin_de(vin_de), .vin_hs(vin_hs), .vin_vs(vin_vs), .vin_r(vin_r), .vin_g(vin_g), .vin_b(vin_b),
        .vout_de(vout_de), .vout_hs(vout_hs), .vout_vs(vout_vs), .vout_r(vout_r), .vout_g(vout_g), .vout_b(vout_b),
        .sample_toggle(sample_toggle), .aud_l(aud_l), .aud_r(aud_r), .irq_n(irq_n));

    assign p_gen = ext.gate.en;
    assign p_gcnt = ext.gcnt_r;
    assign p_do_read = ext.vera.do_read;
    assign p_do_write = ext.vera.do_write;
    assign p_access_addr = ext.vera.access_addr;
    assign p_write_data = ext.vera.write_data;
    assign p_vreset = ext.vera.reset;
    assign p_tact = ext.vt_read | ext.vt_write;
    assign p_tsel = ext.vturbo.tsel;
    assign p_turbo = ext.turbo;
    assign p_idle = ext.tq_idle;
    assign p_full = ext.tq_full_q;
    assign p_busy = ext.busy;
    assign p_wait_for = ext.wait_for;
    assign p_spi_txstart = ext.vera.spi_txstart;
    assign p_spi_busy = ext.vera.spi_busy;
    assign p_vr = ext.vr; assign p_vg = ext.vg; assign p_vb = ext.vb;
    assign p_vde = ext.vde; assign p_vvs = ext.vvs;
    assign p_rnd_req = (ext.vera.l0_strobe & ext.vera.l0_enabled_r) | (ext.vera.l1_strobe & ext.vera.l1_enabled_r) | ext.vera.spr_strobe;

    assign dbg_vram = {ext.vera.vram_if.main_ram.lane[7].mem[dbg_vaddr], ext.vera.vram_if.main_ram.lane[6].mem[dbg_vaddr],
                       ext.vera.vram_if.main_ram.lane[5].mem[dbg_vaddr], ext.vera.vram_if.main_ram.lane[4].mem[dbg_vaddr],
                       ext.vera.vram_if.main_ram.lane[3].mem[dbg_vaddr], ext.vera.vram_if.main_ram.lane[2].mem[dbg_vaddr],
                       ext.vera.vram_if.main_ram.lane[1].mem[dbg_vaddr], ext.vera.vram_if.main_ram.lane[0].mem[dbg_vaddr]};
    assign dbg_pal  = ext.vera.palette_ram.mem[dbg_paddr];
    assign dbg_spr  = ext.vera.sprite_attr_ram.mem[dbg_paddr];

    // VERA's register state that a script determines (as the turbo study's t_dut.v)
    wire [511:0] r = {
        ext.vera.addr_data.vram_addr_0_r, ext.vera.addr_data.vram_addr_1_r, ext.vera.addr_data.vram_addr_nib_0_r,
        ext.vera.addr_data.vram_addr_nib_1_r, ext.vera.addr_data.vram_addr_incr_0_r, ext.vera.addr_data.vram_addr_incr_1_r,
        ext.vera.addr_data.vram_addr_nib_incr_0_r, ext.vera.addr_data.vram_addr_nib_incr_1_r,
        ext.vera.addr_data.vram_addr_decr_0_r, ext.vera.addr_data.vram_addr_decr_1_r,
        ext.vera.addr_data.vram_data0_r, ext.vera.addr_data.vram_data1_r,                                   // 74
        ext.vera.addr_data.fx_addr1_mode_r, ext.vera.addr_data.fx_4bit_mode_r, ext.vera.addr_data.fx_16bit_hop_r,
        ext.vera.addr_data.fx_mult_enabled_r, ext.vera.addr_data.fx_add_or_sub_r, ext.vera.addr_data.fx_tiledata_base_address_r,
        ext.vera.addr_data.fx_2bit_polygon_pixels_r, ext.vera.addr_data.fx_map_base_address_r, ext.vera.addr_data.fx_apply_clip_r,
        ext.vera.addr_data.fx_map_size_r, ext.vera.addr_data.fx_cache_byte_index_r, ext.vera.addr_data.fx_cache_nibble_index_r,
        ext.vera.addr_data.fx_cache_increment_mode_r, ext.vera.addr_data.fx_cache_fill_enabled_r,          // 32
        ext.vera.addr_data.fx_pixel_pos_x_r, ext.vera.addr_data.fx_pixel_pos_y_r,
        ext.vera.addr_data.fx_pixel_incr_x_times_32_r, ext.vera.addr_data.fx_pixel_incr_y_times_32_r,
        ext.vera.addr_data.fx_pixel_incr_x_r, ext.vera.addr_data.fx_pixel_incr_y_r,                        // 72
        ext.vera.addr_data.fx_cache_write_enabled_r, ext.vera.addr_data.fx_transparency_enabled_r,
        ext.vera.addr_data.fx_one_byte_cache_cycling_r, ext.vera.addr_data.fx_2bit_poke_mode_r,
        ext.vera.addr_data.fx_16bit_hop_start_index_r, ext.vera.addr_data.ib_cache32_r,                     // 38
        ext.vera.addr_data.mult_accum.accum_r,                                                        // 32
        ext.vera.addr_data.fetch_ahead_r, ext.vera.addr_data.fx_use_result_as_tileindex_r,
        ext.vera.addr_data.fx_calculate_addr1_based_on_position_r, ext.vera.addr_data.fx_increment_on_overflow_r,
        ext.vera.addr_data.fx_calculate_addr1_based_on_tileindex_r,                                   // 5
        ext.vera.vram_addr_select_r, ext.vera.dc_select_r, ext.vera.irq_enable_vsync_r, ext.vera.irq_enable_line_r,
        ext.vera.irq_enable_sprite_collision_r, ext.vera.irq_enable_audio_fifo_low_r, ext.vera.irq_line_r,
        ext.vera.sprites_enabled_r, ext.vera.l0_enabled_r, ext.vera.l1_enabled_r, ext.vera.chroma_disable_r,
        ext.vera.line_interlace_mode_r, ext.vera.video_output_mode_r,                                       // 27
        ext.vera.dc_hscale_r, ext.vera.dc_vscale_r, ext.vera.dc_border_color_r, ext.vera.dc_active_hstart_r,
        ext.vera.dc_active_hstop_r, ext.vera.dc_active_vstart_r, ext.vera.dc_active_vstop_r,                      // 62
        ext.vera.l0_color_depth_r, ext.vera.l0_bitmap_mode_r, ext.vera.l0_attr_mode_r, ext.vera.l0_tile_height_r,
        ext.vera.l0_tile_width_r, ext.vera.l0_map_height_r, ext.vera.l0_map_width_r, ext.vera.l0_map_baseaddr_r,
        ext.vera.l0_tile_baseaddr_r, ext.vera.l0_hscroll_r, ext.vera.l0_vscroll_r,                                // 51
        ext.vera.l1_color_depth_r, ext.vera.l1_bitmap_mode_r, ext.vera.l1_attr_mode_r, ext.vera.l1_tile_height_r,
        ext.vera.l1_tile_width_r, ext.vera.l1_map_height_r, ext.vera.l1_map_width_r, ext.vera.l1_map_baseaddr_r,
        ext.vera.l1_tile_baseaddr_r, ext.vera.l1_hscroll_r, ext.vera.l1_vscroll_r,                                // 51
        ext.vera.audio_pcm_sample_rate_r, ext.vera.audio_mode_stereo_r, ext.vera.audio_mode_16bit_r,
        ext.vera.audio_pcm_volume_r, ext.vera.spi_select_r, ext.vera.spi_slow_r, ext.vera.spi_autotx_r};                // 17
    assign dbg_regs = r;
endmodule
