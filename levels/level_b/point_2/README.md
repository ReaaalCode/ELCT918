# Level B, Point 2 — Host link (UART commands + Ethernet data)

**The PC can now control the FPGA over UART and send it data over Ethernet into DDR2.
In simulation all 26 checks pass (41 s), including bad packets, lost packets and broken commands.**

## The idea
Two cables, two jobs:

| Link | Speed | Carries | Direction |
|---|---|---|---|
| **UART** (USB cable) | 115,200 baud, 8O1 (~10 KB/s) | commands, status, small results | both ways |
| **Ethernet** (UDP, port 5005) | 100 Mb/s (~12 MB/s) | weights and images (bulk data) | PC → FPGA |

```mermaid
flowchart LR
    PC[PC / Python] -- UART --> RX[uart_rx]
    RX --> CU[ctrl<br/>control unit]
    CU --> TX[uart_tx] -- UART --> PC
    PC -- Ethernet --> RMII[rmii_rx] --> UDP[udp_rx<br/>+ CRC check] --> LD[eth_load<br/>packet buffer]
    CU -- arm LOAD --> LD
    LD -- write --> P[ddr_port]
    CU -- READ --> P
    P --> DDR[(DDR2)]
```

How a load works:
1. The PC sends **LOAD** over UART (where to put the data and how many words). The FPGA answers ACK.
2. The PC sends the data over Ethernet in packets.
3. Each packet is kept in a small buffer. Only when its CRC is good is it written to DDR2.
4. When all words have arrived, the status shows **load done**. The PC can check with **STATUS**
   and read data back with **READ**.

## Command set (UART)
Every command is one opcode byte, then a fixed number of operand bytes (big endian).
The FPGA knows from the opcode how many bytes follow.

| Opcode | Command | Operands | Answer | What it does |
|---|---|---|---|---|
| `0x01` | PING | – | `0xA5` | Checks the link both ways |
| `0x02` | STATUS | – | status byte | Reads the status register |
| `0x03` | CLEAR | – | `0x06` | Clears the status, cancels a LOAD |
| `0x10` | LOAD | dest (1), addr (4), words (4) | `0x06` or `0x15` | Arms Ethernet: the next packets go to `addr` |
| `0x11` | READ | src (1), addr (4), words (2) | 2 bytes per word (low byte first), or `0x15` | Reads memory back |
| `0x20` | RUN | layer (1) | `0x06` or `0x15` | Point 3: runs layer 1–5, or 0 = all five |
| `0x21` | CYCLES | – | 4 bytes, low byte first | Point 3: clocks taken by the last RUN |

- `dest` / `src`: 0 = DDR2, 1 = buffer A, 2 = buffer B. In Point 2 only DDR2 is wired
  (`MAX_MEM = 0`); Point 3 opens the buffers.
- `0x06` = ACK, `0x15` = error.
- Data from the FPGA is low byte first. Operands to the FPGA are high byte first.

**Error behaviour**
- Unknown opcode: answers `0x15`, sets *illegal opcode*.
- UART byte with a parity error: ignored, sets *parity error*. If it was in the middle of a command,
  the command is dropped.
- A command that stops halfway (an operand byte lost): dropped after 10 ms without a byte, so the
  next byte is read as a new opcode. An operand byte is never mistaken for an opcode, because the
  FPGA always counts the operand bytes.
- LOAD, READ or RUN while busy: answers `0x15`.

## Status register
| Bit | Name | Set when |
|---|---|---|
| 0 | busy | a LOAD is armed or a packet is still being written, or a RUN is going (Point 3) |
| 1 | done | the last LOAD received all its words, or the last RUN finished |
| 2 | packet received | a good packet arrived |
| 3 | CRC error | a packet for us had a wrong CRC |
| 4 | packet lost | a packet is missing (seq jumped), or came while the last one was still being written |
| 5 | illegal opcode | unknown opcode |
| 6 | parity error | a UART byte had a parity error |
| 7 | unexpected packet | data arrived with no LOAD armed |

