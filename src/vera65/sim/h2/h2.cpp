// h2.cpp -- H2 bench of the VERA-compatible extension (vera65_ext) in the board top's surroundings:
// a MEGA65 CPU model issuing slow-device requests (CPU clock registers + the top's pixelclock copy),
// a slow_devices stand-in, the MEGA65 raster (clk27, NTSC 858 x 526 or PAL 864 x 625), the top's
// 48 kHz sample toggle (cpuclock).  Tests (argv[1]):
//   measure  print the gated-clock count at VERA's (y 500, x 0) and the line-buffer lead (to set HOLD_K / REL_R)
//   lock     NTSC: lock within 3 frames, every later stop exactly 800 clocks, stop position = start of
//            VERA line 500; PAL: never stopped, not available
//   picture  VERA frame (captured at VERA's output) == the shown frame (x + 40, black sides), switch only
//            between frames, VIC-IV frames untouched; PAL: VERA never shown
//   pause    continuous register traffic across the stops: every access acted on once, at the right
//            register with the right data (monitor), VRAM read-back equal to what was written
//   audio    PSG triangle held 2 s; writes the 48 kHz stream (what the core's mixer receives) to a file
//   ym       back-to-back YM address / data writes: every load in IKAOPM gets the right byte; timer IRQ
//   geometry GEOMETRY ($DF4C): pixel-exact, 4:3 sharp, 4:3 blended against expectations computed from VERA's
//            own frame (captured at its output); switches of GEOMETRY / PICTURE in mid-frame: every shown frame
//            entirely one mode; control: the expectations one output pixel later must not match
//   off      extension disabled: slow_devices sees every request, the CPU its answers, picture
//            identical, no sound, no IRQ (also with VERA's IRQ pending)
// Time unit u = 1/2400 of a 27 MHz period: clk27 2400, pixelclock 800, CPU 40.5 MHz 1600, clk25 2574.
#include <cstdio>
#include <cmath>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
#include <deque>
#include <functional>
#include "verilated.h"
#include "Vh2.h"

double sc_time_stamp() { return 0; }

struct Op { int k; uint32_t a; uint8_t v; int expect; uint64_t n; };   // k: 0 W, 1 R, 2 idle clk25, 3 call
enum { W_ = 0, R_ = 1, IDLE_ = 2, CALL_ = 3, UNTILR_ = 4 };

struct Bench {
    Vh2 *m;
    bool pal = false;
    uint64_t t = 0;
    const uint64_t P27 = 2400, PPX = 800, P25 = 2574; uint64_t PCPU = 1600;
    uint64_t n27 = 0, npx = 0, ncpu = 0, n25 = 0, ph25 = 1000;
    // raster
    int rx = 0, ry = 0;
    int W() const { return pal ? 864 : 858; }
    int H() const { return pal ? 625 : 526; }
    // CPU
    std::vector<Op> ops; size_t pc = 0;
    std::vector<std::function<void()>> calls;
    bool waiting = false; int vis = 0; uint8_t tog = 0, des = 0; uint64_t c0 = 0; Op cur{};
    uint32_t addr = 0; uint8_t we = 0, wd = 0;
    uint64_t idle_until = 0, gap = 2;
    uint64_t errors = 0, reads = 0;
    std::vector<uint64_t> cost;
    std::function<void(const Op &, uint8_t)> on_read;
    std::function<void(const Op &)> on_issue;
    uint8_t p_we = 0, p_wd = 0;
    // slow_devices stand-in (pixelclock)
    uint8_t sd_last = 0; int sd_cnt = -1; uint64_t sd_count = 0;
    // px copy of the request
    uint8_t px_t = 0, px_we = 0, px_wd = 0; uint32_t px_a = 0;
    // sample toggle
    uint32_t acnt = 0, cpuw = 16; uint8_t stog = 0;
    std::function<void()> on_25, on_27, on_27pre, on_cpu, on_sample;

    Bench(bool pal_, uint64_t phase25 = 1000) : pal(pal_), ph25(phase25) {
        if (getenv("H2_CPU54")) { PCPU = 1200; cpuw = 12; }   // the 54 MHz CPU clock
        m = new Vh2;
        m->enable_cpu = 0; m->reset_n_cpu = 0; m->eval();
        run25(3000); m->reset_n_cpu = 1; run25(3000);
    }
    ~Bench() { delete m; }
    void Wr(uint32_t a, uint8_t v) { ops.push_back({W_, a, v, -1, 0}); }
    void Rd(uint32_t a, int e = -1) { ops.push_back({R_, a, 0, e, 0}); }
    void idle(uint64_t n25_) { ops.push_back({IDLE_, 0, 0, -1, n25_}); }
    uint64_t t0 = 0;                                   // set by mark_t0(); UNTILR waits until t0 + n clk25
    void until_rel(uint64_t n25_) { ops.push_back({UNTILR_, 0, 0, -1, n25_}); }
    void call(std::function<void()> f) { calls.push_back(f); ops.push_back({CALL_, 0, 0, -1, calls.size() - 1}); }
    // VERA register n (0..31) and YM
    void VW(int r, uint8_t v) { Wr(0x7FFDF20 + r, v); }
    void VR(int r, int e = -1) { Rd(0x7FFDF20 + r, e); }

    void raster_out() {
        bool de = rx < 720 && ry >= 1 && ry <= (pal ? 576 : 480);
        m->vin_de = de;
        m->vin_hs = rx >= 741 && rx < 803;
        m->vin_vs = pal ? (ry >= 597 && ry < 601) : (ry >= 490 && ry < 495);
        m->vin_r = de ? (uint8_t)(rx ^ ry) : 0; m->vin_g = de ? (uint8_t)(rx + 3 * ry) : 0; m->vin_b = de ? (uint8_t)(ry) : 0;
    }
    bool done() const { return pc >= ops.size() && !waiting && t / P25 >= idle_until; }

