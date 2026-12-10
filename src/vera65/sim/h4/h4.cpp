// h4.cpp -- H4 bench of the turbo access mode: vera65_ext (dispatcher, vera65_bus, vera65_turbo, vera_top_t,
// the lock / clock gate) in the board top's surroundings as in H2 (MEGA65 CPU model issuing slow-device
// requests, the top's pixelclock copy, a slow_devices stand-in, the MEGA65 raster at clk27).
// Tests (argv[1]):
//   scripts [NAME...]  the H1 register scripts (../h1/scripts.inc, unchanged) plus h4's own (ctrl_fx,
//            burst), each through the CPU model; checks as H1: MONITOR (every VERA access acted on once,
//            in order, at the right register with the right data), read values (masked as H1) and end
//            state (VRAM, palette, sprite attributes) -> fingerprint, VERA register state -> regs hash.
//            Output lines in the H1 format (compared by h4_compare.py).  Environment:
//              H4_TURBO=1    TURBO = 1 at the start;   H4_CPU=40|54;   H4_PAL=1 PAL raster (no clock stops)
//              H4_REQ=cpu|dma  cpu: next access one CPU cycle after the ready (plus the script's gap);
//                            dma: next access in the cycle the ready is seen (no gap) -- back-to-back bound
//              H4_GAP0=1     script gaps 0;   H4_PH25=<u> clk25 phase
//              H4_TOGGLE=N   every N VERA accesses TURBO is flipped (and read back)
//              H4_DISABLE=N  every N VERA accesses the extension is switched off for a while and on again;
//                            TURBO must read 0 afterwards, then it is set again if H4_TURBO=1
//              H4_TRACE_OUT  directory for per-script read traces
//              H4_TIMEOUT    VERA clocks after which a script is stopped and failed [400,000,000]
//   reset    machine reset in the middle of turbo traffic (12 trials: queue of writes, a read waiting behind
//            writes, a write waiting for queue space); after it: TURBO 0, queue idle, VERA reset, the CPU's
//            handshake intact, video RAM = exactly the in-order prefix of the writes VERA acted on before
//            its reset, no access acted on during or after VERA's reset
//   spi      back-to-back SPIDATA writes / auto-TX reads in turbo: every one starts a transfer (none acted
//            on while the shifter is busy)
//   offread  TURBO switched off right after posted writes, then at once X16-timed: re-address and read the
//            data back (must be the new data: an X16-timed access waits until the queue is idle); STATUS
//            bit 3 must read 1 right after the writes and 0 at the end (control build VERA65_CTL_NO_IDLE_WAIT)
//   soak     a long pseudo-random access mix with TURBO toggles and no pauses (soak_script); with TURBO
//            = 0 it is the reference (TURBO writes skipped)
//   rate     throughput: H4_N writes to DATA0, then H4_N reads; H4_TURBO, H4_CPU, H4_REQ, H4_LOOP (CPU
//            cycles of other instructions per access in the cpu model)
//   pic      busy scene (two layers + 128 sprites 64x64, sprite time saturated): 3 VERA frames without
//            traffic, 3 frames while turbo rewrites VRAM bytes with their own values at the maximum rate;
//            differing samples must be 0 (control build VERA65_CTL_NO_PORTB: the bus on VERA's single port)
// Time unit u = 1/2400 of a 27 MHz period: clk27 2400, pixelclock 800, CPU 40.5 MHz 1600 / 54 MHz 1200,
// clk25 2574.
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
#include <deque>
#include <map>
#include <functional>
#include <algorithm>
#include "verilated.h"
#include "Vh4.h"

double sc_time_stamp() { return 0; }

// ---------------------------------------------------------------------------------------------
// Script (same interface as x16-k325t sim/vdiff/vdiff.cpp and H1, so scripts.inc compiles unchanged)
enum OpKind { OP_W, OP_R, OP_IDLE, OP_UNTIL, OP_PPM };
struct Op { OpKind k; uint8_t a; uint8_t v; uint32_t n; std::string name; };
struct Script {
    std::string name;
    std::vector<Op> ops;
    uint64_t end_cycle = 0;
    int gap = 3;
    uint8_t dcsel = 0, addrsel = 0;
    uint32_t rng = 1;
    uint32_t rnd() { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; }
    uint8_t rb() { return rnd() & 0xff; }
    void W(uint8_t a, uint8_t v, int g = -1) { ops.push_back({OP_W, a, v, (uint32_t)(g < 0 ? gap : g), ""}); }
    void R(uint8_t a, int g = -1) { ops.push_back({OP_R, a, 0, (uint32_t)(g < 0 ? gap : g), ""}); }
    void idle(uint32_t n) { ops.push_back({OP_IDLE, 0, 0, n, ""}); }
    void until(uint64_t c) { ops.push_back({OP_UNTIL, 0, 0, (uint32_t)c, ""}); }
    void ppm(const std::string &n) { ops.push_back({OP_PPM, 0, 0, 0, n}); }
    static uint64_t line_cycle(uint64_t frame, uint64_t line) { return (frame * 525 + line) * 256; }
    void ctrl(uint8_t dc, uint8_t sel) { dcsel = dc; addrsel = sel; W(0x05, (dc << 1) | sel); }
    void dc(uint8_t d) { ctrl(d, addrsel); }
    void addr(uint8_t sel, uint32_t a, uint8_t incr, uint8_t decr = 0, uint8_t nibinc = 0, uint8_t nib = 0) {
        if (sel != addrsel) ctrl(dcsel, sel);
        W(0x00, a & 0xff); W(0x01, (a >> 8) & 0xff);
        W(0x02, (incr << 4) | (decr << 3) | (nibinc << 2) | (nib << 1) | ((a >> 16) & 1));
    }
    void poke(uint32_t a, const std::vector<uint8_t> &d) { addr(0, a, 1); for (auto v : d) W(0x03, v); }
    void poke_rnd(uint32_t a, uint32_t n, int g = 1) { addr(0, a, 1); for (uint32_t i = 0; i < n; i++) W(0x03, rb(), g); }
    void poke_fill(uint32_t a, uint32_t n, uint8_t v, int g = 1) { addr(0, a, 1); for (uint32_t i = 0; i < n; i++) W(0x03, v, g); }
};
#include "scripts.inc"

