//--------------------------------------------------------------------------//
// ap040_island.v - Megamiga, October 2026 (branch cpu040, EXPERIMENTAL)    //
//                                                                          //
// The AP68040 pipelined core on its own clock (clk_cpu), behind one        //
// request queue to the 28 MHz bus (clk). On the CPU side the core's        //
// 32-bit master port (AP040_BUS16 = 0) and the MMU's table-walk port share //
// the queue, an asynchronous FIFO (Gray-coded pointers); the bus side runs //
// each entry through ap040_bus16_adapter as TG68K-style 16-bit cycles (the //
// same bus contract as the core's own BUS16 mode), back to back, and       //
// answers a read with a toggle. A write is acknowledged to the core as     //
// soon as it is queued (WRITE_BUF = 1, a write buffer like the 68040's own //
// - this bus never answers with an error, so nothing is lost); reads queue //
// behind the writes before them, so the order of all accesses is kept. The core runs free (clock enable 1): a cache hit  //
// costs no bus clock at all, and only a miss or an uncached access waits   //
// for the 28 MHz bus.                                                      //
//                                                                          //
// Crossings (constrained in CORE.xdc by the clocks, see the cpu040 entry   //
// in doc/developers/history.md):                                           //
//   CPU -> bus  request FIFO: Gray write pointer (2 FF), entries written   //
//               before the pointer moves                                   //
//   bus -> CPU  FIFO read pointer (Gray, 2 FF)                             //
//   bus -> CPU  answer toggle (2 FF) + read data (held until next request) //
//   bus -> CPU  snoop toggle (2 FF) + address (held until the next snoop:  //
//               the chipset writes at most every 4 bus clocks)             //
//   bus -> CPU  ipl, reset, cache windows (2 FF; static or level)          //
//   CPU -> bus  cacr, vbr, nresetout, cache maintenance (2 FF; levels)     //
//                                                                          //
// The bus never answers with an error here: a timeout (the wrapper's       //
// watchdog) completes the access with all ones, as the 68020 path does,   //
// except for a table walk, which gets walker_berr.                         //
//                                                                          //
// FASTRAM = 1: the Fast RAM port. An entry for the Zorro II or Zorro III   //
// RAM that fits one aligned long (and every line fill: the core's fill     //
// channel, which serves exactly those windows) goes to the SDRAM           //
// controller as one 32-bit access or one 16-byte line read (fp_*, toggle   //
// handshake, sdram_ctrl.v) instead of through the 16-bit adapter. Fills    //
// queue like everything else, so a fill never overtakes a buffered write.  //
// The answer to a fill is the whole line (128 bits, held like the read     //
// data). Everything else, misaligned accesses to Fast RAM included, takes  //
// the adapter as before.                                                   //
//                                                                          //
// IDE data stream (Megamiga 0.7): while the sector engine serves a READ,   //
// ide_board.vhd sends the words of the current sector ahead (ids_*, bus    //
// clock) into a 32-word FIFO on the CPU side, without counting them as     //
// read. A word or aligned long read of the data register (RIPPLE data      //
// window or Gayle $DA0000) is then answered from that FIFO in the CPU      //
// clock, and a posted "consume" entry in the request queue tells the board //
// how many words were taken (ids_cons), in order with everything else, so  //
// a status read or a command afterwards sees the board as if the words had //
// been read on the bus. Every other entry for the board (any register,     //
// ROM, a data read the FIFO cannot answer) makes the words already sent    //
// stale: both sides count those entries (c_kn when queued, b_kn when       //
// started), a word carries b_kn of the clock the board chose it, and the   //
// CPU side takes only words whose tag equals c_kn (stale ones are dropped  //
// at the head). The board restarts its read-ahead at its own read pointer  //
// with every bus cycle, and gets no ids_rdy while such an entry runs. The  //
// RESET instruction (nresetout) drops all words.                          //
//--------------------------------------------------------------------------//