    // advance to the next clock edge
    void step() {
        uint64_t e27 = (n27 + 1) * P27, epx = (npx + 1) * (PPX / 2), ecpu = (ncpu + 1) * (PCPU / 2), e25 = ph25 + (n25 + 1) * (P25 / 2);
        uint64_t tn = std::min(std::min(e27, epx), std::min(ecpu, e25));
        t = tn;
        bool r27 = (tn == e27), tpx = (tn == epx), tcpu = (tn == ecpu), t25 = (tn == e25);
        if (tpx) npx++;
        if (tcpu) ncpu++;
        if (t25) n25++;
        if (r27) n27++;
        bool rpx = tpx && (npx & 1) == 0, rcpu = tcpu && (ncpu & 1) == 0, r25 = t25 && (n25 & 1) == 0;
        // pre-edge samples
        uint8_t pre_rdy = m->cpu_rdy_toggle, pre_rdata = m->cpu_rdata, pre_sdreq = m->sd_req_toggle;
        if (r27 && on_27pre) on_27pre();   // the pixel on the outputs now (rx, ry)
        // edges
        if (tpx) m->clk_px = (npx & 1) == 0;
        if (tcpu) m->clk_cpu = (ncpu & 1) == 0;
        if (t25) m->clk25 = (n25 & 1) == 0;
        if (r27) m->clk27 = 1;
        m->eval();
        if (r27) {           // clk27 single-edge: a falling edge right after (only the rising one matters)
            if (on_27) on_27();
            m->clk27 = 0; m->eval();
            if (++rx == W()) { rx = 0; if (++ry == H()) ry = 0; }
            raster_out(); m->eval();
        }
        if (r25 && on_25) on_25();
        if (rpx) {
            // the board top's pixelclock copy of the CPU request
            px_t = m->cpu_req_toggle; px_we = we; px_a = m->cpu_req_addr; px_wd = wd;
            // slow_devices stand-in: answers 6 pixel clocks after a new request
            if (pre_sdreq != sd_last && sd_cnt < 0) { sd_last = pre_sdreq; sd_cnt = 6; sd_count++; }
            if (sd_cnt == 0) { m->sd_rdy_toggle = sd_last; m->sd_rdata = (uint8_t)(px_a ^ 0x5A); sd_cnt = -1; }
            else if (sd_cnt > 0) sd_cnt--;
            m->px_req_toggle = px_t; m->px_req_write = px_we; m->px_req_addr = px_a; m->px_req_wdata = px_wd;
            m->eval();
        }
        if (rcpu) {
            // sample toggle (the top's audio_counter, weight 16, interval 13500 at 40.5 MHz)
            // exactly the board top's audio_counter (qmtech-k325t-cm4.vhdl): +W per cycle, -13500 in the tick
            // cycle without the add -> 47,943 Hz at 40.5 MHz, 47,957 Hz at 54 MHz (not 48 kHz)
            if (acnt < 13500) acnt += cpuw; else { acnt -= 13500; stog ^= 1; m->sample_toggle = stog; if (on_sample) on_sample(); }
            if (on_cpu) on_cpu();
            if (vis) { m->cpu_req_toggle = tog; m->cpu_req_addr = addr; we = p_we; wd = p_wd; vis = 0; }
            if (waiting) {
                if (pre_rdy == des) {
                    waiting = false; cost.push_back(ncpu / 2 + 1 - c0);
                    if (cur.k == R_) { reads++; if (on_read) on_read(cur, pre_rdata);
                        if (cur.expect >= 0 && cur.expect != pre_rdata) { errors++; if (errors < 10) printf("  READ %07X: got %02X want %02X\n", cur.a, pre_rdata, cur.expect); } }
                    gap = 2;
                }
            } else if (gap) gap--;
            else if (t / P25 >= idle_until) {
                while (pc < ops.size()) {
                    Op o = ops[pc++];
                    if (o.k == IDLE_) { idle_until = t / P25 + o.n; break; }
                    if (o.k == UNTILR_) { idle_until = t0 + o.n; break; }
                    if (o.k == CALL_) { calls[o.n](); continue; }
                    cur = o; tog ^= 1; des ^= 1; addr = o.a; p_we = (o.k == W_); p_wd = o.v; vis = 1; waiting = true; c0 = ncpu / 2;
                    if (on_issue) on_issue(o);
                    break;
                }
            }
            m->eval();
        }
    }
    void run_until_done(uint64_t extra25 = 0) { while (!done()) step(); uint64_t e = t / P25 + extra25; while (t / P25 < e) step(); }
    void run25(uint64_t n) { uint64_t e = t / P25 + n; while (t / P25 < e) step(); }
};

static const uint32_t FRAME25 = 526 * 800;

// --------------------------------------------------------------------------------------------- lock
static int test_lock(bool pal, bool measure) {
    Bench b(pal);
    b.m->enable_cpu = 1;
    uint64_t stops = 0, bad = 0, first_lock = 0, stop_pos_bad = 0;
    uint8_t pce = 1;
    long k_at_500 = -1;
    std::vector<uint64_t> lens;
    std::vector<long> leads;
    uint64_t tw = 0;
    b.on_25 = [&]() {
        uint8_t ce = b.m->p_ce;
        if (b.m->p_vy == 500 && b.m->p_vx == 0 && k_at_500 < 0 && b.n25 > 4 * FRAME25) k_at_500 = b.m->p_gcnt;
        if (pce && !ce) stops++;
        if (!pce && ce) {
            // VERA's state while stopped (still frozen at the release edge): line 500, pixel 0
            if (!(b.m->p_vy == 500 && b.m->p_vx == 0)) { stop_pos_bad++; if (stop_pos_bad < 4) printf("  stop at VERA y %d x %d\n", b.m->p_vy, b.m->p_vx); }
            lens.push_back(b.m->p_hlen_last);
        }
        // line-buffer write of VERA line 100, pixel 320 (the RTL writes it at the next gated edge)
        if (ce && b.m->p_vde && b.m->p_wy == 100 && b.m->p_wx == 320) tw = b.t / b.P25;
        if (b.m->p_locked && !first_lock) first_lock = b.n25 / 2;
        pce = ce;
    };
    b.on_27 = [&]() {   // read of active line 100 (raster line 101), pixel 320 (x 360)
        if (b.ry == 101 && b.rx == 360 - 1 && tw) { leads.push_back((long)(b.t / b.P25) - (long)tw); tw = 0; }
    };
    b.run25(8 * FRAME25);
    if (measure) printf("measure: gcnt at VERA (y 500, x 0) = %ld (HOLD_K)\n", k_at_500);
    printf("lock %s: %llu stops, lengths:", pal ? "PAL" : "NTSC", (unsigned long long)stops);
    for (auto l : lens) printf(" %llu", (unsigned long long)l);
    printf("; leads (clk25, write of VERA line 100 -> its read):");
    for (auto l : leads) printf(" %ld", l);
    printf("; first locked at clk25 %llu (%.2f frames); locked now %d gate_mode %d\n", (unsigned long long)first_lock,
           first_lock / (double)FRAME25, b.m->p_locked, b.m->p_gate_mode);
    int fail = 0;
    if (pal) { fail = stops != 0 || b.m->p_locked || b.m->p_gate_mode; }
    else {
        for (size_t i = 1; i < lens.size(); i++) if (lens[i] != 800) bad++;
        long l = leads.empty() ? 0 : leads.back();
        fail = bad || stop_pos_bad || !b.m->p_locked || first_lock == 0 || first_lock > 4 * FRAME25 || lens.size() < 6
               || l < 800 || l > 2400;
    }
    printf("lock %s -> %s (later stops not 800: %llu, stop position wrong: %llu)\n", pal ? "PAL" : "NTSC", fail ? "FAIL" : "PASS",
           (unsigned long long)bad, (unsigned long long)stop_pos_bad);
    return fail;
}