## Packet format (inside the UDP payload)
```
 byte 0-1     seq      packet number in this LOAD (0, 1, 2, ...), high byte first
 byte 2 ...   data     up to 512 words = 1024 bytes, each word low byte first
```
Packet `seq` goes to word address `addr + seq × 512`. So every packet knows where it belongs, and a
missing packet shows as a jump in `seq`.

**Bad and missing packets.** `udp_rx` streams the payload out before it knows whether the CRC is
right. So `eth_load` keeps the packet in its buffer and writes it to DDR2 only after the CRC is
good. A bad packet never touches memory. The PC sends the packets with a short gap (about 0.3 ms)
because writing a packet to DDR2 takes longer than receiving it.

## Files
| File | Job | Source |
|---|---|---|
| `rtl/uart_rx.sv` | UART byte in, parity check | new |
| `rtl/uart_tx.sv` | UART byte out | new |
| `rtl/ctrl.sv` | Control unit: fetch → decode → execute → answer | new |
| `rtl/rmii_rx.sv` | Ethernet PHY pins → bytes, start/end of frame | new (Lab 8's version was hard to read) |
| `rtl/udp_rx.sv` | Keeps UDP packets for port 5005, checks the CRC | Lab 8 starter, reset changed to `rst_n` |
| `rtl/crc32_eth.sv` | Ethernet CRC-32 | Lab 8 starter, unchanged |
| `rtl/eth_load.sv` | Packet buffer, `seq` check, writes good packets to DDR2 | new |
| `rtl/host_link.sv` | Connects everything, shares the DDR2 port | new |
| `../point_1/rtl/ddr_port.sv` | One DDR2 access | Point 1 |
| `tb/ram2ddr_model.sv` | Simulation stand-in for the DDR2 (same pins and handshake) | new |
| `tb/host_link_tb.sv` | The test: acts as the PC on the UART and Ethernet pins | new |
| `host/protocol.py` | Command bytes and packets (used again for the board) | new |
| `host/gen_tests.py` | Builds the test frames and data | new |

### Control unit states
```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> ARGS: opcode with operands
    IDLE --> EXEC: opcode without operands
    ARGS --> EXEC: all operand bytes
    ARGS --> IDLE: parity error or 10 ms timeout
    EXEC --> REPLY: PING / STATUS / CLEAR / LOAD / error
    EXEC --> MEM: READ
    REPLY --> IDLE
    MEM --> WAIT_MEM --> SEND_LO --> SEND_HI
    SEND_HI --> MEM: more words
    SEND_HI --> IDLE: last word
```

## Results (simulation)
The testbench acts as the PC. It drives the UART pin bit by bit at the real 115,200 baud and the
Ethernet pins 2 bits per clock, like the PHY.

| Test | Checks | Result |
|---|---|---|
| 1. PING | answer `0xA5` | ✅ |
| 2. Unknown opcode, parity error, CLEAR | `0x15`, status bits 5 and 6, no answer to the bad byte, status cleared | ✅ |
| 3. LOAD 1100 words in 3 packets, with an ARP frame in between | load done, READ back 1100 words | ✅ 0 mismatches |
| 4. Packet with a flipped bit | CRC error, memory unchanged, READ refused while busy; then the good packet | ✅ 0 mismatches |
| 5. Packets seq 0 then seq 2 | packet lost | ✅ |
| 6. Packet with no LOAD armed | unexpected packet | ✅ |
| 7. Half a command, then nothing | dropped after the timeout, next PING answers | ✅ |
| **Total** | **26 checks** | **0 errors, 41 s** |

Full transcript: [`results/simulation.txt`](results/simulation.txt).

## Not covered here (comes on the board, Level C)
- The Ethernet PHY needs its 50 MHz clock from the FPGA (a phase-shifted copy on `ETH_REFCLK`) and a
  reset pulse at power-up, as in the Lab 8 tutorial. Those belong to the board top level.
- The real DDR2 (Point 1) replaces `ram2ddr_model`.

## Reproduce
```powershell
powershell -ExecutionPolicy Bypass -File levels/level_b/point_2/scripts/run_sim.ps1
```
