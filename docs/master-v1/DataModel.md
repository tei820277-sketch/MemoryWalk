# Data Model V1.0
Logical schema; physical migration and indexes require implementation review.
All entities UUID primary keys except local lookup indexes. FK constraints enabled. UTC timestamps integer milliseconds, original zone ID and offset where known; unknown stays null.
| Entity | Key fields |
|---|---|
| Trip | id,title,start,end,timezone_policy,created_at,deleted_at |
| Session | id,trip_id,state,start,end,active_duration_ms,last_commit,device_id |
| Observation | id,session_id,seq,utc_ms,monotonic_ms,boot_id,lat,lon,accuracy,speed,source,zone,offset |
| QualityDecision | observation_id,algorithm_version,status,reason,known_at |
| Gap | id,session_id,from_obs,to_obs,reason,start,end |
| Segment | id,session_id,start_obs,end_obs,mode,confidence,algorithm_version,measured_m |
| Override | id,target_id,field,value,reason,created_at |
| DaySlice | session_id,local_date,zone,start,end |
| Place | id,trip_id,lat,lon,name,arrival,departure,confidence,source |
| Media | id,device_scope,local_identifier,type,captured_at,zone,lat,lon,duration,availability,fingerprint |
| MediaLink | id,media_id,trip_id,session_id,place_id,matched_obs,method,confidence,excluded,featured |
| Ticket | id,trip_id,type,origin,destination,scheduled_departure,scheduled_arrival,actual_status,estimated_m,source,confirmed_at |
| Journal | id,trip_id,local_date,text,source,revision |
| Creation | id,trip_id,template_version,media_refs,output_ref |
| Diagnostic | id,session_id,time,code,severity,redacted_detail |
| BackupManifest | schema_version,export_id,created_at,entries,hashes |
## Invariants
Unique session_id+seq; observation immutable during ordinary edits; user-authorized deletion cascades or purges according to retention policy. No distance across gap or pause. Measured distance only accepted observations; estimated ticket distance separate and never double counted. One active session. Media link unique per media+trip; unresolved source retained as unavailable. Unknown coordinates never replaced by fabricated values. User overrides separate from classifier outputs. Import idempotent by stable IDs; conflicting payloads quarantined.
## Storage
Indexes session/time, trip/date, media capture time, spatial index for valid points/places. Paginated queries, viewport filtering, multiresolution display geometry. Cache bounded and evictable. Transactional migrations with pre-migration backup and rollback. Legacy mw-v1 JSON import preserves source IDs where available, otherwise deterministic import keys; validate schema and coordinate ranges. Backup includes selected media only with consent; manifest distinguishes external references from embedded files.