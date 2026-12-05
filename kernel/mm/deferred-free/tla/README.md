# TLA+ model of deferred frees

| Property | Says |
|---|---|
| `NoStrandedWake` | no item is on the list while no work is pending or running for it |
| `Safety` | `NoStrandedWake`, every item is in exactly one place, the producers' states match, and when everything is done every item was freed |

## Results

TLC 2.19 on an 8-core laptop, two workers for a pass and one for a violation.

| Configuration | Constants | Expected and found | Distinct states |
|---|---|---|---:|
| [`Cfg_DeferredFreeBrokenWake`](Cfg_DeferredFreeBrokenWake.cfg) |  | violation of `NoStrandedWake` ([trace](traces/Cfg_DeferredFreeBrokenWake.txt)) | 38 |
| [`Cfg_DeferredFreeSafe`](Cfg_DeferredFreeSafe.cfg) |  | pass | 56 |
