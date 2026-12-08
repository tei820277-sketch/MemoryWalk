# System Architecture V1.0
## Decisions
ADR-01 SwiftUI + Core Location + Core Motion + PhotoKit；SQLite 本機持久化。原生可行性尚待實機驗證。地圖供應商可替換，核心離線。
ADR-02 GPS 採獨立服務，UI/圖資/影像/AI 不得阻塞定位寫入。單一序列化 writer，短交易、批次讀取；有界佇列，溢出顯式記錄。影像前景增量處理，可取消。
ADR-03 原始觀測、品質判斷、衍生路段、顯示簡化分離；算法版本化，可重建；不得跨 gap 連線。靜止期間最後 callback 與最後 accepted point 分離。
ADR-04 UTC instant + 原始時區/offset；單調時鐘計算活動時間，跨重啟不補值；本地日界分段。WGS84 原始座標不可被圖資轉換覆寫。
ADR-05 PhotoKit localIdentifier 僅本機參照；跨裝置候選以時間、尺寸、媒體類型及可用內容指紋匹配，歧義人工確認。快取可清除，原檔不複製。
ADR-06 備份採版本化 manifest、SHA256、原子匯入、交易回滾；備份一致性快照；無法恢復的影像參照明示。
## Flow
OS location callback -> observation -> durable transaction -> quality decision -> segment/distance -> indexed query -> map rendering.
Motion -> classifier -> confidence/hysteresis -> derived transport segment -> user override.
PhotoKit -> authorized incremental query -> candidate match -> media link -> lazy thumbnail.
Ticket -> local OCR -> user confirmation -> ticket event -> estimated route (not measured).
## State machine
IDLE -> RECORDING -> PAUSED -> RECORDING -> FINALIZING -> SAVED.
RECORDING/PAUSED -> INTERRUPTED on process loss, permission loss or write failure; recover durable checkpoint, require explicit resume when OS cannot restart. Signal gap is separate from session state. FINALIZING only reports SAVED after commit. Repeated start/stop idempotent. No parallel active session. Pause/resume creates segment boundary.
## Watchdog
Last callback, valid fix, committed write, permission, storage, battery, queue depth, gap reason. No claim of health when process suspended. On launch reconcile unfinished session. Lock-screen status optional and not a heartbeat guarantee.
## Security
iOS data protection class must permit authorized background writes while locked after first unlock; validate on device. No secrets in public repo. No telemetry by default. Map requests may expose viewport/IP; disclose. Ticket exports redact barcode/PNR/passenger identifiers by default. User controls retention/deletion.
## Failure isolation
Map offline -> pure map; motion unavailable -> unknown; photo denied -> manual import; OCR failure -> manual fields; storage failure -> explicit degraded state, no false save; AI unavailable -> local journal; OS termination -> recover checkpoint and gap. 