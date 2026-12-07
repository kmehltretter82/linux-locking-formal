// P9.1 Safe Latency-Budget Queries (expected: SATISFIED)
// Under worst-case interference assumptions (C_ALLOC_FAST=2, C_RAW_HOLD=3, <=1 IRQ of <=5 us):
//   Worst-case critical-section time is B_SAFE = 10 us; PI 2-hop walk <= 8 us.
A[] ((Alloc.CriticalSection || Alloc.RawLockHold || Alloc.IrqPreempted) imply Alloc.x <= 10)
A[] (Alloc.DeferredFallback imply Alloc.x <= 3)
A[] (PI.Walking imply PI.p <= 8)
