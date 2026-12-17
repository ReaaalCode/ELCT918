# Project RTL conventions

- Use one generic convolution engine for Conv1 through Conv5. A testbench may select a single layer or pixel to bring up the same engine.
- Use elaboration parameters for fixed hardware sizes such as address widths and PE count. Use layer configuration for input dimensions, channel counts, kernel size, stride, padding, and pooling.
- Keep module and signal names short and descriptive. Use `clk`, `rst_n`, `start`, `busy`, and `done` for control. Use `in_valid`, `in_ready`, `out_valid`, and `out_ready` for data handshakes where needed. Use `act_addr`, `act_data`, `weight_addr`, `weight_data`, `acc`, `ic`, `kr`, and `kc` consistently.
- Use `snake_case` for modules and signals. Use short uppercase FSM state names such as `IDLE`, `READ`, `ADD`, `WAIT_ADD`, and `WRITE`. Use synchronous active-low reset for control state.
- Keep the FSM and datapath straightforward. Add a state or module when it has a clear job. Keep the first implementation single-PE and use the Python reference's accumulation order.
- Write short comments that explain timing, ordering, or arithmetic choices. Examples include `// Wait for the BRAM read.` and `// Start a new output pixel.`
