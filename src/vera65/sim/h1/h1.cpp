// h1.cpp -- H1 bench of the VERA-compatible extension's CPU side (vera65_bus).
//
// Two VERA models in one binary, compared on every clk25 rising edge:
//   DUT: CPU request -> pixelclock stage -> vera65_bus -> vera_top (the RTL the core uses)
//   REF: upstream VERA v48.0.1 (iCE40 primitives as yosys models), its asynchronous bus strobes
//        driven from the DUT adapter's strobe registers (same level sequence at its synchroniser)
// The register scripts are the X16 repo's sim/vdiff scripts (scripts.inc, copied unchanged).
//
// Checks per script:
//   1. per clk25: vga r/g/b, hsync, vsync, irq_n, spi sck/mosi/ssel, audio lrck/bck/data equal;
//      every read: the DUT's read mux equals the reference's at the strobe's end, and (CPU mode)
//      the byte the CPU receives through the handshake equals it too;
//   2. monitor: every time VERA acts on a write / read (top.v do_write / do_read), the register
//      and data are those of the next access the CPU issued, in order, each exactly once, and a
//      write and a read never act in the same clock ("misdirected" otherwise);
//   3. a timing-independent fingerprint: the sequence of read values with time-dependent bits
//      removed (ISR, SCANLINE, IEN bit 6, DC_VIDEO bit 7, ACTRL, SPI) and the end state of video
//      RAM, palette and sprite attributes; compared between runs by h1_compare.py.
//
// Time unit u = 1/2400 of a 27 MHz period (15.43 ps): pixelclock 81 MHz = 800 u, CPU 40.5 MHz =
// 1600 u, 54 MHz = 1200 u, clk25 = 27 MHz x 400/429 = 25.1748 MHz = 2574 u.
//
// Modes (environment):
//   H1_MODE=cpu       CPU-paced: a MEGA65 CPU model at H1_CPU_MHZ (40 = 40.5, 54) issues each
//                     access as a slow-device request (toggle + payload, ready toggle back), with
//                     the script's per-access gap in CPU cycles (H1_GAP0=1: gap 0 everywhere)
//   H1_MODE=intrinsic the request is presented in the clk25 domain right after the previous one
//                     was accepted: the adapter's GAP alone sets the spacing (sweep / control)
//   H1_PHASE25        clk25 phase offset in u [0]
//   H1_TRACE_OUT      directory for per-script fingerprints (masked reads, end state)
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
#include <deque>
#include <set>
#include <map>
#include "verilated.h"
#include "Vref.h"
#include "Vdut.h"

double sc_time_stamp() { return 0; }
static int g_argc; static char **g_argv;

// ---------------------------------------------------------------------------------------------
// Script (same interface as x16-k325t sim/vdiff/vdiff.cpp, so scripts.inc compiles unchanged)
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

// ---------------------------------------------------------------------------------------------
struct Pins {
    uint8_t r, g, b, hs, vs, irq, sck, mosi, ss, lrck, bck, ad;
    bool operator!=(const Pins &o) const {
        return r != o.r || g != o.g || b != o.b || hs != o.hs || vs != o.vs || irq != o.irq ||
               sck != o.sck || mosi != o.mosi || ss != o.ss || lrck != o.lrck || bck != o.bck || ad != o.ad;
    }
};
static void print_pins(const char *tag, const Pins &p) {
    printf("    %s rgb=%x%x%x hs=%d vs=%d irq=%d sck=%d mosi=%d ss=%d lrck=%d bck=%d ad=%d\n", tag,
           p.r, p.g, p.b, p.hs, p.vs, p.irq, p.sck, p.mosi, p.ss, p.lrck, p.bck, p.ad);
}

struct SpiSlave {   // identical deterministic responder for both models (as vdiff)
    uint8_t miso = 1, rx = 0, tx = 0xA5, psck = 0;
    int ibit = 0, obit = 0;
    uint64_t bytes = 0;
    void step(uint8_t sck, uint8_t mosi, uint8_t ss) {
        if (ss) { ibit = 0; obit = 0; psck = sck; miso = (tx >> 7) & 1; return; }
        if (sck && !psck) {
            rx = (rx << 1) | (mosi & 1);
            if (++ibit == 8) { ibit = 0; bytes++; tx = (uint8_t)(rx * 7 + 0x3D + bytes); }
        } else if (!sck && psck) obit = (obit + 1) & 7;
        psck = sck;
        miso = (tx >> (7 - obit)) & 1;
    }
};

static uint64_t fnv(uint64_t h, uint64_t v) { for (int i = 0; i < 8; i++) { h ^= (v >> (8 * i)) & 0xff; h *= 1099511628211ULL; } return h; }

