// Exercise the real emu, hps_io, TG68K, V8 and floppy loader without Apple ROMs.
#include "Vboot.h"
#include <algorithm>
#include <iostream>
#include <stdexcept>
#include <vector>
using namespace std;

static void run(Vboot &b, int n) {
    for(int i=0;i<n;++i) {
        b.clk=0; b.eval();
        b.clk=1; b.eval();
    }
}

static void word(Vboot &b, unsigned w) {
    b.word=w;
    b.strobe=1; run(b,1);
    b.strobe=0; run(b,5);
    int timeout=100;
    while(b.waiting && timeout--) run(b,1);
    if(b.waiting) throw runtime_error("ioctl_wait timeout");
}

static void finish(Vboot &b) {
    b.fp=0; b.uio=0; run(b,6);
}

static void transfer(Vboot &b,const vector<uint16_t> &rom) {
    b.fp=1; word(b,0x55); word(b,0); finish(b);
    b.fp=1; word(b,0x53); word(b,1); finish(b);
    b.fp=1; word(b,0x54);
    for(auto w:rom) word(b,(w>>8)|(w<<8));
    finish(b);
    b.fp=1; word(b,0x53); word(b,0); finish(b);
}

static void check(Vboot &b,unsigned a,unsigned expected) {
    b.inspect=a; b.eval();
    if(b.memory!=expected) {
        cerr<<hex<<"PSRAM word "<<a<<" expected "<<expected<<" got "<<b.memory
            <<" cpu "<<b.addr<<" running "<<int(b.running)<<" reset_n "<<int(b.cpu)
            <<" overlay "<<int(b.overlay)<<endl;
        throw runtime_error("memory mismatch");
    }
}

static void frame(Vboot &b,int width,int height) {
    int w=0,h=0,frames=0;
    for(int i=0;i<1300000;i++) {
        bool prev=b.vs;
        run(b,1);
        if(!b.pixel) continue;
        if(!prev && b.vs) {
            if(frames++ && h==height) {
                cout<<"PASS "<<width<<"x"<<height<<" active raster"<<endl;
                return;
            }
            h=0;
        }
        if(b.de) ++w;
        else if(w) {
            if(frames && w!=width) throw runtime_error("video width "+to_string(w));
            w=0; ++h;
        }
    }
    throw runtime_error("video height or sync");
}

static unsigned sample(unsigned a) { return ((a*73) ^ (a>>8) ^ 0x7521) & 0xffff; }

static void mount(Vboot &b) {
    constexpr unsigned size=409600;
    b.uio=1; word(b,0x1d); word(b,size&65535); word(b,size>>16);
    word(b,0); word(b,0); finish(b);
    b.uio=1; word(b,0x1c); word(b,0xc0); finish(b);
    for(unsigned sector=0;sector<size/512;sector++) {
        int timeout=1500;
        while(!(b.requests&64) && timeout--) run(b,10);
        if(!(b.requests&64) || b.lba!=sector) throw runtime_error("slot 6 LBA");
        b.uio=1; word(b,0x617);
        for(unsigned j=0;j<256;j++) {
            unsigned w=sample(sector*256+j);
            word(b,(w>>8)|(w<<8));
        }
        finish(b);
    }
    run(b,12000);
    for(unsigned i=0;i<size/2;i++) check(b,0x600000+i,sample(i));
    if(!b.cpu || !b.loaded || b.overlay) throw runtime_error("reset during floppy load");
    cout<<"PASS 400 KiB raw floppy, 800 sectors, guest still running"<<endl;
}

static void wait_for_cpu(Vboot &b) {
    // Use the full FPGA reset interval and let the Egret release the 68020.
    int n=0;
    while(!b.cpu && n++<90000) run(b,1000);
    if(!b.cpu) throw runtime_error("Egret did not release CPU");
    cout<<"Egret released the 68020 after "<<n<<"k system cycles"<<endl;
    run(b,50000);
}

int main(int argc,char **argv) {
    Verilated::commandArgs(argc,argv);
    const bool expanded=argc>1;
    Vboot b;
    b.reset=1; run(b,100);
    b.reset=0;
    b.uio=1; word(b,0x1e); word(b,expanded ? 0x410 : 0);
    for(int i=1;i<8;i++) word(b,0);
    finish(b);
    // Main reports that there is no NVR image on slot 2.
    b.uio=1; word(b,0x1d);
    for(int i=0;i<4;i++) word(b,0);
    finish(b);
    b.uio=1; word(b,0x1c); word(b,4); finish(b);
    transfer(b,{0xdead,0xbeef});
    run(b,70000);
    if(b.running || b.loaded) throw runtime_error("short ROM accepted");
    vector<uint16_t> rom(262144,0x4e71);
    rom[0]=0x009f; rom[1]=0xf000;
    rom[2]=0x00a0; rom[3]=0x0100;
    vector<uint16_t> code={
        0x33fc,0x1234,0x0080,0x0100, // MOVE.W #$1234,$800100
        0x13fc,0x00ab,0x0080,0x0100, // MOVE.B #$ab,$800100
        0x3039,0x0080,0x0100,        // MOVE.W $800100,D0
        0x33c0,0x00f4,0x0000,        // MOVE.W D0,$f40000
        0x33fc,0x4321,0x009f,0xfffe  // last motherboard word
    };
    if(expanded) code.insert(code.end(),{
        0x33fc,0x1357,0x0000,0x0000, // first SIMM word
        0x33fc,0x2468,0x007f,0xfffe  // last SIMM word
    });
    code.push_back(0x60fe);
    copy(code.begin(),code.end(),rom.begin()+128);
    transfer(b,rom);
    if(!b.loaded) throw runtime_error("full ROM rejected");
    for(unsigned i=0;i<rom.size();i++) check(b,0x500000+i,rom[i]);
    cout<<"PASS short ROM rejected and all 262144 ROM words checked"<<endl;
    if(b.ramcfg!=(expanded?0xe4:0x24) || b.monitor!=(expanded?2:6))
        throw runtime_error("OSD config");
    wait_for_cpu(b);
    check(b,0x80,0xab34);
    check(b,0xfffff,0x4321);
    check(b,0x580000,0xab34);
    if(!b.cpu || b.overlay || b.screen!=0xab34) throw runtime_error("overlay/scanout");
    if(expanded) {
        check(b,0x100000,0x1357);
        check(b,0x4fffff,0x2468);
    }
    cout<<"PASS 68020 vectors, byte lanes, "<<(expanded?10:2)<<" MiB, VRAM and BRAM mirror"<<endl;
    frame(b,expanded?512:640,expanded?384:480);
    if(!expanded) mount(b);
    b.reset=1; run(b,64); b.reset=0; wait_for_cpu(b);
    if(!b.loaded || !b.cpu || b.overlay) throw runtime_error("warm restart");
    cout<<"PASS warm restart"<<endl;
    b.final();
}
