// h2_top.v -- H2 bench wrapper: vera65_ext as the board top instantiates it, plus read-only probes
// (hierarchical references) for the checks in h2.cpp.
module h2_top #(parameter [23:0] HOLD_K = 24'd7996, parameter [23:0] REL_R = 24'd399200) (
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
    output wire        p_ce, p_locked, p_gate_mode, p_show,
    output wire [23:0] p_hlen_last, p_gcnt,
    output wire  [9:0] p_vy, p_vx,
    output wire        p_vde, p_vvs,
    output wire  [9:0] p_wx, p_wy,
    output wire  [3:0] p_vr, p_vg, p_vb,
    output wire        p_do_read, p_do_write,
    output wire  [4:0] p_access_addr,
    output wire  [7:0] p_write_data,
    output wire        p_ym_ncen, p_ym_a1, p_ym_d1,
    output wire  [7:0] p_ym_temp,
    output wire        p_virq_n, p_yirq_n,
    output wire        p_mix_stb,
    output wire signed [15:0] p_mix_l,
    output wire signed [17:0] p_vraw_l,
    output wire        p_astb,
    output wire [15:0] p_dbg,
    output wire        p_mix_t, p_vf_run,
    output wire  [1:0] p_trim,
    output wire signed [20:0] p_vsum_l, p_vsum_r,
    output wire [16:0] p_limg
);
    vera65_ext #(.HOLD_K(HOLD_K), .REL_R(REL_R)) ext(
        .clk_px(clk_px), .clk25_mmcm(clk25), .clk25(clk25), .clk27(clk27), .clk_cpu(clk_cpu),
        .enable_cpu(enable_cpu), .reset_n_cpu(reset_n_cpu),
        .cpu_req_toggle(cpu_req_toggle), .cpu_req_addr(cpu_req_addr),
        .px_req_toggle(px_req_toggle), .px_req_write(px_req_write), .px_req_addr(px_req_addr),
        .px_req_wdata(px_req_wdata), .sd_req_toggle(sd_req_toggle), .sd_rdy_toggle(sd_rdy_toggle),
        .sd_rdata(sd_rdata), .cpu_rdy_toggle(cpu_rdy_toggle), .cpu_rdata(cpu_rdata),
        .vin_de(vin_de), .vin_hs(vin_hs), .vin_vs(vin_vs), .vin_r(vin_r), .vin_g(vin_g), .vin_b(vin_b),
        .vout_de(vout_de), .vout_hs(vout_hs), .vout_vs(vout_vs), .vout_r(vout_r), .vout_g(vout_g), .vout_b(vout_b),
        .sample_toggle(sample_toggle), .aud_l(aud_l), .aud_r(aud_r), .irq_n(irq_n));

    assign p_ce = ext.ce;
    assign p_locked = ext.locked;
    assign p_gate_mode = ext.gate_mode;
    assign p_show = ext.show;
    assign p_hlen_last = ext.hlen_last;
    assign p_gcnt = ext.gcnt_r;
    assign p_vy = ext.vera.video_vga.y_counter;
    assign p_vx = ext.vera.video_vga.x_counter;
    assign p_vde = ext.vde;
    assign p_vvs = ext.vvs;
    assign p_wx = ext.wx;
    assign p_wy = ext.wy;
    assign p_vr = ext.vr; assign p_vg = ext.vg; assign p_vb = ext.vb;
    assign p_do_read = ext.vera.do_read;
    assign p_do_write = ext.vera.do_write;
    assign p_access_addr = ext.vera.access_addr;
    assign p_write_data = ext.vera.write_data;
    assign p_ym_ncen = !ext.ym.opm.REG.phi1ncen_n;
    assign p_ym_a1 = ext.ym.opm.REG.areg_rq_synced1;
    assign p_ym_d1 = ext.ym.opm.REG.dreg_rq_synced1;
    assign p_ym_temp = ext.ym.opm.REG.dbus_inlatch_temp;
    assign p_virq_n = ext.virq_n;
    assign p_yirq_n = ext.yirq_n;
    assign p_mix_stb = ext.mix_stb;
    assign p_mix_l = ext.mix_l;
    assign p_vraw_l = ext.v2l;
    assign p_astb = ext.astb;
    assign p_vsum_l = ext.vsum_l; assign p_vsum_r = ext.vsum_r; assign p_limg = ext.lim.lim;
    assign p_mix_t = ext.mix_t; assign p_vf_run = ext.vf_run; assign p_trim = ext.trim;
    assign p_dbg = {ext.busy, ext.par, ext.v_tog, ext.v_rdy, ext.wait_for[1:0], ext.vb_read, ext.vb_write,
                    ext.vbus.req_s[1], ext.vbus.req_done, ext.vbus.ack25, ext.vbus.on, ext.vbus.cnt[3:0]};
endmodule