// --------------------------------------------------------------------------------------------- picture
static void setup_picture(Bench &b, uint32_t seed) {
    uint32_t r = seed;
    auto rnd = [&]() { r ^= r << 13; r ^= r >> 17; r ^= r << 5; return r; };
    b.VW(0x05, 0x00);                                  // CTRL: DCSEL 0, ADDRSEL 0
    b.VW(0x00, 0x00); b.VW(0x01, 0x00); b.VW(0x02, 0x10);   // ADDR0 = 0, incr 1
    for (int i = 0; i < 4096; i++) b.VW(0x03, rnd() & 0xff);        // map (64 x 32 x 2 bytes)
    b.VW(0x00, 0x00); b.VW(0x01, 0xF8); b.VW(0x02, 0x10);   // tiles at $0F800
    for (int i = 0; i < 2048; i++) b.VW(0x03, rnd() & 0xff);
    b.VW(0x00, 0x00); b.VW(0x01, 0xFA); b.VW(0x02, 0x11);   // palette at $1FA00
    for (int i = 0; i < 512; i++) b.VW(0x03, rnd() & 0xff);
    b.VW(0x14, 0x10);                                  // L1: map 64 x 32, 1 bpp tiles
    b.VW(0x15, 0x00); b.VW(0x16, (0x0F800 >> 11) << 2);
    b.VW(0x0A, 128); b.VW(0x0B, 128); b.VW(0x0C, 0x23);     // scale 1:1, border colour $23
    b.VW(0x05, 0x02); b.VW(0x09, 10); b.VW(0x0A, 150); b.VW(0x0B, 20); b.VW(0x0C, 220);   // DCSEL 1: window
    b.VW(0x05, 0x00); b.VW(0x09, 0x21);                // DC_VIDEO: VGA, layer 1 on
}

static int test_picture(bool pal) {
    Bench b(pal);
    b.m->enable_cpu = 1;
    b.Wr(0x7FFDF4C, 0x01);                              // GEOMETRY: pixel-exact (the published picture)
    setup_picture(b, 12345);
    // VERA's own output stream (captured on its gated edges, its own counting) and the shown frames (clk27)
    std::vector<uint16_t> vf(640 * 480, 0), vf_ok;
    int cx = 0, cy = -1; uint8_t pvs = 0, pde = 0; uint32_t pg = 0; long vpix = 0;
    b.on_25 = [&]() {
        uint32_t g = b.m->p_gcnt;
        if (g == pg) return;                 // not a gated edge
        pg = g;
        uint8_t vs = b.m->p_vvs, de = b.m->p_vde;
        if (vs && !pvs) { if (cy >= 480 && vpix == 640 * 480) vf_ok = vf; cy = 0; cx = 0; vpix = 0; }
        if (de && cy >= 0 && cy < 480) { if (cx < 640) { vf[cy * 640 + cx] = (b.m->p_vr << 8) | (b.m->p_vg << 4) | b.m->p_vb; vpix++; } cx++; }
        if (!de && pde && cy >= 0) { cy++; cx = 0; }
        pvs = vs; pde = de;
    };
    int sframes = 0, s_vera = 0, s_vic = 0, s_mixed = 0, sy = -1;
    long f_vic = 0, f_vera = 0;
    uint8_t pde27 = 0;
    std::vector<int> seq;
    b.on_27pre = [&]() {
        uint8_t de = b.m->vout_de;
        if (de && !pde27 && b.ry == 1) sy = 0;
        if (de && sy >= 0 && sy < 480) {
            uint32_t pix = (b.m->vout_r << 16) | (b.m->vout_g << 8) | b.m->vout_b;
            uint32_t vic = (b.m->vin_r << 16) | (b.m->vin_g << 8) | b.m->vin_b;
            if (pix == vic) f_vic++;
            int x = b.rx - 40;
            uint32_t want = 0;
            if (x >= 0 && x < 640 && !vf_ok.empty()) { uint16_t c = vf_ok[sy * 640 + x];
                want = ((c >> 8) * 17u << 16) | (((c >> 4) & 15) * 17u << 8) | ((c & 15) * 17u); }
            if (!vf_ok.empty() && pix == want) f_vera++;
            else if (!vf_ok.empty() && pix != vic && getenv("H2_DBG")) { static int nd = 0; if (nd++ < 12) printf("  px x %d y %d: shown %06x want %06x vic %06x\n", b.rx, sy, pix, want, vic); }
        }
        if (!de && pde27 && sy >= 0) { if (++sy == 480) {
            sframes++;
            const long tot = 720 * 480;
            if (f_vera == tot) { s_vera++; seq.push_back(1); }
            else if (f_vic == tot) { s_vic++; seq.push_back(0); }
            else { s_mixed++; seq.push_back(2); if (s_mixed < 4) printf("  frame %d: %ld VIC-IV px, %ld VERA px of %ld\n", sframes, f_vic, f_vera, tot); }
            f_vic = f_vera = 0; sy = -1; } }
        pde27 = de;
    };
    b.run_until_done(3 * FRAME25);
    int vic_before = s_vic;
    b.Wr(0x7FFDF42, 0x01); b.Rd(0x7FFDF42, 0x01);       // PICTURE = VERA
    b.run_until_done(5 * FRAME25);
    int vera_frames = s_vera;
    b.Rd(0x7FFDF43, pal ? 0x00 : 0x07);                 // available, NTSC, shown
    b.Wr(0x7FFDF42, 0x03); b.Rd(0x7FFDF42, 0x03);       // reserved value: read back, acts as VIC-IV
    b.run_until_done(3 * FRAME25);
    b.Rd(0x7FFDF43, pal ? 0x00 : 0x03);
    b.Rd(0x7FFDF45, 0x56); b.Rd(0x7FFDF46, 0x03);
    b.run_until_done(10);
    printf("picture %s: %d frames (", pal ? "PAL" : "NTSC", sframes);
    for (int v : seq) printf("%c", "CVX"[v]);
    printf("): %d VIC-IV, %d VERA, %d mixed; VERA frame captured %d; read errors %llu\n", s_vic, s_vera, s_mixed, !vf_ok.empty(),
           (unsigned long long)b.errors);
    int fail;
    if (pal) fail = s_vera != 0 || s_mixed != 0 || b.errors;
    else fail = s_mixed != 0 || vera_frames < 3 || vic_before < 2 || s_vic < vic_before + 2 || b.errors || vf_ok.empty();
    printf("picture %s -> %s\n", pal ? "PAL" : "NTSC", fail ? "FAIL" : "PASS");
    return fail;
}