`include "ap040_defs.svh"

module ap040_island
#(
	// the core's speed-ups (ap040_pipe_tg68k_compat), 0 = off; MinimigAGA_TC64
	// ships all of them on but COPYBACK (which it uses only for its DDR3 board)
	parameter POST_STORES = 0,
	parameter STORE_BUF   = 0,
	parameter FWD         = 0,
	parameter RAS         = 0,
	parameter PRECISE     = 0,
	parameter SB_MMU      = 0,
	parameter BTFN        = 0,
	parameter LDX         = 0,
	parameter BTB         = 0,   // MegaMac M8 round 2 (2026-12-04): the fetch unit's branch target buffer (ap040_inst_fetch.v)
	parameter BP          = 1,   // MegaMac M9 bp (2026-12-12): the branch direction predictor (ap040_inst_fetch.v BP; CPU040_OPTS bit 10); on in every bench by default
	parameter BP_GH       = 8,   // ... its global history bits hashed into the index (0 = bimodal; 8 = the board: the alternating and period patterns of bp.s)
	parameter BP_NT       = 1,   // MegaMac bp (2026-12-13): the not-taken GUESS (CPU040_OPTS bit 11); on in the benches, OFF on the board (main.vhd 1983) until the disk-driver failure is understood
	// MegaMac 2026-10-26: 1 = a longword at 2 mod 4 (and a word at an odd address) is
	// split into pieces the cache serves and the store buffer posts (ap040_pipe_bcu
	// MISPLIT); 0 = it goes to the bus as a whole, unposted and uncached. Mac OS keeps
	// its stack word-aligned, so every stack push and pop was such an access.
	// 2026-10-30 (MISLINE): with 1 only a line-crossing access is split now; one inside
	// its 16-byte line is one access the data cache serves from two words.
	parameter MISPLIT     = 0,      // 2 = reads only (a bisection setting; the FP hang of 2026-10-26 was ap040_ea_fetch's, not the split's)
	// copyback for the Zorro RAM pages the MMU (or a TTR) marks CM = 01; needs POST_STORES
	parameter COPYBACK    = 0,
	// MegaMac M8 round 5 (st-acc, 2026-12-06): a store a clock - the data cache takes the next
	// store in the PASS clock of one that merged, the bus unit issues on the accept. On by default
	// in this, MegaMac's island (mac_bus.v and every bench get it); 0 = the two-clock chain.
	parameter ST_ACC      = 1,
	// MegaMac M8 round 5 (walloc, 2026-12-06): the data cache allocates a copyback store's line on
	// a miss (fetch, merge, dirty) instead of draining the store to the island. 0 = drain, 1 = every
	// miss, 2 = the second touch of a line (2026-12-07: 1 cost Speedometer's Sieve a third).
	parameter WALLOC      = 2,
	// MegaMac 2026-12-11 (l1-size): the size of each first-level cache (instruction, data) in KB:
	// 4 (64 sets, as lifted), 8 or 16 (256 sets, 4 KB a way - the index stays inside the page).
	// The Quake replay of 2026-12-08 (CORE/quake/README.md) put 16 KB at 12 % of a frame.
	parameter L1_KB       = 4,
	parameter ICOH        = 1,   // MegaMac 2026-12-27 (icoh): the coherent instruction bank (ap040_cache.v ICOH; CPU040_OPTS bit 12); on in every bench
	// MegaMac M8 (if-room, 2026-12-07): 0 = the fetch request ignores EA-fetch's redirect-soon hold
	// (the data answer reached IF's registers through it). Tried and withdrawn the same evening:
	// tb_dmastress "2 +dma+irq" hung at $BA1C with an interrupt pending (a fetch started in the gap
	// clock is not as harmless as fdrop makes it look); pipe.s gained nothing from it either. 1.
	parameter IF_SOON     = 0,   // (2026-12-25, the clock round) 0: the gap-clock hold is off - it carried a Bcc's
	                             // resolution (EX's flags) into the fetch request, 429 of the band's paths; dmastress green
	// MegaMac M8 round 5, item B (rdq2, 2026-12-06): two reads in flight - the next read issues
	// while one is outstanding (the next instruction's early read in an LDX dispatch clock, a
	// MOVEM's next register, CMPM's second load), answered in order. 0 = one read at a time.
	parameter RDQ         = 1,
	// 1: writes are acknowledged when queued (see above); 0: when done
	parameter WRITE_BUF   = 0,
	// 1: Fast RAM accesses and line fills through the fp_* port (see above)
	parameter FASTRAM     = 0,
	// MegaMac 2026-10-21: 1 = the Macintosh address map (see ap040_pipe_tg68k_compat
	// AP040_MACBUS): RAM $00000000-$03FFFFFF flat onto the SDRAM from byte 1 MB on, the
	// 1 MB ROM ($4xxxxxxx, and at 0 while mac_overlay) in the first MB of the SDRAM. The
	// cache_* window inputs are ignored then (the wrapper ties them 0).
	parameter MACBUS      = 0,
	// MegaMac 2026-10-25: 1 = a second-level cache in block RAM in front of the fill
	// channel (ap040_l2.v), 2^L2_IDX lines of 16 bytes; needs FASTRAM and MACBUS
	parameter L2          = 0,
	parameter L2_IDX      = 15
)
(
	input             clk_cpu,
	input             clk,
	input             nreset,       // clk domain, active low

	// bus side (clk): TG68K-shaped, completed by clkena_in like TG68K
	input             clkena_in,
	input             berr,         // the wrapper's watchdog
	input      [15:0] data_in,
	output     [31:0] addr_out,
	output     [15:0] data_write,
	output            nwr,
	output            nuds,
	output            nlds,
	output      [1:0] busstate,
	output            longword,

	input       [2:0] ipl,
	input             snoop_stb,    // a chipset write to Chip RAM, this clock
	input      [31:0] snoop_addr,
	// MegaMac 2026-10-28 (sonic-coh): a DMA agent's coherency request, bus clock: dc_req
	// toggles with dc_we/dc_addr (the Macintosh address of the longword it is about to
	// access) held; dc_ack toggles back once the core's data cache has pushed the line
	// if it held it dirty, every store the push queued has reached the fast port, and
	// (for a write) the line is invalidated in the L1 and the L2. The agent then runs its
	// SDRAM access. The CPU may dirty the line again in between - the window a real
	// 68040's snoop (sink) does not have; the SONIC's descriptor fields are disjoint
	// from the driver's, so the race is theoretical there.
	input             dc_req,
	input             dc_we,
	input      [31:0] dc_addr,
	output reg        dc_ack,
	// MegaMac 2026-11-14 (blit-sweep): vinv_req toggles (bus clock) when the blitter has
	// finished a command; vinv_ack toggles back once the core's data cache has dropped
	// every VRAM line it held (the blitter wrote behind them), ~130 core clocks
	input             vinv_req,
	output            vinv_ack,
	input             cache_z2_ena,
	input       [7:0] cache_z3_base0,
	input             cache_z3_ena0,
	input       [6:0] cache_z3_base1,   // Megamiga 0.7: the 32 MB Zorro III board, A31..A25
	input             cache_z3_ena1,
	input      [31:0] mac_bases,        // MegaMac M4: the djMEMC bank bases (mac_rammap.v), clk domain
	input             cache_rom_ena,  // the core caches the Kickstart ROM
	input             cache_slow_ena, // the core caches the Slow RAM
	output reg        mac_overlay,    // MegaMac: the ROM answers at 0: set by reset, cleared by the
	                                  // first access to $4xxxxxxx (bus clock; the wrapper uses it too)

	// the Fast RAM port (FASTRAM = 1), toggle handshake; the controller's clock is
	// 4x this one from the same MMCM, so both directions are synchronous paths
	output reg        fp_req,
	output reg        fp_we,
	output reg        fp_line,
	output reg        fp_walk,      // MegaMac 2026-10-26: this request is a table walk (the counters)
	output     [31:0] l2_hits,      // MegaMac: L2 hits so far (bus clock, from a Gray-coded count)
	//output reg [24:2] fp_addr,      // SDRAM long address (bank 24:23)
	output reg [25:2] fp_addr,      // SDRAM long address (bank 24:23, 25 = column bit 9)
	output reg  [3:0] fp_be,        // [3] = the byte at the long's address
	output reg [31:0] fp_wdata,
	output reg [95:0] fp_wline,     // MegaMac 2026-12-24 (lat3): a line write's longwords 1..3 (fp_line with fp_we)
	// MegaMac 2026-10-27: the VRAM window's accesses (e_mvram) use the same data lines but
	// their own request/ack toggles and a 32-bit answer, so mac_sdram's request register
	// stays untouched (a combinational split of fp_req glitched its 113 MHz sampler)
	output reg        fpv_req,
	input             fpv_ack,
	input      [31:0] fpv_rdata,
	input     [127:0] fpv_rline,    // MegaMac 2026-10-27 (vramwt): a VRAM line fill's answer
	// MegaMac 2026-10-28 (vramff): a VRAM write is fire-and-forget - popped with this
	// one-clock strobe (the data lines valid in the same clock, nothing to wait for),
	// so the next entry pops in the next clock; fpv_wfull holds such a pop while the
	// adapter's queue is nearly full (it may take two more strobes after raising it)
	output reg        fpv_wr,
	input             fpv_wfull,
	input     [127:0] fp_rdata,
	input             fp_ack,

	// the IDE data stream (bus clock, ide_board.vhd, see above); ide_win = cpu_wrapper's
	// {gayle_on, ide_configured, ide_base[7:1]} (levels, static while the stream runs)
	input       [8:0] ide_win,
	output            ids_rdy,      // the board may choose a word this clock
	input             ids_we,       // the word chosen in the clock before
	input      [15:0] ids_data,
	input             ids_last,     // ... is the last of its sector
	output reg  [1:0] ids_cons,     // words the CPU took (one clock)

	output reg        nresetout,
	output reg [31:0] cacr_out,
	output reg [31:0] vbr_out,
	// MegaMac 2026-10-22: the core's debug view for the access trace (clk_cpu domain):
	// the PC of the last retired instruction and the halted flag (double fault)
	output     [31:0] dbg_pc,
	output            dbg_halted,
	output     [15:0] dbg_sr,       // MegaMac 2026-12-22 (irq-dbg): the SR and the interrupt-entry terms (clk_cpu)
	output     [15:0] dbg_irq,
	output     [15:0] dbg_hlt,      // MegaMac 2026-12-26 (hlt-dbg): why the core halted, the faulting address, the frame's SP
	output     [31:0] dbg_hlt_a,    // (static once halted; clk_cpu)
	output     [31:0] dbg_hlt_sp,
	output     [31:0] dbg_hlt_fa,   // (hlt-dbg2) the exception in progress at the halt: address, SSW word,
	output     [31:0] dbg_hlt_ss,   // and the MMU's URP, SRP, TC, DTT0, DTT1 (live registers)
	output     [31:0] dbg_mmu_urp,
	output     [31:0] dbg_mmu_srp,
	output     [31:0] dbg_mmu_tc,
	output     [31:0] dbg_mmu_dtt0,
	output     [31:0] dbg_mmu_dtt1,
	output            dbg_ret,       // MegaMac 2026-12-23 (ret-ring): an instruction retired this clock (clk_cpu), its PC
	output     [31:0] dbg_ret_pc,
	output     [15:0] dbg_perf,      // MegaMac 2026-12-27 (perf): the performance counters' events (clk_cpu; the compat's
	                                 // bits with 13 = an L2 lookup judged, 14 = it hit)
	output reg        cache_maint
);

//--------------------------------------------------------------------------
// CPU side
//--------------------------------------------------------------------------
(* ASYNC_REG = "TRUE" *) reg [1:0] c_rst_s;
always @(posedge clk_cpu) c_rst_s <= {c_rst_s[0], nreset};
wire c_nreset = c_rst_s[1];

(* ASYNC_REG = "TRUE" *) reg [2:0] c_ipl_s0, c_ipl_s1;
(* ASYNC_REG = "TRUE" *) reg [1:0] c_ack_s;
(* ASYNC_REG = "TRUE" *) reg [1:0] c_snp_s;
//(* ASYNC_REG = "TRUE" *) reg [11:0] c_win_s0, c_win_s1;
(* ASYNC_REG = "TRUE" *) reg [19:0] c_win_s0, c_win_s1;   // Megamiga 0.7: + [19:12] window 1
(* ASYNC_REG = "TRUE" *) reg  [8:0] c_ide_s0, c_ide_s1;
(* ASYNC_REG = "TRUE" *) reg [31:0] c_mb_s0, c_mb_s1;      // MegaMac: the bank bases (quasi-static)
reg        c_ack_p, c_snp_p;
always @(posedge clk_cpu) begin
	c_ipl_s0 <= ipl;            c_ipl_s1 <= c_ipl_s0;
	//c_win_s0 <= {cache_rom_ena, cache_slow_ena, cache_z2_ena, cache_z3_ena0, cache_z3_base0};
	c_win_s0 <= {cache_z3_ena1, cache_z3_base1,
	             cache_rom_ena, cache_slow_ena, cache_z2_ena, cache_z3_ena0, cache_z3_base0};
	c_win_s1 <= c_win_s0;
	c_ide_s0 <= ide_win;        c_ide_s1 <= c_ide_s0;
	c_mb_s0  <= mac_bases;      c_mb_s1  <= c_mb_s0;
end

wire        m_req, m_write, m_instr;
wire  [1:0] m_size;
wire [31:0] m_addr, m_wdata;
wire  [2:0] m_fc;
// MegaMac 2026-10-30 (move16line): a LINE store from the cache (MOVE16's destination
// line written through: m_line with m_wdata = longword 0, m_wline = 1..3) is unrolled
// into four queue entries, one a clock (c_lk counts them), and acknowledged with the
// fourth - the bus side, the SDRAM / VRAM ports and the L2 see four longword writes
wire        m_line;
wire [95:0] m_wline;
reg   [1:0] c_lk;
wire        m_ln    = m_line && m_write;
wire [31:0] mq_addr = m_addr + {28'd0, c_lk, 2'b00};
wire [31:0] mq_wdat = (c_lk == 2'd0) ? m_wdata : (c_lk == 2'd1) ? m_wline[95:64] :
                      (c_lk == 2'd2) ? m_wline[63:32] : m_wline[31:0];
reg         m_ack;
reg  [31:0] m_rdata;
wire        wk_req, wk_we;
wire [31:0] wk_addr, wk_wdat;
reg         wk_ack, wk_berr;
reg  [31:0] wk_data;
wire [31:0] c_cacr, c_vbr;
wire [255:0] c_dbgs;                       // MegaMac: debug_status, [31:0] = the WB-stage PC
wire [127:0] c_dbgs2;                      // (hlt-dbg2) {hlt_fa, hlt_ss, urp, srp}
wire [95:0]  c_dbgm;                       // (hlt-dbg2) {tc, dtt0, dtt1}
assign dbg_pc = c_dbgs[31:0];
assign dbg_sr  = c_dbgs[47:32];   // (irq-dbg)
assign dbg_irq = c_dbgs[63:48];
assign dbg_hlt = c_dbgs[175:160]; assign dbg_hlt_a = c_dbgs[159:128]; assign dbg_hlt_sp = c_dbgs[127:96];   // (hlt-dbg)
assign dbg_hlt_fa = c_dbgs2[127:96]; assign dbg_hlt_ss = c_dbgs2[95:64];                                   // (hlt-dbg2)
assign dbg_mmu_urp = c_dbgs2[63:32]; assign dbg_mmu_srp = c_dbgs2[31:0];
assign dbg_mmu_tc = c_dbgm[95:64]; assign dbg_mmu_dtt0 = c_dbgm[63:32]; assign dbg_mmu_dtt1 = c_dbgm[31:0];
wire        c_resetout, c_maint;
wire        f_req;                        // the fill channel (FASTRAM = 1)
wire [31:4] f_addr;
reg         f_ack;                        // held until the core drops f_req
reg [127:0] f_data;

// MegaMac 2026-10-25: the second-level cache (ap040_l2.v) in front of the fill channel:
// a fill looks the line up first (3 clocks on a hit); a miss goes to the queue as before
// and its answer is allocated - unless a store to that line was queued meanwhile
// (l2_poison: the SDRAM's answer may predate the store), or the ROM overlay is on
// (lines read at $0000xxxx then are ROM, not RAM). Stores update a present line
// (write-through); the cache holds the island back while a store is in work (l2_srdy).
reg          l2_look;                     // a lookup runs
reg          l2_miss;                     // it missed: the fill takes the queue
// MegaMac 2026-12-05 (M8 round 3, walk-l2): the page-table walker's READS look the L2 up too
// (its writes updated it already, l2_swe). A hit answers the walker in 3 clocks with the
// line's longword; a miss queues the walker's read as a LINE fill (the walk bit and the fill
// bit both set: the bus side reads the line, the answer allocates it), so the next walk
// through the same descriptors hits. Before: every descriptor read went to the SDRAM
// (~30 CPU clocks each, ~90 a walk), and StuffIt's unstuff made 250,000 walks a second.
reg          wl_look;                     // the walker's lookup runs
reg          wl_miss;                     // it missed (or could not look): the queue
reg          wl_ln;                       // ... as a line fill (else the plain longword read)
reg    [1:0] c_wlw;                       // the queued walker read's longword in its line
reg          c_wln;                       // ... and whether it is a line read
function [31:0] lw128(input [127:0] l, input [1:0] k);   // longword k of a line (bits 127..120 = the first byte)
	lw128 = l >> (32 * (3 - k));
endfunction
wire         l2_done, l2_hit, l2_ready, l2_srdy;
wire         l2_quiet;                    // (lat3) no store in flight in the L2: lookups and allocations wait for it
wire [127:0] l2_rdata;
reg          l2_pend;                     // a queued fill waits for its line
reg  [31:4]  l2_paddr;
reg          l2_poison;
reg          l2_alloc;
reg  [31:4]  l2_aaddr;
reg [127:0]  l2_adata;
reg          l2_swe;
reg          l2_inv;                      // MegaMac 2026-10-28 (sonic): a DMA write - drop its line
reg  [31:4]  l2_iaddr;
reg  [31:0]  l2_saddr, l2_sdata;
reg   [1:0]  l2_ssize;
(* ASYNC_REG = "TRUE" *) reg [1:0] c_ovl_s;  // mac_overlay into the CPU clock
wire         l2_blk = c_ovl_s[1];
// MegaMac 2026-10-30 (move16line): the next-line PREFETCH. A fill that goes to the SDRAM
// (the L2 missed) and follows the previous one in sequence (its line is the last one's
// + 1) queues a second fill, of the line after it, right behind itself: a "prefetch"
// entry the bus side answers on its own toggle (b_pf_t / b_pfdata), which the CPU side
// allocates into the L2 - unless a store or a DMA write hit the line meanwhile (pf_poison,
// as l2_poison for a fill), or the ROM overlay is on. One prefetch is in flight at a time
// (pf_pend); a fill that misses the L2 while its own line is the one being prefetched
// waits for it (the lookup is repeated) instead of fetching the line a second time. A
// sequential copy (MOVE16's source) thus finds every line but the first in the L2:
// tb_move16's cold RAM -> VRAM pass.
reg          pf_req;                      // armed: queue the prefetch entry
reg          pf_pend;                     // queued, its answer not here yet
reg  [31:4]  pf_paddr;
reg          pf_poison;
reg          pf_alloc;                    // the answer is here: allocate when port A is free
reg [31:4]   pf_last;                     // the line of the last fill that went to the queue
reg          pf_last_v;
(* ASYNC_REG = "TRUE" *) reg [1:0] c_pf_s;
reg          c_pf_p;
wire         b_pf_t;                      // bus side: toggles once per prefetch answer
wire [127:0] b_pfdata_w;                  // ... its line, held since the toggle
function l2_ram(input [31:0] a); l2_ram = (a[31:26] == 6'd0); endfunction                        // RAM: stores update
function l2_ok(input [31:4] a);  l2_ok  = (a[31:26] == 6'd0) || (a[31:20] == 12'h400); endfunction  // RAM, ROM: fills

// the request queue: 8 entries of {board, consume, prefetch, piece, answer, walk, fill, write, instr,
// size, fc, addr, wdata}; QE = the entry without the three flags in front
// (lat3, 2026-12-24: "piece" = a longword of an unrolled line store, which one its addr[3:2];
// the bus side coalesces the four pieces of a RAM line into one fast-port line write)
// (MegaMac 2026-10-30 (move16line): "prefetch" = a line fill for the L2 only, answered on
// its own toggle, see the prefetch below)
localparam QE = 1 + 1 + 1 + 1 + 1 + 1 + 2 + 3 + 32 + 32;
localparam QW = 3 + QE;
reg  [QW-1:0] q_mem [0:7];
reg     [3:0] c_wp, c_wpg;                // write pointer, binary and Gray
(* ASYNC_REG = "TRUE" *) reg [3:0] c_rpg_s0, c_rpg_s1;   // the bus side's read pointer (Gray)
reg     [3:0] b_rp, b_rpg;            // the bus side's read pointer (bus clock)
function [3:0] bin2gray(input [3:0] b); bin2gray = b ^ (b >> 1); endfunction
wire    [3:0] c_wp1  = c_wp + 4'd1;
wire          c_full = (bin2gray(c_wp) == {~c_rpg_s1[3:2], c_rpg_s1[1:0]});
wire [QE-1:0] pf_ent = {1'b0, 1'b0, 1'b0, 1'b1, 1'b0, 1'b0, `AP040_SZ_L, 3'd5, {pf_paddr, 4'd0}, 32'd0};   // (move16line) the prefetch: a fill, no answer on the main channel

