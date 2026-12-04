// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: sim/t_swd.cpp
// Type: Test, pin level (CXXRTL)
// Device under test: protocol_emulator (src/top/protocol_emulator.sv)
// Author: Paul Vincent Bezzina
// Language: C++14
// Description: Full Serial Wire Debug host on chain A against an ARM ADIv5 debug port model: the JTAG-to-SWD switch
// with line resets, a DPIDR read, ABORT and CTRL/STAT writes, the power-up handshake read back, WAIT and FAULT handling,
// a request before DPIDR after a reset, and a write with bad parity. The model drives SWDIO push-pull and fails the
// test on any turnaround where both sides drive at once. Uses only existing instructions: nothing was added for SWD.
// =============================================================================

#include "bench.h"
#include <deque>

// ---- pins: uio[0] = SWDIO (chain A data), uio[2] = SWCLK (chain A clock, read back on pin 2)
// ---- SWD debug port model (ADIv5): samples SWDIO and changes its own drive on the rising edge of SWCLK
struct Dp {
  int mode=0;                 // 0 = JTAG selected (power-on default), 1 = SWD
  int phase=0;                // 0 idle, 1 request, 2 ack/data, 3 turnaround after WAIT/FAULT
  int k=0;                    // bit index within the current transaction
  unsigned req=0; int rnw=0, ap=0, addr=0; unsigned ack=1;
  unsigned long long shift=0; // data being shifted in a write
  int drive=0, level=1;       // target drives SWDIO, and with what level
  int ones=0; std::deque<int> hist; // consecutive ones, recent bits (for the switch sequence)
  int need_dpidr=1;           // after a line reset the first access must read DPIDR
  int wait_next=0, fault_next=0;
  unsigned ctrl=0, select=0, sticky=0;
  int contention=0, reads=0;
  int prev_clk=0;
} dp;
const unsigned DPIDR=0x2BA01477;

static int parity32(unsigned v){ v^=v>>16; v^=v>>8; v^=v>>4; v^=v>>2; v^=v>>1; return v&1; }
static unsigned dp_read(int a){ dp.reads++;
  if(a==0) return DPIDR;
  if(a==1){ unsigned v=dp.ctrl|dp.sticky; if(dp.ctrl&(1u<<30)) v|=1u<<31; if(dp.ctrl&(1u<<28)) v|=1u<<29; return v; }
  if(a==3) return 0; return 0; }
static void dp_write(int a,unsigned v){
  if(a==0){ if(v&(1u<<2)) dp.sticky&=~(1u<<5); if(v&(1u<<3)) dp.sticky&=~(1u<<7); if(v&(1u<<4)) dp.sticky&=~(1u<<4); return; } // ABORT clears sticky flags
  if(a==1){ dp.ctrl=v&0x5000FF00u; return; }
  if(a==2){ dp.select=v; return; } }
static void line_reset(){ dp.phase=0; dp.need_dpidr=1; dp.drive=0; }

// one rising edge of SWCLK; host_bit is SWDIO as seen just before the edge
static void dp_rise(int host_bit){
  int b=host_bit;
  if(dp.mode==1 && dp.phase==0) dp.drive=0;   // an idle target has released the line (turnaround after WAIT or FAULT)
  if(!dp.drive){ dp.ones = b ? dp.ones+1 : 0; dp.hist.push_back(b); if(dp.hist.size()>80) dp.hist.pop_front(); }
  if(dp.mode==0){
    // JTAG-to-SWD: at least 50 ones, then 0xE79E sent LSB first; SWD is selected after the next line reset
    if(dp.hist.size()>=66){ unsigned v=0; int n=(int)dp.hist.size(); for(int i=0;i<16;i++) v|=(unsigned)dp.hist[n-16+i]<<i; bool ones50=true; for(int i=n-66;i<n-16;i++) ones50&=dp.hist[i]==1; if(v==0xE79E&&ones50){ dp.mode=2; dp.ones=0; } }
    return; }
  if(dp.mode==2){ if(dp.ones>=50){ dp.mode=1; line_reset(); } return; }
  if(dp.ones>=50 && !dp.drive){ line_reset(); return; }
  if(dp.phase==3){ dp.drive=0; dp.phase=0; return; }   // turnaround after WAIT or FAULT
  if(dp.phase==0){ if(b){ dp.phase=1; dp.k=0; dp.req=1; } return; }
  dp.k++;
  if(dp.phase==1){ dp.req|=(unsigned)b<<dp.k;
    if(dp.k==7){ unsigned r=dp.req; int apn=(r>>1)&1, rw=(r>>2)&1, a=(r>>3)&3, par=(r>>5)&1, stop=(r>>6)&1, park=(r>>7)&1;
      bool valid=stop==0&&park==1&&par==(apn^rw^(a&1)^(a>>1));
      if(!valid){ dp.phase=0; return; }
      if(dp.need_dpidr && !(apn==0&&rw==1&&a==0)){ dp.phase=0; return; } // no response: host reads 111
      dp.ap=apn; dp.rnw=rw; dp.addr=a; dp.ack = dp.fault_next?4 : dp.wait_next?2 : 1; dp.fault_next=0; dp.wait_next=0; dp.phase=2; }
    return; }
  // phase 2: k = 8 turnaround, 9..11 acknowledge, then data
  int k=dp.k;
  if(k==8){ dp.drive=0; return; }
  if(k>=9&&k<=11){ dp.drive=1; dp.level=(dp.ack>>(k-9))&1; if(k==11&&dp.ack!=1){ dp.phase=3; } return; }
  if(dp.rnw){
    static unsigned long long word;
    if(k==12){ unsigned v=dp.ap?0:dp_read(dp.addr); if(!dp.ap&&dp.addr==0) dp.need_dpidr=0; word=(unsigned long long)v | ((unsigned long long)parity32(v)<<32); }
    if(k>=12&&k<=44){ dp.drive=1; dp.level=(word>>(k-12))&1; return; }
    dp.drive=0; dp.phase=0; return;   // k = 45: turnaround, release
  } else {
    if(k==12){ dp.drive=0; dp.shift=0; return; }  // turnaround before the host's data
    if(k>=13&&k<=45){ dp.shift|=(unsigned long long)b<<(k-13); }
    if(k==45){ unsigned v=(unsigned)dp.shift; int p=(dp.shift>>32)&1;
      if(p!=parity32(v)) dp.sticky|=1u<<7;   // WDATAERR, write ignored
      else if(!dp.ap) dp_write(dp.addr,v);
      dp.phase=0; }
    return; } }