// --------------------------------------------------------------------------------------------- pause
static int test_pause() {
    Bench b(false);
    b.m->enable_cpu = 1;
    std::deque<std::pair<uint8_t, uint8_t>> wq; std::deque<uint8_t> rq;
    uint64_t mon_err = 0, during_stop = 0, acts = 0;
    b.on_issue = [&](const Op &o) {
        if (o.a < 0x7FFDF20 || o.a > 0x7FFDF3F) return;
        if (o.k == W_) wq.push_back({(uint8_t)(o.a & 31), o.v}); else rq.push_back((uint8_t)(o.a & 31));
    };
    uint64_t last_stop_start = 0, last_stop_end = 0; uint8_t pce = 1; uint64_t nread = 0;
    b.on_read = [&](const Op &o, uint8_t v) {
        nread++;
        if (o.expect >= 0 && o.expect != v)
            printf("  bad read #%llu reg %02x at clk25 %llu: last stop %llu..%llu, issued at CPU cycle %llu, now %llu\n", (unsigned long long)nread,
                   o.a & 31, (unsigned long long)(b.n25 / 2), (unsigned long long)last_stop_start, (unsigned long long)last_stop_end,
                   (unsigned long long)b.c0, (unsigned long long)(b.ncpu / 2));
        if (o.expect >= 0 && o.expect != v && b.pc >= 3 && b.pc + 1 < b.ops.size())
            printf("  neighbours: prev2 %02x prev %02x this %02x next %02x next2 %02x\n", b.ops[b.pc - 3].expect & 0xff, b.ops[b.pc - 2].expect & 0xff,
                   o.expect, b.ops[b.pc].expect & 0xff, b.ops[b.pc + 1].expect & 0xff);
    };
    b.on_25 = [&]() {
        if (pce && !b.m->p_ce) last_stop_start = b.n25 / 2;
        if (!pce && b.m->p_ce) last_stop_end = b.n25 / 2;
        pce = b.m->p_ce;
        if (!b.m->p_ce && b.waiting) during_stop++;
        // post-edge: what VERA acts on at the next edge, which is a gated edge iff ce = 1 now
        if (!b.m->p_ce) return;
        if (b.m->p_do_write) { acts++; if (wq.empty() || wq.front().first != b.m->p_access_addr || wq.front().second != b.m->p_write_data) { mon_err++; if (mon_err < 5) printf("  MISDIRECTED write reg %02x %02x\n", b.m->p_access_addr, b.m->p_write_data); } if (!wq.empty()) wq.pop_front(); }
        else if (b.m->p_do_read) { acts++; if (rq.empty() || rq.front() != b.m->p_access_addr) { mon_err++; if (mon_err < 5) printf("  MISDIRECTED read reg %02x\n", b.m->p_access_addr); } if (!rq.empty()) rq.pop_front(); }
    };
    uint32_t r = 99; auto rnd = [&]() { r ^= r << 13; r ^= r >> 17; r ^= r << 5; return r; };
    std::vector<uint8_t> data(20000);
    for (auto &d : data) d = rnd();
    b.idle(5 * FRAME25);                               // locked first
    for (int rep = 0; rep < 4; rep++) {                // about 4 frames of continuous traffic
        b.VW(0x05, 0x00); b.VW(0x00, 0x00); b.VW(0x01, 0x20); b.VW(0x02, 0x10);
        for (size_t i = 0; i < data.size(); i++) b.VW(0x03, data[i] ^ rep);
        b.VW(0x05, 0x01); b.VW(0x00, 0x00); b.VW(0x01, 0x20); b.VW(0x02, 0x10);   // ADDR1 = $02000, incr 1
        for (size_t i = 0; i < data.size(); i++) b.VR(0x04, data[i] ^ rep);
        b.VW(0x05, 0x00);
        for (int k = 0; k < 3000; k++) { int reg = 0x0D + (rnd() % 14); uint8_t v = rnd(); b.VW(reg, v); b.VR(reg, -1); }
    }
    b.run_until_done(1000);
    uint64_t mx = 0; for (auto c : b.cost) mx = std::max(mx, c);
    printf("pause: %llu accesses acted on, %llu monitor errors, %llu read errors, CPU waiting during a stop at %llu clk25, %zu/%zu never acted on; max access cost %llu CPU cycles; locked %d\n",
           (unsigned long long)acts, (unsigned long long)mon_err, (unsigned long long)b.errors, (unsigned long long)during_stop, wq.size(), rq.size(),
           (unsigned long long)mx, b.m->p_locked);
    int fail = mon_err || b.errors || during_stop == 0 || !wq.empty() || !rq.empty() || !b.m->p_locked;
    printf("pause -> %s\n", fail ? "FAIL" : "PASS");
    return fail;
}

