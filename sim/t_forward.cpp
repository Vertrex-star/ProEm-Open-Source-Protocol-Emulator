// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: sim/t_forward.cpp
// Type: Test: chain-to-chain forwarding (v0.7.6, OUT bit 0)
// Author: Paul Vincent Bezzina
// Language: C++ (CXXRTL bench)
// Description: With OUT bit 0 set on a chain, the data it receives goes into the other chain's host FIFO, so a protocol
// bridge runs without the host relaying each byte. Checked through both forward blocks, with the line on each side
// decoded by a model:
//   A to B: UART received on pin 2 (115,200 baud), sent on as SPI frames by chain B, while the host slips its own DATA
//           entries into chain B; the host gets chain A's statuses but none of its data.
//   B to A: UART received fast on pin 3, sent on as slow SPI by chain A: delivered bytes come in order and once, nothing
//           is lost until the buffers fill, and then overflows are reported. (A character arriving while the chain waits
//           for room for the previous status is not received at all and has no status of its own; see the docs.)
//   A to B: UART to UART at a different rate, the stop bit carried over as a second entry.
//   Off:    with OUT bit 0 clear, received data goes to the host as before.
// =============================================================================
#include "bench.h"
#include <algorithm>
// ---- UART senders driving input pins 2 and 3, one level per clock
std::deque<int> u2, u3;
void uart_queue(std::deque<int>&q,const std::vector<unsigned>&bytes,int div,int gap_bits){
  for(unsigned b:bytes){ for(int i=0;i<div;i++) q.push_back(0); for(int k=0;k<8;k++) for(int i=0;i<div;i++) q.push_back((b>>k)&1);
    for(int i=0;i<div*(1+gap_bits);i++) q.push_back(1); } }
// ---- decoders for each chain's outputs: SPI mode 0 (CS low, sample MOSI on the SCK rising edge, MSB first; a byte every
// 8 bits, since back-to-back frames keep CS low), and UART
struct Spi{ int prev_sck=0, cs_prev=1, bits=0; unsigned v=0; std::vector<unsigned> bytes; long frames=0, bad=0; };
struct Uart{ int state=0; long cnt=0; int k=0; unsigned v=0; std::vector<unsigned> bytes; long framing=0; };
Spi spiA, spiB; Uart uartB; int uartB_div=0;
void spi_step(Spi&s,int sck,int cs,int mosi){
  if(!cs && s.cs_prev){ s.bits=0; s.v=0; }
  if(!cs && sck && !s.prev_sck){ s.v=(s.v<<1)|mosi; s.bits++; if(s.bits==8){ s.bytes.push_back(s.v&0xFF); s.bits=0; s.v=0; } }
  if(cs && !s.cs_prev){ s.frames++; if(s.bits!=0) s.bad++; }
  s.prev_sck=sck; s.cs_prev=cs; }
void uart_step(Uart&u,int lv,int div){
  if(u.state==0){ if(!lv){ u.state=1; u.cnt=div/2; } return; }
  if(--u.cnt>0) return;
  if(u.state==1){ if(lv){ u.state=0; return; } u.state=2; u.k=0; u.v=0; u.cnt=div; return; }
  if(u.state==2){ u.v|=(unsigned)lv<<u.k; u.k++; u.cnt=div; if(u.k==8) u.state=3; return; }
  if(u.state==3){ if(!lv) u.framing++; u.bytes.push_back(u.v); u.state=0; } }
void env_fwd(){
  int l2=u2.empty()?1:u2.front(); if(!u2.empty()) u2.pop_front();
  int l3=u3.empty()?1:u3.front(); if(!u3.empty()) u3.pop_front();
  pin_in=(l2<<2)|(l3<<3);
  spi_step(spiB,t.p_clock__out__b.get<bool>(),t.p_select__out__b.get<bool>(),t.p_data__out__b.get<bool>());
  spi_step(spiA,t.p_clock__out__a.get<bool>(),t.p_select__out__a.get<bool>(),t.p_data__out__a.get<bool>());
  if(uartB_div) uart_step(uartB,t.p_data__oe__b.get<bool>()?t.p_data__out__b.get<bool>():1,uartB_div); }
// UART receive on a pin: START reads the start bit, MAIN reads `bits` (8, or 9 to keep the stop bit), LSB first.
B uart_rx(int pin,int div,int bits,int fwd){ return cat({I_halt(),I_clear(),I_order(0),I_line(0,pin),I_clock(ASYNC,(unsigned)div),
  I_out(0,0,0,0,0,0,fwd),I_start(0x00,1,0,0,pin),I_main((unsigned)bits,0,0,0,pin),I_run(0)}); }
// SPI controller: one 8-bit frame, MSB first, whenever an entry is waiting (plain RUN).
B spi_tx(int div){ return cat({I_halt(),I_clear(),I_order(1),I_line(0,0),I_clock(GENERATE,(unsigned)div,1,0,0),I_out(3,0),
  I_start(0,0,0,1),I_main(8,1),I_run(0)}); }
