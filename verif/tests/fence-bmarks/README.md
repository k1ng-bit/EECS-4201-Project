
# FENCE Ordering Benchmark

This benchmark tests store ordering across a RISC-V FENCE instruction.

It:
1. Writes three distinct words to memory.
2. Executes FENCE RW,RW.
3. Loads the three words and checks their values.
4. Executes another FENCE with an empty store buffer.
5. Sets x1 to 1 on success and executes ECALL.
6. Sets x1 to 0 on failure and executes ECALL.

The expected success marker is x1 = 1.