// --------------------------------------------------------------------------------------------- audio
static int test_audio(bool pal, const char *out, const char *sig) {
    // sig: tri1k (PSG triangle ~1 kHz), psglo (triangle ~220 Hz), psghi (triangle ~3.5 kHz), pcm (16-bit PCM sine ~1 kHz)
    Bench b(pal);
    b.m->enable_cpu = 1;
    std::string sg = sig ? sig : "tri1k";
    b.Wr(0x7FFDF44, 16);
    const double secs = 2.0, vrate = pal ? 25174825.0 / 512 : 25126964.29 / 512;   // VERA samples per second (real time)
    if (sg == "pcm") {
        // 16-bit mono, rate 64 (half VERA's sample rate): fed by the CPU at exactly the consumption rate
        b.VW(0x1B, 0x80 | 0x20 | 0x0F); b.VW(0x1C, 0);
        const double prate = vrate / 2, f = 997.0;
        uint64_t k = 0; auto smp = [&](uint64_t i) { return (int16_t)lround(16000.0 * sin(2 * M_PI * f * i / prate)); };
        for (; k < 1024; k++) { int16_t v = smp(k); b.VW(0x1D, v & 0xff); b.VW(0x1D, (v >> 8) & 0xff); }
        b.VW(0x1C, 64);
        b.call([&b]() { b.t0 = b.t / b.P25; });
        uint64_t total = (uint64_t)((secs + 0.2 + 4.0 * FRAME25 / 25174825.0) * prate);
        for (int ms = 1; k < 1024 + total; ms++) {
            b.until_rel((uint64_t)(ms * 25174.825));
            uint64_t want = 1024 + (uint64_t)(ms * prate / 1000.0);
            for (; k < want; k++) { int16_t v = smp(k); b.VW(0x1D, v & 0xff); b.VW(0x1D, (v >> 8) & 0xff); }
        }
    } else {
        uint16_t fw = sg == "psglo" ? 590 : sg == "psghi" ? 9395 : 2684;   // f * 2^17 / 48828 (220 / 3500 / 1000 Hz)
        b.VW(0x05, 0x00); b.VW(0x00, 0xC0); b.VW(0x01, 0xF9); b.VW(0x02, 0x11);   // $1F9C0, incr 1
        b.VW(0x03, fw & 0xff); b.VW(0x03, fw >> 8); b.VW(0x03, 0xC0 | 63); b.VW(0x03, 0x80 | 63);   // triangle, width 63
    }
    b.run25(4 * FRAME25);      // lock + settle (the CPU keeps feeding the PCM FIFO)
    FILE *f = fopen(out, "w");
    FILE *fr = fopen((std::string(out) + ".raw").c_str(), "w");   // VERA's own samples (its time base)
    uint64_t n = 0, nr = 0; uint32_t pg = b.m->p_gcnt;
    b.on_sample = [&]() { if (f) fprintf(f, "%d\n", (int)b.m->aud_l); n++; };
    b.on_25 = [&]() {
        uint32_t g = b.m->p_gcnt; bool gated_edge = g != pg; pg = g;
        if (gated_edge && b.m->p_astb && fr) { fprintf(fr, "%d\n", (int)b.m->p_vraw_l); nr++; }
    };
    b.run25((uint64_t)(secs * 25174825.0));
    if (f) fclose(f);
    if (fr) fclose(fr);
    printf("audio %s %s: %llu output samples, %llu VERA samples written to %s(.raw), locked %d, CPU ops left %zu\n", pal ? "PAL" : "NTSC",
           sg.c_str(), (unsigned long long)n, (unsigned long long)nr, out, b.m->p_locked, b.ops.size() - b.pc);
    return 0;
}


// --------------------------------------------------------------------------------------------- lastx
// the last crossing (clk25 -> clk_cpu) at the board top's real sample tick: exactly one new mix value per
// tick, no refill of the VERA-side FIFO after the start, the servo's trim states; 2 s with a PSG tone
static int test_lastx() {
    Bench b(false);
    b.m->enable_cpu = 1;
    b.VW(0x05, 0); b.VW(0x00, 0xC0); b.VW(0x01, 0xF9); b.VW(0x02, 0x11);
    b.VW(0x03, 1181 & 0xff); b.VW(0x03, 1181 >> 8); b.VW(0x03, 0xFF); b.VW(0x03, 0x40);
    b.run_until_done(4 * FRAME25);
    uint64_t ticks = 0, bad = 0, refills = 0, newv = 0, trims[3] = {0, 0, 0};
    uint8_t pmt = b.m->p_mix_t, prun = b.m->p_vf_run;
    b.on_cpu = [&]() { if (b.m->p_mix_t != pmt) { newv++; pmt = b.m->p_mix_t; } };
    b.on_sample = [&]() { ticks++; if (ticks > 2 && newv != 1) { bad++; if (bad < 5) printf("  tick %llu: %llu new values since the last tick\n", (unsigned long long)ticks, (unsigned long long)newv); } newv = 0; };
    b.on_25 = [&]() { uint8_t r = b.m->p_vf_run; if (prun && !r) refills++; prun = r; trims[(b.m->p_trim & 3) % 3]++; };
    b.run25((uint64_t)(2.0 * 25174825.0));
    printf("lastx (%s MHz CPU): %llu ticks in 2 s, ticks without exactly one new value %llu, VERA FIFO refills %llu, servo trim nominal/fast/slow %.1f/%.1f/%.1f %%\n",
           getenv("H2_CPU54") ? "54" : "40.5", (unsigned long long)ticks, (unsigned long long)bad, (unsigned long long)refills,
           100.0 * trims[0] / (trims[0] + trims[1] + trims[2]), 100.0 * trims[1] / (trims[0] + trims[1] + trims[2]), 100.0 * trims[2] / (trims[0] + trims[1] + trims[2]));
    int fail = bad || refills;
    printf("lastx -> %s\n", fail ? "FAIL" : "PASS");
    return fail;
}


