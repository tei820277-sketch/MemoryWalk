# Risk Register V1.0
All open unless evidence closes them.
| ID | Risk | Severity | Mitigation / closure evidence |
|---|---|---|---|
| K01 | iOS suspends/terminates background process | Critical | Core Location device spike, explicit gap/recovery; G1 |
| K02 | Locked-device storage inaccessible | Critical | Data protection design and lock/reboot tests; G3/G7 |
| K03 | GPS drift/false distance | High | Quality gate, callback vs accepted timestamps, labeled tests; G2 |
| K04 | Battery/thermal drain | High | Adaptive sampling, measured 8h baseline; G6 |
| K05 | Crash/disk full/corruption | Critical | Atomic writes, checkpoints, error state, verified restore; G3 |
| K06 | Photo permission/iCloud/deleted assets | High | Limited scope, lazy fetch, unavailable state, optional backup; G5 |
| K07 | Transport ambiguity | High | Confidence, hysteresis, unknown, override; G4 |
| K08 | Ticket OCR or booked-not-traveled | High | User confirmation, actual status, distinct estimate; G4 |
| K09 | Timezone/DST/clock changes | High | UTC+zone+monotonic, cross-midnight tests; G3/G4 |
| K10 | China map availability/coordinate offset | High | Provider/legal review and field test; pure map fallback |
| K11 | Large dataset slows GPS | High | Isolated writer, indexes, bounded cache, load tests; G5/G6 |
| K12 | Privacy leak via map/share/ticket | Critical | Local default, redaction, consent, network inspection; G7 |
| K13 | Cross-device media IDs change | High | Stable app IDs, candidate relink, selected originals backup; G5 |
| K14 | Schema migration/import duplicates | Critical | Versioned manifest, transactional rollback, idempotency; G3 |
| K15 | Native build/signing/distribution unavailable | High | Confirm Mac/Xcode/device/signing path before native implementation |
| K16 | External map/AI cost or outage | Medium | Replaceable provider, local core, opt-in paid features |
| K17 | User forgets start/stop | Medium | Reminders, explicit gaps, split/merge; no invented history |
| K18 | Public repo exposes private test data | Critical | Synthetic fixtures only, no personal GPS/media/secrets |
## Decision rule
Critical unresolved risks block relevant release. High risks require evidence or explicit accepted limitation. No automatic retry after repeated failure. Owner: project engineering; user approves release and risk exceptions.