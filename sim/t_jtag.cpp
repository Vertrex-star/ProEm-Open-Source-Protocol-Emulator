// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: sim/t_jtag.cpp
// Type: Test, pin level (CXXRTL)
// Device under test: protocol_emulator (src/top/protocol_emulator.sv)
// Author: Paul Vincent Bezzina
// Language: C++14
// Description: JTAG host built from existing instructions, against an IEEE 1149.1 TAP model. Chain A generates TCK
// and sends the TMS sequence; chain B, clocked by TCK, either sends TDI (write scans) or reads TDO while holding TDI
// at 1 (read scans). Tests reset to Test-Logic-Reset, an IDCODE read, an IR scan, a 32-bit DR write and its
// read-back, BYPASS, and the TAP state after every scan. Full scans (v0.8.0) send any TDI and capture
// TDO in one pass: a two-pin line code sends TMS on chain A's data pin and TDI on its pair pin (uio[1]), chain B reads TDO.
// =============================================================================

#include "bench.h"

// ---- pins: uio[0] TMS (A data), uio[2] TCK (A clock, read back on pin 2), uio[3] TDI (B data), uio[6] TDO (input)
// ---- TAP model (IEEE 1149.1): samples TMS and TDI on the rising edge of TCK, changes TDO on the falling edge
enum { TLR, RTI, SELDR, CAPDR, SHDR, EX1DR, PADR, EX2DR, UPDR, SELIR, CAPIR, SHIR, EX1IR, PAIR_, EX2IR, UPIR };
static const int NEXT[16][2]={ {RTI,TLR},{RTI,SELDR},{CAPDR,SELIR},{SHDR,EX1DR},{SHDR,EX1DR},{PADR,UPDR},{PADR,EX2DR},{SHDR,UPDR},
  {RTI,SELDR},{CAPIR,TLR},{SHIR,EX1IR},{SHIR,EX1IR},{PAIR_,UPIR},{PAIR_,EX2IR},{SHIR,UPIR},{RTI,SELDR} };
const unsigned IDCODE=0x4BA00477u, IR_IDCODE=0xE, IR_BYPASS=0xF, IR_USER=0x8;
struct Tap { int st=TLR; unsigned ir=IR_IDCODE, irsh=0, user=0; unsigned long long dr=0; int drlen=32; int tdo=1, tdo_on=0; int prev=0; int rises=0; } tap;
static int pad_tms(){ return t.p_data__oe__a.get<bool>() ? t.p_data__out__a.get<bool>() : 1; }
static bool full_scan=false;    // TDI on chain A's pair pin instead of chain B
static int pad_tdi(){ if(full_scan) return t.p_pair__oe__a.get<bool>() ? t.p_pair__out__a.get<bool>() : 1; return t.p_data__oe__b.get<bool>() ? t.p_data__out__b.get<bool>() : 1; }
static int pad_tck(){ return t.p_clock__oe__a.get<bool>() ? t.p_clock__out__a.get<bool>() : 0; }
static void tap_rise(int tms,int tdi){ tap.rises++;
  switch(tap.st){
    case CAPDR: tap.drlen = tap.ir==IR_BYPASS?1:32; tap.dr = tap.ir==IR_IDCODE?IDCODE : tap.ir==IR_USER?tap.user : 0; break;
    case SHDR: tap.dr = (tap.dr>>1) | ((unsigned long long)tdi<<(tap.drlen-1)); break;
    case UPDR: break;
    case CAPIR: tap.irsh=0x1; break;
    case SHIR: tap.irsh = (tap.irsh>>1) | ((unsigned)tdi<<3); break;
    default: break; }
  int was=tap.st; tap.st=NEXT[tap.st][tms];
  if(tap.st==UPDR && was!=UPDR && tap.ir==IR_USER) tap.user=(unsigned)tap.dr;   // update on entering Update-DR
  if(tap.st==UPIR && was!=UPIR) tap.ir=tap.irsh;
  if(tap.st==TLR) tap.ir=IR_IDCODE; }
static void tap_fall(){ if(tap.st==SHDR){ tap.tdo_on=1; tap.tdo=(int)(tap.dr&1); } else if(tap.st==SHIR){ tap.tdo_on=1; tap.tdo=(int)(tap.irsh&1); } else tap.tdo_on=0; }
void env_jtag(){ int tck=pad_tck();
  if(tck&&!tap.prev) tap_rise(pad_tms(),pad_tdi());
  if(!tck&&tap.prev) tap_fall();
  tap.prev=tck;
  int tdo=tap.tdo_on?tap.tdo:1;
  pin_in=(unsigned)pad_tms() | ((unsigned)tck<<2) | ((unsigned)pad_tdi()<<3) | ((unsigned)tdo<<6); }