reg         c_busy, c_walk, c_fill;       // waiting for a read's answer
// MegaMac (sonic-coh): the coherency request in the CPU clock
(* ASYNC_REG = "TRUE" *) reg [1:0] c_dc_s;
reg         c_dc_p;
reg   [1:0] c_dc_st;                      // 0 idle, 1 the cache looks the line up, 2 done (snoop for a write)
reg         c_dc_we;
reg  [31:0] c_dc_addr;
reg         c_dc_pend;                    // to the compat: cache_dma_pend
wire        c_dc_wait;                    // from the compat
reg         c_dc_done_t;                  // toggles to the bus side
reg   [3:0] c_dc_mark;                    // (lat3) the write pointer at the toggle: the entries the agent waits for
// MegaMac (blit-sweep): the VRAM sweep request in the CPU clock
(* ASYNC_REG = "TRUE" *) reg [1:0] c_vi_s;
reg         c_vi_p, c_vi_pend, c_vi_done_t;
wire        c_vi_done;
wire        b_ack_t;                      // bus side: toggles once per answer
wire [127:0] b_rdata;                     // a line for a fill, else bits 31:0
wire        b_err;
reg         c_snp_stb;
reg  [31:0] c_snp_addr;
wire        b_snp_t;
wire [31:0] b_snp_addr;

