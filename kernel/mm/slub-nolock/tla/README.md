# TLA+ model of SLUB sheaf ownership

| Property | Says |
|---|---|
| `SheafMutualExclusion` | one context at a time is inside a CPU's sheaf section |
| `Safety` | `SheafMutualExclusion`, every object token is in exactly one pool, and the lock owners match the contexts inside |

## Results

TLC 2.19 on an 8-core laptop, two workers for a pass and one for a violation.

| Configuration | Constants | Expected and found | Distinct states |
|---|---|---|---:|
| [`Cfg_SlubBrokenReentry`](Cfg_SlubBrokenReentry.cfg) |  | violation of `SheafMutualExclusion` ([trace](traces/Cfg_SlubBrokenReentry.txt)) | 22 |
| [`Cfg_SlubNolockSafe`](Cfg_SlubNolockSafe.cfg) |  | pass | 11,775 |