std::vector<unsigned> rnd(int n){ std::vector<unsigned> v; for(int i=0;i<n;i++) v.push_back(rand()&0x7F); return v; }  // 00-7F, apart from the host's E1-E4
// True if sub appears in full in the same order, each element used once.
bool in_order(const std::vector<unsigned>&sub,const std::vector<unsigned>&full){ size_t j=0;
  for(unsigned x:sub){ while(j<full.size() && full[j]!=x) j++; if(j==full.size()) return false; j++; } return true; }
long count_flag(const std::vector<unsigned>&st,unsigned bit){ long n=0; for(unsigned s:st) if(s&bit) n++; return n; }
void run_until_quiet(long most){ for(long n=0;n<most && !(u2.empty()&&u3.empty());n++) clk(); idle(40000); wait_return(); }
int main(){ env=env_fwd; power_on(); bool ok=true; srand(5);
  // ---- A to B: UART in on pin 2, SPI out of chain B; host DATA entries for chain B mixed in
  { clear_results(); CH=1; program(spi_tx(4)); CH=0; program(uart_rx(2,434,8,1));
    std::vector<unsigned> in=rnd(16), host={0xE1,0xE2,0xE3,0xE4};
    uart_queue(u2,in,434,1);
    for(int i=0;i<4;i++){ idle(434*10*3); CH=1; program(I_data(8,host[i])); }
    run_until_quiet(4000000);
    std::vector<unsigned> fwd_seen, host_seen; for(unsigned b:spiB.bytes) (b>=0xE0?host_seen:fwd_seen).push_back(b);
    bool noData=got[0].empty();
    ok&=report("A to B: UART bytes out of chain B as SPI frames, in order",fwd_seen==in&&spiB.bad==0,
      " "+std::to_string(fwd_seen.size())+" of "+std::to_string(in.size())+" forwarded, "+std::to_string(spiB.bad)+" bad frames");
    ok&=report("A to B: host DATA to chain B delivered alongside",host_seen==host," host bytes"+showst(host_seen));
    ok&=report("A to B: host gets chain A's statuses, none of its data",noData&&status[0]==std::vector<unsigned>(16,1),
      " data entries "+std::to_string(got[0].size())+", status A"+showst(status[0]));
    ok&=report("A to B: chain B reports each SPI frame",status[1]==std::vector<unsigned>(20,1),showst(status[1])); }
  // ---- B to A: fast UART into chain B on pin 3, slow SPI out of chain A; overflow accounting
  { clear_results(); spiA=Spi(); CH=0; program(spi_tx(100)); CH=1; program(uart_rx(3,20,8,1));
    std::vector<unsigned> in; for(int i=0;i<150;i++) in.push_back(i);
    uart_queue(u3,in,20,0);
    run_until_quiet(8000000); idle(150*1800); wait_return();
    long over=count_flag(status[1],0x10), complete=count_flag(status[1],0x01), clean=0; for(unsigned x:status[1]) if(x==0x01) clean++;
    size_t prefix=0; while(prefix<spiA.bytes.size() && spiA.bytes[prefix]==prefix) prefix++;
    char d[200]; snprintf(d,sizeof d," %zu delivered (first %zu all), %ld clean and %ld overflow statuses, of %zu sent",spiA.bytes.size(),prefix,clean,over,in.size());
    ok&=report("B to A: delivered bytes in order, none twice",in_order(spiA.bytes,in)&&spiA.bad==0,d);
    // Chain B's 64-entry frame buffer holds a data entry and a status per character, and chain A's FIFO 32 more entries:
    // about 64 characters fit before anything is lost.
    ok&=report("B to A: nothing lost until the buffers fill",prefix>=60,d);
    ok&=report("B to A: overflow reported once they do",over>0,d);
    ok&=report("B to A: every clean frame's byte delivered",(long)spiA.bytes.size()>=clean&&(long)spiA.bytes.size()<=complete,d);
    ok&=report("B to A: host got no chain B data",got[1].empty()," data entries "+std::to_string(got[1].size())); }
  // ---- A to B: UART to UART, 300 to 600 clocks per bit, the received stop bit sent on as the second entry
  { clear_results(); uartB=Uart();
    CH=1; program(cat({I_halt(),I_clear(),I_order(0),I_line(0,0),I_clock(ASYNC,300),I_out(3,1),I_start(0x00,1,0,1),I_main(9,1),I_run(0)}));
    idle(1000); uartB_div=300;                           // decode once chain B's line idles high
    CH=0; program(uart_rx(2,600,9,1));
    std::vector<unsigned> in=rnd(10); uart_queue(u2,in,600,1); run_until_quiet(4000000);
    ok&=report("A to B: UART to UART at twice the rate, stop bit carried over",uartB.bytes==in&&uartB.framing==0,
      " got"+showst(uartB.bytes)+", framing errors "+std::to_string(uartB.framing)); uartB_div=0; }
  // ---- off: the same receive with OUT bit 0 clear returns the data to the host
  { clear_results(); CH=0; program(uart_rx(2,434,8,0)); std::vector<unsigned> in=rnd(4); uart_queue(u2,in,434,1); run_until_quiet(2000000);
    V exp; for(unsigned b:in) exp.push_back({8,b});
    ok&=report("off: received data goes to the host as before",got[0]==exp&&status[0]==std::vector<unsigned>(4,1),show(got[0])); }
  printf(ok?"ALL PASS\n":"FAILED\n"); return ok?0:1; }
