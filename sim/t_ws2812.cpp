// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: sim/t_ws2812.cpp
// Type: Test: WS2812 addressable LED strip transmit (v0.7.5 programs, no RTL change)
// Author: Paul Vincent Bezzina
// Language: C++ (CXXRTL bench)
// Description: A WS2812 bit is 1.25 us: about 0.4 us high then 0.85 us low for a 0, 0.8 us high then 0.45 us low for a 1,
// each part +-150 ns (WS2812B datasheet); the line low for over 50 us latches the colours. Channel A sends each LED bit
// as three NRZ bits of 400 ns (ASYNC, DIV 20 at 50 MHz): 100 for a 0, 110 for a 1. The host does the expansion, so
// one LED (24 bits, green, red, blue, MSB first) is 72 line bits, 9 DATA entries. OUT drives always and idles low.
// The capture of the pin is decoded by its high and low times alone, as an LED would, and every time is checked
// against the datasheet. Short strips are loaded whole before RUN WRITE and run on either host link; a 60-LED strip
// is streamed and needs the quad-SPI link (PROEM_LINK=qspi), where the bench honours HOST_FULL.
// =============================================================================
#include "bench.h"
#include <algorithm>
#include <cmath>
const double TCLK=20.0;
std::vector<signed char> cap; bool capturing=false;
void env_led(){ int oe=t.p_data__oe__a.get<bool>(), d=t.p_data__out__a.get<bool>(); if(capturing) cap.push_back(oe?d:-1); pin_in=0; }
struct Led{ unsigned g,r,b; };
// One LED's 72 line bits as 9 bytes, MSB first: each colour bit b becomes 1, b, 0.
std::vector<unsigned> expand(const Led&l){ std::vector<int> bits; unsigned w=(l.g<<16)|(l.r<<8)|l.b;
  for(int i=23;i>=0;i--){ int b=(w>>i)&1; bits.push_back(1); bits.push_back(b); bits.push_back(0); }
  std::vector<unsigned> by; for(size_t k=0;k<bits.size();k+=8){ unsigned v=0; for(int j=0;j<8;j++) v=(v<<1)|bits[k+j]; by.push_back(v); } return by; }
void setup(){ CH=0; program(cat({I_halt(),I_clear(),I_order(1),I_line(0,0),I_clock(ASYNC,20),I_out(3,0),I_start(0,0,0,1)})); }
// Sends a strip: MAIN for 72 bits per LED, the first `preload` entries, RUN WRITE, then the rest.
void send_strip(const std::vector<Led>&s,size_t preload){ CH=0; B first=I_main(72*(unsigned)s.size(),1), rest; size_t n=0;
  for(const Led&l:s) for(unsigned v:expand(l)){ B d=I_data(8,v); B&dst=(n++<preload)?first:rest; dst.insert(dst.end(),d.begin(),d.end()); }
  B r=I_run(2); first.insert(first.end(),r.begin(),r.end()); program(first); if(!rest.empty()) program(rest); }
struct Result{ std::vector<Led> leds; double hi0[2]={1e9,-1e9},lo0[2]={1e9,-1e9},hi1[2]={1e9,-1e9},lo1[2]={1e9,-1e9}; double latch=0; bool released=false, timing=true; };
// Decodes the capture by pulse widths: a high over 600 ns is a 1. Checks every high and low time against the datasheet.
Result decode(){ Result r; std::vector<int> bits; size_t i=0;
  for(signed char v:cap) if(v<0) r.released=true;
  while(i<cap.size() && cap[i]!=1) i++;
  while(i<cap.size()){ size_t rs=i; while(i<cap.size() && cap[i]==1) i++; size_t fl=i; while(i<cap.size() && cap[i]!=1) i++;
    double hi=(fl-rs)*TCLK, lo=(i-fl)*TCLK; int b=hi>600; bits.push_back(b);
    double*H=b?r.hi1:r.hi0; H[0]=std::min(H[0],hi); H[1]=std::max(H[1],hi);
    if(std::fabs(hi-(b?800:400))>150) r.timing=false;
    if(i<cap.size()){ double*L=b?r.lo1:r.lo0; L[0]=std::min(L[0],lo); L[1]=std::max(L[1],lo); if(std::fabs(lo-(b?450:850))>150) r.timing=false; }
    else r.latch=lo; }
  for(size_t k=0;k+24<=bits.size();k+=24){ unsigned w=0; for(int j=0;j<24;j++) w=(w<<1)|bits[k+j]; r.leds.push_back({(w>>16)&0xFF,(w>>8)&0xFF,w&0xFF}); }
  if(bits.size()%24) r.timing=false;
  return r; }
bool same(const std::vector<Led>&a,const std::vector<Led>&b){ if(a.size()!=b.size()) return false;
  for(size_t i=0;i<a.size();i++) if(a[i].g!=b[i].g||a[i].r!=b[i].r||a[i].b!=b[i].b) return false; return true; }
bool run_strip(const char*name,const std::vector<Led>&s,size_t preload){
  clear_results(); cap.clear(); capturing=true; send_strip(s,preload);
  for(long n=0;n<4000000 && status[0].empty();n++) clk();
  idle(3000); wait_return(); capturing=false;            // 60 us of line after the strip: the latch
  Result r=decode();
  bool ok=same(r.leds,s) && r.timing && !r.released && r.latch>=50000 && status[0]==std::vector<unsigned>({1});
  char d[200]; snprintf(d,sizeof d," %zu LEDs; 0: %.0f-%.0f high %.0f-%.0f low; 1: %.0f-%.0f high %.0f-%.0f low ns; latch %.0f us; status%s",
    r.leds.size(),r.hi0[0],r.hi0[1],r.lo0[0],r.lo0[1],r.hi1[0],r.hi1[1],r.lo1[0],r.lo1[1],r.latch/1000,showst(status[0]).c_str());
  return report(name,ok,d); }
int main(){ env=env_led; power_on(); bool ok=true; srand(11);
  setup();
  { capturing=true; idle(200); capturing=false; bool low=true; for(signed char v:cap) if(v!=0) low=false; cap.clear();
    ok&=report("line driven low before the first strip",low); }
  ok&=run_strip("3 LEDs: red, green, blue",{{0,0xFF,0},{0xFF,0,0},{0,0,0xFF}},27);
  ok&=run_strip("3 LEDs: all bits 1, all 0, alternating",{{0xFF,0xFF,0xFF},{0,0,0},{0xAA,0x55,0xA5}},27);
  ok&=run_strip("1 LED, sent again after the latch: a new colour",{{0x12,0x34,0x56}},9);
  if(LINK_QSPI){ std::vector<Led> s; for(int i=0;i<60;i++) s.push_back({(unsigned)rand()&0xFF,(unsigned)rand()&0xFF,(unsigned)rand()&0xFF});
    ok&=run_strip("60 LEDs streamed over quad SPI (540 entries)",s,20); }
  else printf("  (60-LED streamed strip: run with PROEM_LINK=qspi)\n");
  printf(ok?"ALL PASS\n":"FAILED\n"); return ok?0:1; }