// --------------------------------------------------------------------------------------------- level
// LEVEL 16 = the X16 core's HDMI level: the mix at gain 1 through the X16 core's limiter (ceiling 29204).
//   nominal: PSG saw, volume 63 -> no limiting, value into the MEGA65 mix = 16 x (2 x VERA + YM) exactly
//   full:    16 PSG voices + 16-bit PCM + YM, all full scale -> limited, |output| <= 29204, never the wrong sign
static inline int64_t sxt(uint64_t v, int bits) { v &= (1ULL << bits) - 1; return (v >> (bits - 1)) ? (int64_t)v - (1LL << bits) : (int64_t)v; }
static int test_level(const char *mode) {
    std::string md = mode ? mode : "nominal";
    Bench b(false);
    b.m->enable_cpu = 1;
    b.VW(0x05, 0); b.VW(0x00, 0xC0); b.VW(0x01, 0xF9); b.VW(0x02, 0x11);
    int voices = md == "full" ? 16 : 1;
    for (int v = 0; v < voices; v++) { b.VW(0x03, 1181 & 0xff); b.VW(0x03, 1181 >> 8); b.VW(0x03, 0xFF); b.VW(0x03, md == "full" ? 0x3F : 0x40); }
    if (md == "full") {
        b.VW(0x1B, 0x80 | 0x20 | 0x0F); b.VW(0x1C, 0);                   // 16-bit mono, volume 15
        for (int i = 0; i < 2048; i++) { int16_t v = (i & 64) ? 32767 : -32768; b.VW(0x1D, v & 0xff); b.VW(0x1D, (v >> 8) & 0xff); }
        b.VW(0x1C, 16);
        const uint8_t t[] = {0x20,0xc7, 0x28,0x4a, 0x60,0,0x68,0,0x70,0,0x78,0, 0x80,0x1f,0x88,0x1f,0x90,0x1f,0x98,0x1f, 0xe0,0x0f,0xe8,0x0f,0xf0,0x0f,0xf8,0x0f, 0x08,0x78};
        for (size_t i = 0; i < sizeof t; i += 2) { b.Wr(0x7FFDF40, t[i]); b.Wr(0x7FFDF41, t[i + 1]); b.idle(600); }
    }
    b.run_until_done(3 * FRAME25);
    int64_t vmax = 0, omax = 0, amax = 0; uint64_t n = 0, wrong_sign = 0, over = 0, not_exact = 0, limited = 0;
    int64_t last_vsum = 0;
    uint8_t pmt = b.m->p_mix_t;
    b.on_25 = [&]() {
        if (b.m->p_mix_t != pmt) {           // a new limiter output (mix_l) for the vsum taken at the strobe before
            pmt = b.m->p_mix_t; n++;
            int64_t o = sxt(b.m->p_mix_l, 16);
            omax = std::max<int64_t>(omax, std::llabs(o));
            if (std::llabs(o) > 29204) over++;
            if (std::llabs(last_vsum) > 2000 && ((o < 0) != (last_vsum < 0))) wrong_sign++;
            if (b.m->p_limg == 0x10000 && o != last_vsum) not_exact++;
            if (b.m->p_limg != 0x10000) limited++;
        }
        int64_t vs = sxt(b.m->p_vsum_l, 21);
        if (vs != 0) last_vsum = vs;
        vmax = std::max<int64_t>(vmax, std::llabs(vs));
    };
    b.on_sample = [&]() { amax = std::max<int64_t>(amax, std::llabs(sxt(b.m->aud_l, 20))); };
    b.run25(25174825ULL * 3 / 10);
    printf("level %s: %llu outputs; max |2 x VERA + YM| %lld, max |limiter out| %lld, max |into the MEGA65 mix| %lld (= %.3f x 16 x out); limited outputs %llu; out != sum while unlimited %llu; above 29204 %llu; wrong sign %llu\n",
           md.c_str(), (unsigned long long)n, (long long)vmax, (long long)omax, (long long)amax, omax ? amax / (16.0 * omax) : 0.0,
           (unsigned long long)limited, (unsigned long long)not_exact, (unsigned long long)over, (unsigned long long)wrong_sign);
    int fail = over || wrong_sign || (md == "nominal" && (limited || amax != 16 * omax)) || (md == "full" && !limited);
    printf("level %s -> %s\n", md.c_str(), fail ? "FAIL" : "PASS");
    return fail;
}

