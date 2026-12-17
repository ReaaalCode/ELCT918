#include "Valexnet_tb.h"
#include "verilated.h"

int main(int argc, char** argv) {
    VerilatedContext context;
    context.commandArgs(argc, argv);
    Valexnet_tb tb(&context);
    tb.clk = 0;
    tb.eval();

    // Same 10 ns clock as the SystemVerilog bench.
    constexpr uint64_t max_edges = 5000000000ULL;
    for (uint64_t edge = 0; edge < max_edges && !context.gotFinish(); ++edge) {
        context.timeInc(5000);
        tb.clk ^= 1;
        tb.eval();
    }
    tb.final();
    return context.gotFinish() ? 0 : 1;
}