// h4's own scripts (run through the X16-timed path too: their baseline is H4 with TURBO = 0)
static void extra_scripts(std::vector<Script> &v) {
    {   // a CTRL write switching DCSEL 0 -> 4 directly followed by an affine position write and a DATA1 read:
        // the position write is an FX access only under the new DCSEL (tests the CTRL spacing)
        Script s; s.name = "ctrl_fx"; s.rng = 777;
        s.poke_rnd(0x00000, 0x1000, 0);                  // affine map 32 x 32 (+ more) and tiles
        s.poke_rnd(0x02000, 0x1000, 0);
        s.ctrl(2, 0);
        s.W(0x09, 0x03);                                 // FX_CTRL: ADDR1 mode 3 = affine
        s.W(0x0A, (0x02000 >> 11) << 2);                 // FX_TILEBASE
        s.W(0x0B, (0x00000 >> 11) << 2 | 1);             // FX_MAPBASE, map size 32 x 32
        s.ctrl(3, 0);
        s.W(0x09, 0x53); s.W(0x0A, 0x00); s.W(0x0B, 0x21); s.W(0x0C, 0x00);   // X / Y increments
        s.ctrl(0, 1);                                    // ADDRSEL 1: ADDR1 incr 1
        s.W(0x02, 0x10);
        for (int i = 0; i < 300; i++) {
            s.ctrl(0, 1);
            s.ctrl(4, 1);                                // DCSEL 4 ...
            s.W(0x09 + (i & 3), s.rb(), 0);              // ... X / Y position write right after it
            s.R(0x04, 0); s.R(0x04, 0);                  // DATA1: affine pixels
        }
        s.ctrl(2, 0); s.W(0x09, 0x00); s.ctrl(0, 0);
        s.end_cycle = 0;
        v.push_back(s);
    }
    {   // long back-to-back bursts: plain writes, 32-bit cache writes, read-back (queue full most of the time)
        Script s; s.name = "burst"; s.rng = 888;
        s.poke_rnd(0x04000, 4096, 0);
        s.ctrl(6, 0);
        for (int r = 0x09; r <= 0x0C; r++) s.W(r, s.rb(), 0);      // cache contents
        s.ctrl(2, 0);
        s.W(0x09, 0x40, 0);                              // cache write on
        s.addr(0, 0x06000, 3);                           // incr 4
        for (int i = 0; i < 1024; i++) s.W(0x03, (i & 7) ? 0x00 : 0x5A, 0);   // nibble masks
        s.W(0x09, 0x00, 0);
        s.ctrl(0, 0);
        s.addr(0, 0x04000, 1);
        for (int i = 0; i < 512; i++) s.R(0x03, 0);
        s.addr(0, 0x06000, 1);
        for (int i = 0; i < 512; i++) s.R(0x03, 0);
        s.end_cycle = 0;
        v.push_back(s);
    }
}

// soak: H4_SOAK_N accesses (default 400,000) of a fixed-seed pseudo-random mix with no pauses (gap 0):
// DATA0 / DATA1 writes and reads, ADDR0 / ADDR1 re-addressing with random increments, CTRL (DCSEL 0..6,
// ADDRSEL), layer / display / FX register writes, register reads, and TURBO toggles (W $DF4B, offset
// $2B; skipped in the X16-timed reference run).  No ISR / IEN / IRQLINE / PCM / SPI accesses (their
// results depend on time).  The reference is the same sequence with TURBO = 0 (h4_compare.py).
static Script soak_script(uint32_t n) {
    Script s; s.name = "soak"; s.rng = 4242;
    for (uint32_t i = 0; i < n; i++) {
        uint32_t r = s.rnd() % 1000;
        if (r < 330) s.W(0x03, s.rb(), 0);
        else if (r < 430) s.W(0x04, s.rb(), 0);
        else if (r < 560) s.R(0x03, 0);
        else if (r < 660) s.R(0x04, 0);
        else if (r < 720) {                              // re-address ADDR0 / ADDR1
            uint8_t sel = s.rnd() & 1; uint32_t a = s.rnd() % 0x1F9C0;
            s.ctrl(s.dcsel, sel);
            s.W(0x00, a & 0xff, 0); s.W(0x01, (a >> 8) & 0xff, 0);
            uint8_t incr = (s.rnd() % 6) & 0x0F;           // 0, 1, 2, 4, 8, 16
            s.W(0x02, (incr << 4) | ((s.rnd() & 1) << 3) | ((a >> 16) & 1), 0);
        }
        else if (r < 770) s.ctrl((s.rnd() % 8 < 6) ? 0 : (2 + s.rnd() % 5), s.rnd() & 1);
        else if (r < 840) s.W(0x0D + s.rnd() % 14, s.rb(), 0);          // layer registers
        else if (r < 870) s.W(0x09 + s.rnd() % 4, s.rb(), 0);           // DC / FX registers ($09-$0C)
        else if (r < 930) { const uint8_t rr[] = {0x00, 0x01, 0x02, 0x05, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x14};
                            s.R(rr[s.rnd() % 10], 0); }
        else if (r < 990) s.W(0x03, 0x00, 0);                           // zero bytes (FX transparency)
        else s.W(0x2B, s.rnd() & 1, 0);                                // TURBO toggle
    }
    s.ctrl(0, 0);
    s.end_cycle = 0;
    return s;
}

static uint64_t fnv(uint64_t h, uint64_t v) { for (int i = 0; i < 8; i++) { h ^= (v >> (8 * i)) & 0xff; h *= 1099511628211ULL; } return h; }
static const uint32_t VBASE = 0x7FFDF20;

// ---------------------------------------------------------------------------------------------
// One access of the CPU model
enum { K_BUS = 0, K_DISABLE = 1 };
struct Acc {
    int kind = K_BUS;
    uint8_t we = 0; uint32_t addr = 0; uint8_t d = 0;
    int expect = -1;            // reads: expected value (-1: none)
    uint32_t gap = 0;           // CPU cycles after it (cpu model)
    uint32_t n = 0;             // K_DISABLE: CPU cycles off
    uint64_t id = 0;
    uint8_t dcs = 0;            // DCSEL when issued (read masking)
    bool vera() const { return kind == K_BUS && addr >= VBASE && addr < VBASE + 32; }
};

struct Sim {
    Vh4 *m;
    bool pal;
    uint64_t t = 0;
    const uint64_t P27 = 2400, PPX = 800, P25 = 2574; uint64_t PCPU = 1600;
    uint64_t n27 = 0, npx = 0, ncpu = 0, n25 = 0, ph25;
    int rx = 0, ry = 0;
    uint64_t c25 = 0, gated = 0, cpu_cyc = 0;
    // slow_devices stand-in + px copy + sample toggle (as H2)
    uint8_t sd_last = 0; int sd_cnt = -1;
    uint8_t px_t = 0, px_we = 0, px_wd = 0; uint32_t px_a = 0;
    uint32_t acnt = 0, cpuw = 16; uint8_t stog = 0;
    // CPU model
    bool dma = false;
    bool waiting = false, vis = false; uint8_t tog = 0, des = 0;
    Acc cur; uint64_t c0 = 0, gap_left = 0;
    uint8_t we = 0, wd = 0;
    uint64_t off_left = 0; int off_state = 0;    // K_DISABLE
    int reset_left = 0;                          // CPU cycles of machine reset still to drive
    std::function<int(Acc &)> next;              // 1 access, 0 not now, -1 done
    std::function<void(const Acc &, uint8_t, uint64_t)> on_done;   // value, cost in CPU cycles
    std::function<void(const Acc &)> on_issue;
    std::function<void()> on_vera_pre, on_vera_post, on_cpu;
    bool cpu_idle() const { return !waiting && !vis && off_state == 0 && reset_left == 0; }