// ---- host side
static int HALF=5;
static void wait_select(int ch){ for(long i=0;i<400000;i++){ bool idle = ch? t.p_select__out__b.get<bool>() : t.p_select__out__a.get<bool>(); if(idle) break; clk(); } }
static void wait_status(int ch,size_t n=1){ for(long i=0;i<400000&&status[ch].size()<n;i++) clk(); }
static B data_bits(const std::vector<int>&bits,size_t from){ B o; for(size_t i=from;i<bits.size();i+=8){ unsigned v=0,n=0; for(size_t j=i;j<bits.size()&&j<i+8;j++,n++) v|=(unsigned)bits[j]<<n; B d=I_data(n,v); o.insert(o.end(),d.begin(),d.end()); } return o; }
// chain A: TCK generated on its clock pin, TMS on its data pin; START sends the first bit, MAIN the rest
static B tms_frame(const std::vector<int>&tms){ CH=0; B p=cat({I_start((unsigned)tms[0],1,0,1),I_main((unsigned)tms.size()-1,1)}); B d=data_bits(tms,1); p.insert(p.end(),d.begin(),d.end()); B r=I_run(2); p.insert(p.end(),r.begin(),r.end()); return p; }
static void setup_a(){ CH=0; program(cat({I_clear(),I_order(0),I_line(0,0),I_clock(GENERATE,(unsigned)HALF,2,0,0),I_out(3,1),I_wdog(60000)})); }
// chain B as TDI sender, clocked by TCK (changes on the falling edge, so TDI is steady at every rising edge)
static void setup_b_write(const std::vector<int>&tdi){ CH=1; B p=cat({I_clear(),I_order(0),I_line(0,3),I_clock(SYNC,0,2,0,0),I_out(3,1),I_wdog(60000),
  I_start((unsigned)tdi[0],1,0,1),I_main((unsigned)tdi.size()-1,1)}); B d=data_bits(tdi,1); p.insert(p.end(),d.begin(),d.end()); B r=I_run(2); p.insert(p.end(),r.begin(),r.end()); program(p); CH=0; }
// chain B as TDO reader, clocked by TCK, holding TDI at 1; the condition START (TCK low) succeeds at once
static void setup_b_read(unsigned n){ CH=1; program(cat({I_clear(),I_order(0),I_line(0,6),I_clock(SYNC,0,2,0,0),I_out(3,1),I_wdog(60000),
  I_start(0,0,0,0,2),I_main(n,0,0,0,6),I_run(0)})); CH=0; }
static std::vector<int> dr_tms(int n){ std::vector<int> v={1,0,0}; for(int i=0;i<n-1;i++) v.push_back(0); v.push_back(1); v.push_back(1); v.push_back(0); return v; }
static std::vector<int> ir_tms(int n){ std::vector<int> v={1,1,0,0}; for(int i=0;i<n-1;i++) v.push_back(0); v.push_back(1); v.push_back(1); v.push_back(0); return v; }
// write scan: chain B sends TDI, chain A clocks the TMS sequence; first is the index of the first shift edge
static void write_scan(const std::vector<int>&tms,int first,unsigned long long value,int n){ std::vector<int> tdi(tms.size(),1);
  for(int i=0;i<n;i++) tdi[first+i]=(int)((value>>i)&1); clear_results(); setup_b_write(tdi); program(tms_frame(tms));
  wait_status(0); wait_status(1); wait_select(0); wait_return(); }
// read scan: chain B reads TDO on every TCK edge, the shift edges are picked out afterwards
static unsigned long long read_scan(const std::vector<int>&tms,int first,int n){ clear_results(); setup_b_read((unsigned)tms.size()); program(tms_frame(tms));
  wait_status(0); wait_status(1); wait_select(0); wait_return();
  std::vector<int> bits; for(auto&e:got[1]) for(unsigned i=0;i<e.first;i++) bits.push_back((e.second>>i)&1);
  unsigned long long v=0; for(int i=0;i<n&&first+i<(int)bits.size();i++) v|=(unsigned long long)bits[first+i]<<i; return v; }
static std::string hx(unsigned long long v){ char b[24]; snprintf(b,sizeof b," %08llX",v); return b; }
static const char*NAMES[16]={"TLR","RTI","SELDR","CAPDR","SHDR","EX1DR","PADR","EX2DR","UPDR","SELIR","CAPIR","SHIR","EX1IR","PAIR","EX2IR","UPIR"};