// a request to queue: the walker first, then a fill. An entry wants an answer
// unless it is a write and WRITE_BUF is set; then it is acknowledged when queued.
// (lat3) a line store's pieces stay contiguous in the queue: once its first piece is pushed, the
// walker and the fill wait for the other three (the bus side coalesces the four behind piece 0;
// a walker entry between them would be swallowed as a piece - a deadlock - and the line written
// with its words). The island keeps presenting the line store until all four are pushed (c_lk).
wire        ln_busy = m_ln && (c_lk != 2'd0);
wire        n_walk  = !ln_busy && wk_req && (wk_we || L2 == 0 || wl_miss);     // (walk-l2: a read after its lookup missed)
// MegaMac 2026-12-12 (lat2): the L2's verdict used in ITS clock - a hit is the fill's answer at once
// (l2_hitnow -> fill_ack/fill_data below, no f_ack register), a miss pushes its entry in the same clock
// (l2_missnow in n_fill, n_go) instead of through the l2_miss register
wire        l2_hitnow  = L2 != 0 && l2_look && l2_done && l2_hit;
wire        l2_missnow = L2 != 0 && l2_look && l2_done && !l2_hit && f_req &&
                         !((pf_pend || pf_alloc) && f_addr == pf_paddr && !pf_poison);
wire        n_fill  = !ln_busy && !wk_req && f_req && FASTRAM != 0 && (L2 == 0 || l2_miss || l2_missnow);   // MegaMac: after the L2 missed
// MegaMac 2026-12-12 (lat2, item 3): a prefetch's line arriving for the fill that waits on it IS the
// fill's answer - handed over in the arrival clock (fill_ack/fill_data below), allocated into the L2
// as before; the stream's next prefetch is armed at that allocation (pf_cont), since the L2 hit that
// armed it before no longer happens. Before: the running lookup finished, the allocation, a fresh
// lookup (a hit), f_ack: 13 clocks between the line's arrival and the answer.
wire        pf_arr    = (c_pf_s[1] != c_pf_p);
wire        pf_hitnow = L2 != 0 && pf_arr && f_req && FASTRAM != 0 && !wk_req && f_addr == pf_paddr &&
                        !pf_poison && !l2_blk && !c_busy && !f_ack && !l2_hitnow;
reg         pf_cont;
wire        n_write = n_walk ? wk_we : !n_fill && m_write;
wire        n_ans   = !(n_write && WRITE_BUF != 0);
wire        n_wln   = n_walk && !wk_we && L2 != 0 && wl_ln;                        // (walk-l2) the walker's read as a line fill
wire [QE-1:0] n_ent = n_wln  ? {1'b0, 1'b1, 1'b1, 1'b1, 1'b0, 1'b0, `AP040_SZ_L, 3'd5, {wk_addr[31:4], 4'd0}, 32'd0}
                    : n_walk ? {1'b0, n_ans, 1'b1, 1'b0, wk_we, 1'b0, `AP040_SZ_L, 3'd5, wk_addr, wk_wdat}
                    : n_fill ? {1'b0, 1'b1, 1'b0, 1'b1, 1'b0, 1'b0, `AP040_SZ_L, 3'd5, f_addr, 4'd0, 32'd0}
                             : {m_ln, n_ans, 1'b0, 1'b0, m_write, m_instr, m_size, m_fc, mq_addr, mq_wdat};   // (move16line: longword c_lk of a line; lat3: marked as its piece)

// the IDE data stream, CPU side (see the header). w = {gayle_on, ide_configured, ide_base[7:1]}
function is_board(input [31:0] a, input [8:0] w);
	is_board = !a[31:24] && ((w[7] && a[23:17] == w[6:0]) ||
	                         (w[8] && (a[23:16] == 8'hDA || a[23:12] == 12'hDE1)));
endfunction
// the data register: RIPPLE offset $1000-$11FF, Gayle $DA0000 (A13 and A11..A5 ignored)
function is_data(input [31:0] a, input [8:0] w);
	is_data = !a[31:24] && ((w[7] && a[23:17] == w[6:0] && a[16:9] == 8'h08) ||
	                        (w[8] && a[23:16] == 8'hDA && a[15:14] == 2'b00 && !a[12] && a[4:2] == 3'b000));
endfunction
localparam SL = 5;                            // log2 of the FIFO depth
reg  [24:0] s_mem [0:(1 << SL) - 1];          // {tag, last, word}, written by the bus side
reg  [SL:0] s_rp;                             // the CPU side's read pointer (binary)
reg  [SL:0] s_rpg;                            // ... Gray, for the bus side
(* ASYNC_REG = "TRUE" *) reg [SL:0] s_wpg_s0, s_wpg_s1;   // the bus side's write pointer (Gray)
reg  [SL:0] s_wpb;                            // ... binary, a clock later (shorter paths)
reg   [7:0] c_kn;                             // board entries queued (not answered from the FIFO)
reg  [SL:0] s_wp, s_wpg;                      // the bus side's write pointer, binary and Gray
function [SL:0] gray2bin(input [SL:0] g);
	integer i;
	begin
		gray2bin[SL] = g[SL];
		for (i = SL - 1; i >= 0; i = i - 1) gray2bin[i] = gray2bin[i + 1] ^ g[i];
	end
endfunction
function [SL:0] bin2gray_s(input [SL:0] b); bin2gray_s = b ^ (b >> 1); endfunction
wire [SL:0] s_cnt  = s_wpb - s_rp;
wire [24:0] s_h0   = s_mem[s_rp[SL-1:0]];
wire [24:0] s_h1   = s_mem[s_rp[SL-1:0] + 1'd1];
wire        s_ok0  = s_cnt != 0 && s_h0[24:17] == c_kn;
wire        s_ok1  = s_cnt[SL:1] != 0 && s_h1[24:17] == c_kn && !s_h0[16];
wire        s_stale = s_cnt != 0 && (s_h0[24:17] != c_kn || !c_resetout);
// the next request can be answered from the FIFO
wire        n_dl   = m_size == `AP040_SZ_L;
wire        n_hit  = !wk_req && !(f_req && FASTRAM != 0) && m_req && !m_write && !m_instr && c_resetout &&
                     is_data(m_addr, c_ide_s1) && s_ok0 &&
                     ((n_dl && m_addr[1:0] == 2'b00 && s_ok1) || (m_size == `AP040_SZ_W && !m_addr[0]));
wire        n_board = n_walk ? is_board(wk_addr, c_ide_s1) : !n_fill && is_board(m_addr, c_ide_s1);

// MegaMac 2026-10-26: L2 hits, counted in the CPU clock, Gray-coded across to the bus clock
// (a count that moves by one per clock crosses exactly in Gray code)
reg  [31:0] l2h_cnt = 32'd0;
wire [31:0] l2h_gray = l2h_cnt ^ (l2h_cnt >> 1);
(* ASYNC_REG = "TRUE" *) reg [31:0] l2h_s0, l2h_s1;
function [31:0] gray2bin32(input [31:0] g);
	integer i;
	begin
		gray2bin32[31] = g[31];
		for (i = 30; i >= 0; i = i - 1) gray2bin32[i] = gray2bin32[i + 1] ^ g[i];
	end
endfunction
assign l2_hits = gray2bin32(l2h_s1);
always @(posedge clk_cpu) if (L2 != 0 && l2_look && l2_done && l2_hit) l2h_cnt <= l2h_cnt + 1'b1;
// (perf, 2026-12-27) the counters' events: the compat's (registered there), with the L2's lookups
// and hits in 13/14 - registered here too (l2_hit is combinational on the RAM's outputs since lat2)
wire [15:0] c_dbgperf;
reg   [1:0] pf_l2_q = 2'd0;
always @(posedge clk_cpu) pf_l2_q <= {(L2 != 0) && l2_look && l2_done && l2_hit, (L2 != 0) && l2_look && l2_done};
assign dbg_perf = {c_dbgperf[15], pf_l2_q, c_dbgperf[12:0]};
always @(posedge clk) begin
	l2h_s0 <= l2h_gray;
	l2h_s1 <= l2h_s0;
end

// MegaMac: the L2's view of the request at hand (after every declaration it uses)
// (walk-l2: n_walk, not wk_req - a walker read whose lookup is pending leaves the queue to the
// core, and a CPU store pushed then must update ITS line, not the walker's: the first run wrote a
// store's data into the root descriptor's L2 line, pipe3.s)
wire [31:0]  l2_waddr = n_walk ? wk_addr : mq_addr;                                               // the store on its way to the queue (move16line: the line's longword)
wire  [2:0]  l2_wn    = n_walk ? 3'd4 : (m_size == `AP040_SZ_B) ? 3'd1 : (m_size == `AP040_SZ_W) ? 3'd2 : 3'd4;
wire [31:4]  l2_wline2 = l2_waddr[31:4] + 1'b1;
wire         l2_wcross = ({1'b0, l2_waddr[3:0]} + {2'b0, l2_wn}) > 5'd16;
wire         l2_whits  = l2_pend && (l2_waddr[31:4] == l2_paddr || (l2_wcross && l2_wline2 == l2_paddr));
wire         pf_whits  = (pf_req || pf_pend || pf_alloc) && (l2_waddr[31:4] == pf_paddr || (l2_wcross && l2_wline2 == pf_paddr));   // (move16line)
// the normal request chain's push (declared ahead of the always block that uses it)
wire         n_go      = !c_busy && !m_ack && !wk_ack && !wk_berr && !f_ack &&
                         (n_walk || n_fill || m_req) && !c_full &&                 // (walk-l2: n_walk, not wk_req - a walker read waiting for its lookup pushed a phantom entry)
                         (L2 == 0 || ((l2_look == 0 || l2_missnow) && wl_look == 0)) &&     // MegaMac: not while the L2 looks a fill (or the walker's read) up (lat2: unless it misses in this clock)
                         (L2 == 0 || !n_write || n_board || l2_srdy);   // MegaMac: the L2 takes a store first (lat3: one a clock)
// (MegaMac 2026-10-31 (l2-store-pace): "takes a store first" means l2_srdy AND no store handed
// over in the last clock - the L2 sees that store (s_we) only now, its s_rdy still says idle,
// and a second store in this clock would be dropped on the floor: the L2's state machine is
// in its tag read then. Ordinary stores never came two clocks apart (the cache's drain needs
// more), but move16line's unrolled line store does: longword 1 of every line store to a line
// the L2 held went missing, the L2 answered later fills with the old longword, and the ROM's
// loaded SCSI driver was garbage (M5-move16line-R6 / M5-trapcc-R6 never booted;
// CORE/sim/mac/move16_asm/pfstress.s check 5 reproduces it in the second turn).)
// (a lookup waits until every store before it has reached the cache: l2_srdy, !l2_swe -
// the first L2 build bombed the Mac with error 97, a fill read a line while a store to it
// was still in the cache's pipeline, 2026-10-25)
wire         l2_go    = L2 != 0 && !l2_look && !l2_miss && !l2_alloc && f_req && FASTRAM != 0 && !wk_req &&
                        !c_busy && !f_ack && !m_ack && !wk_ack && !wk_berr && l2_ready && !l2_blk && l2_ok(f_addr) &&
                        l2_quiet &&                               // (lat3: no store in flight)
                        !pf_alloc;                // (move16line) an answered prefetch allocates first (port A; a fill waiting for that line looked up for ever otherwise)
// (walk-l2) the walker's read: the same rules, the walker ahead of a fill (as in the queue)
wire         wl_go    = L2 != 0 && !l2_look && !wl_look && !wl_miss && !l2_alloc && wk_req && !wk_we &&
                        !c_busy && !f_ack && !m_ack && !wk_ack && !wk_berr && l2_ready && !l2_blk && l2_ok(wk_addr[31:4]) &&
                        l2_quiet && !pf_alloc;

always @(posedge clk_cpu) begin
	c_ack_s  <= {c_ack_s[0], b_ack_t};
	c_snp_s  <= {c_snp_s[0], b_snp_t};
	c_dc_s   <= {c_dc_s[0], dc_req};
	c_vi_s   <= {c_vi_s[0], vinv_req};    // MegaMac (blit-sweep)
	c_pf_s   <= {c_pf_s[0], b_pf_t};
	c_ovl_s  <= {c_ovl_s[0], mac_overlay};
	c_rpg_s0 <= b_rpg;
	c_rpg_s1 <= c_rpg_s0;
	s_wpg_s0 <= s_wpg;
	s_wpg_s1 <= s_wpg_s0;
	s_wpb    <= gray2bin(s_wpg_s1);
	if (!c_nreset) begin
		s_rp    <= 0;
		s_rpg   <= 0;
		c_kn    <= 0;
		c_busy  <= 0;
		c_walk  <= 0;
		c_fill  <= 0;
		f_ack   <= 0;
		c_wp    <= 0;
		c_wpg   <= 0;
		c_ack_p <= c_ack_s[1];
		c_snp_p <= c_snp_s[1];
		m_ack   <= 0;
		wk_ack  <= 0;
		wk_berr <= 0;
		c_snp_stb <= 0;
		l2_look   <= 0;
		l2_miss   <= 0;
		wl_look   <= 0; wl_miss <= 0; wl_ln <= 0; c_wlw <= 0; c_wln <= 0;   // (walk-l2)
		l2_pend   <= 0;
		l2_poison <= 0;
		l2_alloc  <= 0;
		l2_swe    <= 0;
		l2_inv    <= 0;
		c_dc_p    <= c_dc_s[1];
		c_dc_st   <= 0;
		c_dc_pend <= 0;
		c_dc_done_t <= 0;
		c_vi_p    <= c_vi_s[1];
		c_vi_pend <= 0;
		c_vi_done_t <= 0;
		c_lk      <= 0;
		pf_req <= 0; pf_pend <= 0; pf_poison <= 0; pf_alloc <= 0; pf_last_v <= 0; pf_cont <= 0;
		c_pf_p <= c_pf_s[1];
	end
	else begin
		m_ack     <= 0;
		wk_ack    <= 0;
		wk_berr   <= 0;
		c_snp_stb <= 0;
		l2_alloc  <= 0;
		l2_swe    <= 0;
		l2_inv    <= 0;
		// MegaMac: the L2 lookup of a fill
		if (L2 != 0) begin
			if (l2_go) l2_look <= 1;
			else if (!l2_look && !l2_miss && f_req && FASTRAM != 0 && !wk_req && !c_busy && !f_ack &&
			         !m_ack && !wk_ack && !wk_berr && !l2_alloc && l2_quiet &&
			         !(l2_ready && !l2_blk && l2_ok(f_addr)))
				l2_miss <= 1;                     // not cacheable (or not ready): the queue
			// (walk-l2) the walker's read
			if (wl_go) wl_look <= 1;
			else if (!wl_look && !wl_miss && wk_req && !wk_we && !c_busy && !f_ack &&
			         !m_ack && !wk_ack && !wk_berr && !l2_alloc && l2_quiet && !l2_look &&
			         !(l2_ready && !l2_blk && l2_ok(wk_addr[31:4]))) begin
				wl_miss <= 1; wl_ln <= 0;         // not cacheable (or not ready): the plain read
			end
			if (wl_look && l2_done) begin
				wl_look <= 0;
				if (l2_hit) begin
					wk_data <= lw128(l2_rdata, wk_addr[3:2]);
					wk_ack  <= 1;
				end
				else if (!((pf_pend || pf_alloc) && wk_addr[31:4] == pf_paddr && !pf_poison)) begin
					wl_miss <= 1; wl_ln <= 1;     // the line, allocated with its answer (not while a prefetch of it is on its way)
				end
			end
			if (l2_look && l2_done) begin
				l2_look <= 0;
				if (l2_hit) begin
					// (lat2: the line is handed over in this clock - l2_hitnow - not registered)
					// (move16line) the hit is the line the last prefetch brought: the
					// stream goes on, the next line is prefetched
					if (f_addr == pf_paddr && !pf_pend && !pf_alloc && !pf_req &&
					    l2_ready && !l2_blk && l2_ok(f_addr + 1'b1)) begin
						pf_req    <= 1;
						pf_paddr  <= f_addr + 1'b1;
						pf_poison <= 0;
					end
				end
				else if (!((pf_pend || pf_alloc) && f_addr == pf_paddr && !pf_poison))
					l2_miss <= !(n_go && n_fill);  // (move16line: not while this line's prefetch is on its way - look again) (lat2: pushed in this clock = no flag)
			end
		end
		c_ack_p   <= c_ack_s[1];
		c_snp_p   <= c_snp_s[1];
		c_pf_p    <= c_pf_s[1];
		// (move16line) the prefetch's answer: allocate it when port A is free (no lookup
		// in flight, no fill answer allocating in this clock), unless it was poisoned
		if (c_pf_s[1] != c_pf_p) begin
			pf_pend  <= 0;
			pf_alloc <= !pf_poison && !l2_blk;
			if (pf_hitnow) begin               // (lat2) the waiting fill takes the line now
				l2_look <= 0;                  // a lookup of it in flight is abandoned (its verdict is ignored: l2_look = 0)
				pf_cont <= 1;
			end
		end
		// MegaMac 2026-11-05 (l2-alloc-race): ... and not while the L2's store machine is at work
		// (l2_srdy, !l2_swe - the rule a lookup already keeps). A store reads the tag of its index in
		// one clock and writes its bytes in the next; a prefetched line allocated into that index in
		// between was written over by the store - the tag it had hit was the EVICTED line's (the
		// store's own, an alias of the prefetched one), the bytes landed in the new line: the L2 then
		// answered fills of that line with another line's bytes, for good (CORE/sim/mac/run_stale.sh,
		// l2s6 p302: a stack push inside a code line; on the board a 2-mod-4 longword of Speedometer's
		// in the low-memory line $9E0). A fill's own allocation never meets a store: nothing is queued
		// while its answer is outstanding (c_busy).
		// (lat3) ... and not in a clock that pushes a store: the allocation's tag write (next clock,
		// port A) would meet that store's tag read (next clock, port B) on one index - the read
		// returns the old tag, the store's bytes miss the new line, and the L2 holds a stale line.
		// Before the pipeline the store's tag read came a clock later and saw the new tag.
		if (pf_alloc && !l2_look && !l2_go && !l2_alloc && l2_quiet && !(n_go && n_write && !n_board) &&
		    !(c_busy && c_fill && c_ack_s[1] != c_ack_p)) begin
			pf_alloc <= 0;
			if (!pf_poison && !l2_blk) begin
				l2_alloc <= 1;
				l2_aaddr <= pf_paddr;
				l2_adata <= b_pfdata_w;
			end
			// (lat2) the line was handed to a fill: the stream goes on from here (the next line)
			if (pf_cont) begin
				pf_cont <= 0;
				if (!pf_req && l2_ready && !l2_blk && l2_ok(pf_paddr + 1'b1)) begin
					pf_req    <= 1;
					pf_paddr  <= pf_paddr + 1'b1;
					pf_poison <= 0;
				end
			end
		end
		if (s_stale) begin                     // a stale word at the head: drop it
			s_rp  <= s_rp + 1'd1;
			s_rpg <= bin2gray_s(s_rp + 1'd1);
		end
		if (!f_req) f_ack <= 0;                // the core has taken its line
		if (c_snp_s[1] != c_snp_p) begin
			c_snp_stb  <= 1;
			c_snp_addr <= b_snp_addr;    // held by the bus side since its toggle
			// MegaMac (sonic): the L2 line too, and a fill on its way to that line is poisoned
			l2_inv     <= 1;
			l2_iaddr   <= b_snp_addr[31:4];
			if (l2_pend && b_snp_addr[31:4] == l2_paddr) l2_poison <= 1;
			if ((pf_pend || pf_alloc) && b_snp_addr[31:4] == pf_paddr) pf_poison <= 1;   // (move16line)
		end
		// MegaMac (blit-sweep): the blitter is done - the data cache drops its VRAM lines
		c_vi_p <= c_vi_s[1];
		if (c_vi_s[1] != c_vi_p) c_vi_pend <= 1;
		else if (c_vi_pend && c_vi_done) begin
			c_vi_pend   <= 0;
			c_vi_done_t <= ~c_vi_done_t;
		end
		// MegaMac (sonic-coh): a DMA agent's coherency request - the cache pushes the line
		// if dirty (the compat's wk_* port), then a write's line is invalidated like a
		// chipset write, then the bus side is told (it waits for the queue to drain)
		c_dc_p <= c_dc_s[1];
		case (c_dc_st)
			2'd0: if (c_dc_s[1] != c_dc_p) begin
				c_dc_we   <= dc_we;          // held by the agent while its request is open
				c_dc_addr <= dc_addr;
				c_dc_pend <= 1;
				c_dc_st   <= 2'd1;
			end
			2'd1: if (c_dc_pend && !c_dc_wait) begin
				c_dc_pend <= 0;
				c_dc_st   <= 2'd2;
			end
			default: if (!(c_snp_s[1] != c_snp_p)) begin   // (the chipset snoop above has the port this clock)
				if (c_dc_we) begin
					c_snp_stb  <= 1;
					c_snp_addr <= c_dc_addr;
					l2_inv     <= 1;
					l2_iaddr   <= c_dc_addr[31:4];
					if (l2_pend && c_dc_addr[31:4] == l2_paddr) l2_poison <= 1;
					if ((pf_pend || pf_alloc) && c_dc_addr[31:4] == pf_paddr) pf_poison <= 1;   // (move16line)
				end
				c_dc_done_t <= ~c_dc_done_t;
				c_dc_mark   <= c_wp;              // (lat3) every entry queued so far (the line's push among them)
				c_dc_st     <= 2'd0;
			end
		endcase
		if (c_busy) begin
			if (c_ack_s[1] != c_ack_p) begin
				c_busy <= 0;
				if (c_walk) begin
					wk_data <= c_wln ? lw128(b_rdata, c_wlw) : b_rdata[31:0];   // (walk-l2: the line's longword)
					wk_ack  <= ~b_err;
					wk_berr <= b_err;
					if (L2 != 0 && c_wln && l2_pend && !l2_poison && !l2_blk && !b_err) begin   // (walk-l2) the line into the L2
						l2_alloc <= 1;
						l2_aaddr <= l2_paddr;
						l2_adata <= b_rdata;
					end
					if (c_wln) l2_pend <= 0;
				end
				else if (c_fill) begin
					f_data  <= b_rdata;
					f_ack   <= 1;
					if (L2 != 0 && l2_pend && !l2_poison && !l2_blk && !b_err) begin   // MegaMac: the line into the L2
						l2_alloc <= 1;
						l2_aaddr <= l2_paddr;
						l2_adata <= b_rdata;
					end
					l2_pend <= 0;
				end
				else begin
					m_rdata <= b_rdata[31:0];
					m_ack   <= 1;
				end
			end
		end
		// a new request; not in the clock of an answer, whose requester only
		// drops its request at the edge that consumes the answer
		else if (n_go) begin
			c_wp  <= c_wp1;
			c_wpg <= bin2gray(c_wp1);
			if (n_hit) begin
				// a data register read from the stream FIFO (s_stale is 0: the head is
				// current); the board learns of it through a posted consume entry
				q_mem[c_wp[2:0]] <= {1'b0, 1'b1, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, m_size, m_fc, m_addr, 32'd0};
				m_rdata <= n_dl ? {s_h0[15:0], s_h1[15:0]} : {16'd0, s_h0[15:0]};
				m_ack   <= 1;
				s_rp    <= s_rp + (n_dl ? 2'd2 : 2'd1);
				s_rpg   <= bin2gray_s(s_rp + (n_dl ? 2'd2 : 2'd1));
			end
			else begin
			q_mem[c_wp[2:0]] <= {n_board, 1'b0, 1'b0, n_ent};
			if (n_board) c_kn <= c_kn + 1'd1;
			if (L2 != 0 && n_fill) begin                   // MegaMac: the fill the L2 missed
				l2_miss   <= 0;
				l2_pend   <= l2_ready && !l2_blk && l2_ok(f_addr);
				l2_paddr  <= f_addr;
				l2_poison <= 0;
				// (move16line) the line follows the last one fetched: prefetch the next
				pf_last   <= f_addr;
				pf_last_v <= 1;
				if (pf_last_v && f_addr == pf_last + 1'b1 && !pf_pend && !pf_alloc && !pf_req &&
				    l2_ready && !l2_blk && l2_ok(f_addr + 1'b1)) begin
					pf_req    <= 1;
					pf_paddr  <= f_addr + 1'b1;
					pf_poison <= 0;
				end
			end
			if (L2 != 0 && n_walk && !wk_we) begin         // (walk-l2) the walker's read: a line fill allocates its answer
				wl_miss <= 0;
				c_wlw   <= wk_addr[3:2];
				c_wln   <= n_wln;
				if (n_wln) begin
					l2_pend   <= l2_ready && !l2_blk && l2_ok(wk_addr[31:4]);
					l2_paddr  <= wk_addr[31:4];
					l2_poison <= 0;
				end
			end
			if (L2 != 0 && n_write && !n_board) begin      // MegaMac: a store, for the L2 too
				l2_swe   <= l2_ram(l2_waddr);
				l2_saddr <= l2_waddr;
				l2_ssize <= n_walk ? `AP040_SZ_L : m_size;
				l2_sdata <= n_walk ? wk_wdat : mq_wdat;
				if (l2_whits) l2_poison <= 1;
				if (pf_whits) pf_poison <= 1;              // (move16line)
			end
			if (n_ans) begin
				c_busy <= 1;
				c_walk <= n_walk;
				c_fill <= n_fill;
			end
			else if (n_walk) wk_ack <= 1;          // a queued write is done for the core
			else if (m_ln && c_lk != 2'd3) c_lk <= c_lk + 2'd1;   // (move16line) the line's next longword
			else begin m_ack <= 1; c_lk <= 2'd0; end
			end
		end
		// (move16line) the prefetch entry goes into the queue when nothing else does (the
		// real fill ahead of it is on its way: c_busy): a fill for the L2 only
		if (pf_req && !c_full && !n_go && !(L2 != 0 && l2_look) && !m_ln) begin   // (lat3: not between a line's pieces)
			c_wp  <= c_wp1;
			c_wpg <= bin2gray(c_wp1);
			q_mem[c_wp[2:0]] <= {1'b0, 1'b0, 1'b1, pf_ent};
			pf_req  <= 0;
			pf_pend <= 1;
		end
	end
end

// MegaMac 2026-10-25: the second-level cache
generate if (L2 != 0) begin : g_l2
	ap040_l2 #(.IDX(L2_IDX)) l2 (
		.clk(clk_cpu), .nreset(c_nreset),
		.l_req(l2_go || wl_go), .l_addr(wl_go ? wk_addr[31:4] : f_addr), .l_done(l2_done), .l_hit(l2_hit), .l_data(l2_rdata),   // (walk-l2)
		.a_we(l2_alloc), .a_addr(l2_aaddr), .a_data(l2_adata),
		.s_we(l2_swe), .s_addr(l2_saddr), .s_size(l2_ssize), .s_wdata(l2_sdata), .s_rdy(l2_srdy), .s_quiet(l2_quiet),
		.i_we(l2_inv), .i_addr(l2_iaddr),
		.ready(l2_ready)
	);
end else begin : g_nol2
	assign l2_done  = 1'b0;
	assign l2_hit   = 1'b0;
	assign l2_rdata = 128'd0;
	assign l2_srdy  = 1'b1;
	assign l2_quiet = 1'b1;
	assign l2_ready = 1'b0;
end endgenerate

ap040_pipe_tg68k_compat #(
	.AP040_HAS_MMU(1),
	.AP040_HAS_FPU(1),
	.AP040_ENABLE_CACHE(1),
	.AP040_POST_STORES(POST_STORES),
	.AP040_FILL_CHANNEL(FASTRAM != 0),
	.AP040_BUS16(0),
	.AP040_IFP(1),
	.AP040_STORE_BUF(STORE_BUF),
	.AP040_FWD(FWD),
	.AP040_RAS(RAS),
	.AP040_PRECISE(PRECISE),
	.AP040_SB_MMU(SB_MMU),
	.AP040_BTFN(BTFN),
	.AP040_LDX(LDX),
	.AP040_BTB(BTB),
	.AP040_BP(BP), .AP040_BP_GH(BP_GH), .AP040_BP_NT(BP_NT),
	.AP040_MISPLIT(MISPLIT),
	.AP040_COPYBACK(COPYBACK),
	.AP040_MACBUS(MACBUS),
	.AP040_ST_ACC(ST_ACC),
	.AP040_WALLOC(WALLOC),
	.AP040_L1_KB(L1_KB),
	.AP040_ICOH(ICOH),
	.AP040_IF_SOON(IF_SOON),
	.AP040_RDQ(RDQ)
) core (
	.clk(clk_cpu),
	.nreset(c_nreset),
	.clkena_in(1'b1),
	.cache_allow_all(1'b0),
	.cache_snoop_stb(c_snp_stb),
	.cache_snoop_addr(c_snp_addr),
	.cache_dma_pend(c_dc_pend),      // MegaMac (sonic-coh)
	.cache_dma_addr(c_dc_addr),
	.cache_dma_wait(c_dc_wait),
	.cache_vinv_req(c_vi_pend),      // MegaMac (blit-sweep)
	.cache_vinv_done(c_vi_done),
	.cache_z2_ena(c_win_s1[9]),
	.cache_z3_base0(c_win_s1[7:0]),
	.cache_z3_ena0(c_win_s1[8]),
	//.cache_z3_base1(4'd0),
	//.cache_z3_ena1(1'b0),
	.cache_z3_base1(c_win_s1[18:12]),   // Megamiga 0.7: the 32 MB Zorro III board
	.cache_z3_ena1(c_win_s1[19]),
	.cache_rom_ena(c_win_s1[11]),
	.cache_slow_ena(c_win_s1[10]),
	.data_in(16'd0),
	.ipl(c_ipl_s1),
	.ipl_autovector(1'b1),
	.berr(1'b0),

	.addr_out(),
	.data_write(),
	.nwr(),
	.nuds(),
	.nlds(),
	.busstate(),
	.longword(),
	.nresetout(c_resetout),
	.fc(),
	.nmi_ack_toggle(),
	.fill_ena_zorro(FASTRAM != 0),
	.fill_ena_chip(1'b0),
	.fill_req(f_req),
	.fill_addr(f_addr),
	.fill_data(l2_hitnow ? l2_rdata : pf_hitnow ? b_pfdata_w : f_data),   // (lat2) an L2 hit in its own clock, a prefetch's line in its arrival clock
	.fill_ack(f_ack | l2_hitnow | pf_hitnow),
	.fill_err(1'b0),
	.cache_maint_req(c_maint),
	.cache_maint_ic(),
	.cache_maint_dc(),

	.mmu_addr_log(),
	.mmu_addr_phys(),
	.mmu_cache_inhibit(),

	.walker_req(wk_req),
	.walker_we(wk_we),
	.walker_addr(wk_addr),
	.walker_wdat(wk_wdat),
	.walker_ack(wk_ack),
	.walker_data(wk_data),
	.walker_berr(wk_berr),

	.cache_req(),
	.cache_addr(),
	.cache_data(16'd0),
	.cache_ack(1'b0),
	.cache_burst(),
	.cache_burst_len(),
	.cache_ramaddr(),

	.cacr_out(c_cacr),
	.vbr_out(c_vbr),
	.debug_busy(),
	.debug_fault(),
	.debug_halted(dbg_halted),
	.debug_status(c_dbgs), .dbg_ret(dbg_ret), .dbg_ret_pc(dbg_ret_pc), .dbg_perf(c_dbgperf),
	.debug_status2(c_dbgs2), .debug_mmu(c_dbgm),   // (hlt-dbg2)

	.m_req(m_req),
	.m_write(m_write),
	.m_instr(m_instr),
	.m_size(m_size),
	.m_addr(m_addr),
	.m_wdata(m_wdata),
	.m_line(m_line), .m_wline(m_wline),   // MegaMac (move16line)
	.m_fc(m_fc),
	.m_ack(m_ack),
	.m_rdata(m_rdata)
);

// CPU -> bus levels, registered once on the CPU clock before they cross
reg [31:0] c_cacr_r, c_vbr_r;
reg        c_resetout_r, c_maint_r;
always @(posedge clk_cpu) begin
	c_cacr_r     <= c_cacr;
	c_vbr_r      <= c_vbr;
	c_resetout_r <= c_resetout;
	c_maint_r    <= c_maint;
end

//--------------------------------------------------------------------------
// bus side
//--------------------------------------------------------------------------
(* ASYNC_REG = "TRUE" *) reg [3:0] b_wpg_s0, b_wpg_s1;   // the CPU side's write pointer (Gray)
(* ASYNC_REG = "TRUE" *) reg [65:0] b_lvl_s0;
reg         b_req;
reg         b_ans;                        // the entry in progress wants an answer
reg         b_walk;
reg         b_fill;                       // the entry is a line fill
reg         b_fp;                         // the entry is on the Fast RAM port
reg         b_fpv;          // MegaMac: ... and it is a VRAM one (fpv_req/fpv_ack)
reg         r_write, r_instr;
reg   [1:0] r_size;
reg  [31:0] r_addr, r_wdata;
reg   [2:0] r_fc;
reg         b_ack_tr;
reg [127:0] b_rdata_r;
reg         b_pf;                         // (move16line) the entry in progress is a prefetch
reg         b_pf_tr;
reg [127:0] b_pfdata;
assign      b_pf_t   = b_pf_tr;
assign      b_pfdata_w = b_pfdata;
reg         b_err_r;
reg         b_snp_tr;
reg         b_snp_p;
reg  [31:0] b_snp_addr_r;
// MegaMac (sonic-coh): the CPU side's "done" toggle, and the wait for the queue to drain
(* ASYNC_REG = "TRUE" *) reg [2:0] b_dc_s;
reg         b_dc_p, b_dc_wait;
// (lat3, 2026-12-24) the agent waits for the entries queued BEFORE its handshake to reach the
// fast port - not for an empty queue, which a push stream (a CPUSHA sweep) keeps fed for the
// whole sweep (pfstress: 2201 bus clocks, 77 us, against 1469 before the pipelined pushes). The
// CPU side marks its write pointer at the toggle; the mark is stable long before the toggle's
// third stage shows it. The queue holds at most 8 entries, so a distance above 8 means the read
// pointer has passed the mark already.
reg   [3:0] b_dc_mark;                    // the mark, registered once in the bus clock (read only after the toggle's stages)
wire  [3:0] b_dc_dist = b_dc_mark - b_rp;
wire        b_dc_done = (b_dc_dist == 4'd0) || (b_dc_dist > 4'd8);
(* ASYNC_REG = "TRUE" *) reg [1:0] b_vi_s;   // MegaMac (blit-sweep): the sweep's done toggle
assign      vinv_ack = b_vi_s[1];
reg         b_brd;                        // a board entry runs (ids_rdy off)
reg   [7:0] b_kn, b_kn_d;                 // board entries started; its value a clock ago
(* ASYNC_REG = "TRUE" *) reg [SL:0] s_rpg_s0, s_rpg_s1;   // the CPU side's read pointer (Gray)
wire        a_ack;
wire [31:0] a_rdata;
wire  [3:0] b_rp1   = b_rp + 4'd1;
// the stream: room for this word and the one the board may have chosen a clock ago
wire [SL:0] s_used  = s_wp - gray2bin(s_rpg_s1);
assign      ids_rdy = nreset && !b_brd && s_used <= (1 << SL) - 2;
wire        b_empty = (b_rpg == b_wpg_s1);
wire [QW-1:0] b_ent = q_mem[b_rp[2:0]];
// (lat3, 2026-12-24) the three entries behind the head: the other pieces of a RAM line store, which
// goes to the SDRAM as ONE line write (two slots instead of four); their entries are popped behind it
wire [QW-1:0] e_pc1 = q_mem[b_rp[2:0] + 3'd1];
wire [QW-1:0] e_pc2 = q_mem[b_rp[2:0] + 3'd2];
wire [QW-1:0] e_pc3 = q_mem[b_rp[2:0] + 3'd3];
function [3:0] gray2bin4(input [3:0] g); gray2bin4 = {g[3], g[3]^g[2], g[3]^g[2]^g[1], g[3]^g[2]^g[1]^g[0]}; endfunction
wire  [3:0] b_cnt = gray2bin4(b_wpg_s1) - b_rp;   // entries queued, as the bus side sees them
reg   [1:0] b_skip;                               // pieces still to leave the queue behind a line write
initial fp_req = 1'b0;    // never reset: it follows the controller's fp_ack

// the Fast RAM port's view of the next entry: the windows are cpu_wrapper's
// autoconfig state (this clock), the SDRAM address is main.vhd's fram_addr_o map
// (Zorro II: bank 1, [22:1]; Zorro III: banks 2/3, [23:1]; Megamiga 0.7: the 32 MB
// Zorro III board: the upper row halves of all banks, '1' & [24:1])
wire        e_board = b_ent[QW-1];
wire        e_cons  = b_ent[QW-2];
wire        e_pf    = b_ent[QW-3];        // (move16line) a prefetch: answered on b_pf_tr
wire        e_lnp  = b_ent[QE-1];         // (lat3) a piece of a line store
wire        e_fill = b_ent[QE-4];
wire  [1:0] e_size = b_ent[QE-7:QE-8];
wire [31:0] e_addr = b_ent[63:32];
wire [31:0] e_wdat = b_ent[31:0];
wire        e_z2   = cache_z2_ena && !e_addr[31:24] && (e_addr[23] ^ |e_addr[22:21]);
wire        e_z3   = cache_z3_ena0 && (e_addr[31:24] == cache_z3_base0);
// Megamiga 0.7: the 32 MB Zorro III board (upper row halves of all banks: '1' & [24:1]). Every
// line fill goes to the fp_* port, so without it a fill from this board would read Zorro II.
wire        e_z3b  = cache_z3_ena1 && (e_addr[31:25] == cache_z3_base1);
// MegaMac: the Macintosh map (MACBUS). RAM is the SDRAM from byte 1 MB on, the ROM its first
// MB; a write to the ROM is sent with no byte enabled (nothing is written). While mac_overlay
// (after reset, until the wrapper sees the first access to $4xxxxxxx) the first MB reads the ROM.
wire        e_movl = mac_overlay && (e_addr[31:20] == 12'd0);
// M4 (2026-10-25): 60 MB in the four banks the ROM sizes and places (mac_rammap.v): RAM is
// wherever the map says, at the SDRAM 4 MB unit it names (M2: a flat 32 MB; a flat 64 MB
// window aliased the ROM's megabyte, and the ROM accepts only power-of-two banks)
wire        e_mrhit;
wire  [3:0] e_mrunit;
mac_rammap e_map (.addr(e_addr[31:22]), .bases(c_mb_s1), .hit(e_mrhit), .unit(e_mrunit));
wire        e_mram = MACBUS != 0 && e_mrhit && !e_movl;
wire        e_mrom = MACBUS != 0 && ((e_addr[31:28] == 4'h4) || e_movl);
// MegaMac 2026-10-27: the 2 MB VRAM window ($F9000000-$F91FFFFF) goes through the fast port
// too, as single reads and writes (never fills: DTT0 keeps it uncached, the compat posts its
// writes). fp_addr[25] marks such an access; mac_vramfp.vhd serves it (mac_sdram never sees it)
wire        e_mvram = MACBUS != 0 && (e_addr[31:22] == 10'h3E4) && !e_addr[21];
wire        e_mvwr  = e_mvram && b_ent[QE-5];                  // MegaMac (vramff): ... a write
wire        e_fit  = (e_size == `AP040_SZ_B) ||
                     (e_size == `AP040_SZ_W && e_addr[1:0] != 2'b11) ||
                     (e_size == `AP040_SZ_L && e_addr[1:0] == 2'b00);
//wire        e_fp   = FASTRAM != 0 && !e_cons && (e_fill || ((e_z2 || e_z3) && e_fit));
wire        e_fp   = FASTRAM != 0 && !e_cons && (e_fill || ((e_z2 || e_z3 || e_z3b || e_mram || e_mrom || e_mvram) && e_fit));   // MegaMac: + e_mram/e_mrom/e_mvram
// (lat3) the first piece of a RAM line store at the head: one line write once all four pieces are
// queued (they are pushed in consecutive clocks and nothing gets between them; the head's pieces
// can never be blocked by a full queue, everything before the head is gone). VRAM and ROM pieces
// go one by one as before (the adapter takes longwords; the ROM takes nothing).
wire        e_lnh   = e_lnp && e_fp && e_mram && (e_addr[3:2] == 2'b00);   // piece 0 of a RAM line at the head
wire        e_lnm   = e_pc1[QE-1] && e_pc2[QE-1] && e_pc3[QE-1] &&         // ... and its three siblings behind it
                      (e_pc1[63:36] == e_addr[31:4]) && (e_pc2[63:36] == e_addr[31:4]) && (e_pc3[63:36] == e_addr[31:4]) &&
                      (e_pc1[35:34] == 2'd1) && (e_pc2[35:34] == 2'd2) && (e_pc3[35:34] == 2'd3);
wire        e_ln_wait = e_lnh && (b_cnt < 4'd4);                            // they are on their way: wait for them
wire        e_ln0   = e_lnh && (b_cnt >= 4'd4) && e_lnm;                   // (anything else behind piece 0: a single write, safe)
wire  [3:0] e_be   = (e_size == `AP040_SZ_B) ? (4'b1000 >> e_addr[1:0]) :
                     (e_size == `AP040_SZ_W) ? (4'b1100 >> e_addr[1:0]) : 4'b1111;
wire [31:0] e_wpos = (e_size == `AP040_SZ_B) ? {4{e_wdat[7:0]}} :
                     (e_size == `AP040_SZ_W) ? {e_wdat[15:0] >> (8 * e_addr[0]), e_wdat[15:0] << (8 * e_addr[0])} :
                                               e_wdat;
// a single read's answer, right-aligned by size like the adapter's
wire [31:0] f_long = b_fpv ? fpv_rdata : fp_rdata[127 - 32 * r_addr[3:2] -: 32];   // MegaMac: a VRAM answer
wire [31:0] f_rd   = (r_size == `AP040_SZ_B) ? {24'd0, f_long[31 - 8 * r_addr[1:0] -: 8]} :
                     (r_size == `AP040_SZ_W) ? {16'd0, f_long[31 - 8 * r_addr[1:0] -: 16]} : f_long;

always @(posedge clk) begin
	b_lvl_s0 <= {c_cacr_r[31], c_cacr_r[15], c_vbr_r, c_resetout_r, c_maint_r, 30'd0};
	{cacr_out[31], cacr_out[15]} <= b_lvl_s0[65:64];
	vbr_out     <= b_lvl_s0[63:32];
	nresetout   <= b_lvl_s0[31];
	cache_maint <= b_lvl_s0[30];
	{cacr_out[30:16], cacr_out[14:0]} <= 30'd0;
end

always @(posedge clk) begin
	b_wpg_s0 <= c_wpg;
	b_wpg_s1 <= b_wpg_s0;
	b_dc_s   <= {b_dc_s[1:0], c_dc_done_t};
	b_dc_mark <= c_dc_mark;   // (lat3) quasi-static: written with the toggle, read two bus clocks after it at the earliest
	b_vi_s   <= {b_vi_s[0], c_vi_done_t};   // MegaMac (blit-sweep)
	s_rpg_s0 <= s_rpg;
	s_rpg_s1 <= s_rpg_s0;
	b_kn_d   <= b_kn;
	ids_cons <= 2'd0;
	// a word of the stream, tagged with b_kn of the clock the board chose it
	if (ids_we) begin
		s_mem[s_wp[SL-1:0]] <= {b_kn_d, ids_last, ids_data};
		s_wp  <= s_wp + 1'd1;
		s_wpg <= bin2gray_s(s_wp + 1'd1);
	end
	if (!nreset) begin
		mac_overlay <= 1'b1;                                          // MegaMac
		s_wp     <= 0;
		s_wpg    <= 0;
		b_kn     <= 0;
		b_brd    <= 0;
		b_req    <= 0;
		b_fp     <= 0;
		b_fpv    <= 0;
		fpv_req  <= 0;
		fpv_wr   <= 0;
		b_rp     <= 0;
		b_rpg    <= 0;
		b_skip   <= 0;
		b_ack_tr <= 0;
		b_pf     <= 0;
		b_pf_tr  <= 0;
		b_err_r  <= 0;
		b_snp_tr <= 0;
		b_snp_p  <= 0;
		dc_ack    <= 0;
		b_dc_p    <= b_dc_s[2];
		b_dc_wait <= 0;
	end
	else begin
		// MegaMac (sonic-coh): the core is done with the agent's line; once every queued
		// store (its push among them) has reached the fast port, the agent may go
		b_dc_p <= b_dc_s[2];
		if (b_dc_s[2] != b_dc_p) b_dc_wait <= 1;
		if (b_dc_wait && b_dc_done && b_skip == 2'd0 && !b_req && !b_fp && fp_ack == fp_req) begin
			b_dc_wait <= 0;
			dc_ack    <= ~dc_ack;
		end
		// once per chipset write: the strobe is a level for the length of the
		// write (several bus clocks), and an even number of toggles would look
		// like none to the CPU side. Writes are at least one 7 MHz cycle (4 bus
		// clocks) apart, the CPU side takes a toggle within 3 of its clocks.
		b_snp_p <= snoop_stb;
		if (snoop_stb && (!b_snp_p || snoop_addr != b_snp_addr_r)) begin
			b_snp_tr     <= ~b_snp_tr;
			b_snp_addr_r <= snoop_addr;
		end
		// (lat3) the other three pieces of a line write leave the queue one a clock behind it (the
		// read pointer crosses in Gray code: one step a clock)
		if (b_skip != 2'd0) begin
			b_skip <= b_skip - 2'd1;
			b_rp   <= b_rp1;
			b_rpg  <= bin2gray(b_rp1);
		end
		// (a Fast RAM access still in the controller after a reset is let finish)
		fpv_wr <= 0;
		if (!b_req && !b_fp && fp_ack == fp_req && fpv_ack == fpv_req && !b_empty && !(e_fp && e_mvwr && fpv_wfull) &&
		    b_skip == 2'd0 && !e_ln_wait) begin
			// the next entry; it was written before the pointer that shows it
			{b_ans, b_walk, b_fill, r_write, r_instr, r_size, r_fc, r_addr, r_wdata} <= b_ent[QE-2:0];
			b_pf <= e_pf;                                                   // (move16line)
			if (MACBUS != 0 && e_addr[31:28] == 4'h4) mac_overlay <= 1'b0;   // MegaMac: first ROM access
			b_rp  <= b_rp1;
			b_rpg <= bin2gray(b_rp1);
			if (e_board) begin
				b_kn  <= b_kn + 1'd1;
				b_brd <= 1;
			end
			if (e_cons)                          // words the CPU took from the stream
				ids_cons <= (e_size == `AP040_SZ_L) ? 2'd2 : 2'd1;
			else if (e_fp) begin
				// MegaMac (vramff): a VRAM write is done with its strobe - no b_fp, no toggle;
				// one that wanted an answer (none under WRITE_BUF) is answered now
				if (e_mvwr) begin
					fpv_wr  <= 1;
					b_err_r <= 0;
					if (b_ent[QE-2]) b_ack_tr <= ~b_ack_tr;
				end
				else begin
					b_fp <= 1;
					if (e_mvram) begin b_fpv <= 1; fpv_req <= ~fpv_req; end   // MegaMac: the VRAM's own toggle
					else fp_req <= ~fp_req;
				end
				fp_we    <= b_ent[QE-5];
				fp_line  <= e_fill || e_ln0;                                  // (lat3) a line write: the four pieces at once
				fp_walk  <= b_ent[QE-3];
				//fp_addr  <= e_z3 ? {1'b1, e_addr[23:2]} : {2'b01, e_addr[22:2]};
				fp_addr  <= e_mvram ? {1'b1, 3'd0, e_addr[21:2]} :           // MegaMac: VRAM (mac_vramfp.vhd)
				            e_mrom ? {6'd0, e_addr[19:2]} :                  // MegaMac: ROM, first MB
				            e_mram ? ({e_mrunit, e_addr[21:2]} + 24'h040000) : // MegaMac: RAM, the bank's unit, from 1 MB on
				            e_z3b ? {1'b1, e_addr[24:2]} :
				            e_z3  ? {2'b01, e_addr[23:2]} : {3'b001, e_addr[22:2]};
				fp_be    <= (e_mrom && b_ent[QE-5]) ? 4'b0000 : e_be;      // MegaMac: no writes into the ROM
				fp_wdata <= e_wpos;
				fp_wline <= {e_pc1[31:0], e_pc2[31:0], e_pc3[31:0]};        // (lat3) the line's other three pieces
				if (e_ln0) b_skip <= 2'd3;                                   // ... their entries are popped behind it
			end
			else b_req <= 1;
		end
		else if (b_fp && (b_fpv ? (fpv_ack == fpv_req) : (fp_ack == fp_req))) begin
			b_fp      <= 0;
			b_fpv     <= 0;
			if (b_pf) begin                                                 // (move16line) the prefetch's line
				b_pfdata <= fp_rdata;
				b_pf_tr  <= ~b_pf_tr;
			end
			else b_rdata_r <= b_fill ? (b_fpv ? fpv_rline : fp_rdata) : {96'd0, f_rd};   // MegaMac: a VRAM line
			b_err_r   <= 0;
			if (b_ans && !b_pf) b_ack_tr <= ~b_ack_tr;
		end
		else if (b_req && a_ack) begin
			b_req     <= 0;
			b_brd     <= 0;
			b_rdata_r <= {96'd0, a_rdata};
			b_err_r   <= 0;
			if (b_ans) b_ack_tr <= ~b_ack_tr;
		end
		else if (b_req && berr) begin
			b_req     <= 0;
			b_brd     <= 0;
			b_rdata_r <= {96'd0, 32'hFFFFFFFF};
			b_err_r   <= b_walk;
			if (b_ans) b_ack_tr <= ~b_ack_tr;
		end
	end
end
assign b_ack_t    = b_ack_tr;
assign b_rdata    = b_rdata_r;
assign b_err      = b_err_r;
assign b_snp_t    = b_snp_tr;
assign b_snp_addr = b_snp_addr_r;

ap040_bus16_adapter bus16 (
	.clk(clk),
	.nreset(nreset),
	.clkena_in(clkena_in),
	.mem_req(b_req),
	.mem_berr(berr),
	.mem_write(r_write),
	.mem_instr(r_instr),
	.mem_size(r_size),
	.mem_addr(r_addr),
	.mem_wdata(r_wdata),
	.mem_fc(r_fc),
	.mem_ack(a_ack),
	.mem_rdata(a_rdata),
	.data_in(data_in),
	.addr_out(addr_out),
	.data_write(data_write),
	.nwr(nwr),
	.nuds(nuds),
	.nlds(nlds),
	.busstate(busstate),
	.longword(longword),
	.fc()
);

endmodule
