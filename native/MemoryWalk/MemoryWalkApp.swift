import SwiftUI

@main
struct MemoryWalkApp: App {
    @StateObject private var recorder = LocationRecorder()
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 20) {
                Text("拾光足跡").font(.largeTitle)
                Text(recorder.status)
                if let fix = recorder.lastFix {
                    Text(fix.formatted(date: .omitted, time: .standard))
                }
                Button("允許定位") { recorder.requestPermission() }
                Button("允許背景定位") { recorder.requestAlwaysPermission() }
                Button(recorder.activeID == nil ? "開始記錄" : "恢復記錄") { recorder.startOrResume() }
                    .buttonStyle(.borderedProminent)
                Button("結束並儲存") { recorder.stop() }
                    .disabled(recorder.activeID == nil)
            }.padding()
        }
    }
}
