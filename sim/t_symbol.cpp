// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: sim/t_symbol.cpp
// Type: Pin-level test (CXXRTL): programmable line codes (symbol coder, v0.8)
// Author: Paul Vincent Bezzina
// Language: C++
// Description: Every built-in code: chain B sends random bytes and the line is compared level by level with an encoder written
// here; chain A reads them back, and reads the same line again from a sender whose clock is off either way. Then devices with
// their own rules: a WS2812 strip that measures pulses, a NEC remote's leader, bits and stop pulse, a MIL-STD-1553 word with its
// illegal sync. Then code errors, HALT, underrun and a branch abort in the middle of a symbol, CRC over a coded line, frames
// back to back, and the off state after CLEAR. Two-pin lines: every three- and four-level code out and back, 40 random ones, a
// receiver that sees voltages through two resistors, and frames that end between the two bits of a symbol.
// =============================================================================
#include "bench.h"
#include "symbol_codes.h"
#include <algorithm>
#include <string>
using std::string;
std::vector<int> played; double play_at=0, play_step=0; bool playing=false; int idle_level=0, loop_on=1;
std::vector<unsigned char> lineB; bool rec=false;
int outB(){ return t.p_data__oe__b.get<bool>()?t.p_data__out__b.get<bool>():1; }
void sym_env(){ int b=outB(); if(rec) lineB.push_back((unsigned char)b);
  int a=idle_level; if(playing){ size_t i=(size_t)(play_at/play_step); if(i<played.size()) a=played[i]; play_at+=1; } else if(loop_on) a=b;
  pin_in=a|(b<<3); }
B on_chain(std::vector<unsigned> v,int ch){ B o; for(size_t i=0;i<v.size();i++) o.push_back(i%4==0?(v[i]|(ch<<3)):v[i]); return o; }
B I_symset(int tx,int rx,int always=0,int raw=0,const string&tail=""){ unsigned lv=0; for(size_t i=0;i<tail.size();i++) if(tail[i]=='1') lv|=1u<<i;
  return {op(0xF,7),(unsigned)((tx<<7)|(rx<<6)|(always<<5)|tail.size()),lv,(unsigned)raw}; }
string levels_of(const Code&c,const std::vector<int>&bits){ int s=0; string o; for(int b:bits){ o+=c.sends[s*2+b]; s=c.next[s*2+b]; } return o; }
std::vector<int> bits_of(const std::vector<unsigned>&by){ std::vector<int> o; for(unsigned b:by) for(int k=0;k<8;k++) o.push_back((b>>k)&1); return o; }
std::vector<unsigned> rnd(int n){ std::vector<unsigned> v; for(int i=0;i<n;i++) v.push_back(rand()&0xFF); return v; }
const string OPENING="11100101";                      // eight raw levels in front of every frame
unsigned byte_of(const string&s){ unsigned v=0; for(size_t i=0;i<s.size();i++) if(s[i]=='1') v|=1u<<i; return v; }
B sender(const Code&c,int div,int bytes,int raw=1,const string&tail="10",int idle=0){ CH=1; return cat({I_halt(),I_clear(),on_chain(c.tx,1),I_symset(1,0,0,raw,tail),I_order(0),I_line(0,3),I_clock(ASYNC,div),
  I_out(3,idle),I_start(byte_of(OPENING),8,0,1),I_main(bytes*8,1)}); }
B receiver(const Code&c,int div,int bits,int pin=0){ CH=0; return cat({I_halt(),I_clear(),on_chain(c.rx,0),I_symset(0,1),I_order(0),I_line(0,pin),I_clock(ASYNC,div),
  I_start(byte_of(OPENING),8,0,0,pin),I_main(bits,0,0,0,pin),I_run(0)}); }
