// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: sim/bench.h
// Type: Test bench (shared by every test)
// Device under test: protocol_emulator (src/top/protocol_emulator.sv)
// Author: Paul Vincent Bezzina
// Language: C++14
// Description: Shared test bench. Drives the host link (the UART, or the quad-SPI link when PROEM_LINK=qspi is set) and
// decodes what comes back into data entries, frame status and link flags; tests set the protocol pins through env().
// =============================================================================

#include "emu_sim.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <vector>
#include <deque>
#include <string>
#include <utility>
#include <functional>
#include <cstring>
using namespace cxxrtl_design;
typedef std::vector<std::pair<unsigned,unsigned>> V;
typedef std::vector<unsigned> B;
p_protocol__emulator t;
int INS_R=16, RET_R=0, CH=0; long cycles=0;
std::deque<int> serial;
std::function<void()> env=[](){};
unsigned pin_in=0;
V got[2]; std::vector<unsigned> status[2]; std::vector<unsigned> global_flags;
int ret_state=0, ret_count=0, ret_bit=0; unsigned ret_byte=0; std::vector<unsigned> ret_bytes;
void ret_message(unsigned h,unsigned v){
  if((h&0xC0)==0xC0) global_flags.push_back(v);
  else { int c=(h>>5)&1; unsigned len=h&15; if(len==15) status[c].push_back(v); else got[c].push_back({len,v}); } }
void ret_decode(){ int r=RET_R?RET_R:INS_R; int lv=t.p_tx__serial.get<bool>();
  if(ret_state==0){ if(!lv){ if(r<2){ ret_state=2; ret_bit=0; ret_byte=0; ret_count=1; } else { ret_state=1; ret_count=r/2; } } return; }
  if(--ret_count>0) return;
  if(ret_state==1){ if(lv){ ret_state=0; return; } ret_state=2; ret_bit=0; ret_byte=0; ret_count=r; return; }
  if(ret_state==2){ ret_byte|=(unsigned)lv<<ret_bit; ret_bit++; ret_count=r; if(ret_bit==8) ret_state=3; return; }
  if(ret_state==3){ ret_bytes.push_back(ret_byte); ret_state=0;
    if(ret_bytes.size()==2){ unsigned h=ret_bytes[0], v=ret_bytes[1]; ret_bytes.clear(); ret_message(h,v); } } }

// ---- Quad-SPI host (PROEM_LINK=qspi): SPI mode 0, SCK half period Q_HALF clocks (3: SCK at clk/6, the fastest allowed), CS_n
// low for up to Q_TXN bytes at a time. It sends the queued instruction bytes, or 0x00 (NOP) when it only polls for results, and
// reads OUT[3:0] at every rising edge. Q_JITTER stretches each SCK level by 0..Q_JITTER clocks at random; Q_ABORT (1 in N)
// raises CS_n part-way through a byte, which the chip must survive without losing or repeating a byte.
int LINK_QSPI=0, Q_HALF=3, Q_TXN=16, Q_JITTER=0, Q_ABORT=0, Q_POLL=1, Q_FLOW=1; long q_holds=0;
std::deque<unsigned> qtx;
int q_cs=1, q_sck=0, q_state=0, q_count=0, q_nib=0, q_left=0, q_abort_at=-1; unsigned q_din=0, q_cur=0, q_curreal=0, q_rxhi=0;
std::vector<unsigned> q_sent_now; unsigned q_rng=12345; long q_last_real=0; int q_need=0; unsigned q_first=0; long q_bytes_in=0, q_bytes_out=0, q_aborts=0, q_aborts_mid=0;
unsigned q_rand(){ q_rng=q_rng*1103515245u+12345u; return (q_rng>>8)&0xFFFFFF; }
int q_len(){ return Q_HALF+(Q_JITTER?(int)(q_rand()%(Q_JITTER+1)):0); }
void q_received(unsigned b){ q_bytes_out++;
  if(q_need==0){ if(b==0) return; q_first=b; q_need=1; q_last_real=cycles; return; }
  q_need=0; q_last_real=cycles; ret_message(q_first,b); }
