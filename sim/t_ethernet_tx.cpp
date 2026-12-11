// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: sim/t_ethernet_tx.cpp
// Type: Test, pin level (CXXRTL)
// Device under test: protocol_emulator (src/top/protocol_emulator.sv)
// Author: Paul Vincent Bezzina
// Language: C++14
// Description: 10BASE-T transmit at 50 MHz (5 clocks per bit), over the quad-SPI host link, which can feed it. Channel A
// sends preamble, SFD, frame and FCS (the FCS computed by the host) as Manchester on uio[0], with the complement on uio[1]
// for a differential driver; channel B receives the same line (the receive program of eth_rx_setup in proem_host.py). An independent
// software receiver also decodes the waveform at the pin, with its clock 100 ppm fast and 100 ppm slow, and checks every
// edge against the 802.3 transmit figures: each bit is exactly 100 ns, its mid-bit edge comes 40 ns in (half bits of 40
// and 60 ns: a 10 Mb/s half bit is 2.5 clocks), so edges 8.0 bit times apart are exact and edges 8.5 bit times apart are
// 10 ns off, inside the +-11 ns the UNH-IOL MAU tests allow. Then TP_IDL, a link pulse between frames, and the reply
// example of the ISA document: an ARP request arrives on uio[6], the host answers it, channel A sends the ARP reply.
// Usage: t_ethernet_tx
// =============================================================================

#include "bench.h"
#include <algorithm>
#include <cmath>
const double T=100.0, TCLK=20.0; const int ARPPIN=6;
// ---- capture of channel A's pins, one sample per clock (-1 = released)
std::vector<signed char> capData, capPair; bool capturing=false; long pairBad=0;
// ---- a 10BASE-T sender for the request on uio[6] (jittered, as in t_ethernet)
std::vector<std::pair<double,int>> edges6; size_t e6=0; int line6=0; double now6=0;
void env_tx(){
  int oe=t.p_data__oe__a.get<bool>(), d=t.p_data__out__a.get<bool>(), poe=t.p_pair__oe__a.get<bool>(), p=t.p_pair__out__a.get<bool>();
  if(capturing){ capData.push_back(oe?d:-1); capPair.push_back(poe?p:-1); if(oe&&poe&&p==d) pairBad++; }
  now6+=TCLK; while(e6<edges6.size() && edges6[e6].first<=now6){ line6=edges6[e6].second; e6++; }
  pin_in=(oe?d:0) | (line6<<ARPPIN); }
uint32_t crc32(const std::vector<uint8_t>&d){ uint32_t c=0xFFFFFFFF; for(uint8_t b:d){ c^=b; for(int k=0;k<8;k++) c=(c>>1)^(0xEDB88320&(-(c&1))); } return ~c; }
std::vector<uint8_t> with_fcs(std::vector<uint8_t> f){ uint32_t c=crc32(f); for(int i=0;i<4;i++) f.push_back((c>>(8*i))&0xFF); return f; }
// ---- the programs (the same bytes host/proem_host.py's eth_tx and eth_rx build)
void program_tx(){ CH=0; program(cat({I_halt(),I_clear(),I_line(3,0),I_clock(RECOVER,5),I_out(1,0,1,1),I_start(0x55,8,0,1),
  I_hdr(1,0x55,8,0,1),I_hdr(2,0x55,8,0,1),I_hdr(3,0x55,8,0,1),I_hdr(4,0x55,8,0,1),I_hdr(5,0x55,8,0,1),I_hdr(6,0x55,8,0,1)})); }