    Sim(bool pal_, bool cpu54, uint64_t phase25) : pal(pal_), ph25(phase25) {
        if (cpu54) { PCPU = 1200; cpuw = 12; }
        m = new Vh4;
        m->enable_cpu = 0; m->reset_n_cpu = 0; m->eval();
        run25(3000); m->reset_n_cpu = 1; run25(3000);
        m->enable_cpu = 1;
    }
    ~Sim() { delete m; }
    void raster_out() {
        bool de = rx < 720 && ry >= 1 && ry <= (pal ? 576 : 480);
        m->vin_de = de;
        m->vin_hs = rx >= 741 && rx < 803;
        m->vin_vs = pal ? (ry >= 597 && ry < 601) : (ry >= 490 && ry < 495);
        m->vin_r = de ? (uint8_t)(rx ^ ry) : 0; m->vin_g = de ? (uint8_t)(rx + 3 * ry) : 0; m->vin_b = de ? (uint8_t)ry : 0;
    }
    void cpu_edge(uint8_t pre_rdy, uint8_t pre_rdata) {
        cpu_cyc++;
        if (reset_left > 0) {                    // gs4510 in reset: request toggle := ready, desired := ready
            reset_left--;
            m->reset_n_cpu = reset_left > 0 ? 0 : 1;
            tog = pre_rdy; des = pre_rdy; m->cpu_req_toggle = tog; m->cpu_req_addr = 0xFFFFFFF;
            waiting = false; vis = false; gap_left = 0;
            return;
        }
        if (vis) { m->cpu_req_toggle = tog; m->cpu_req_addr = cur.addr; we = cur.we; wd = cur.d; vis = false; }
        if (off_state == 1) { if (off_left) off_left--; else { m->enable_cpu = 1; off_state = 2; off_left = 8; } return; }
        if (off_state == 2) { if (off_left) off_left--; else off_state = 0; return; }
        if (waiting) {
            if (pre_rdy != des) return;
            waiting = false;
            if (on_done) on_done(cur, pre_rdata, cpu_cyc + 1 - c0);
            gap_left = cur.gap;
            if (!dma) return;
            gap_left = 0;
        } else if (gap_left) { gap_left--; return; }
        Acc a;
        int k = next ? next(a) : -1;
        if (k != 1) return;
        if (a.kind == K_DISABLE) { m->enable_cpu = 0; off_state = 1; off_left = a.n; cur = a; return; }
        cur = a; tog ^= 1; des ^= 1; vis = true; waiting = true; c0 = cpu_cyc;
        if (dma) { m->cpu_req_toggle = tog; m->cpu_req_addr = cur.addr; we = cur.we; wd = cur.d; vis = false; }
        if (on_issue) on_issue(cur);
    }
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
        uint8_t pre_rdy = m->cpu_rdy_toggle, pre_rdata = m->cpu_rdata, pre_sdreq = m->sd_req_toggle;
        bool vedge = r25 && m->p_gen;
        if (r25 && !m->p_gen) gated++;
        if (vedge && on_vera_pre) on_vera_pre();
        if (tpx) m->clk_px = (npx & 1) == 0;
        if (tcpu) m->clk_cpu = (ncpu & 1) == 0;
        if (t25) m->clk25 = (n25 & 1) == 0;
        if (r27) m->clk27 = 1;
        m->eval();
        if (r27) { m->clk27 = 0; m->eval(); if (++rx == (pal ? 864 : 858)) { rx = 0; if (++ry == (pal ? 625 : 526)) ry = 0; } raster_out(); m->eval(); }
        if (vedge) { c25++; if (on_vera_post) on_vera_post(); }
        if (rpx) {
            px_t = m->cpu_req_toggle; px_we = we; px_a = m->cpu_req_addr; px_wd = wd;
            if (pre_sdreq != sd_last && sd_cnt < 0) { sd_last = pre_sdreq; sd_cnt = 6; }
            if (sd_cnt == 0) { m->sd_rdy_toggle = sd_last; m->sd_rdata = (uint8_t)(px_a ^ 0x5A); sd_cnt = -1; }
            else if (sd_cnt > 0) sd_cnt--;
            m->px_req_toggle = px_t; m->px_req_write = px_we; m->px_req_addr = px_a; m->px_req_wdata = px_wd;
            m->eval();
        }
        if (rcpu) {
            if (acnt < 13500) acnt += cpuw; else { acnt -= 13500; stog ^= 1; m->sample_toggle = stog; }
            cpu_edge(pre_rdy, pre_rdata);
            if (on_cpu) on_cpu();
            m->eval();
        }
    }
    void run25(uint64_t n) { uint64_t e = t / P25 + n; while (t / P25 < e) step(); }
};

static int envi(const char *n, int d) { const char *v = getenv(n); return v ? atoi(v) : d; }

// ---------------------------------------------------------------------------------------------
// scripts
struct Cfg { bool turbo, cpu54, pal, dma, gap0; uint64_t ph25; int toggle, disable; const char *trace; std::string name; };