// one clock of the host: returns with the pin levels to apply before this clock edge
void qspi_host_step(){
  switch(q_state){
  case 0: // CS_n high: start a transaction after at least 6 clocks if there is something to send, or to poll
    q_cs=1; q_sck=0; if(++q_count>=6 && (!qtx.empty()||Q_POLL)){ q_cs=0; q_state=1; q_count=0; q_left=Q_TXN;
      q_abort_at=(Q_ABORT&&(q_rand()%Q_ABORT)==0)?(int)(q_rand()%(2*Q_TXN)):-1; } break;
  case 1: // CS_n setup: at least 5 clocks before the first rising edge (6 here)
    if(++q_count>=6){ q_state=2; q_count=0; q_nib=0;
      q_curreal=!qtx.empty(); q_cur=q_curreal?(qtx.front()&0xFF):0x00; q_din=(q_cur>>4)&15; q_sck=0; q_count=q_len(); } break;
  case 2: // SCK low half, lanes set; then the rising edge
    if(--q_count>0) break;
    if(q_abort_at==0){ q_state=4; q_count=Q_HALF; q_abort_at=-1; q_aborts++; if(q_nib) q_aborts_mid++; break; }
    // Flow control: before a DATA instruction, wait (SCK held low) while that channel's HOST_FULL is high. HOST_FULL follows a
    // FIFO write 4 clocks after the SCK rise that completed it, and this rise is at least 6 clocks after that one.
    if(Q_FLOW && q_nib==0 && q_curreal && (qtx.front()&0x100) &&
       ((qtx.front()>>3)&1 ? t.p_host__full__b.get<bool>() : t.p_host__full__a.get<bool>())){ q_count=1; q_holds++; break; }
    if(q_abort_at>0) q_abort_at--;
    { unsigned o=t.p_qspi__out.get<unsigned>()&15; q_sck=1; q_count=q_len(); q_state=3;
      if(q_nib==0){ q_rxhi=o; } else { q_received((q_rxhi<<4)|o); if(q_curreal){ qtx.pop_front(); q_bytes_in++; } } }
    break;
  case 3: // SCK high half; then the falling edge, with the next nibble on the lanes
    if(--q_count>0) break;
    q_sck=0;
    if(q_nib==0){ q_nib=1; q_din=q_cur&15; q_count=q_len(); q_state=2; }
    else if(--q_left>0){ q_nib=0; q_curreal=!qtx.empty(); q_cur=q_curreal?(qtx.front()&0xFF):0x00; q_din=(q_cur>>4)&15; q_count=q_len(); q_state=2; }
    else { q_state=4; q_count=Q_HALF; }
    break;
  case 4: // SCK low after the last edge, then CS_n up (a cut-short byte is simply resent by both sides)
    if(--q_count>0) break;
    q_cs=1; q_state=0; q_count=0; break; }
  t.p_qspi__sck.set<bool>(q_sck); t.p_qspi__cs__n.set<bool>(q_cs); t.p_qspi__in.set<unsigned>(q_din); }
// Instruction bytes still to reach the chip: a byte leaves the queue only once its second nibble is clocked in (polling with
// 0x00 is not busy).
bool q_busy(){ return !qtx.empty(); }
FILE*vcd=nullptr; unsigned vcd_last=0xFFFFFFFF;
void vcd_open(){ const char*f=getenv("PROEM_VCD"); if(!f) return; vcd=fopen(f,"w"); if(!vcd) return;
  fprintf(vcd,"$timescale 20 ns $end\n$scope module proem $end\n"); for(int i=0;i<8;i++) fprintf(vcd,"$var wire 1 %c p%d $end\n",'a'+i,i);
  fprintf(vcd,"$var wire 1 i rx_serial $end\n$var wire 1 j tx_serial $end\n$var wire 1 k select_a $end\n$var wire 1 l select_b $end\n$upscope $end\n$enddefinitions $end\n"); }
void vcd_sample(){ if(!vcd) return; unsigned v=(pin_in&0xFF)|((unsigned)t.p_rx__serial.get<bool>()<<8)|((unsigned)t.p_tx__serial.get<bool>()<<9)|((unsigned)t.p_select__out__a.get<bool>()<<10)|((unsigned)t.p_select__out__b.get<bool>()<<11);
  if(vcd_last==0xFFFFFFFF) vcd_last=~v&0xFFF; if(v==vcd_last) return; fprintf(vcd,"#%ld\n",cycles); for(int i=0;i<12;i++) if(((v^vcd_last)>>i)&1) fprintf(vcd,"%d%c\n",(v>>i)&1,'a'+i); vcd_last=v; }
void clk(){ vcd_sample(); int lv=1; if(!serial.empty()){ lv=serial.front(); serial.pop_front(); } t.p_rx__serial.set<bool>(lv); t.p_pin__in.set<unsigned>(pin_in);
  if(LINK_QSPI) qspi_host_step();
  t.p_clk.set<bool>(0); t.step(); t.p_clk.set<bool>(1); t.step(); cycles++; if(!LINK_QSPI) ret_decode(); env(); }