void program_rx(int pin){ CH=1; program(cat({I_halt(),I_clear(),I_line(3,pin),I_clock(RECOVER,5,pin,0,0,1),I_start(0xD5,8,0,0,pin),I_main(0,0,1,0,pin),I_end(8,pin,0xFF),I_run(0)})); }
// Sends one frame (destination .. FCS) on channel A: MAIN covers the SFD and the frame; the first entries go before RUN WRITE.
void send_frame(const std::vector<uint8_t>&f){ CH=0; B first=I_main(8*(unsigned)(f.size()+1),1); B rest;
  std::vector<uint8_t> w; w.push_back(0xD5); w.insert(w.end(),f.begin(),f.end());
  for(size_t i=0;i<w.size();i++){ B d=I_data(8,w[i]); B&dst=(i<20)?first:rest; dst.insert(dst.end(),d.begin(),d.end()); }
  B r=I_run(2); first.insert(first.end(),r.begin(),r.end()); program(first); program(rest); }
// ---- the software receiver: edges from the capture, timed by a clock off by ppm, decoded from the mid-bit edges
struct Edge{ double t; int rise; };
std::vector<Edge> edges_of(const std::vector<signed char>&c,double ppm,double phase){ std::vector<Edge> e; int prev=0;
  for(size_t i=0;i<c.size();i++){ int v=c[i]<0?0:c[i]; if(v!=prev) e.push_back({(i*TCLK+phase)*(1.0+ppm*1e-6),v}); prev=v; } return e; }
struct Decoded{ std::vector<uint8_t> frame; bool sfd=false; double midMin=1e9,midMax=-1e9,bndMin=1e9,bndMax=-1e9,idle=0; size_t dataEdges=0; };
Decoded decode(const std::vector<Edge>&e){ Decoded r; if(e.empty()) return r; std::vector<int> bits; double tm=e[0].t; bits.push_back(e[0].rise); double lastHigh=0, lastRise=e[0].t;
  for(size_t i=1;i<e.size();i++){ double dt=e[i].t-tm; r.dataEdges=i;
    if(e[i].rise) lastRise=e[i].t;
    if(dt<0.75*T){ r.bndMin=std::min(r.bndMin,dt-T/2); r.bndMax=std::max(r.bndMax,dt-T/2); continue; }
    if(dt<=1.25*T){ r.midMin=std::min(r.midMin,dt-T); r.midMax=std::max(r.midMax,dt-T); bits.push_back(e[i].rise); tm=e[i].t; continue; }
    if(!e[i].rise){ lastHigh=e[i].t-lastRise; } break; }
  r.idle=lastHigh;
  size_t k=0; unsigned sh=0; for(;k<bits.size();k++){ sh=((sh<<1)|bits[k])&0xFF; if(k>=7 && sh==0xAB){ r.sfd=true; k++; break; } }
  for(;k+8<=bits.size();k+=8){ unsigned b=0; for(int j=0;j<8;j++) b|=bits[k+j]<<j; r.frame.push_back(b); }
  return r; }
// Worst error of edges k bit times after another (k = 8.0 or 8.5), as the UNH-IOL MAU transmit-jitter tests measure it.
void jitter(const std::vector<Edge>&e,double k,double&lo,double&hi){ lo=1e9; hi=-1e9; size_t j=0;
  for(size_t i=0;i<e.size();i++){ while(j<e.size() && e[j].t<e[i].t+k*T-0.25*T) j++;
    for(size_t m=j;m<e.size() && e[m].t<=e[i].t+k*T+0.25*T;m++){ double err=e[m].t-e[i].t-k*T; lo=std::min(lo,err); hi=std::max(hi,err); } } }