static int run_script(Script &s, const Cfg &c) {
    Sim b(c.pal, c.cpu54, c.ph25);
    b.dma = c.dma;
    // NTSC: run until the lock is established (two clock stops: the aligning one and one of 800), so the
    // stops fall into the script; the script's time (IDLE / UNTIL / end) counts VERA clocks from here
    if (!c.pal) while (b.gated < 1473 + 800) b.step();
    const uint64_t base = b.c25, gbase = b.gated;
    s.ops.insert(s.ops.begin(), Op{OP_IDLE, 0, 0, 64, ""});
    auto cyc_to_c25 = [](uint64_t x) { return (x * 25 + 7) / 8; };
    uint64_t end_c25 = cyc_to_c25(s.end_cycle);
    std::deque<Acc> pending;                     // inserted accesses (TURBO set / flips / disables)
    std::deque<Acc> mon;                         // VERA accesses issued, not yet acted on
    uint64_t mon_err = 0, rd_err = 0, nwrites = 0, nreads = 0, tacts = 0, acts = 0, nvera = 0;
    uint64_t trace_h = 1469598103934665603ULL, ntraced = 0;
    std::vector<std::string> trace_lines;
    std::map<uint64_t, uint64_t> cost_w, cost_r;
    uint8_t dcsel = 0; bool turbo_now = c.turbo;
    size_t pc = 0; uint64_t idle_until = 0, acc_id = 0;
    if (c.turbo) { Acc a; a.we = 1; a.addr = 0x7FFDF4B; a.d = 1; pending.push_back(a); }
    auto report = [&](uint64_t &cnt) { return (mon_err + rd_err) < 5 && (++cnt, true); };
    b.next = [&](Acc &a) -> int {
        if (!pending.empty()) { a = pending.front(); pending.pop_front(); a.id = ++acc_id; return 1; }
        while (pc < s.ops.size()) {
            Op &o = s.ops[pc];
            if (o.k == OP_PPM) { pc++; continue; }
            if (o.k == OP_UNTIL) { uint64_t u = base + cyc_to_c25(o.n); if (b.c25 < u) return 0; pc++; continue; }
            if (o.k == OP_IDLE) { if (!idle_until) idle_until = b.c25 + cyc_to_c25(o.n); if (b.c25 < idle_until) return 0; idle_until = 0; pc++; continue; }
            a = Acc(); a.we = (o.k == OP_W); a.addr = VBASE + o.a; a.d = o.v; a.gap = c.gap0 ? 0 : o.n; a.id = ++acc_id;
            pc++;
            if (o.a >= 0x20) { if (!c.turbo) continue; return 1; }     // extension register (soak: TURBO)
            nvera++;
            if (c.toggle && nvera % c.toggle == 0) {
                turbo_now = !turbo_now;
                Acc t; t.we = 1; t.addr = 0x7FFDF4B; t.d = turbo_now; pending.push_back(t);
                Acc r; r.addr = 0x7FFDF4B; r.expect = turbo_now; pending.push_back(r);
            }
            if (c.disable && nvera % c.disable == 0) {
                Acc d; d.kind = K_DISABLE; d.n = 20 + (nvera * 37) % 400; pending.push_back(d);
                Acc r; r.addr = 0x7FFDF4B; r.expect = 0; pending.push_back(r);
                if (c.turbo) { Acc t; t.we = 1; t.addr = 0x7FFDF4B; t.d = 1; pending.push_back(t); }
            }
            return 1;
        }
        return -1;
    };
    static long dbgid = getenv("H4_DBGID") ? atol(getenv("H4_DBGID")) : -1000;
    b.on_issue = [&](const Acc &a) {
        if (labs((long)a.id - dbgid) < 12) printf("  dbg issue #%llu %s %07X %02X cpu %llu c25 %llu turbo %d wait %d idle %d tsel %d\n", (unsigned long long)a.id,
            a.we ? "W" : "R", a.addr, a.d, (unsigned long long)b.cpu_cyc, (unsigned long long)b.c25, b.m->p_turbo, b.m->p_wait_for, b.m->p_idle, b.m->p_tsel);
        if (!a.vera()) return;
        Acc x = a; x.dcs = dcsel;
        if (a.we && (a.addr & 31) == 0x05) dcsel = (a.d >> 1) & 0x3f;
        mon.push_back(x);
        if (a.we) nwrites++; else nreads++;
    };
    auto trace_read = [&](uint8_t reg, uint8_t v, uint8_t dcs) {
        int keep = 1; uint8_t mk = 0xff;
        switch (reg) {
        case 0x06: mk = 0xbf; break;
        case 0x07: case 0x08: case 0x1B: case 0x1E: case 0x1F: keep = 0; break;
        case 0x09: if (dcs == 0) mk = 0x7f; break;
        }
        if (!keep) return;
        trace_h = fnv(trace_h, ((uint64_t)reg << 16) | ((uint64_t)dcs << 8) | (v & mk));
        ntraced++;
        if (c.trace) { char bf[32]; snprintf(bf, sizeof bf, "%02x %02x %02x", reg, dcs, v & mk); trace_lines.push_back(bf); }
    };
    std::deque<uint8_t> rd_dcs;                  // DCSEL of the issued VERA reads, in order
    b.on_done = [&](const Acc &a, uint8_t v, uint64_t cost) {
        if (a.kind != K_BUS) return;
        if (a.vera()) {
            (a.we ? cost_w : cost_r)[cost]++;
            if (!a.we) {
                // the DCSEL for masking = the one tracked at issue (stored in the monitor entry)
                trace_read(a.addr & 31, v, rd_dcs.empty() ? 0 : rd_dcs.front());
                if (!rd_dcs.empty()) rd_dcs.pop_front();
            }
        } else if (!a.we && a.expect >= 0 && v != a.expect) {
            if (report(rd_err)) printf("  READ %07X: got %02X want %02X\n", a.addr, v, a.expect); else rd_err++;
        }
    };
    auto issue_hook = b.on_issue;
    b.on_issue = [&](const Acc &a) { if (a.vera() && !a.we) rd_dcs.push_back(dcsel); issue_hook(a); };
    b.on_vera_pre = [&]() {
        if (b.m->p_tact) tacts++;
        uint8_t w = b.m->p_do_write, r = b.m->p_do_read;
        if (!w && !r) return;
        acts++;
        if (w && r) { if (report(mon_err)) printf("  MONITOR: write and read act in the same clock (clk %llu)\n", (unsigned long long)b.c25); else mon_err++; }
        if (mon.empty()) { if (report(mon_err)) printf("  MONITOR: VERA acts on an access nobody issued (clk %llu)\n", (unsigned long long)b.c25); else mon_err++; return; }
        Acc a = mon.front(); mon.pop_front();
        if (labs((long)a.id - dbgid) < 12) printf("  dbg act #%llu c25 %llu %s reg %02x <- %02x tsel %d tact %d\n", (unsigned long long)a.id, (unsigned long long)b.c25,
            w ? "W" : "R", b.m->p_access_addr, b.m->p_write_data, b.m->p_tsel, b.m->p_tact);
        bool ok = (a.we == w) && (b.m->p_access_addr == (a.addr & 31)) && (!a.we || b.m->p_write_data == a.d);
        if (!ok) {
            if (report(mon_err)) printf("  MONITOR: MISDIRECTED #%llu: issued %s reg %02x <- %02x, VERA acts %s reg %02x <- %02x (clk %llu)\n",
                (unsigned long long)a.id, a.we ? "W" : "R", a.addr & 31, a.d, w ? "W" : "R", b.m->p_access_addr, b.m->p_write_data, (unsigned long long)b.c25);
            else mon_err++;
        }
    };
    uint64_t drain = 0;
    const uint64_t tmo = getenv("H4_TIMEOUT") ? strtoull(getenv("H4_TIMEOUT"), nullptr, 0) : 400000000ULL;   // VERA clocks
    while (true) {
        b.step();
        if (pc >= s.ops.size() && pending.empty() && b.cpu_idle() && b.c25 >= base + end_c25 && mon.empty() && b.m->p_idle && !b.m->p_busy) {
            if (++drain > 2000) break;
        } else drain = 0;
        if (b.c25 > tmo) { printf("  TIMEOUT (%llu VERA clocks)\n", (unsigned long long)tmo); mon_err++; break; }
    }
    if (!mon.empty()) { printf("  MONITOR: %zu accesses issued but never acted on\n", mon.size()); mon_err += mon.size(); }
    uint64_t es = 1469598103934665603ULL;
    for (uint32_t i = 0; i < 32768; i++) { b.m->dbg_vaddr = i; b.m->eval(); es = fnv(es, b.m->dbg_vram); }
    for (uint32_t i = 0; i < 256; i++) { b.m->dbg_paddr = i; b.m->eval(); es = fnv(es, ((uint64_t)b.m->dbg_pal << 32) | b.m->dbg_spr); }
    uint64_t rh = 1469598103934665603ULL;
    for (int i = 0; i < 16; i++) rh = fnv(rh, b.m->dbg_regs[i]);
    auto hist = [](std::map<uint64_t, uint64_t> &mm) {
        std::string r; for (auto &kv : mm) { char bf[48]; snprintf(bf, sizeof bf, " %llu:%llu", (unsigned long long)kv.first, (unsigned long long)kv.second); r += bf; }
        return r.empty() ? std::string(" -") : r;
    };
    bool fail = mon_err || rd_err;
    if (c.turbo && !c.toggle && nwrites + nreads > 0 && tacts == 0) { printf("  turbo path never used\n"); fail = true; }
    if (!c.turbo && !c.toggle && tacts) { printf("  turbo path used with TURBO = 0\n"); fail = true; }
    printf("%-14s %s: %llu clk25, %llu writes, %llu reads, 0 colours, 0 non-black, irq edges 0, audio toggles 0, "
           "fingerprint reads %llu %016llx state %016llx -> %s (pins 0, monitor %llu, reads %llu)\n",
           s.name.c_str(), c.name.c_str(), (unsigned long long)(b.c25 - base), (unsigned long long)nwrites, (unsigned long long)nreads,
           (unsigned long long)ntraced, (unsigned long long)trace_h, (unsigned long long)es,
           fail ? "FAIL" : "PASS", (unsigned long long)mon_err, (unsigned long long)rd_err);
    printf("  cost %s write cycles:%s | read cycles:%s | %llu CPU cycles, turbo acts %llu of %llu\n", s.name.c_str(), hist(cost_w).c_str(), hist(cost_r).c_str(),
           (unsigned long long)b.cpu_cyc, (unsigned long long)tacts, (unsigned long long)acts);
    printf("  regs %s %016llx gated %llu time_ns %.0f\n", s.name.c_str(), (unsigned long long)rh, (unsigned long long)(b.gated - gbase), b.t * (1000.0 / 27.0) / 2400.0);
    if (c.trace) {
        std::string fn = std::string(c.trace) + "/" + s.name + ".reads";
        FILE *f = fopen(fn.c_str(), "w");
        if (f) { for (auto &l : trace_lines) fprintf(f, "%s\n", l.c_str()); fprintf(f, "state %016llx\n", (unsigned long long)es); fclose(f); }
    }
    fflush(stdout);
    return fail ? 1 : 0;
}