// Chain A: each data-bit pair (TMS, TDI) is one two-pin level. TMS on the data pin uio[0], TDI on the pair pin.
static B tx(int st,int b,int len,int lv,int nx){ return {op(0xF,5),(unsigned)((st<<5)|(b<<4)|len),(unsigned)lv,(unsigned)nx}; }
static void setup_pair(){ CH=0; program(cat({I_clear(),I_order(0),I_line(0,0,0,1),I_clock(GENERATE,(unsigned)HALF,2,0,0),I_out(3,1,1),I_wdog(60000),
  tx(0,0,0,0,1),tx(0,1,0,0,2),tx(1,0,1,0,0),tx(1,1,1,2,0),tx(2,0,1,1,0),tx(2,1,1,3,0),B{op(0xF,7),0x90,0,0}})); }
static unsigned long long scan(const std::vector<int>&tms,int first,unsigned long long v,int n){ std::vector<int> b; for(size_t i=0;i<tms.size();i++){ int k=(int)i-first; b.push_back(tms[i]); b.push_back(k>=0&&k<n?(int)((v>>k)&1):1); }
  clear_results(); CH=1; program(cat({I_clear(),I_order(0),I_line(0,6),I_clock(SYNC,0,2,0,0),I_out(0),I_wdog(60000),I_start(0,0,0,0,2),I_main((unsigned)tms.size(),0,0,0,6),I_run(0)}));
  CH=0; B p=cat({I_start(0,0,0,1),I_main((unsigned)b.size(),1)}); B d=data_bits(b,0); p.insert(p.end(),d.begin(),d.end()); B r=I_run(2); p.insert(p.end(),r.begin(),r.end()); int r0=tap.rises; program(p);
  wait_status(0); wait_status(1); wait_select(0); wait_return(); if(tap.rises-r0!=(int)tms.size()) printf("  clock edges %d, wanted %zu\n",tap.rises-r0,tms.size());
  std::vector<int> o; for(auto&e:got[1]) for(unsigned i=0;i<e.first;i++) o.push_back((e.second>>i)&1); unsigned long long x=0; for(int i=0;i<n&&first+i<(int)o.size();i++) x|=(unsigned long long)o[first+i]<<i; return x; }

int main(int argc,char**argv){ if(argc>1) HALF=atoi(argv[1]); env=env_jtag; power_on(); bool ok=true;
  tap.st=SHDR; tap.ir=IR_USER;   // start from an arbitrary state
  setup_a(); setup_b_read(6); program(tms_frame({1,1,1,1,1,0})); wait_status(0); wait_select(0); wait_return();
  ok&=report("five TMS ones reach Test-Logic-Reset, then Run-Test/Idle",tap.st==RTI&&tap.ir==IR_IDCODE,std::string(" ")+NAMES[tap.st]);
  unsigned long long id=read_scan(dr_tms(32),3,32);
  ok&=report("IDCODE read (DR scan, TDI held at 1)",id==IDCODE&&tap.st==RTI,hx(id));
  write_scan(ir_tms(4),4,IR_USER,4);
  ok&=report("IR scan selects USER (TDI sent by chain B)",tap.ir==IR_USER&&tap.st==RTI,hx(tap.ir));
  write_scan(dr_tms(32),3,0xCAFEF00Dull,32);
  ok&=report("32-bit DR write",tap.user==0xCAFEF00Du&&tap.st==RTI,hx(tap.user));
  unsigned long long rb=read_scan(dr_tms(32),3,32);
  ok&=report("DR read-back returns the written value",rb==0xCAFEF00Dull,hx(rb));
  ok&=report("the read scan shifted in ones (TDI held at 1)",tap.user==0xFFFFFFFFu,hx(tap.user));
  write_scan(ir_tms(4),4,IR_BYPASS,4);
  unsigned long long by=read_scan(dr_tms(1),3,1);
  ok&=report("BYPASS: 1-bit register, captures 0",tap.ir==IR_BYPASS&&by==0&&tap.st==RTI,hx(by));
  // ---- full scans, TMS and TDI from chain A
  full_scan=true; setup_pair(); scan({1,1,1,1,1,0},0,63,6);
  id=scan(dr_tms(32),3,0x12345678,32);
  ok&=report("full scan: IDCODE read while sending 12345678",id==IDCODE&&(unsigned)tap.dr==0x12345678u,hx(id)+hx(tap.dr));
  unsigned long long cap=scan(ir_tms(4),4,IR_USER,4);
  ok&=report("full scan: IR scan returns its capture value",tap.ir==IR_USER&&cap==1,hx(cap));
  unsigned prev=tap.user, v=7; int good=0;
  for(int k=0;k<20;k++){ v=v*1664525u+1013904223u; unsigned long long r=scan(dr_tms(32),3,v,32); good+=r==prev&&tap.user==v&&tap.st==RTI; prev=v; }
  ok&=report("full scan: 20 random words written and read in one pass",good==20,std::to_string(good)+"/20");
  printf(ok?"ALL PASS\n":"FAILED\n"); return !ok; }
