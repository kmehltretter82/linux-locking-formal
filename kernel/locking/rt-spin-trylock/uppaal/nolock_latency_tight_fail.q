// P9.1 Tighter-Budget Negative Control Query (expected: VIOLATED)
// Tightening the critical-section budget to B_TIGHT = 8 us MUST fail because
// Alloc.CriticalSection (2 us) + RawLockHold (3 us) + IrqPreempted (5 us) = 10 us > 8 us!
A[] ((Alloc.CriticalSection || Alloc.RawLockHold || Alloc.IrqPreempted) imply Alloc.x <= 8)
