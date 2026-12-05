# TLA+ model of the arena slot and page lifecycle

Two slots, each going Free, Reserved, PageAlloc, Mapped, Unmapped,
DeferredRelease and back to Free, with a failure transition at every step.

| Property | Says |
|---|---|
| `NoLostRange` | every slot that is not free is in one of the live or in-flight stages |
| `Safety` | `NoLostRange`, the stages partition the slots, a page is allocated exactly while a slot holds one, and a mapped slot is out of the range tree and has its page |

## Results

TLC 2.19 on an 8-core laptop, two workers for a pass and one for a violation.

| Configuration | Constants | Expected and found | Distinct states |
|---|---|---|---:|
| [`Cfg_BpfArenaBrokenRollback`](Cfg_BpfArenaBrokenRollback.cfg) | `BrokenRollback = TRUE` | violation of `NoLostRange` ([trace](traces/Cfg_BpfArenaBrokenRollback.txt)) | 5 |
| [`Cfg_BpfArenaLifecycleSafe`](Cfg_BpfArenaLifecycleSafe.cfg) | `BrokenRollback = FALSE` | pass | 25 |