// ---------------------------------------------------------------------------------------------
// a list-driven run: accesses from a vector, with optional calls between them
struct Prog {
    std::vector<Acc> v; size_t pc = 0;
    std::vector<std::pair<size_t, std::function<void()>>> calls; size_t ci = 0;
    void W(uint32_t a, uint8_t d, uint32_t gap = 0) { Acc x; x.we = 1; x.addr = a; x.d = d; x.gap = gap; v.push_back(x); }
    void R(uint32_t a, int e = -1, uint32_t gap = 0) { Acc x; x.addr = a; x.expect = e; x.gap = gap; v.push_back(x); }
    void VW(int r, uint8_t d, uint32_t gap = 0) { W(VBASE + r, d, gap); }
    void VR(int r, int e = -1, uint32_t gap = 0) { R(VBASE + r, e, gap); }
    void at_here(std::function<void()> f) { calls.push_back({v.size(), f}); }
    int next(Acc &a) {
        while (ci < calls.size() && calls[ci].first == pc) { calls[ci].second(); ci++; }
        if (pc >= v.size()) return -1;
        a = v[pc++]; return 1;
    }
};

// ---------------------------------------------------------------------------------------------
static int test_reset() {
    int fails = 0;
    int only = envi("H4_TRIAL", -1);
    for (int tr = 0; tr < 12; tr++) {
        if (only >= 0 && tr != only) continue;
        bool pal = tr < 9; int type = tr % 3;
        int rlen = (tr % 2) ? 4000 : 40;                 // CPU cycles of reset
        Sim b(pal, false, 1000 + 97 * tr);
        b.dma = true;
        Prog p;
        const uint32_t BASE = 0x08000; const int N = 48;
        auto pat = [&](int i) { return (uint8_t)(((i * 37 + tr * 11) & 0xff) | 1); };
        p.W(0x7FFDF4B, 1);
        p.VW(0x05, 0x00); p.VW(0x00, BASE & 0xff); p.VW(0x01, (BASE >> 8) & 0xff); p.VW(0x02, 0x10);
        if (type == 2) { p.VW(0x05, 0x04); for (int i = 0; i < 40; i++) p.VW(0x0A, i & 0xFC); p.VW(0x05, 0x00); }
        size_t burst = p.v.size();
        for (int i = 0; i < N; i++) p.VW(0x03, pat(i));
        if (type == 1) p.VR(0x03);
        // after the reset (the CPU model resumes with these)
        size_t after = p.v.size();
        p.R(0x7FFDF4B, 0x00);
        p.VW(0x05, 0x00); p.VW(0x00, BASE & 0xff); p.VW(0x01, (BASE >> 8) & 0xff); p.VW(0x02, 0x10);
        for (int i = 0; i < N; i++) p.VR(0x03);
        p.R(0x7FFDF43);
        // reset at a CPU cycle offset after the burst started
        uint64_t burst_cyc = 0; bool fired = false; int off = (type == 1) ? 150 + 9 * tr : 5 + 13 * tr;   // type 1: near the read
        uint64_t acted_before = 0, acted_in_reset = 0, acted_after = 0, vreset_seen = 0, data_acted = 0;
        bool in_vreset = false, vreset_done = false; size_t mon_i = 0; int wf_at = -1, idle_at = -1; uint64_t last_data_c25 = 0, vreset_c25 = 0;
        std::vector<Acc> issued;
        std::vector<uint8_t> got; int status_after = -1, turbo_after = -1;
        b.next = [&](Acc &a) -> int {
            if (b.reset_left > 0) return 0;
            if (!fired && p.pc == after) return 0;           // the post-reset part waits for the reset
            if (fired && p.pc < after) p.pc = after;         // the program restarts after the reset
            // (a real reset is followed by ms of start-up code: VERA's own reset outlasts reset_n by 128 of
            // its clocks, plus up to one 800-clock stop)
            if (fired && b.cpu_cyc < burst_cyc + off + rlen + 4000) return 0;
            int k = p.next(a);
            if (k == 1 && p.pc - 1 == burst) burst_cyc = b.cpu_cyc;
            return k;
        };
        b.on_issue = [&](const Acc &a) { if (a.vera()) issued.push_back(a);
            if (fired && getenv("H4_DBG")) printf("  issue %s %07X %02X at CPU %llu rdy %d des %d\n", a.we ? "W" : "R", a.addr, a.d, (unsigned long long)b.cpu_cyc, b.m->cpu_rdy_toggle, b.des); };
        b.on_done = [&](const Acc &a, uint8_t v, uint64_t) {
            if (!fired) return;
            if (getenv("H4_DBG")) printf("  done %s %07X %02X at CPU %llu (vreset %d)\n", a.we ? "W" : "R", a.addr, v, (unsigned long long)b.cpu_cyc, b.m->p_vreset);
            if (a.addr == 0x7FFDF4B && !a.we) turbo_after = v;
            if (a.addr == 0x7FFDF43) status_after = v;
            if (a.vera() && !a.we && (a.addr & 31) == 3) got.push_back(v);
        };
        b.on_cpu = [&]() {
            if (!fired && burst_cyc && b.cpu_cyc == burst_cyc + off) { fired = true; b.reset_left = rlen; b.m->reset_n_cpu = 0; wf_at = b.m->p_wait_for; idle_at = b.m->p_idle;
                if (getenv("H4_DBG")) printf("  reset at CPU %llu: wait_for %d busy %d idle %d pc %zu after %zu burst %zu size %zu\n", (unsigned long long)b.cpu_cyc, b.m->p_wait_for, b.m->p_busy, b.m->p_idle, p.pc, after, burst, p.v.size()); }
        };
        b.on_vera_pre = [&]() {
            uint8_t w = b.m->p_do_write, r = b.m->p_do_read;
            if (b.m->p_vreset) { if (!vreset_seen) vreset_c25 = b.c25; in_vreset = true; vreset_seen++; } else if (in_vreset) { in_vreset = false; vreset_done = true; }
            if (!w && !r) return;
            if (in_vreset) { acted_in_reset++; return; }
            if (!fired || !vreset_done) {
                acted_before++;
                if (mon_i < issued.size()) { const Acc &a = issued[mon_i++]; if (a.we && (a.addr & 31) == 3 && w && b.m->p_access_addr == 3) { data_acted++; last_data_c25 = b.c25; } }
            } else acted_after++;
        };
        uint64_t guard = 0;
        while ((p.pc < p.v.size() || !b.cpu_idle() || !fired) && guard < 40000000ULL) { b.step(); guard++; }
        for (int i = 0; i < 2000; i++) b.step();
        // expectation: VRAM BASE.. = pattern for the first m bytes, 0 after (an in-order prefix), with m = the
        // number of DATA0 writes VERA acted on before its reset; a write acted on in the last 2 clocks before
        // VERA's internal reset asserts may be aborted (its VRAM write is one stage later): m - 1 allowed then
        int bad = 0, pref = 0;
        for (int i = 0; i < N && i < (int)got.size() && got[i] == pat(i); i++) pref = i + 1;
        for (int i = 0; i < N; i++) {
            uint8_t want = (i < pref) ? pat(i) : 0;
            if (i >= (int)got.size() || got[i] != want) bad++;
        }
        bool aborted_ok = vreset_seen && data_acted && vreset_c25 - last_data_c25 <= 2;
        if (!(pref == (int)data_acted || (pref + 1 == (int)data_acted && aborted_ok))) bad++;
        uint64_t post_vera = 0; for (auto &a : issued) (void)a;
        // accesses after VERA's reset: exactly the program's post-reset VERA accesses (4 + N), all X16-timed
        uint64_t post_expected = 4 + N;
        bool ok = guard < 40000000ULL && bad == 0 && acted_in_reset == 0 && turbo_after == 0 &&
                  (vreset_seen ? acted_after == post_expected : true) && got.size() == (size_t)N &&
                  status_after >= 0 && !(status_after & 0x08);
        printf("reset trial %2d (%s, type %d, reset %d CPU cycles at +%d, dispatcher wait %d, queue idle %d): VERA reset clocks %llu; DATA0 writes acted on before it %llu (last %lld clk before VERA's reset; read back prefix %d), "
               "acts in reset %llu, acts after %llu (expected %llu); read-back mismatches %d; TURBO after %d, STATUS %02X -> %s\n",
               tr, pal ? "PAL" : "NTSC", type, rlen, off, wf_at, idle_at, (unsigned long long)vreset_seen, (unsigned long long)data_acted, data_acted ? (long long)(vreset_c25 - last_data_c25) : -1LL, pref,
               (unsigned long long)acted_in_reset, (unsigned long long)acted_after, (unsigned long long)post_expected, bad, turbo_after, status_after & 0xff,
               ok ? "PASS" : "FAIL");
        if (!ok) fails++;
        (void)post_vera;
    }
    printf("reset -> %s (%d of 12 trials failed)\n", fails ? "FAIL" : "PASS", fails);
    return fails ? 1 : 0;
}