struct Access { uint8_t we, a, d; uint64_t id; };

static int run_script(Script &s, bool cpu_mode, uint64_t cpu_per, uint64_t ph25, bool gap0,
                      const char *trace_out, const char *cfg, int maxrep) {
    VerilatedContext ctx;
    ctx.commandArgs(g_argc, (const char **)g_argv);
    Vref *ref = new Vref(&ctx, "ref");
    Vdut *dut = new Vdut(&ctx, "dut");
    SpiSlave rspi, dspi;

    const uint64_t PX = 800, C25 = 2574, H25 = 1287;
    // the X16 scripts count 8 MHz CPU cycles; 800 clk25 per line = 256 cycles: 25/8 clk25 per cycle
    auto cyc_to_c25 = [](uint64_t c) { return (c * 25 + 7) / 8; };

    s.ops.insert(s.ops.begin(), Op{OP_IDLE, 0, 0, 64, ""});   // VERA's power-on counter
    uint64_t end_c25 = cyc_to_c25(s.end_cycle);

    uint64_t mism = 0, mon_err = 0, rd_err = 0, nclk = 0, nwrites = 0, nreads = 0;
    uint64_t irq_edges = 0, audio_toggles = 0, nonblack = 0;
    uint8_t pirq = 1, pad = 0;
    std::set<uint16_t> colours;
    auto report = [&](uint64_t &cnt) -> bool { return (mism + mon_err + rd_err) < (uint64_t)maxrep && (++cnt, true); };

    std::deque<Access> wq, rq;                  // issued, not yet acted on (monitor)
    std::deque<uint8_t> ref_reads;              // the reference's read value at each strobe end
    uint64_t trace_h = 1469598103934665603ULL, ntraced = 0;
    std::vector<std::string> trace_lines;
    uint8_t dcsel = 0;

    // CPU model state
    size_t pc = 0;
    uint64_t t = 0, c25 = 0, cpu_cyc = 0;
    uint64_t idle_until_c25 = 0;               // IDLE / UNTIL (VERA time)
    uint64_t gap_left = 0;                     // CPU cycles before the next access
    bool waiting = false;                      // slow access outstanding
    bool vis_pending = false;                  // toggle becomes visible at the next CPU edge
    uint8_t req_toggle = 0, desired = 0;
    Access cur{};
    uint64_t c0 = 0, acc_id = 0;
    std::map<uint64_t, uint64_t> cost_w, cost_r;   // CPU cycles per access (start edge .. proceed)
    bool proceed_next = false;                     // matched: CPU continues at the next edge
    // intrinsic mode state
    bool intr_presented = false;
    uint8_t pbus = 0;

    auto fetch_op = [&](Access &a) -> int {     // 1 = access, 0 = waiting (idle/until), -1 = done
        while (pc < s.ops.size()) {
            Op &o = s.ops[pc];
            if (o.k == OP_PPM) { pc++; continue; }
            if (o.k == OP_UNTIL) { uint64_t u = cyc_to_c25(o.n); if (c25 < u) { idle_until_c25 = u; return 0; } pc++; continue; }
            if (o.k == OP_IDLE) { idle_until_c25 = c25 + cyc_to_c25(o.n); pc++; return 0; }
            a.we = (o.k == OP_W); a.a = o.a; a.d = o.v; a.id = ++acc_id;
            gap_left = gap0 ? 0 : o.n;
            pc++;
            return 1;
        }
        return -1;
    };
    auto issue = [&](const Access &a) {
        if (a.we) { wq.push_back(a); nwrites++; if (a.a == 0x05) dcsel = (a.d >> 1) & 0x3f; }
        else { rq.push_back(a); nreads++; }
    };
    auto trace_read = [&](uint8_t reg, uint8_t v, uint8_t dcs) {
        int keep = 1; uint8_t m = 0xff;
        switch (reg) {
        case 0x06: m = 0xbf; break;                     // IEN bit 6 = scanline bit 8
        case 0x07: case 0x08: case 0x1B: case 0x1E: case 0x1F: keep = 0; break;
        case 0x09: if (dcs == 0) m = 0x7f; break;       // DC_VIDEO bit 7 = current field
        }
        if (!keep) return;
        trace_h = fnv(trace_h, ((uint64_t)reg << 16) | ((uint64_t)dcs << 8) | (v & m));
        ntraced++;
        if (trace_out) { char b[32]; snprintf(b, sizeof b, "%02x %02x %02x", reg, dcs, v & m); trace_lines.push_back(b); }
    };
    // DCSEL at the time each read acts: tracked at issue order (reads and writes are in order)
    std::deque<uint8_t> rq_dcsel;

    // ---- apply helpers
    auto ref_apply_bus = [&]() {
        uint8_t r = dut->bus_read, w = dut->bus_write;
        ref->extbus_cs_n = !(r || w);
        ref->extbus_rd_n = !r;
        ref->extbus_wr_n = !w;
        if (r) ref->extbus_a = dut->bus_a; else if (w) ref->extbus_a = dut->bus_wraddr;
        ref->extbus_d = dut->bus_wrdata;
        ref->spi_miso = rspi.miso;
    };
    auto pins_ref = [&]() -> Pins { return {ref->vga_r, ref->vga_g, ref->vga_b, ref->vga_hsync, ref->vga_vsync, ref->extbus_irq_n,
                                            ref->spi_sck, ref->spi_mosi, ref->spi_ssel_n_sd, ref->audio_lrck, ref->audio_bck, ref->audio_data}; };
    auto pins_dut = [&]() -> Pins { return {dut->vga_r, dut->vga_g, dut->vga_b, dut->vga_hsync, dut->vga_vsync, dut->extbus_irq_n,
                                            dut->spi_sck, dut->spi_mosi, dut->spi_ssel_n_sd, dut->audio_lrck, dut->audio_bck, dut->audio_data}; };

    ref->clk25 = 0; ref->extbus_cs_n = 1; ref->extbus_rd_n = 1; ref->extbus_wr_n = 1; ref->extbus_a = 0; ref->extbus_d = 0;
    ref->spi_miso = 1; ref->eval();
    dut->clk25 = 0; dut->px_clk = 0; dut->req_toggle = 0; dut->req_we = 0; dut->req_a = 0; dut->req_d = 0;
    dut->spi_miso = 1; dut->eval();

    bool done = false;
    uint64_t next25r = ph25, next25f = ph25 + H25, nextpx = 0, nextpxf = PX / 2, nextcpu = 0;
    uint64_t drain = 0;
    while (!done) {
        uint64_t tn = std::min({next25r, next25f, nextpx, nextpxf});
        if (cpu_mode) tn = std::min(tn, nextcpu);
        t = tn;
        bool r25 = (t == next25r), f25 = (t == next25f), rpx = (t == nextpx), fpx = (t == nextpxf), rcpu = cpu_mode && (t == nextcpu);

        // ---- pre-edge samples
        uint8_t pre_rdy = dut->rdy_toggle, pre_rdata = dut->rdata;
        if (r25) {
            // monitor: what VERA acts on at this edge
            if (dut->mon_do_write && dut->mon_do_read) {
                if (report(mon_err)) printf("  MONITOR: write and read act in the same clock (clk %llu)\n", (unsigned long long)nclk);
                else mon_err++;
            }
            if (dut->mon_do_write) {
                if (wq.empty()) { if (report(mon_err)) printf("  MONITOR: VERA acts on a write nobody issued (clk %llu)\n", (unsigned long long)nclk); else mon_err++; }
                else {
                    Access a = wq.front(); wq.pop_front();
                    if (dut->mon_access_addr != a.a || dut->mon_write_data != a.d) {
                        if (report(mon_err)) printf("  MONITOR: MISDIRECTED WRITE #%llu: issued reg %02x <- %02x, VERA acts on reg %02x <- %02x (clk %llu)\n",
                                                    (unsigned long long)a.id, a.a, a.d, dut->mon_access_addr, dut->mon_write_data, (unsigned long long)nclk);
                        else mon_err++;
                    }
                }
            }
            if (dut->mon_do_read && !dut->mon_do_write) {
                if (rq.empty()) { if (report(mon_err)) printf("  MONITOR: VERA acts on a read nobody issued (clk %llu)\n", (unsigned long long)nclk); else mon_err++; }
                else {
                    Access a = rq.front(); rq.pop_front();
                    if (dut->mon_access_addr != a.a) {
                        if (report(mon_err)) printf("  MONITOR: MISDIRECTED READ #%llu: issued reg %02x, VERA acts on reg %02x (clk %llu)\n",
                                                    (unsigned long long)a.id, a.a, dut->mon_access_addr, (unsigned long long)nclk);
                        else mon_err++;
                    }
                }
            }
            // read data at the strobe's end (the adapter samples here if the strobe drops now)
            if (dut->bus_read) {
                uint8_t rv = ref->extbus_d__out, dv = dut->bus_rddata;
                if (!ref->extbus_d__en) { if (report(rd_err)) printf("  REF not driving during read (clk %llu)\n", (unsigned long long)nclk); else rd_err++; }
                if (rv != dv) {
                    if (report(rd_err)) printf("  READ MUX MISMATCH reg %02x: ref %02x dut %02x (clk %llu)\n", dut->bus_a, rv, dv, (unsigned long long)nclk);
                    else rd_err++;
                }
                pbus = rv;
            }
        }

        // ---- clock edges
        uint8_t prev_read = dut->bus_read, prev_strobe = dut->bus_read | dut->bus_write;
        if (r25) { dut->clk25 = 1; next25r += C25; }
        if (f25) { dut->clk25 = 0; next25f += C25; }
        if (rpx) { dut->px_clk = 1; nextpx += PX; }
        if (fpx) { dut->px_clk = 0; nextpxf += PX; }
        dut->spi_miso = dspi.miso;
        dut->eval();
        if (r25 || f25) {
            ref->clk25 = r25 ? 1 : 0;
            ref->eval();                         // the edge with the old bus inputs
            ref_apply_bus();                     // then the strobes as the adapter drives them now
            ref->eval();
        }
        if (r25) {
            c25++; nclk++;
            if (prev_read && !dut->bus_read) {
                ref_reads.push_back(pbus);
                uint8_t dcs = rq_dcsel.empty() ? 0 : rq_dcsel.front();
                if (!rq_dcsel.empty()) rq_dcsel.pop_front();
                trace_read(dut->bus_rdaddr, pbus, dcs);
            }
            rspi.step(ref->spi_sck, ref->spi_mosi, ref->spi_ssel_n_sd);
            dspi.step(dut->spi_sck, dut->spi_mosi, dut->spi_ssel_n_sd);
            Pins a = pins_ref(), b = pins_dut();
            if (a != b) {
                if (report(mism)) { printf("  MISMATCH at clk %llu\n", (unsigned long long)nclk); print_pins("ref ", a); print_pins("dut ", b); }
                else mism++;
            }
            if (a.irq != pirq && !a.irq) irq_edges++;
            pirq = a.irq;
            if (a.ad != pad) audio_toggles++;
            pad = a.ad;
            uint16_t col = (a.r << 8) | (a.g << 4) | a.b;
            colours.insert(col); if (col) nonblack++;
        }

        // ---- bus master
        if (!cpu_mode && r25) {
            uint8_t strobe = dut->bus_read | dut->bus_write;
            if (intr_presented && strobe && !prev_strobe) intr_presented = false;   // accepted at this edge
            if (!intr_presented && c25 >= idle_until_c25) {
                Access a;
                int k = fetch_op(a);
                if (k == 1) {
                    issue(a); if (!a.we) rq_dcsel.push_back(dcsel);
                    req_toggle ^= 1;
                    dut->req_toggle = req_toggle; dut->req_we = a.we; dut->req_a = a.a; dut->req_d = a.d;
                    dut->eval();
                    intr_presented = true;
                } else if (k == -1 && c25 >= end_c25 && !dut->busy25 && wq.empty() && rq.empty()) {
                    if (++drain > 64) done = true;
                }
            }
        }
        if (cpu_mode && rcpu) {
            nextcpu += cpu_per;
            cpu_cyc++;
            if (vis_pending) {                   // the CPU's output register (slow_access_request_toggle)
                dut->req_toggle = req_toggle; dut->req_we = cur.we; dut->req_a = cur.a; dut->req_d = cur.d;
                vis_pending = false;
            }
            if (waiting) {
                if (pre_rdy == desired) {        // ready seen: proceed at the next edge
                    waiting = false; proceed_next = true;
                    uint64_t cost = cpu_cyc + 1 - c0;
                    (cur.we ? cost_w : cost_r)[cost]++;
                    if (!cur.we) {
                        uint8_t want = ref_reads.empty() ? 0xEE : ref_reads.front();
                        if (!ref_reads.empty()) ref_reads.pop_front();
                        if (pre_rdata != want) {
                            if (report(rd_err)) printf("  CPU READ MISMATCH reg %02x: cpu got %02x, ref %02x\n", cur.a, pre_rdata, want);
                            else rd_err++;
                        }
                    }
                }
            } else if (gap_left) {               // first edge after ready: the CPU continues here,
                proceed_next = false;            // so gap 0 issues the next access at this edge
                gap_left--;
            } else if (c25 >= idle_until_c25) {
                proceed_next = false;
                int k = fetch_op(cur);
                if (k == 1) {
                    issue(cur); if (!cur.we) rq_dcsel.push_back(dcsel);
                    req_toggle ^= 1; desired ^= 1;
                    vis_pending = true; waiting = true; c0 = cpu_cyc;
                } else if (k == -1 && c25 >= end_c25 && !dut->busy25 && wq.empty() && rq.empty()) {
                    if (++drain > 64) done = true;
                }
            }
            dut->eval();
        }
        if (c25 > 400000000ULL) { printf("  TIMEOUT\n"); mism++; break; }
    }
    // end: anything issued but never acted on?
    if (!wq.empty() || !rq.empty()) {
        printf("  MONITOR: %zu writes / %zu reads issued but never acted on\n", wq.size(), rq.size());
        mon_err += wq.size() + rq.size();
    }
    // end state: video RAM, palette, sprite attributes
    uint64_t es = 1469598103934665603ULL;
    for (uint32_t i = 0; i < 32768; i++) { dut->dbg_vaddr = i; dut->eval(); es = fnv(es, dut->dbg_vram); }
    for (uint32_t i = 0; i < 256; i++) { dut->dbg_paddr = i; dut->eval(); es = fnv(es, ((uint64_t)dut->dbg_pal << 32) | dut->dbg_spr); }

    auto hist = [](std::map<uint64_t, uint64_t> &m) {
        std::string s; for (auto &kv : m) { char b[48]; snprintf(b, sizeof b, " %llu:%llu", (unsigned long long)kv.first, (unsigned long long)kv.second); s += b; }
        return s.empty() ? std::string(" -") : s;
    };
    bool fail = mism || mon_err || rd_err;
    printf("%-14s %s: %llu clk25, %llu writes, %llu reads, %zu colours, %llu non-black, irq edges %llu, audio toggles %llu, "
           "fingerprint reads %llu %016llx state %016llx -> %s (pins %llu, monitor %llu, reads %llu)\n",
           s.name.c_str(), cfg, (unsigned long long)nclk, (unsigned long long)nwrites, (unsigned long long)nreads, colours.size(),
           (unsigned long long)nonblack, (unsigned long long)irq_edges, (unsigned long long)audio_toggles,
           (unsigned long long)ntraced, (unsigned long long)trace_h, (unsigned long long)es,
           fail ? "FAIL" : "PASS", (unsigned long long)mism, (unsigned long long)mon_err, (unsigned long long)rd_err);
    if (cpu_mode) printf("  cost %s write cycles:%s | read cycles:%s | %llu CPU cycles\n", s.name.c_str(), hist(cost_w).c_str(), hist(cost_r).c_str(),
                         (unsigned long long)cpu_cyc);
    if (trace_out) {
        std::string fn = std::string(trace_out) + "/" + s.name + ".reads";
        FILE *f = fopen(fn.c_str(), "w");
        if (f) { for (auto &l : trace_lines) fprintf(f, "%s\n", l.c_str()); fprintf(f, "state %016llx\n", (unsigned long long)es); fclose(f); }
    }
    fflush(stdout);
    delete ref; delete dut;
    return fail ? 1 : 0;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    g_argc = argc; g_argv = argv;
    std::vector<Script> all = make_scripts();
    const char *mode = getenv("H1_MODE") ? getenv("H1_MODE") : "cpu";
    bool cpu_mode = strcmp(mode, "intrinsic") != 0;
    int mhz = getenv("H1_CPU_MHZ") ? atoi(getenv("H1_CPU_MHZ")) : 40;
    uint64_t cpu_per = (mhz == 54) ? 1200 : 1600;
    uint64_t ph25 = getenv("H1_PHASE25") ? strtoull(getenv("H1_PHASE25"), nullptr, 0) : 0;
    bool gap0 = getenv("H1_GAP0") && atoi(getenv("H1_GAP0"));
    const char *trace_out = getenv("H1_TRACE_OUT");
    int maxrep = getenv("H1_MAXREP") ? atoi(getenv("H1_MAXREP")) : 5;
    char cfg[96];
    if (cpu_mode) snprintf(cfg, sizeof cfg, "cpu%s%s ph%llu", mhz == 54 ? "54" : "40.5", gap0 ? " gap0" : "", (unsigned long long)ph25);
    else snprintf(cfg, sizeof cfg, "intrinsic ph%llu", (unsigned long long)ph25);
    int fails = 0, runs = 0;
    for (auto &s : all) {
        bool sel = true, named = false;
        for (int i = 1; i < argc; i++) if (argv[i][0] != '+') { if (!named) sel = false; named = true; if (s.name == argv[i]) sel = true; }
        if (!sel) continue;
        runs++;
        fails += run_script(s, cpu_mode, cpu_per, ph25, gap0, trace_out, cfg, maxrep);
    }
    printf("H1 %s %s: %d of %d scripts failed\n", cfg, fails ? "FAIL" : "PASS", fails, runs);
    return fails ? 1 : 0;
}
