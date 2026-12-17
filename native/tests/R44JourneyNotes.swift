// Compile as main.swift with the same store dependencies as the R4.3 backup check.
import Foundation

let point = RecordedFix(t:100,lat:25,lon:121,accuracy:5,gap:false)
let live = RecordedTrip(id:"journal",start:90,end:nil,points:[point])
let done = RecordedTrip(id:"journal",start:90,end:110,points:[point])
var note = JourneyNote.draft(for:live,recording:true,now:105)
precondition(note.fixTime == 100)
precondition(JourneyNote.draft(for:live,recording:true,now:116).fixTime == nil)
precondition(JourneyNote.draft(for:live,recording:false,now:105).fixTime == nil)
precondition(JourneyNote.draft(for:done,recording:true,now:112).fixTime == nil)
let old = try JSONDecoder().decode(JourneyStyle.self,from:Data(#"{"name":"木柵"}"#.utf8))
precondition(!old.hasNotes && old.name == "木柵")
note.text = "河濱散步\n天氣很好"
var style = JourneyStyle()
style.notes = [note]
func archive(_ style: JourneyStyle) -> WalkArchive {
    WalkArchive(version:1,entries:[.init(trip:done,markers:[],excluded:[],style:style)])
}
let restored = try WalkArchive.decode(archive(style).encoded())
precondition(restored.entries.first?.style == style)
var edited = note
edited.text = "重新編輯"
style.notes = [edited,note]
precondition(!style.validNotes)
style.notes = [JourneyNote(created:105,fixTime:101,text:"不存在的定位點")]
precondition((try? archive(style).encoded()) == nil)
style.notes = [JourneyNote(created:120,fixTime:nil,text:"回家補寫")]
precondition((try? archive(style).encoded()) != nil)
print("Journey notes checks passed")
