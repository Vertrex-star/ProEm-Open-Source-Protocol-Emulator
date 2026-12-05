// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: sim/t_qspi.cpp
// Type: Test, pin level (CXXRTL)
// Device under test: protocol_emulator (src/top/protocol_emulator.sv)
// Author: Paul Vincent Bezzina
// Language: C++14
// Description: The quad-SPI host link. The LINK_SEL strap is held high through reset, then the host clocks instructions in
// on IN[3:0] and reads results on OUT[3:0] (SPI mode 0, high nibble first, 0x00 sent and returned when a side has nothing).
// Checks that the link comes up without auto-baud, that a full-size 10BASE-T frame (1518 bytes) comes back with no
// overflow with SCK at clk/8 or faster (it overflows on the UART link), that a slower SCK reports the overflow, that CS_n raised part-way through a byte, at random, loses and repeats
// nothing in either direction, that SCK may be stretched at random, that an idle link reads back only 0x00, and that a host
// honouring HOST_FULL streams more DATA than the host FIFO holds without a drop.
// Usage: t_qspi [SCK half period in clocks, 3 or more]
// =============================================================================

#include "bench.h"
double tclk=20.0; std::vector<std::pair<double,int>> edges; size_t ei=0; int line=0; double now=0;
int R=32, rxs=0, rxc=0, rxi=0; unsigned rxb=0; std::vector<unsigned> heard;
void uart_hear(){ int lv=t.p_data__oe__b.get<bool>()? t.p_data__out__b.get<bool>() : 1;
  if(rxs==0){ if(!lv){ rxs=1; rxc=R/2; } }
  else if(--rxc==0){ if(rxs==1){ if(lv) rxs=0; else { rxs=2; rxi=0; rxb=0; rxc=R; } }
    else if(rxs==2){ rxb|=(unsigned)lv<<rxi; rxi++; rxc=R; if(rxi==8) rxs=3; }
    else { if(lv) heard.push_back(rxb); rxs=0; } } }
void eth_env(){ uart_hear(); now+=tclk; while(ei<edges.size() && edges[ei].first<=now){ line=edges[ei].second; ei++; } pin_in=(pin_in&~1u)|line; }
uint32_t crc32(const std::vector<uint8_t>&d){ uint32_t c=0xFFFFFFFF; for(uint8_t b:d){ c^=b; for(int k=0;k<8;k++) c=(c>>1)^(0xEDB88320&(-(c&1))); } return ~c; }
void send_frame(const std::vector<uint8_t>&wire){ edges.clear(); ei=0; double t0=now+200;
  for(size_t i=0;i<wire.size();i++) for(int k=0;k<8;k++){ int b=(wire[i]>>k)&1; double s=t0+(i*8+k)*100.0; edges.push_back({s,!b}); edges.push_back({s+50,b}); }
  double end=t0+wire.size()*800.0; edges.push_back({end,1}); edges.push_back({end+250,0});
  while(ei<edges.size()) clk(); idle(200); }
std::vector<uint8_t> frame_of(int n,int seed){ std::vector<uint8_t> f(6,0xFF); srand(seed); for(int i=0;i<n-10;i++) f.push_back(rand()&0xFF);
  uint32_t c=crc32(f); for(int i=0;i<4;i++) f.push_back((c>>(8*i))&0xFF); return f; }
bool run_frame(const std::vector<uint8_t>&f){ std::vector<uint8_t> w(7,0x55); w.push_back(0xD5); w.insert(w.end(),f.begin(),f.end());
  clear_results(); send_frame(w); wait_return();
  std::vector<uint8_t> rx; bool shape=true; for(auto&e:got[0]){ if(e.first!=8) shape=false; rx.push_back(e.second); }
  return shape && rx==f && status[0]==std::vector<unsigned>({1}); }
void program_eth(){ CH=0; program(cat({I_halt(),I_clear()}));
  program(cat({I_line(3,0),I_clock(RECOVER,5,0,0,0,1),I_start(0xD5,8,0,0,0),I_hdr(1,0xFF,8,1,0),I_hdr(2,0xFF,8,1,0),I_hdr(3,0xFF,8,1,0),
    I_hdr(4,0xFF,8,1,0),I_hdr(5,0xFF,8,1,0),I_hdr(6,0xFF,8,1,0),I_main(0,0,1,0,0),I_end(8,0,0xFF),I_run(0)})); }