// ---------------------------------------------------------------------------------------------
static int test_spi() {
    bool turbo = envi("H4_TURBO", 1);
    Sim b(true, envi("H4_CPU", 40) == 54, 1000);
    b.dma = true;
    Prog p;
    if (turbo) p.W(0x7FFDF4B, 1);
    p.VW(0x1F, 0x01);                                    // fast, selected
    for (int i = 0; i < 32; i++) p.VW(0x1E, (uint8_t)(i * 29 + 3));
    p.VW(0x1F, 0x03);                                    // slow
    for (int i = 0; i < 4; i++) p.VW(0x1E, (uint8_t)(i + 0x40));
    p.VW(0x1F, 0x05);                                    // auto-TX, fast
    for (int i = 0; i < 16; i++) p.VR(0x1E);
    p.VW(0x1F, 0x00);
    uint64_t starts = 0, ignored = 0, acts1e = 0;
    b.next = [&](Acc &a) { return p.next(a); };
    b.on_vera_pre = [&]() {
        uint8_t w = b.m->p_do_write, r = b.m->p_do_read;
        if ((w || r) && b.m->p_access_addr == 0x1E) { acts1e++; if (b.m->p_spi_busy) ignored++; }
        if (b.m->p_spi_txstart && !b.m->p_spi_busy) starts++;
    };
    while (p.pc < p.v.size() || !b.cpu_idle()) b.step();
    for (int i = 0; i < 40000; i++) b.step();
    bool ok = starts == 52 && ignored == 0 && acts1e == 52;
    printf("spi (%s): $1E accesses acted on %llu, transfers started %llu (expected 52), acted on while busy %llu -> %s\n",
           turbo ? "turbo" : "X16-timed", (unsigned long long)acts1e, (unsigned long long)starts, (unsigned long long)ignored,
           turbo ? (ok ? "PASS" : "FAIL") : "information");
    return turbo && !ok;
}