void env_swd(){
  int hdrive=t.p_data__oe__a.get<bool>(), hval=t.p_data__out__a.get<bool>();
  int clk=t.p_clock__oe__a.get<bool>() ? t.p_clock__out__a.get<bool>() : 0;
  if(hdrive&&dp.drive) dp.contention++;
  int line = hdrive ? hval : (dp.drive ? dp.level : 1);    // pull-up when nobody drives
  if(clk&&!dp.prev_clk) dp_rise(line);
  dp.prev_clk=clk;
  line = hdrive ? hval : (dp.drive ? dp.level : 1);
  pin_in = (unsigned)line | ((unsigned)clk<<2); }

// ---- host side: chain A programs
static unsigned request(int ap,int rnw,int a){ int par=ap^rnw^(a&1)^(a>>1); return 1u|(ap<<1)|(rnw<<2)|((a&1)<<3)|((a>>1)<<4)|(par<<5)|(0<<6)|(1u<<7); }
static int HALF=5;   // SWCLK half period in system clocks (5: 5 MHz); first argument
#ifndef EDGE_SEL
#define EDGE_SEL 0
#endif
// Watchdog: comfortably longer than the gap between two SWCLK edges plus the host link's entry time.
static unsigned wdog_limit(){ unsigned v=4000u+600u*(unsigned)HALF; return v>65535u?65535u:v; }
// Wait for the frame's status entry (a frame at a slow SWCLK can outlast a fixed wait), then for the link to go quiet.
// The status can reach the host while the frame's last bits are still leaving the pin, so also wait for SELECT_A
// (active low from START until the last bit has gone out) before reconfiguring the chain. A real host can watch
// SELECT_A on uo_out[6] the same way.
static void wait_frame(){ for(long i=0;i<400000&&status[0].empty();i++) clk(); for(long i=0;i<400000&&!t.p_select__out__a.get<bool>();i++) clk(); wait_return(); }
static B setup(){ return cat({I_clear(),I_order(0),I_line(0,0),I_clock(GENERATE,HALF,2,EDGE_SEL,0),I_out(1),I_wdog(wdog_limit())}); }
// The target changes SWDIO on the rising edge and the chip samples just before its own rising edge (the input
// pipeline is 3 clocks), so each read sees the bit driven one clock earlier. Reading two bits before the
// acknowledge absorbs that: the request is followed by 2 + 3 + 33 = 38 clocks, exactly the 38 the target
// counts for a read (turnaround, ACK, data, parity, turnaround) and for a write (turnaround, ACK, turnaround,
// data, parity). The host starts driving write data on the falling edge after the target has released the line.
static B transaction_cfg(){ return cat({I_hdr(1,0,2,0,0,0,0,1),I_hdr(2,0,3,1,0,0,0,1),
  I_branch(0,KEEP,ABORT,0,2,0x07,0x01),I_main(33,2)}); }
// Raw bit sequences (line reset, the switch sequence, idle cycles): START writes the first byte, MAIN the rest.
static void raw_frame(const std::vector<unsigned>&bytes){ clear_results(); B p=I_start(bytes[0],8,0,1);
  if(bytes.size()>1){ B m=I_main(8*(unsigned)(bytes.size()-1),1); p.insert(p.end(),m.begin(),m.end()); }
  for(size_t i=1;i<bytes.size();i++){ B d=I_data(8,bytes[i]); p.insert(p.end(),d.begin(),d.end()); }
  p.push_back(op(7,2)); program(p); wait_frame(); }   // RUN WRITE: one frame, no restart on waiting data
