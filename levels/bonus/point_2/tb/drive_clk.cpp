// Verilator main: drives the 50 MHz clock of accel_tb from C++ (faster than an SV clock).
#include "Vaccel_tb.h"
#include "verilated.h"

int main(int argc, char** argv) {
    VerilatedContext context;
    context.commandArgs(argc, argv);
    Vaccel_tb tb(&context);
    tb.clk = 0;
    tb.eval();

    // 20 ns period: one edge every 10 ns.
    constexpr uint64_t max_edges = 8000000000ULL;
    for (uint64_t edge = 0; edge < max_edges && !context.gotFinish(); ++edge) {
        context.timeInc(10000);
        tb.clk ^= 1;
        tb.eval();
    }
    tb.final();
    return context.gotFinish() ? 0 : 1;
}