// --------------------------------------------------------------------------------------------- ym
static int test_ym() {
    Bench b(false);
    b.m->enable_cpu = 1;
    std::deque<std::pair<int, uint8_t>> want;   // 0 address, 1 data
    std::vector<std::pair<int, uint8_t>> got;
    uint64_t both = 0;
    b.on_25 = [&]() {
        if (b.m->p_ym_ncen) {
            if (b.m->p_ym_a1 && b.m->p_ym_d1) both++;
            else if (b.m->p_ym_a1) got.push_back({0, b.m->p_ym_temp});
            else if (b.m->p_ym_d1) got.push_back({1, b.m->p_ym_temp});
        }
    };
    uint32_t r = 7; auto rnd = [&]() { r ^= r << 13; r ^= r >> 17; r ^= r << 5; return r; };
    b.idle(2000);
    for (int i = 0; i < 200; i++) {
        uint8_t a = 0x20 + (rnd() % 0xE0), d = rnd();
        b.Wr(0x7FFDF40, a); b.Wr(0x7FFDF41, d);       // back to back, no busy polling
        want.push_back({0, a}); want.push_back({1, d});
        if (i % 20 == 0) b.Rd(0x7FFDF41, -1);
    }
    // timer A: $10 = $FF, $11 = $03 (TA = 1023), $14 = $15 (load, IRQ enable, reset flag)
    b.Wr(0x7FFDF40, 0x10); b.Wr(0x7FFDF41, 0xFF); b.Wr(0x7FFDF40, 0x11); b.Wr(0x7FFDF41, 0x03);
    b.Wr(0x7FFDF40, 0x14); b.Wr(0x7FFDF41, 0x15);
    want.push_back({0, 0x10}); want.push_back({1, 0xFF}); want.push_back({0, 0x11}); want.push_back({1, 0x03});
    want.push_back({0, 0x14}); want.push_back({1, 0x15});
    uint64_t irq_low = 0, irq_low_off = 0;
    b.run_until_done(4000);
    b.on_cpu = [&]() { if (!b.m->irq_n) irq_low++; };
    b.run25(3000);
    b.m->enable_cpu = 0;
    b.on_cpu = [&]() { if (!b.m->irq_n) irq_low_off++; };
    b.run25(3000);
    size_t mism = 0;
    for (size_t i = 0; i < std::max(want.size(), got.size()); i++) {
        if (i >= want.size() || i >= got.size() || want[i] != got[i]) { if (mism < 5) printf("  load %zu: want %d %02x got %d %02x\n", i,
            i < want.size() ? want[i].first : -1, i < want.size() ? want[i].second : 0, i < got.size() ? got[i].first : -1, i < got.size() ? got[i].second : 0); mism++; }
    }
    uint64_t mx = 0; for (auto c : b.cost) mx = std::max(mx, c);
    printf("ym: %zu loads expected, %zu seen, %zu mismatches, %llu address+data collisions; IRQ low %llu CPU cycles (enabled), %llu (disabled); max access cost %llu\n",
           want.size(), got.size(), mism, (unsigned long long)both, (unsigned long long)irq_low, (unsigned long long)irq_low_off, (unsigned long long)mx);
    int fail = mism || both || irq_low == 0 || irq_low_off != 0;
    printf("ym -> %s\n", fail ? "FAIL" : "PASS");
    return fail;
}

// --------------------------------------------------------------------------------------------- off
static int test_off() {
    Bench b(false);
    // first enabled: VERA VSYNC IRQ on (so VERA's IRQ is pending), then off
    b.m->enable_cpu = 1;
    b.VW(0x06, 0x01);
    b.run_until_done(2 * FRAME25);
    uint8_t virq_pending = !b.m->p_virq_n;
    b.m->enable_cpu = 0;
    uint64_t pic_diff = 0, aud_nz = 0, irq_low = 0, px = 0;
    b.on_27pre = [&]() { if (b.m->vout_r != b.m->vin_r || b.m->vout_g != b.m->vin_g || b.m->vout_b != b.m->vin_b || b.m->vout_de != b.m->vin_de
                          || b.m->vout_hs != b.m->vin_hs || b.m->vout_vs != b.m->vin_vs) pic_diff++; px++; };
    b.on_cpu = [&]() { if (b.m->aud_l || b.m->aud_r) aud_nz++; if (!b.m->irq_n) irq_low++; };
    uint64_t sd0 = b.sd_count;
    int n = 0;
    for (uint32_t a = 0x7FFDF00; a < 0x7FFDF60; a++) { b.Rd(a, (uint8_t)(a ^ 0x5A)); b.Wr(a, 0x11); n += 2; }
    b.Rd(0x8000123, 0x8000123 & 0xff ^ 0x5A); n++;
    b.run_until_done(FRAME25);
    uint64_t sdn = b.sd_count - sd0;
    printf("off: VERA IRQ pending %d; %d requests, slow_devices saw %llu; read errors %llu; picture differing %llu of %llu px; sound non-zero %llu; IRQ low %llu\n",
           virq_pending, n, (unsigned long long)sdn, (unsigned long long)b.errors, (unsigned long long)pic_diff, (unsigned long long)px,
           (unsigned long long)aud_nz, (unsigned long long)irq_low);
    int fail = !virq_pending || sdn != (uint64_t)n || b.errors || pic_diff || aud_nz || irq_low;
    printf("off -> %s\n", fail ? "FAIL" : "PASS");
    return fail;
}