void idle(long n){ for(long i=0;i<n;i++) clk(); }
void put_level(int v){ for(int i=0;i<INS_R;i++) serial.push_back(v); }
void send_byte(unsigned b,int stop=1){ if(LINK_QSPI){ qtx.push_back(b&0xFF); return; } put_level(0); for(int i=0;i<8;i++) put_level((b>>i)&1); put_level(stop); put_level(1); }
// True while instruction bytes are still on their way to the chip, on either link.
bool link_busy(){ return LINK_QSPI ? q_busy() : !serial.empty(); }
void send(const B&bytes){ for(unsigned b:bytes){ if(LINK_QSPI) qtx.push_back(b&0x1FF); else send_byte(b&0xFF); } }
bool link_stalled=false;
// Waits for the instruction bytes to reach the chip. A host held off by HOST_FULL for 4 million clocks gives up and says so.
void settle(){ long n=0; while(link_busy()){ clk(); if(++n>4000000){ if(!link_stalled) printf("  host link stalled: %zu bytes not sent (HOST_FULL A %d B %d)\n",
  qtx.size(),(int)t.p_host__full__a.get<bool>(),(int)t.p_host__full__b.get<bool>()); link_stalled=true; qtx.clear(); break; } } idle(8); }
void program(const B&bytes){ send(bytes); settle(); }
void wait_return(long limit=2000000){ long quiet=0; int r=RET_R?RET_R:INS_R;
  // Quad SPI: poll for at least two transactions' time, and until nothing has come back for as long (480 clocks at clk/6).
  if(LINK_QSPI){ long txn=(long)Q_TXN*4*Q_HALF+30, start=cycles; if(txn<240) txn=240;
    for(long i=0;i<limit;i++){ clk(); if(q_busy()||q_need||cycles-start<2*txn||cycles-q_last_real<=2*txn) continue; break; } return; }
  for(long i=0;i<limit;i++){ bool busy=ret_state!=0||!t.p_tx__serial.get<bool>(); clk(); if(busy) quiet=0; else if(++quiet>30*r) break; } }
unsigned op(unsigned o,unsigned n=0){ return (o<<4)|(CH<<3)|(n&7); }
B I_start(unsigned val,unsigned cyc,int cap,int wr,int pin=0){ return {op(1),(unsigned)((wr<<7)|(cap<<6)|(cyc&15)),(unsigned)(pin&7),val&0xFF}; }
B I_hdr(int n,unsigned val,unsigned cyc,int cap,int wr,int grp=0,int sr=0,int any=0,int seek=0){ return {op(2,n),(unsigned)((wr<<7)|(cap<<6)|(grp<<4)|(cyc&15)),(unsigned)((sr<<7)|(any<<6)|(seek<<5)),val&0xFF}; }
B I_main(unsigned bits,int dir,int we=0,int ack=0,int pin=0,int sr=0){ return {op(3),(unsigned)((dir<<6)|(we<<5)|(ack<<4)|(sr<<3)|(pin&7)),(bits>>8)&0xFF,bits&0xFF}; }
B I_end(unsigned len,int pina,unsigned pat,int pair=0,int inv=0,int err=0,int pinb=0){ return {op(4),(unsigned)((len<<3)|(pina&7)),(unsigned)((pair<<7)|(inv<<6)|(err<<5)|(pinb&7)),(pat>>8)&0xFF,pat&0xFF}; }
B I_wdog(unsigned l){ return {op(5),(l>>8)&0xFF,l&0xFF}; }
B I_order(int msb){ return {op(6,msb)}; }
B I_run(int mode=0){ return {op(7,mode)}; }
B I_halt(){ return {op(8)}; }
B I_clear(){ return {op(9)}; }
B I_line(unsigned code,int pina,int stuff=0,int pinb=0,int inv=0,int sany=0,int bnd=0){ unsigned v=(code<<13)|(inv<<12)|(bnd<<11)|((pina&7)<<8)|(sany<<7)|((stuff&15)<<3)|(pinb&7); return {op(0xA),(v>>8)&0xFF,v&0xFF}; }
B I_clock(unsigned src,unsigned div,int pin=0,int edge=0,int idle=0,int etk=0){ unsigned v=(src<<30)|(edge<<28)|(idle<<27)|((pin&7)<<24)|(etk<<22)|(div&0x3FFFFF); return {op(0xB),(v>>24)&0xFF,(v>>16)&0xFF,(v>>8)&0xFF,v&0xFF}; }
B I_out(int drive,int idle=0,int pair=0,int eop=0,int i2c=0,int cshigh=0,int fwd=0){ return {op(0xD),(unsigned)((drive<<6)|(idle<<5)|(pair<<4)|(eop<<3)|(i2c<<2)|(cshigh<<1)|fwd)}; }
B I_link(unsigned div){ return {op(0xE),(div>>8)&0xFF,div&0xFF}; }
// DATA_MARK tags a DATA opcode (the only instruction that writes the host FIFO) for the quad-SPI host's flow control; it is
// never sent.
const unsigned DATA_MARK=0x100;
B I_data(unsigned len,unsigned val){ return {op(0xC,len-1)|DATA_MARK,val&0xFF}; }
B I_branch(int rule,int hit,int miss,int src,int block,unsigned mask,unsigned value){ return {op(0xF,rule),(unsigned)((hit<<6)|(miss<<4)|(src<<3)|(block&7)),mask&0xFF,value&0xFF}; }
enum { KEEP=0, GO_READ=1, GO_WRITE=2, ABORT=3 };
B I_crc_a(int width,int from,int init_ones,unsigned poly){ return {op(0xF,2),(unsigned)((((width-1)&15)<<4)|((from&7)<<1)|(init_ones&1)),(poly>>8)&0xFF,poly&0xFF}; }
B I_crc_b(int on,int check,int append,int inv,unsigned residue,int bytes=0,int span=0){ return {op(0xF,3),(unsigned)((on<<7)|(check<<6)|(append<<5)|(inv<<4)|(bytes<<3)|(span<<2)),(residue>>8)&0xFF,residue&0xFF}; }
B I_reply(int when,int len,int gap,unsigned pattern){ return {op(0xF,4),(unsigned)(((when&3)<<6)|(((len-1)&15)<<2)|(gap&3)),(pattern>>8)&0xFF,pattern&0xFF}; }
enum { REPLY_OFF=0, REPLY_GOOD=1, REPLY_BAD=2, REPLY_ALWAYS=3 };
unsigned crc_wire(const std::vector<int>&bits,int width,unsigned poly,int init_ones){ int sh=16-width; unsigned pa=(poly<<sh)&0xFFFF; unsigned c=init_ones?((0xFFFFu<<sh)&0xFFFF):0;
  for(int b:bits){ int fb=((c>>15)&1)^b; c=((c<<1)&0xFFFF)^(fb?pa:0); } return c; }