bool fcs_ok(const std::vector<uint8_t>&f){ if(f.size()<5) return false; uint32_t c=crc32(std::vector<uint8_t>(f.begin(),f.end()-4)); return f[f.size()-4]==(c&0xFF)&&f[f.size()-3]==((c>>8)&0xFF)&&f[f.size()-2]==((c>>16)&0xFF)&&f[f.size()-1]==(c>>24); }
std::vector<uint8_t> rx_bytes(int c){ std::vector<uint8_t> v; for(auto&x:got[c]) v.push_back(x.second); return v; }
int main(){ setenv("PROEM_LINK","qspi",1); env=env_tx; power_on(); bool ok=true; char d[200];
  program_rx(0); program_tx();
  srand(7); int sizes[]={64,128,512,1518}; double jlo8=1e9,jhi8=-1e9,jlo85=1e9,jhi85=-1e9;
  for(int n:sizes){ std::vector<uint8_t> f(6,0xFF); f.insert(f.end(),{0x02,0x00,0x00,0x00,0x00,0x01,0x08,0x00});
    while((int)f.size()<n-4) f.push_back(rand()&0xFF); f=with_fcs(f);
    clear_results(); capData.clear(); capPair.clear(); capturing=true; long c0=cycles;
    send_frame(f); for(int i=0;i<4000 && (status[0].empty()||status[1].empty());i++) idle(100); wait_return(); idle(400); capturing=false;
    std::vector<uint8_t> rb=rx_bytes(1); bool chipOk=rb==f && status[0]==std::vector<unsigned>({1}) && status[1]==std::vector<unsigned>({1});
    bool modelOk=true; double mlo=1e9,mhi=-1e9,blo=1e9,bhi=-1e9,idl=0;
    for(double ppm: {0.0,100.0,-100.0}){ Decoded r=decode(edges_of(capData,ppm,7.0)); modelOk&=r.sfd && r.frame==f && fcs_ok(r.frame);
      if(ppm==0){ mlo=r.midMin; mhi=r.midMax; blo=r.bndMin; bhi=r.bndMax; idl=r.idle; } }
    double a,b; auto E=edges_of(capData,0,0); E.resize(decode(E).dataEdges); jitter(E,8.0,a,b); jlo8=std::min(jlo8,a); jhi8=std::max(jhi8,b); jitter(E,8.5,a,b); jlo85=std::min(jlo85,a); jhi85=std::max(jhi85,b);
    snprintf(d,sizeof d," %d bytes, %ld clocks; bit length %+.0f..%+.0f ns, boundary edges %+.0f..%+.0f ns from midway; TP_IDL %.0f ns after the last rise; pair wrong %ld",n,cycles-c0,mlo,mhi,blo,bhi,idl,pairBad);
    ok&=report("10BASE-T frame sent on A: chip B and the software receiver (0, +-100 ppm) agree, FCS good",chipOk&&modelOk&&pairBad==0&&mlo>-0.5&&mhi<0.5&&idl>=250&&idl<=450,d); }
  snprintf(d,sizeof d," 8.0 bit times %+.0f..%+.0f ns, 8.5 bit times %+.0f..%+.0f ns (802.3 / UNH-IOL: +-11 ns)",jlo8,jhi8,jlo85,jhi85);
  ok&=report("transmit jitter, edge to edge",jlo8>-0.5&&jhi8<0.5&&jlo85>=-10.5&&jhi85<=10.5,d);
  // ---- a normal link pulse between frames: one 100 ns high pulse, from a 1-bit NRZ frame, then back to Ethernet
  { CH=0; capData.clear(); capturing=true;
    program(cat({I_halt(),I_clear(),I_line(0,0),I_clock(ASYNC,5),I_out(1,0,1,0),I_start(0x01,2,0,1),I_run(2)}));
    idle(400); wait_return(); capturing=false; int high=0,runs=0,cur=0; for(auto v:capData){ if(v==1) cur++; else { if(cur){ runs++; high=cur; } cur=0; } }
    bool released=!capData.empty() && capData.back()<0;
    snprintf(d,sizeof d," %d pulse(s), %d ns high, then %s",runs,high*20,released?"released":"driven");
    ok&=report("link pulse: 100 ns high from a 2-bit NRZ frame (1 then 0)",runs==1&&high==5,d);
    program_tx(); std::vector<uint8_t> f(6,0xFF); for(int i=0;i<54;i++) f.push_back(i); f=with_fcs(f);
    clear_results(); capData.clear(); capturing=true; send_frame(f); for(int i=0;i<1000 && status[1].empty();i++) idle(100); wait_return(); idle(400); capturing=false;
    Decoded r=decode(edges_of(capData,0,0)); ok&=report("  and the next frame after it",rx_bytes(1)==f && r.frame==f); }
  // ---- the reply example: an ARP request for 192.168.1.50 arrives on uio[6]; the host answers it on channel A
  { const uint8_t me[6]={0x02,0x50,0x72,0x6F,0x45,0x6D}, pc[6]={0x00,0x1B,0x21,0x3A,0x4F,0x5C};
    std::vector<uint8_t> req(6,0xFF); req.insert(req.end(),pc,pc+6); req.insert(req.end(),{0x08,0x06, 0x00,0x01,0x08,0x00,0x06,0x04,0x00,0x01});
    req.insert(req.end(),pc,pc+6); req.insert(req.end(),{192,168,1,10}); req.insert(req.end(),6,0x00); req.insert(req.end(),{192,168,1,50});
    while(req.size()<60) req.push_back(0); req=with_fcs(req);
    program_rx(ARPPIN); program_tx(); clear_results();
    std::vector<uint8_t> wire(7,0x55); wire.push_back(0xD5); wire.insert(wire.end(),req.begin(),req.end());
    edges6.clear(); e6=0; double t0=now6+300; srand(3);
    for(size_t i=0;i<wire.size();i++) for(int k=0;k<8;k++){ int bit=(wire[i]>>k)&1; double s=t0+(i*8+k)*T, j1=(rand()%21-10)*0.5, j2=(rand()%21-10)*0.5; edges6.push_back({s+j1,!bit}); edges6.push_back({s+T/2+j2,bit}); }
    double end=t0+wire.size()*8*T; edges6.push_back({end,1}); edges6.push_back({end+250,0});
    while(e6<edges6.size()) clk(); for(int i=0;i<1000 && status[1].empty();i++) idle(100); wait_return();
    std::vector<uint8_t> in=rx_bytes(1);
    bool reqOk=in==req && fcs_ok(in);
    // The host's part: is it an ARP request for our address? Then build the reply and send it.
    bool forUs=in.size()>=42 && in[12]==0x08 && in[13]==0x06 && in[21]==1 && in[38]==192 && in[39]==168 && in[40]==1 && in[41]==50;
    std::vector<uint8_t> rep; if(forUs){ rep.assign(in.begin()+6,in.begin()+12); rep.insert(rep.end(),me,me+6); rep.insert(rep.end(),{0x08,0x06,0x00,0x01,0x08,0x00,0x06,0x04,0x00,0x02});
    rep.insert(rep.end(),me,me+6); rep.insert(rep.end(),{192,168,1,50}); rep.insert(rep.end(),in.begin()+22,in.begin()+32); while(rep.size()<60) rep.push_back(0); rep=with_fcs(rep); }
    clear_results(); capData.clear(); capturing=true; long c0=cycles; if(forUs) send_frame(rep);
    for(int i=0;i<1000 && status[0].empty();i++) idle(100); wait_return(); idle(400); capturing=false;
    Decoded r=decode(edges_of(capData,100,3.0));
    bool repOk=forUs && r.sfd && r.frame==rep && r.frame.size()==64 && r.frame[21]==2 && std::equal(pc,pc+6,r.frame.begin()) && std::equal(me,me+6,r.frame.begin()+22);
    snprintf(d,sizeof d," request %s, reply of %zu bytes decoded by the receiver at +100 ppm, %ld clocks from the first instruction to its status read back",reqOk?"received":"lost",r.frame.size(),cycles-c0);
    ok&=report("ARP reply: request on uio[6], answered on channel A",reqOk&&repOk,d); }
  printf(ok?"ALL PASS\n":"FAILED\n"); return !ok; }