// ---------------------------------------------------------------------------------------------
static int test_offread() {
    int fails = 0;
    for (int tr = 0; tr < 10; tr++) {
        bool c54 = tr & 1; int n = tr < 8 ? 4 + 4 * tr : (tr == 8 ? 93 : 317);    // 8, 9: long streams, 3 + n = 96 / 320 queue entries
        Sim b(tr >= 4, c54, 1000 + 131 * tr);
        b.dma = true;
        Prog p;
        const uint32_t A = 0x0C000 + 0x100 * tr;
        auto val = [&](int i) { return (uint8_t)(0x80 ^ (i * 29 + tr)); };
        p.VW(0x05, 0x00); p.VW(0x00, A & 0xff); p.VW(0x01, (A >> 8) & 0xff); p.VW(0x02, 0x10);   // X16-timed: old data
        for (int i = 0; i < n; i++) p.VW(0x03, 0x11);
        p.W(0x7FFDF4B, 1);
        p.VW(0x00, A & 0xff); p.VW(0x01, (A >> 8) & 0xff); p.VW(0x02, 0x10);
        for (int i = 0; i < n; i++) p.VW(0x03, val(i));                  // posted
        p.R(0x7FFDF43);                                                  // STATUS right after: bit 3 = 1
        p.W(0x7FFDF4B, 0);                                               // TURBO off, then at once X16-timed
        p.VW(0x00, A & 0xff); p.VW(0x01, (A >> 8) & 0xff); p.VW(0x02, 0x10);
        for (int i = 0; i < n; i++) p.VR(0x03, val(i));
        p.R(0x7FFDF43);
        int st1 = -1, st2 = -1, bad = 0, nst = 0; uint64_t tacts_after_off = 0; bool off = false;
        b.next = [&](Acc &a) { int k = p.next(a); if (k == 1 && a.addr == 0x7FFDF4B && a.d == 0 && a.we) off = true; return k; };
        b.on_done = [&](const Acc &a, uint8_t v, uint64_t) {
            if (a.addr == 0x7FFDF43) { if (nst++ == 0) st1 = v; else st2 = v; }
            if (a.vera() && !a.we && a.expect >= 0 && v != a.expect) bad++;
        };
        uint64_t mon_bad = 0;
        b.on_vera_pre = [&]() { if (off && b.m->p_tact) tacts_after_off++; if (b.m->p_do_write && b.m->p_do_read) mon_bad++; };
        while (p.pc < p.v.size() || !b.cpu_idle()) b.step();
        bool ok = bad == 0 && mon_bad == 0 && st1 >= 0 && (st1 & 0x08) && st2 >= 0 && !(st2 & 0x08);
        printf("offread trial %d (%s, cpu%s, %d writes): read-back mismatches %d, STATUS after the writes %02X, at the end %02X, "
               "turbo acts after TURBO = 0 was issued %llu -> %s\n", tr, tr >= 4 ? "PAL" : "NTSC", c54 ? "54" : "40.5", n, bad,
               st1 & 0xff, st2 & 0xff, (unsigned long long)tacts_after_off, ok ? "PASS" : "FAIL");
        if (!ok) fails++;
    }
    printf("offread -> %s (%d of 10 trials failed)\n", fails ? "FAIL" : "PASS", fails);
    return fails ? 1 : 0;
}

// ---------------------------------------------------------------------------------------------
static int test_rate() {
    bool turbo = envi("H4_TURBO", 1), c54 = envi("H4_CPU", 40) == 54;
    int loop = envi("H4_LOOP", 0), N = envi("H4_N", 4096);
    Sim b(envi("H4_PAL", 0), c54, 1000);
    b.dma = getenv("H4_REQ") && !strcmp(getenv("H4_REQ"), "dma");
    Prog p;
    if (turbo) p.W(0x7FFDF4B, 1);
    p.VW(0x05, 0x00); p.VW(0x00, 0x00); p.VW(0x01, 0x00); p.VW(0x02, 0x10);
    size_t w0 = p.v.size();
    for (int i = 0; i < N; i++) p.VW(0x03, (uint8_t)(i * 7 + 1), loop);
    size_t w1 = p.v.size();
    p.VW(0x00, 0x00); p.VW(0x01, 0x00); p.VW(0x02, 0x10);
    size_t r0 = p.v.size();
    for (int i = 0; i < N; i++) p.VR(0x03, (uint8_t)(i * 7 + 1), loop);
    size_t r1 = p.v.size();
    uint64_t t_w0 = 0, t_w1 = 0, t_r0 = 0, t_r1 = 0, v_w0 = 0, v_w1 = 0; uint64_t nact = 0, rd_bad = 0;
    size_t done_i = 0;
    b.next = [&](Acc &a) { int k = p.next(a); if (k == 1 && p.pc - 1 == w0) t_w0 = b.t; if (k == 1 && p.pc - 1 == r0) t_r0 = b.t; return k; };
    b.on_done = [&](const Acc &a, uint8_t v, uint64_t) {
        done_i++;
        if (done_i == w1) t_w1 = b.t;
        if (done_i == r1) t_r1 = b.t;
        if (!a.we && a.expect >= 0 && v != a.expect) rd_bad++;
    };
    b.on_vera_pre = [&]() {
        if (b.m->p_do_write && b.m->p_access_addr == 3) { nact++; if (nact == 1) v_w0 = b.t; if (nact == (uint64_t)N) v_w1 = b.t; }
    };
    while (p.pc < p.v.size() || !b.cpu_idle()) b.step();
    auto ns = [](uint64_t u) { return u * (1000.0 / 27.0) / 2400.0; };
    double tw = ns(t_w1 - t_w0), tr = ns(t_r1 - t_r0), tv = ns(v_w1 - v_w0);
    printf("rate %s cpu%s %s loop %d: %d writes CPU side %.1f ns each = %.2f MB/s, VERA side %.2f clk25 per write = %.2f MB/s; "
           "%d reads %.1f ns each = %.2f MB/s, read errors %llu; clock stops %llu clk25\n",
           turbo ? "turbo" : "X16-timed", c54 ? "54" : "40.5", b.dma ? "dma" : "cpu", loop, N, tw / N, N * 1000.0 / tw,
           tv / (N - 1) / (2574 * (1000.0 / 27.0) / 2400.0), (N - 1) * 1000.0 / tv, N, tr / N, N * 1000.0 / tr,
           (unsigned long long)rd_bad, (unsigned long long)b.gated);
    return rd_bad ? 1 : 0;
}