static void switch_to_swd(){ program(setup());
  raw_frame({0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0x9E});   // 56 ones, then 0xE79E LSB first...
  raw_frame({0xE7,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF});   // ...then 56 ones: line reset
  program(cat({I_clear(),I_order(0),I_line(0,0),I_clock(GENERATE,HALF,2,EDGE_SEL,0),I_out(1),I_wdog(wdog_limit())}));
  raw_frame({0x00,0x00});                                  // idle cycles (a frame needs a MAIN)
  program(transaction_cfg()); }
// Line reset after a request went unanswered: at least 50 ones, then idle cycles.
static void reset_line(){ program(setup()); raw_frame({0xFF,0xFF,0xFF,0xFF,0xFF,0xFF,0xFF}); raw_frame({0x00,0x00}); program(transaction_cfg()); }
static unsigned long long rd_word; static unsigned rd_ack; static unsigned rd_status;
static void swd_read(int ap,int a){ clear_results(); program(cat({I_start(request(ap,1,a),8,0,1),I_run(1)})); wait_frame();
  rd_ack=got[0].empty()?0:got[0][0].second; rd_word=0; if(got[0].size()==6){ int sh=0; for(int i=1;i<6;i++){ rd_word|=(unsigned long long)got[0][i].second<<sh; sh+=got[0][i].first; } }
  rd_status=status[0].empty()?0:status[0][0]; }
static void swd_write(int ap,int a,unsigned v,int badparity=0){ clear_results(); int p=parity32(v)^badparity;
  program(cat({I_start(request(ap,0,a),8,0,1),I_data(8,v),I_data(8,v>>8),I_data(8,v>>16),I_data(8,v>>24),I_data(1,(unsigned)p),I_run(2)}));
  wait_frame(); rd_ack=got[0].empty()?0:got[0][0].second; rd_status=status[0].empty()?0:status[0][0];
  if(rd_ack!=1) program(I_halt()); }   // WAIT or FAULT: no data phase, so drop the unused DATA entries
static std::string hx(unsigned long long v){ char b[32]; snprintf(b,sizeof b," %09llX",v); return b; }

int main(int argc,char**argv){ if(argc>1) HALF=atoi(argv[1]); env=env_swd; power_on(); CH=0; bool ok=true;
  switch_to_swd();
  ok&=report("JTAG-to-SWD switch and line reset select SWD",dp.mode==1&&dp.need_dpidr==1,dp.mode==1?" SWD":" still JTAG");
  // a request other than DPIDR after a line reset gets no response: the host reads 111 and the branch aborts
  swd_read(0,1);
  ok&=report("CTRL/STAT before DPIDR: no response, frame aborted",rd_ack==7&&rd_status==0x82,std::string(" ack ")+std::to_string(rd_ack)+showst(status[0]));
  reset_line();
  swd_read(0,0);
  unsigned long long want=(unsigned long long)DPIDR|((unsigned long long)parity32(DPIDR)<<32);
  ok&=report("read DPIDR",rd_ack==1&&rd_word==want&&rd_status==0x41,hx(rd_word)+showst(status[0]));
  swd_write(0,0,0x1E);
  ok&=report("write ABORT (clear sticky flags)",rd_ack==1&&rd_status==0x41,showst(status[0]));
  swd_write(0,1,0x50000000);
  ok&=report("write CTRL/STAT: debug and system power-up request",rd_ack==1&&dp.ctrl==0x50000000,hx(dp.ctrl));
  swd_read(0,1);
  ok&=report("read CTRL/STAT: both power-up acknowledges set",rd_ack==1&&(unsigned)rd_word==0xF0000000u&&((rd_word>>32)&1)==(unsigned)parity32(0xF0000000u),hx(rd_word));
  dp.wait_next=1; swd_read(0,1);
  ok&=report("WAIT acknowledge: branch aborts, ACK returned",rd_ack==2&&rd_status==0x82,std::string(" ack ")+std::to_string(rd_ack)+showst(status[0]));
  dp.fault_next=1; swd_write(0,1,0x50000000);
  ok&=report("FAULT acknowledge on a write: no data phase",rd_ack==4&&rd_status==0x82,std::string(" ack ")+std::to_string(rd_ack)+showst(status[0]));
  swd_write(0,2,0x12345678,1);
  ok&=report("write with bad parity: target flags WDATAERR",rd_ack==1&&(dp.sticky&(1u<<7))&&dp.select==0,std::string(" ack ")+std::to_string(rd_ack)+hx(dp.sticky)+showst(status[0]));
  swd_write(0,0,0x08); swd_read(0,1);
  ok&=report("ABORT clears WDATAERR, CTRL/STAT reads clean",(unsigned)rd_word==0xF0000000u,hx(rd_word));
  ok&=report("no turnaround contention on SWDIO",dp.contention==0,std::string(" ")+std::to_string(dp.contention)+" clocks");
  printf(ok?"ALL PASS\n":"FAILED\n"); return !ok; }
