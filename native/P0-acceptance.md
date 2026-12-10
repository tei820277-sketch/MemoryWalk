# MemoryWalk native V2.0 P0

Status: design baseline; implementation and device acceptance pending.

Keep Render LKG and browser data unchanged. Native SwiftUI/Core Location, minimum iOS 18 proposed. Enable location background mode and request appropriate location authorization with clear user disclosure. Explicit start/stop; no tracking outside an active trip. Use CLLocationManager background updates, handle authorization changes, persist accepted fixes transactionally in local SQLite, recover active trip on launch. Never invent missing fixes; record interruptions and distinguish user pause from unavailable location. Force quit and permission revocation are not guaranteed background tracking scenarios.

Acceptance: foreground baseline, 3-minute locked walking, 3-minute walking while another app is foreground, offline walking, process interruption and recovery, explicit stop, existing JSON import without overwrite. Record operation timestamps and raw fix timestamps; compare gaps against foreground baseline while moving; proposed maximum gap 15 seconds in controlled outdoor walking, investigate exceptions rather than fabricate fixes. Device acceptance required; simulator/build success alone is insufficient. Existing web backup remains untouched; photos and creative features deferred, not removed from roadmap.

Build gate: isolated iOS project, targeted compile and storage tests; signed installation requires suitable Apple signing/provisioning and physical iPhone. No merge, deployment or publication without approval.