int main(int argc,char**argv){ setenv("PROEM_LINK","qspi",1); env=eth_env; power_on(); bool ok=true;
  if(argc>1) Q_HALF=atoi(argv[1]); char d[160];
  snprintf(d,sizeof d," SCK half period %d clocks (SCK at clk/%d)",Q_HALF,2*Q_HALF);
  ok&=report("LINK_SEL strap: quad-SPI link selected at reset",t.p_link__qspi.get<bool>()&&!t.p_baud__locked.get<bool>(),d);
  // An idle link: the host polls with 0x00 and must read back nothing but 0x00.
  clear_results(); long out0=q_bytes_out; idle(3000);
  snprintf(d,sizeof d," %ld bytes polled",q_bytes_out-out0);
  ok&=report("idle link returns only 0x00",got[0].empty()&&got[1].empty()&&status[0].empty()&&global_flags.empty()&&q_need==0&&q_bytes_out-out0>20,d);
  program_eth();
  // Each returned entry is two bytes, 4 nibbles, 8*HALF clocks; 10BASE-T delivers a byte every 40 clocks at 50 MHz, so
  // frames of any length keep up only with SCK at clk/8 or faster (HALF <= 4). Slower links still return a minimum-size
  // frame whole, from the 64-entry buffer.
  { bool g=true; for(int s=1;s<=4;s++) g&=run_frame(frame_of(64,s));
    ok&=report("64-byte 10BASE-T frames returned intact",g," 4 frames"); }
  if(Q_HALF<=4){
    { long c0=cycles; bool g=true; for(int s=1;s<=5;s++) g&=run_frame(frame_of(64+s*61,s));
      snprintf(d,sizeof d," 5 frames, %ld clocks",cycles-c0); ok&=report("10BASE-T frames, 125 to 369 bytes, returned intact",g,d); }
    { std::vector<uint8_t> f=frame_of(1518,99); bool g=run_frame(f);
      snprintf(d,sizeof d," %zu of %zu entries, status%s",got[0].size(),f.size(),showst(status[0]).c_str());
      ok&=report("1518-byte frame: no overflow on the quad-SPI link",g,d); } }
  else { std::vector<uint8_t> f=frame_of(1518,99); run_frame(f);
    snprintf(d,sizeof d," %zu of %zu entries, status%s",got[0].size(),f.size(),showst(status[0]).c_str());
    ok&=report("1518-byte frame at slow SCK: overflow reported",status[0].size()==1&&(status[0][0]&0x10)&&(status[0][0]&1),d); }
  // CS_n raised at random part-way through a byte (1 transaction in 3), SCK levels stretched by up to 4 clocks: the
  // instructions still arrive intact (the program is resent under these conditions) and so do the results.
  Q_ABORT=3; Q_JITTER=4; long in0=q_bytes_in;
  program_eth();
  { bool g=true; for(int s=1;s<=4;s++) g&=run_frame(frame_of(Q_HALF<=4?64+s*53:64,40+s));
    snprintf(d,sizeof d," %ld cut short (%ld mid-byte), %ld instruction bytes",q_aborts,q_aborts_mid,q_bytes_in-in0);
    ok&=report("CS_n cut short at random, SCK jitter: nothing lost",g&&q_aborts_mid>=5,d); }
  Q_ABORT=0; Q_JITTER=0;
  // Flow control: 64 bytes streamed into a UART transmit frame on chain B (R clocks per bit) while it runs. The host FIFO holds
  // 32 entries, so the host must hold SCK before a DATA instruction while HOST_FULL_B is high; nothing may be dropped.
  // The line runs at R = 8*HALF clocks per bit, so the host (24*HALF clocks per UART byte's three DATA instructions) is about
  // three times faster than the line and always reaches HOST_FULL.
  { R=8*Q_HALF; CH=1; program(cat({I_halt(),I_clear()}));
    std::vector<unsigned> msg; B q; for(int i=0;i<64;i++){ unsigned b=(i*29+7)&0xFF; msg.push_back(b); B x=I_data(8,b); q.insert(q.end(),x.begin(),x.end());
      B y=I_data(1,1); q.insert(q.end(),y.begin(),y.end()); if(i<63){ B z=I_data(1,0); q.insert(q.end(),z.begin(),z.end()); } }
    program(cat({I_order(0),I_line(0,0),I_clock(ASYNC,R),I_out(3,1),I_start(0,1,0,1),I_main(8+63*10+1,1)}));
    clear_results(); heard.clear(); long h0=q_holds;
    B first(q.begin(),q.begin()+6), rest(q.begin()+6,q.end());
    program(cat({first,I_run(2)})); program(rest);
    for(int i=0;i<64*10*R/100+400 && status[1].empty();i++) idle(100); wait_return(); idle(12*R);   // the status can come before the last entry (10 bits) has left the pin
    if(getenv("QDBG")) printf("    status B%s flags%s holds %ld heard %zu armedB %d fullB %d\n",showst(status[1]).c_str(),showst(global_flags).c_str(),q_holds-h0,heard.size(),(int)t.p_armed__b.get<bool>(),(int)t.p_host__full__b.get<bool>());
    snprintf(d,sizeof d," %zu of 64 bytes heard, host held SCK %ld clocks, flags%s status%s",heard.size(),q_holds-h0,showst(global_flags).c_str(),showst(status[1]).c_str());
    ok&=report("HOST_FULL flow control: 64 bytes through a 32-entry FIFO",heard==msg&&global_flags.empty()&&status[1]==std::vector<unsigned>({1})&&q_holds>h0&&!link_stalled,d); CH=0; }
  printf(ok?"ALL PASS\n":"FAILED\n"); return !ok; }