std::vector<int> crc_tx(unsigned c,int width,int inv){ if(inv) c=~c&0xFFFF; std::vector<int> o; for(int i=0;i<width;i++) o.push_back((c>>(15-i))&1); return o; }
std::vector<int> byte_bits(const std::vector<unsigned>&bytes,int msb){ std::vector<int> o; for(unsigned b:bytes) for(int k=0;k<8;k++) o.push_back(msb?((b>>(7-k))&1):((b>>k)&1)); return o; }
B cat(std::initializer_list<B> parts){ B o; for(auto&p:parts) o.insert(o.end(),p.begin(),p.end()); return o; }
enum { SYNC=0, ASYNC=1, GENERATE=2, RECOVER=3 };
void power_on(){ vcd_open(); const char*lk=getenv("PROEM_LINK"); if(lk&&!strcmp(lk,"qspi")) LINK_QSPI=1;
  if(getenv("PROEM_QSPI_HALF")) Q_HALF=atoi(getenv("PROEM_QSPI_HALF")); if(getenv("PROEM_QSPI_JITTER")) Q_JITTER=atoi(getenv("PROEM_QSPI_JITTER"));
  if(getenv("PROEM_QSPI_ABORT")) Q_ABORT=atoi(getenv("PROEM_QSPI_ABORT"));
  t.p_rx__serial.set<bool>(true); t.p_link__sel.set<bool>(LINK_QSPI); t.p_qspi__cs__n.set<bool>(true); t.p_qspi__sck.set<bool>(false); t.p_qspi__in.set<unsigned>(0);
  t.p_pin__in.set<unsigned>(pin_in); t.p_rst__n.set<bool>(0); t.step(); t.p_rst__n.set<bool>(1); t.step(); idle(20);
  if(!LINK_QSPI) send_byte(0x55); settle(); }
bool baud_ok(){ return LINK_QSPI ? t.p_link__qspi.get<bool>() : t.p_baud__locked.get<bool>(); }
unsigned rev8(unsigned v){ unsigned o=0; for(int i=0;i<8;i++) if((v>>i)&1) o|=1u<<(7-i); return o; }
void clear_results(){ for(int c=0;c<2;c++){ got[c].clear(); status[c].clear(); } global_flags.clear(); }
std::string show(const V&v){ std::string s; char b[16]; int n=0; for(auto&e:v){ if(n++==12){ s+=" ..."; break; } snprintf(b,sizeof b," %u:%02X",e.first,e.second); s+=b; } return s; }
std::string showst(const std::vector<unsigned>&v){ std::string s; char b[8]; for(auto x:v){ snprintf(b,sizeof b," %02X",x); s+=b; } return s; }
bool report(const char*name,bool ok,const std::string&detail=""){ printf("  %-54s%s %s\n",name,detail.c_str(),ok?"PASS":"FAIL"); return ok; }