static int test_geometry() {
    Bench b(false);
    b.m->enable_cpu = 1;
    setup_picture(b, 4711);
    b.Wr(0x7FFDF42, 0x01);                              // PICTURE = VERA
    std::vector<uint16_t> vf(640 * 480, 0), src;
    int cx = 0, cy = -1; uint8_t pvs = 0, pde = 0; uint32_t pg = 0; long vpix = 0;
    b.on_25 = [&]() {
        uint32_t g = b.m->p_gcnt;
        if (g == pg) return;
        pg = g;
        uint8_t vs = b.m->p_vvs, de = b.m->p_vde;
        if (vs && !pvs) { if (cy >= 480 && vpix == 640 * 480) src = vf; cy = 0; cx = 0; vpix = 0; }
        if (de && cy >= 0 && cy < 480) { if (cx < 640) { vf[cy * 640 + cx] = (b.m->p_vr << 8) | (b.m->p_vg << 4) | b.m->p_vb; vpix++; } cx++; }
        if (!de && pde && cy >= 0) { cy++; cx = 0; }
        pvs = vs; pde = de;
    };
    auto comp = [](uint16_t c, int i) { return (c >> (8 - 4 * i)) & 15; };
    // expectations for shown pixel n (0..719) of line y, 24-bit RGB; computed from the source frame
    auto e_exact = [&](int n, int y) -> uint32_t { int x = n - 40; if (x < 0 || x >= 640) return 0; uint16_t c = src[y * 640 + x];
        return (comp(c, 0) * 17u << 16) | (comp(c, 1) * 17u << 8) | (comp(c, 2) * 17u); };
    auto e_43 = [&](int n, int y, bool sharp) -> uint32_t {
        if (n > 719) n = 719;
        int s0 = 8 * n / 9, k = sharp ? 0 : 8 * n % 9, s1 = s0 + 1 > 639 ? 639 : s0 + 1;
        uint16_t a = src[y * 640 + s0], c = src[y * 640 + s1]; uint32_t r = 0;
        for (int i = 0; i < 3; i++) { int v = (2 * 17 * ((9 - k) * comp(a, i) + k * comp(c, i)) + 9) / 18; r |= (uint32_t)v << (16 - 8 * i); }
        return r; };
    // shown frames: classify against VIC-IV / exact / sharp / blend; controls: sharp and blend one pixel later
    std::vector<uint32_t> fr(720 * 480), vic(720 * 480);
    int sy = -1; uint8_t pde27 = 0; long frames = 0;
    std::vector<std::string> seq;
    long mism[4][3] = {};            // [exact, sharp, blend, -][frames of that mode: mismatches, control mismatches, compared]
    long mixed = 0, ctl_s = 0, ctl_b = 0, frames_s = 0, frames_b = 0, frames_e = 0, frames_v = 0;
    bool started = false;
    b.on_27pre = [&]() {
        uint8_t de = b.m->vout_de;
        if (de && !pde27 && b.ry == 1) sy = 0;
        if (de && sy >= 0 && sy < 480 && b.rx < 720) {
            fr[sy * 720 + b.rx] = (b.m->vout_r << 16) | (b.m->vout_g << 8) | b.m->vout_b;
            vic[sy * 720 + b.rx] = (b.m->vin_r << 16) | (b.m->vin_g << 8) | b.m->vin_b;
        }
        if (!de && pde27 && sy >= 0) { if (++sy == 480) {
            sy = -1; frames++;
            if (started && !src.empty()) {
                long dv = 0, de_ = 0, ds = 0, db = 0, cs = 0, cb = 0;
                for (int y = 0; y < 480; y++) for (int n = 0; n < 720; n++) {
                    uint32_t v = fr[y * 720 + n];
                    dv += v != vic[y * 720 + n]; de_ += v != e_exact(n, y);
                    ds += v != e_43(n, y, true); db += v != e_43(n, y, false);
                    cs += v != e_43(n + 1, y, true); cb += v != e_43(n + 1, y, false);
                }
                const char *m = dv == 0 ? "V" : de_ == 0 ? "E" : ds == 0 ? "S" : db == 0 ? "B" : "X";
                if (*m == 'X' && getenv("H2_DBG")) { int shown = 0; bool sh = ds < db;
                    for (int y = 0; y < 480 && shown < 12; y++) for (int n = 0; n < 720 && shown < 12; n++) {
                        uint32_t v = fr[y * 720 + n], w = e_43(n, y, sh);
                        if (v != w) { printf("    %s n %d y %d got %06x want %06x (n-1 %06x n+1 %06x)\n", sh ? "sharp" : "blend", n, y, v, w, e_43(n ? n - 1 : 0, y, sh), e_43(n + 1, y, sh)); shown++; } } }
                seq.push_back(m);
                if (*m == 'X') { mixed++; if (mixed < 4) printf("  frame %ld mixed: vs VIC %ld, exact %ld, sharp %ld, blend %ld\n", frames, dv, de_, ds, db); }
                if (*m == 'S') { frames_s++; ctl_s += cs; }
                if (*m == 'B') { frames_b++; ctl_b += cb; }
                if (*m == 'E') frames_e++;
                if (*m == 'V') frames_v++;
            }
        } }
        pde27 = de;
    };
    b.run_until_done(5 * FRAME25);                     // lock, VERA frame captured
    b.call([&]() { started = true; });
    b.Wr(0x7FFDF4C, 0x01); b.Rd(0x7FFDF4C, 0x01); b.idle(4 * FRAME25);   // pixel-exact
    b.Wr(0x7FFDF4C, 0x02); b.Rd(0x7FFDF4C, 0x02); b.idle(4 * FRAME25);   // 4:3 sharp
    b.Wr(0x7FFDF4C, 0x00); b.Rd(0x7FFDF4C, 0x00); b.idle(4 * FRAME25);   // 4:3 blended (default)
    b.Wr(0x7FFDF4C, 0xFF); b.Rd(0x7FFDF4C, 0x03); b.idle(2 * FRAME25);   // bits 7..2 read 0; 3 = pixel-exact
    // mid-frame switches (every 1.37 frames: different raster positions)
    const uint8_t gs[] = {2, 0, 1, 3, 0, 2, 1, 0};
    for (int i = 0; i < 8; i++) { b.Wr(0x7FFDF4C, gs[i]); if (i == 3 || i == 6) b.Wr(0x7FFDF42, 0x00); if (i == 4 || i == 7) b.Wr(0x7FFDF42, 0x01); b.idle(FRAME25 * 137 / 100); }
    b.Rd(0x7FFDF46, 0x03);
    b.run_until_done(2 * FRAME25);
    printf("geometry: %ld frames classified (", (long)seq.size());
    for (auto &x : seq) printf("%s", x.c_str());
    printf("): VIC-IV %ld, exact %ld, sharp %ld, blended %ld, mixed %ld; control (expectation one output pixel later): sharp %ld, blended %ld mismatching samples; read errors %llu\n",
           frames_v, frames_e, frames_s, frames_b, mixed, ctl_s, ctl_b, (unsigned long long)b.errors);
    int fail = mixed || frames_e < 3 || frames_s < 3 || frames_b < 3 || frames_v < 1 || ctl_s == 0 || ctl_b == 0 || b.errors || src.empty();
    printf("geometry -> %s\n", fail ? "FAIL" : "PASS");
    return fail;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::string t = argc > 1 ? argv[1] : "lock";
    int f = 0;
    if (t == "measure") f = test_lock(false, true);
    else if (t == "lock") { f += test_lock(false, false); f += test_lock(true, false); }
    else if (t == "picture") { f += test_picture(false); f += test_picture(true); }
    else if (t == "pause") f = test_pause();
    else if (t == "audio") f = test_audio(argc > 2 && !strcmp(argv[2], "pal"), argc > 3 ? argv[3] : "audio.txt", argc > 4 ? argv[4] : "tri1k");
    else if (t == "lastx") f = test_lastx();
    else if (t == "level") f = test_level(argc > 2 ? argv[2] : "nominal");
    else if (t == "ym") f = test_ym();
    else if (t == "off") f = test_off();
    else if (t == "geometry") f = test_geometry();
    printf("H2 %s %s\n", t.c_str(), f ? "FAIL" : "PASS");
    return f;
}
