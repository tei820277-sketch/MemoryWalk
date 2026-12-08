# Development Roadmap V1.0
## V1.1B — web prototype
Existing branch v1.1b-route: route thickening, compact fullscreen, clock implemented; historical date filter pending. Targeted regression and iPhone acceptance; explicit release approval. No new web features beyond closure.
## V2.0 — native feasibility then core
First prove Xcode/signing/device access, background Core Location while locked, protected SQLite writes, offline, battery. Then R01/R02/R03/R10/R11, backup/restore and basic date queries, Watchdog, legacy import. G1/G2/G3/G6/G7. Automatic transport interface designed now; unknown allowed until classifier validated. Do not postpone data safety.
## V2.1 — travel
R04/R05/R06/R12: automatic mode segmentation, trip grouping, time zones, stops, tickets, reminders, legal offline maps. G4.
## V2.2 — media
R07: PhotoKit incremental links, clusters, selection, privacy, relinking. G5.
## V3.0 — memories
R08: search, world map, statistics, timeline, journal, playback.
## V4.0 — creation
R09: local templates, stamps/tickets/postcards, export and video, optional AI.
## V5.0 — optional services
R13: sync/account/share; conflict, encryption and deletion policies before rollout.
## Governance
Requirement -> design -> implementation -> targeted test -> evidence -> approval. No unrelated refactor, full CI or deployment without need/approval. Stop on acceptance. Changes to baseline require recorded rationale. Native feasibility is current strategic blocker; no claim of available Mac/Xcode/signing. 