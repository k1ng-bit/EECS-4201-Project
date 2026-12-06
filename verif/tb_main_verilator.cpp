#include "verilated.h"
#if VM_TRACE
#include "verilated_vcd_c.h"
#endif

// Two-layer expansion trick to stringify the macro value, not the macro name
#define STRINGIFY(x) #x
#define TOSTRING(x) STRINGIFY(x)
#define TOP_HEADER TOSTRING(VL_TOP.h)

#include TOP_HEADER

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);

    VL_TOP* tb = new VL_TOP;
#if VM_TRACE
    Verilated::traceEverOn(true);
    VerilatedVcdC* tfp = new VerilatedVcdC;
    tb->trace(tfp, 99);

    // Safe VCD filename handling (prevents out-of-bounds access if no CLI argument is passed)
    const char* vcd_filename = "wave.vcd";
    for (int i = 1; i < argc; i++) {
        if (argv[i][0] != '+') { // Ignore +plusargs like +TEST_DIR
            vcd_filename = argv[i];
            break;
        }
    }

    tfp->open(vcd_filename);
#endif

    while (!Verilated::gotFinish()) {
        tb->eval();
#if VM_TRACE
        tfp->dump(Verilated::time());
#endif
        if (Verilated::gotFinish()) break;
        if (!tb->eventsPending()) {
            VL_FATAL_MT(__FILE__, __LINE__, "", "Simulation stopped without a result");
        }
        Verilated::threadContextp()->time(tb->nextTimeSlot());
    }

#if VM_TRACE
    tfp->close();
    delete tfp;
#endif
    tb->final();
    delete tb;
    return 0;
}