// ---------------------------------------------------------------------------------------------
static int test_pic() {
    Sim b(envi("H4_PAL", 0), envi("H4_CPU", 54) == 54, 1000);
    b.dma = true;
    std::vector<uint8_t> vram(0x20000, 0);
    uint32_t rng = 12345;
    auto rnd = [&]() { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; };
    Prog p;
    p.W(0x7FFDF4B, 1);                                   // setup through the turbo path (same resulting state)
    auto addr0 = [&](uint32_t a, uint8_t incr) { p.VW(0x05, 0x00); p.VW(0x00, a & 0xff); p.VW(0x01, (a >> 8) & 0xff); p.VW(0x02, (incr << 4) | ((a >> 16) & 1)); };
    p.VW(0x09, 0x01);
    addr0(0, 1);
    for (uint32_t i = 0; i < 0x1F9C0; i++) { uint8_t v = rnd() & 0xff; if ((rnd() & 7) == 0) v = 0; vram[i] = v; p.VW(0x03, v); }
    addr0(0x1FA00, 1);
    for (int i = 0; i < 512; i++) p.VW(0x03, rnd() & 0xff);
    addr0(0x1FC00, 1);
    for (int i = 0; i < 128; i++) {
        uint32_t data = (rnd() & 0x1FFFF) >> 5;
        int x = (i % 16) * 40, y = 100 + (i / 16) * 6;
        p.VW(0x03, data & 0xff); p.VW(0x03, 0x80 | ((data >> 8) & 0x0F));
        p.VW(0x03, x & 0xff); p.VW(0x03, x >> 8); p.VW(0x03, y & 0xff); p.VW(0x03, y >> 8);
        p.VW(0x03, 0x0C | (rnd() & 3)); p.VW(0x03, 0xF0);
    }
    p.VW(0x0D, 0x07); p.VW(0x0E, 0x00); p.VW(0x0F, 0x01); p.VW(0x10, 0); p.VW(0x11, 0); p.VW(0x12, 0); p.VW(0x13, 0);
    p.VW(0x14, 0x62); p.VW(0x15, 0x40); p.VW(0x16, 0x80); p.VW(0x17, 3); p.VW(0x18, 0); p.VW(0x19, 5); p.VW(0x1A, 0);
    p.VW(0x0A, 128); p.VW(0x0B, 128); p.VW(0x0C, 0x00);
    p.VW(0x09, 0x71);
    const uint32_t T_LEN = 0x10000;
    int phase = 0;                                       // 0 setup, 1 frames without traffic, 2 traffic, 3 done
    uint32_t tpos = 0; int tstage = 0; uint64_t twrites = 0, tw_t0 = 0, tw_t1 = 0, tw_c0 = 0, tw_c1 = 0, rnd_clk = 0, tsel_clk = 0, cap_clk = 0;
    b.next = [&](Acc &a) -> int {
        if (phase == 0) { int k = p.next(a); if (k == -1) return 0; return k; }
        if (phase != 2) return 0;
        a = Acc();
        a.we = 1;
        if (tstage == 0) { a.addr = VBASE + 0x05; a.d = 0; }
        else if (tstage == 1) { a.addr = VBASE + 0x00; a.d = tpos & 0xff; }
        else if (tstage == 2) { a.addr = VBASE + 0x01; a.d = (tpos >> 8) & 0xff; }
        else if (tstage == 3) { a.addr = VBASE + 0x02; a.d = 0x10 | ((tpos >> 16) & 1); }
        else { a.addr = VBASE + 0x03; a.d = vram[tpos]; tpos++; twrites++; if (tpos == T_LEN) { tpos = 0; tstage = -1; } }
        tstage = tstage < 4 ? tstage + 1 : 4;
        if (tstage == 0) tstage = 0;
        return 1;
    };
    // capture: VERA frames (vr, vg, vb, vde) on its edges, from a vsync rise; 420,000 clocks each
    const uint64_t FR = 420000;
    std::vector<uint16_t> ref, cur; int capturing = 0, fcount = 0; uint8_t pvs = 0; uint64_t fpos = 0; int frames_done = 0;
    uint64_t diff = 0, diff_frames = 0; std::vector<uint64_t> fdiff;
    b.on_vera_post = [&]() {
        uint8_t vs = b.m->p_vvs;
        bool rise = vs && !pvs; pvs = vs;
        if (rise && phase >= 1 && phase <= 2 && !capturing) { if (++fcount >= 2) { capturing = 1; fpos = 0; cur.assign(FR, 0); } }
        if (capturing) {
            cur[fpos++] = (b.m->p_vr << 8) | (b.m->p_vg << 4) | b.m->p_vb | (b.m->p_vde << 12) | (b.m->p_vvs << 13);
            if (phase == 2) { cap_clk++; if (b.m->p_rnd_req) rnd_clk++; if (b.m->p_tsel) tsel_clk++; }
            if (fpos == FR) {
                capturing = 0; frames_done++;
                if (phase == 1) { if (ref.empty()) ref = cur; else { uint64_t d = 0; for (uint64_t i = 0; i < FR; i++) d += ref[i] != cur[i]; if (d) printf("  reference frames differ: %llu\n", (unsigned long long)d); } }
                else { uint64_t d = 0; for (uint64_t i = 0; i < FR; i++) d += ref[i] != cur[i]; fdiff.push_back(d); diff += d; if (d) diff_frames++; }
                if (phase == 1 && frames_done == 3) { phase = 2; fcount = 0; frames_done = 0; }
                else if (phase == 2 && frames_done == 3) phase = 3;
            }
        }
    };
    b.on_vera_pre = [&]() {
        if (phase == 2 && b.m->p_do_write && b.m->p_access_addr == 3) { if (!tw_c0) { tw_c0 = b.c25; tw_t0 = b.t; } tw_c1 = b.c25; tw_t1 = b.t; }
    };
    b.on_cpu = [&]() { if (phase == 0 && p.pc >= p.v.size() && b.cpu_idle() && b.m->p_idle) phase = 1; };
    while (phase != 3) { b.step(); if (b.c25 > 30000000ULL) { printf("  TIMEOUT\n"); break; } }
    uint64_t dt = tw_t1 - tw_t0;
    double ns = dt * (1000.0 / 27.0) / 2400.0;
    printf("pic: traffic %llu DATA0 writes, %.2f MB/s (%.2f clk25 per write at VERA); during the 3 captured frames: renderer request clocks %llu, turbo engine owns the bus %llu of %llu clocks\n",
           (unsigned long long)twrites, ns > 0 ? (twrites - 1) * 1000.0 / ns : 0.0, (tw_c1 - tw_c0) / (double)(twrites ? twrites - 1 : 1),
           (unsigned long long)rnd_clk, (unsigned long long)tsel_clk, (unsigned long long)cap_clk);
    printf("pic: frames with traffic vs without: differing samples");
    for (auto d : fdiff) printf(" %llu", (unsigned long long)d);
    printf(" (total %llu) -> %s\n", (unsigned long long)diff, (diff == 0 && fdiff.size() == 3 && twrites > 100000) ? "PASS" : "FAIL");
    return !(diff == 0 && fdiff.size() == 3 && twrites > 100000);
}

// ---------------------------------------------------------------------------------------------
int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::string t = argc > 1 ? argv[1] : "scripts";
    int f = 0;
    if (t == "reset") f = test_reset();
    else if (t == "spi") f = test_spi();
    else if (t == "rate") f = test_rate();
    else if (t == "offread") f = test_offread();
    else if (t == "pic") f = test_pic();
    else if (t == "scripts" || t == "soak") {
        std::vector<Script> all;
        if (t == "soak") all.push_back(soak_script(envi("H4_SOAK_N", 400000)));
        else { all = make_scripts(); extra_scripts(all); }
        Cfg c;
        c.turbo = envi("H4_TURBO", 0); c.cpu54 = envi("H4_CPU", 40) == 54; c.pal = envi("H4_PAL", 0);
        c.dma = getenv("H4_REQ") && !strcmp(getenv("H4_REQ"), "dma"); c.gap0 = envi("H4_GAP0", 0);
        c.ph25 = envi("H4_PH25", 1000); c.toggle = envi("H4_TOGGLE", 0); c.disable = envi("H4_DISABLE", 0);
        c.trace = getenv("H4_TRACE_OUT");
        char cfg[128];
        snprintf(cfg, sizeof cfg, "cpu%s %s%s ph%llu%s%s%s", c.cpu54 ? "54" : "40.5", c.dma ? "dma" : "cpu", c.gap0 ? " gap0" : "",
                 (unsigned long long)c.ph25, c.turbo ? " turbo" : "", c.pal ? " pal" : " gate",
                 c.toggle ? " toggle" : (c.disable ? " disable" : ""));
        c.name = cfg;
        int runs = 0;
        for (auto &s : all) {
            bool sel = true, named = false;
            for (int i = 2; i < argc; i++) if (argv[i][0] != '+') { if (!named) sel = false; named = true; if (s.name == argv[i]) sel = true; }
            if (!sel) continue;
            runs++;
            f += run_script(s, c);
        }
        printf("H4 %s %s: %d of %d scripts failed\n", cfg, f ? "FAIL" : "PASS", f, runs);
        return f ? 1 : 0;
    }
    printf("H4 %s %s\n", t.c_str(), f ? "FAIL" : "PASS");
    return f;
}