B data_of(const std::vector<unsigned>&v){ CH=1; B o; for(unsigned b:v) o=cat({o,I_data(8,b)}); return o; }
bool got_bytes(int ch,const std::vector<unsigned>&v){ if(got[ch].size()!=v.size()) return false; for(size_t i=0;i<v.size();i++) if(got[ch][i].first!=8||got[ch][i].second!=v[i]) return false; return true; }
// levels on the recorded line, one per div clocks from the first edge away from idle, as text
string sampled(int idle,int div,size_t n){ size_t i=0; while(i<lineB.size()&&lineB[i]==idle) i++; string o; for(size_t k=0;k<n;k++){ size_t p=i+k*div+div/2; o+=p<lineB.size()?char('0'+lineB[p]):'x'; } return o; }
// every edge must fall on the grid of whole levels
bool on_grid(int idle,int div){ size_t i=0; while(i<lineB.size()&&lineB[i]==idle) i++; for(size_t k=i+1;k<lineB.size();k++) if(lineB[k]!=lineB[k-1] && (k-i)%div) return false; return true; }
void record(){ lineB.clear(); rec=true; }
const Code& code(const string&n){ for(auto&c:CODES) if(n==c.name) return c; abort(); }
int main(int argc,char**argv){ int div=argc>1?atoi(argv[1]):8; bool ok=true; env=sym_env; power_on(); srand(11+div); RET_R=4; program(I_link(4));
  const int NB=12;
  for(auto&c:CODES){ // ---- every code, out of chain B, into chain A, then from a device whose clock is off
    clear_results(); loop_on=1; program(receiver(c,div,NB*8)); program(sender(c,div,NB)); auto by=rnd(NB); auto bits=bits_of(by); string want=OPENING+levels_of(c,bits)+"10";   // the tail ends on the idle level, so its last edge is on the grid too
    program(data_of(by)); idle(200); record(); CH=1; program(I_run(2)); idle((long)(want.size()+24)*div+200); rec=false; wait_return();
    bool line=sampled(0,div,want.size())==want && on_grid(0,div), back=got_bytes(0,by) && status[0]==std::vector<unsigned>({1}) && status[1]==std::vector<unsigned>({1});
    bool off=true; string bad; loop_on=0;
    for(double ppm:{-15000.,-4000.,4000.,15000.}){ clear_results(); auto by2=rnd(NB); auto b2=bits_of(by2);
      if(string(c.name).substr(0,4)=="nrzi"||string(c.name)=="rz") for(size_t i=0;i<b2.size();i++) if(i%4==3) b2[i]=string(c.name)=="nrzi_space"?0:1; // no edges for ever otherwise
      for(size_t i=0;i<by2.size();i++){ by2[i]=0; for(int k=0;k<8;k++) by2[i]|=b2[i*8+k]<<k; }
      string lv="000000000000"+OPENING+levels_of(c,b2)+"1000"; played.clear(); for(char x:lv) played.push_back(x-'0'); play_step=div*(1+ppm/1e6); play_at=0; idle_level=0; playing=true; idle((long)(lv.size()*play_step)+40); playing=false; wait_return();
      if(!got_bytes(0,by2)||status[0]!=std::vector<unsigned>({1})){ off=false; char q[40]; snprintf(q,sizeof q," at %+.1f %%",ppm/1e4); bad+=q; } }
    ok&=report(c.name,line&&back&&off,string(line?"line":"LINE WRONG")+", "+(back?"read back":"READ BACK WRONG"+show(got[0])+" |"+showst(status[0])+" |"+showst(status[1]))+", "+(off?"1.5 % off either way":"CLOCK OFFSET"+bad)); }

  { // ---- codes nobody designed: 60 random tables of up to 8 states and 8 levels, out and back, compared level by level
    int bad=0, most=0; string which; for(auto&c:RANDOM){ clear_results(); loop_on=1; auto by=rnd(6); string want=OPENING+levels_of(c,bits_of(by))+"10"; most=std::max(most,(int)c.rx.size()/4);
      program(receiver(c,div,48)); program(sender(c,div,6)); program(data_of(by)); idle(200); record(); CH=1; program(I_run(2)); idle((long)(want.size()+24)*div+200); rec=false; wait_return();
      if(sampled(0,div,want.size())!=want||!on_grid(0,div)||!got_bytes(0,by)||status[0]!=std::vector<unsigned>({1})){ bad++; which=string(" ")+c.name+show(got[0])+" |"+showst(status[0]); } }
    ok&=report("60 random codes, out and back",bad==0,std::to_string(60-bad)+"/60, receive tables of up to "+std::to_string(most)+" states"+which); }

  { // ---- WS2812: 3 LEDs, 24 bits each straight from DATA, the strip measures every pulse (400 or 800 ns high, 1.2 us per bit)
    CH=1; const Code&c=code("ws2812"); clear_results(); loop_on=0; program(cat({I_clear(),on_chain(c.tx,1),I_symset(1,0),I_order(1),I_line(0,3),I_clock(ASYNC,20),I_out(3,0),I_start(0,0,0,1),I_main(72,1)}));
    auto by=rnd(9); program(data_of(by)); idle(100); record(); CH=1; program(I_run(2)); idle(72*60+3000); rec=false; wait_return();
    std::vector<unsigned> leds; unsigned v=0; int n=0; bool times=true; size_t i=0; while(i<lineB.size()){ while(i<lineB.size()&&!lineB[i]) i++; if(i>=lineB.size()) break; size_t h=0; while(i<lineB.size()&&lineB[i]){ i++; h++; }
      size_t l=0,j=i; while(j<lineB.size()&&!lineB[j]){ j++; l++; } times&=(h==20||h==40)&&(l>=60-h); v=(v<<1)|(h==40); if(++n==8){ leds.push_back(v); v=0; n=0; } }
    ok&=report("WS2812 strip: 9 DATA entries drive 3 LEDs",leds==by&&times,showst(leds)); }

  { // ---- NEC remote: 9 ms mark and 4.5 ms space as three raw entries, 32 bits, stop pulse as the tail; then received
    const Code&c=code("nec_ir"); int T=div*4; auto by=rnd(4); clear_results(); loop_on=1;
    std::vector<unsigned> rx=c.rx; rx[2]=0x00;      // state 0 waits while the line is low (proem_codes: idle=0)
    CH=1; program(cat({I_clear(),on_chain(c.tx,1),I_symset(1,0,0,3,"10"),I_order(0),I_line(0,3),I_clock(ASYNC,T),I_out(3,0),I_start(0xFF,8,0,1),I_hdr(1,0xFF,8,0,1),I_hdr(2,0x00,8,0,1),I_main(32,1)}));
    CH=0; program(cat({I_clear(),on_chain(rx,0),I_symset(0,1),I_order(0),I_line(0,0),I_clock(ASYNC,T),I_start(0x01,8,0,0),I_main(32,0),I_run(0)}));
    program(data_of(by)); idle(100); record(); CH=1; program(I_run(2)); idle(150L*T); rec=false; wait_return();
    std::vector<int> runs; size_t i=0; while(i<lineB.size()&&!lineB[i]) i++; while(i<lineB.size()){ size_t j=i; while(j<lineB.size()&&lineB[j]==lineB[i]) j++; if(j==lineB.size()) break; runs.push_back((int)(j-i)); i=j; }
    std::vector<int> want={16*T,8*T}; for(int b:bits_of(by)){ want.push_back(T); want.push_back(b?3*T:T); } want.push_back(T);
    ok&=report("NEC infrared: leader, 32 bits, stop pulse",runs==want,"pulse widths exact");
    // The receive START sees one mark level and seven low ones, the end of the leader; state 0 waits through the eighth.
    ok&=report("NEC infrared received, leader and stop pulse gone",got_bytes(0,by)&&status[0]==std::vector<unsigned>({1}),show(got[0])+" |"+showst(status[0])); }

  { // ---- MIL-STD-1553: a sync of three half bits high, three low, which is no legal Manchester bit; 16 bits and odd parity
    const Code&c=code("manchester_thomas"); int T=std::max(div,5); unsigned w=0xA35C; int par=1; for(int k=0;k<16;k++) par^=(w>>k)&1; clear_results(); loop_on=1;
    CH=1; program(cat({I_clear(),on_chain(c.tx,1),I_symset(1,0,0,1),I_order(1),I_line(0,3),I_clock(ASYNC,T),I_out(3,0),I_start(0x38,6,0,1),I_main(17,1),I_data(8,w>>8),I_data(8,w&0xFF),I_data(1,par)}));
    idle(100);
    CH=0; program(cat({I_clear(),on_chain(c.rx,0),I_symset(0,1),I_order(1),I_line(0,0),I_clock(ASYNC,T),I_start(0x38,6,0,0),I_main(17,0),I_run(0)}));
    idle(20L*T); clear_results(); record(); CH=1; program(I_run(2)); idle(60L*T); rec=false; wait_return(); string s="111000"; for(int k=15;k>=0;k--) s+=((w>>k)&1)?"10":"01"; s+=par?"10":"01";
    ok&=report("MIL-STD-1553 word: sync, 16 bits, odd parity",sampled(0,T,s.size())==s&&got[0]==V({{8,w>>8},{8,w&0xFF},{1,(unsigned)par}})&&status[0]==std::vector<unsigned>({1}),show(got[0])+" |"+showst(status[0])); }

  { // ---- Always on: START matches decoded bits, a preamble of alternating bits and a sync byte, as in S/PDIF-like links
    const Code&c=code("bmc"); clear_results(); loop_on=1; auto by=rnd(6); std::vector<unsigned> all={0x55,0x55,0x7E}; all.insert(all.end(),by.begin(),by.end());
    CH=0; program(cat({I_clear(),on_chain(c.rx,0),I_symset(0,1,1),I_order(0),I_line(0,0),I_clock(ASYNC,div),I_start(0x7E,8,0,0),I_main(48,0),I_run(0)}));
    CH=1; program(cat({I_clear(),on_chain(c.tx,1),I_symset(1,0,0,0,"1"),I_order(0),I_line(0,3),I_clock(ASYNC,div),I_out(3,0),I_start(0,0,0,1),I_main(72,1)})); program(data_of(all)); CH=1; program(I_run(2)); idle(200L*div); wait_return();
    ok&=report("START on decoded bits (always on)",got_bytes(0,by)&&status[0]==std::vector<unsigned>({1}),show(got[0])+" |"+showst(status[0])); }

  { // ---- A level the code never sends stops the frame with a line error, and the next frame is read
    const Code&c=code("miller"); const Code&m=code("bmc"); (void)c; clear_results(); loop_on=0; program(receiver(m,div,32)); auto by=rnd(4); string g=OPENING+levels_of(m,bits_of(by)), b=g; b[8+13]=b[8+12]; b[8+14]=b[8+12]; b[8+15]=b[8+12];
    for(string lv:{string("0000000000")+b+"0000000000000",string("0000000000")+g+"000000"}){ played.clear(); for(char x:lv) played.push_back(x-'0'); play_step=div; play_at=0; playing=true; idle((long)lv.size()*div+40); playing=false; wait_return(); }
    ok&=report("illegal level: line error, then the next frame",status[0]==std::vector<unsigned>({0x0A,1})&&got[0].size()>=4&&V(got[0].end()-4,got[0].end())==V({{8,by[0]},{8,by[1]},{8,by[2]},{8,by[3]}}),show(got[0])+" |"+showst(status[0])); }

  // ---- A frame cut short inside a symbol must not disturb the next one: HALT, underrun and a branch abort, at many moments
  { bool all=true; int runs=0; string why; for(const char*n:{"ws2812","bmc","dshot","ppm4"}) for(int how=0;how<2;how++) for(int at=0;at<24;at++){ const Code&c=code(n); runs++;
      loop_on=1; clear_results(); auto by=rnd(4); program(sender(c,div,4)); program(data_of(rnd(how?2:4)));
      CH=1; program(I_run(2)); if(how==0){ idle(div*8+at*(div*3+1)); CH=1; program(I_halt()); } idle(180L*div); wait_return();
      auto s1=status[1]; clear_results(); program(receiver(c,div,32)); program(data_of(by)); CH=1; idle(at*3); program(I_run(2)); idle(300L*div); wait_return();
      if(how==1 && s1!=std::vector<unsigned>({0x22})){ all=false; why=string(n)+" underrun status"+showst(s1); }
      if(!got_bytes(0,by)||status[1]!=std::vector<unsigned>({1})){ all=false; why=string(n)+(how?" underrun":" halt")+" at "+std::to_string(at)+show(got[0])+" |"+showst(status[1]); } }
    ok&=report("HALT or underrun inside a symbol, then a clean frame",all,std::to_string(runs)+" cases "+why); }

  { // ---- Arbitration on a coded open-drain line: the chip lets go when another device pulls its high level low, then sends again
    const int keep=div; if(div<8) div=8;   // the read-back check needs a level longer than the 3-clock input pipeline
    const Code&c=code("bmc"); clear_results(); loop_on=0; bool all=true; for(int at=9;at<40;at+=3){ clear_results(); int pull=0; auto by=rnd(4); long t0=0; CH=1; program(cat({I_halt(),I_clear(),on_chain(c.tx,1),I_symset(1,0,0,1),I_order(0),I_line(0,3),I_clock(ASYNC,div),I_out(2,1),I_start(byte_of(OPENING),8,0,1),I_main(32,1),I_branch(0,ABORT,KEEP,1,0,0,0)}));
      env=[&]{ int b=outB(); t0++; int bus=b&&!(pull&&t0>at*div); if(rec) lineB.push_back((unsigned char)bus); pin_in=1|(bus<<3); }; program(data_of(by)); t0=-100000; pull=1; CH=1; { long q=cycles; (void)q; program(I_run(2)); t0=0; } idle(100L*div); wait_return(); bool lost=status[1]==std::vector<unsigned>({0xC2}); pull=0; 
      clear_results(); program(I_halt()); program(data_of(by)); idle(100); record(); program(I_run(2)); idle(120L*div); rec=false; wait_return(); string s=OPENING+levels_of(c,bits_of(by)); size_t z=0; while(z<lineB.size()&&lineB[z]==1) z++; // the first sync levels are high, as is the idle line
      string o; for(size_t k=3;k<s.size();k++){ size_t p=z+(k-3)*div+div/2; o+=p<lineB.size()?char('0'+lineB[p]):'x'; } if(!lost||o!=s.substr(3)||status[1]!=std::vector<unsigned>({1})){ all=false; printf("    at %d: %s |%s\n",at,lost?"lost":"NOT LOST",showst(status[1]).c_str()); } }
    env=sym_env; div=keep; ok&=report("arbitration lost inside a symbol, then a clean frame",all); }

  // ---- Two pins, four levels: chain B's data pin 3 and pair pin 4, chain A reads pins 0 and 1
  { auto lv2=[](const string&s){ unsigned v=0; for(size_t i=0;i<s.size();i++) v|=(unsigned)(s[i]-'0')<<(2*i); return v; };
    std::vector<unsigned char> two; bool rec2=false; std::vector<int> play2; double at2=0, step2=1; bool playing2=false; int idle2=0, skew=0; int was=0;
    auto pair=[&]{ return (t.p_pair__oe__b.get<bool>()?(int)t.p_pair__out__b.get<bool>():0); };
    // A line of two pins; one of them can arrive a clock later than the other
    env=[&]{ int b=(t.p_data__oe__b.get<bool>()?(int)t.p_data__out__b.get<bool>():0)|(pair()<<1); if(rec2) two.push_back((unsigned char)b); int a=b;
      if(playing2){ size_t i=(size_t)(at2/step2); a=i<play2.size()?play2[i]:idle2; at2+=1; } int late=a; if(skew==1) late=(a&1)|(was&2); if(skew==2) late=(was&1)|(a&2); was=a; pin_in=late|(b<<3); };
    string OPEN2="31122010";                    // eight levels, 1 on the data pin makes the pattern that START, which watches that pin, looks for
    unsigned match=0; auto opening=[&](const string&o){ OPEN2=o; match=0; for(int i=0;i<8;i++) match|=(unsigned)((o[i]-'0')&1)<<i; }; opening(OPEN2);
    auto symset2=[&](int tx,int rx,int always,int raw,const string&tail){ return B{op(0xF,7),(unsigned)((tx<<7)|(rx<<6)|(always<<5)|0x10|tail.size()),lv2(tail),(unsigned)raw}; };
    auto send2=[&](const Code&c,int bits,int high){ CH=1; return cat({I_halt(),I_clear(),on_chain(c.tx,1),symset2(1,0,0,2,high?"13":"10"),I_order(0),I_line(0,3,0,4),I_clock(ASYNC,div),I_out(3,high,1),
      I_start(lv2(OPEN2.substr(0,4)),8,0,1),I_hdr(1,lv2(OPEN2.substr(4)),8,0,1),I_main(bits,1)}); };
    auto recv2=[&](const Code&c,int bits){ CH=0; return cat({I_halt(),I_clear(),on_chain(c.rx,0),symset2(0,1,0,0,""),I_order(0),I_line(0,0,0,1),I_clock(ASYNC,div),I_start(match,8,0,0),I_main(bits,0),I_run(0)}); };
    auto seen=[&](int idle,size_t n){ size_t i=0; while(i<two.size()&&two[i]==idle) i++; string o; bool grid=true; for(size_t k=0;k<n*div;k++){ int v=i+k<two.size()?two[i+k]:9; if(k%div==0) o+=char('0'+v); else grid&=(v==o.back()-'0'); } return grid?o:o+" (off the grid)"; };
    auto out_and_back=[&](const Code&c,string&why){ int high=string(c.name)=="wiegand"; idle2=high*3; opening(high?"01122010":"31122010"); clear_results(); auto by=rnd(9); string want=OPEN2+levels_of(c,bits_of(by))+(high?"13":"10"); program(recv2(c,72)); program(send2(c,72,high)); program(data_of(by)); 
      idle(200); two.clear(); rec2=true; CH=1; program(I_run(2)); idle((long)(want.size()+24)*div+200); rec2=false; wait_return(); bool line=seen(idle2,want.size())==want, back=got_bytes(0,by)&&status[0]==std::vector<unsigned>({1})&&status[1]==std::vector<unsigned>({1});
      why=string(line?"line":"LINE WRONG "+seen(idle2,want.size()))+", "+(back?"read back":"READ BACK WRONG"+show(got[0])+" |"+showst(status[0])+" |"+showst(status[1])); return line&&back; };
    for(auto&c:CODES2){ string why; bool good=out_and_back(c,why), off=true; int high=string(c.name)=="wiegand"; string bad;
      for(double ppm:{-15000.,-4000.,4000.,15000.}) for(int k=0;k<3;k++){ if(k&&div<8) continue; skew=k; clear_results(); auto b2=bits_of(rnd(9)); for(size_t i=0;i<b2.size();i++) if(i%4==3) b2[i]=string(c.name)=="pseudo_ternary"?0:(string(c.name)=="2b1q"?!b2[i-2]:1); std::vector<unsigned> by2(9,0); for(size_t i=0;i<72;i++) by2[i/8]|=b2[i]<<(i%8);
        string lv=string(12,char('0'+high*3))+OPEN2+levels_of(c,b2)+(high?"1333":"1000"); play2.clear(); for(char x:lv) play2.push_back(x-'0'); step2=div*(1+ppm/1e6); at2=0; playing2=true; ::idle((long)(lv.size()*step2)+40); playing2=false; ::idle(4); wait_return();
        if(!got_bytes(0,by2)||status[0]!=std::vector<unsigned>({1})){ off=false; char q[60]; snprintf(q,sizeof q," at %+.1f %% skew %d",ppm/1e4,k); bad+=q; } } skew=0;
      opening("31122010"); ok&=report((string("two pins: ")+c.name).c_str(),good&&off,why+", "+(off?"1.5 % off either way, pins a clock apart":"CLOCK OFFSET"+bad)); }
    { int bad=0; string which; for(auto&c:RANDOM2){ string why; if(!out_and_back(c,why)){ bad++; which=string(" ")+c.name+" "+why; } } ok&=report("two pins: 40 random codes, out and back",bad==0,std::to_string(40-bad)+"/40"+which); }
    { // Voltages: the data pin through 2R and the pair pin through R (3.3 V) give 0, 1.1, 2.2 and 3.3 V. The receiver knows only 2B1Q's rule: sign, then size.
      const Code*q=nullptr; for(auto&c:CODES2) if(string(c.name)=="2b1q") q=&c; clear_results(); auto by=rnd(8); program(send2(*q,64,0)); program(data_of(by)); idle(200); two.clear(); rec2=true; CH=1; program(I_run(2)); idle(80L*div+200); rec2=false; wait_return();
      size_t i=0; while(i<two.size()&&!two[i]) i++; std::vector<int> bits; int symbols=0; for(size_t k=8;k<8+32;k++){ int v=two[i+k*div+div/2]; double volts=3.3*((v&1)/3.0+((v>>1)&1)*2/3.0), quat=(volts-1.65)/0.55; int first=quat>0, second=std::abs(quat)<2; bits.push_back(first); bits.push_back(second); symbols++; }
      ok&=report("2B1Q as voltages: sign then size",bits==bits_of(by),std::to_string(symbols)+" symbols for 64 bits"); }
    { // Header lengths that end between the two bits of a symbol, and START on decoded bits
      const Code*q=nullptr; for(auto&c:CODES2) if(string(c.name)=="2b1q") q=&c; bool all=true; string why;
      for(int always=0;always<2;always++) for(int h=1;h<=8;h++){ clear_results(); auto by=rnd(4); auto bits=bits_of(by);
        CH=0; program(cat({I_halt(),I_clear(),on_chain(q->rx,0),symset2(0,1,always,0,""),I_order(0),I_line(0,0,0,1),I_clock(ASYNC,div),always?I_start(0x7E,8,0,0):I_start(match,8,0,0),I_hdr(1,0,h,1,0,0,0,1),I_main(32-h,0),I_run(0)}));
        program(send2(*q,always?64:32,0)); if(always){ std::vector<unsigned> all2={0x99,0x99,0x99,0x7E}; all2.insert(all2.end(),by.begin(),by.end()); program(data_of(all2)); } else program(data_of(by));
        CH=1; idle(100); program(I_run(2)); idle(90L*div); wait_return(); std::vector<int> o; for(auto&g:got[0]) for(unsigned k=0;k<g.first&&g.first<=8;k++) o.push_back((g.second>>k)&1);
        if(o!=bits||status[0]!=std::vector<unsigned>({1})){ all=false; why+=" always="+std::to_string(always)+" h="+std::to_string(h)+show(got[0])+" |"+showst(status[0]); } }
      ok&=report("two bits at once across a header boundary",all,why); }
    env=sym_env; pin_in=0; idle(50); }

  { // ---- CRC-16 appended on one chain and checked on the other, through a code; frames back to back
    const Code&c=code("miller"); clear_results(); loop_on=1; program(receiver(c,div,48)); CH=0; program(cat({I_halt(),I_crc_a(16,7,1,0x8005),I_crc_b(1,1,0,1,0x800D),I_run(0)})); program(sender(c,div,4)); CH=1; program(cat({I_crc_a(16,7,1,0x8005),I_crc_b(1,0,1,1,0)}));
    std::vector<unsigned> by=rnd(12); program(data_of(by)); CH=1; program(I_run(0)); idle(700L*div); wait_return(); bool good=status[0]==std::vector<unsigned>({1,1,1}); size_t k=0; for(int f=0;f<3;f++){ for(int i=0;i<4;i++) good&=k<got[0].size()&&got[0][k++].second==by[f*4+i]; k+=2; good&=k<got[0].size()&&got[0][k]==std::make_pair(14u,3u); k++; }
    ok&=report("three frames in a row, CRC-16 appended and checked",good,show(got[0])+" |"+showst(status[0])); }

  { // ---- CLEAR turns the codes off: plain UART as before, and tables read as empty when turned on again
    clear_results(); loop_on=1; CH=0; program(cat({I_halt(),I_clear(),I_order(0),I_line(0,0),I_clock(ASYNC,div*2),I_start(0,1,0,0),I_main(9,0),I_run(0)}));
    CH=1; program(cat({I_halt(),I_clear(),I_order(0),I_line(0,3),I_clock(ASYNC,div*2),I_out(3,1),I_start(0,1,0,1),I_main(9,1)})); idle(400); clear_results(); CH=0; program(cat({I_halt(),I_run(0)})); CH=1; program(cat({I_data(8,0xA7),I_data(1,1),I_run(2)})); idle(60L*div); wait_return();
    ok&=report("CLEAR: tables off, plain UART",got[0]==V({{8,0xA7},{1,1}})&&status[0]==std::vector<unsigned>({1}),show(got[0])+" |"+showst(status[0])); }
  printf(ok?"ALL PASS\n":"FAILED\n"); return !ok; }
