# Acceptance Criteria V1.0
Proposed numeric targets, not measured results. Baseline device/OS and test route must be recorded; calibrate before release, never silently relax.
| Gate | Requirements | Test / proposed threshold |
|---|---|---|
| G1 | R01,R12 | Real iPhone: LINE 10min, camera 10min, lock walk 30min, offline 30min, 10 foreground switches, 8h session; no unexplained recording cessation; gaps explicitly marked; force quit/revoke/reboot recovery tested separately |
| G2 | R02,R05 | Known outdoor 1km walk x3: distance error <=5% target; stationary 30min drift <=30m target; synthetic jumps, duplicate timestamps, gaps, pause, parallel paths; no fabricated links; raw observations unchanged |
| G3 | R03,R04 | Kill during write, disk full, corrupt backup, duplicate import, migration rollback, restore on clean install; zero loss of committed records, no duplicate IDs, no false SAVED; target checkpoint <=5s while callbacks arrive |
| G4 | R05,R06 | Labeled walk/bike/car/rail/stationary traces; report per-class precision/recall and unknown coverage; proposed >=90% precision for high-confidence labels, no forced labels; ticket scheduled vs actual and measured vs estimated separate |
| G5 | R07,R08,R09 | 500 photos+50 videos/day, limited/denied Photos permission, missing/iCloud assets, cross-zone and gap matching; no original duplication by default; no GPS write regression; ambiguous matches unknown; map clustering and lazy thumbnails |
| G6 | R11 | 8h screen-off standard mode, compare same device idle baseline; proposed incremental battery <=3 percentage points/hour median; report thermal/memory and actual sampling; 2.1M points query first view <=2s target, 21M stress test before long-term claim |
| G7 | R10,R13 | No unauthorized outbound location/media, permission revocation, share redaction, deletion/restore, migration and locked-device writes; zero critical privacy defects |
## Web V1.1B gate
Date/time, compact fullscreen, map toggle, locate, historical single/multi/range/all, route width, old JSON compatibility, GPS/distance unchanged, iPhone Safari acceptance. Background GPS explicitly unsupported as guarantee.
## Evidence
Each test records requirement ID, build SHA, device/OS, input, expected/actual, logs, PASS/FAIL/BLOCKED/NOT_VERIFIED. Synthetic results cannot substitute for real iPhone. G1/G2/G3/G6/G7 mandatory before core release; other gates mandatory before respective feature release. No deployment without authorization.