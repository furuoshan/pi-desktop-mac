// Run with Tests/check-commands.sh. Uses temporary Pi sessions, never prompts a model.
import SwiftUI
typealias ViewState<Value> = SwiftUI.State<Value>
enum Tone { static let depth=Color.black }
func levelLabel(_ s:String)->String{s}
func waitFor(_ label:String,_ ok:()->Bool){let end=Date().addingTimeInterval(15);while !ok() && Date()<end {RunLoop.current.run(until:Date().addingTimeInterval(0.02))};precondition(ok(),label)}
let w=Workspace(), parent=Chat(folder:store.path,title:"Test",awaitingFirstSend:false)
let attachment=store.appendingPathComponent("sample \"draft\".txt")
try "file contents must not be in the RPC prompt".write(to:attachment,atomically:true,encoding:.utf8)
let local=Channel(parent)
local.attachFiles([attachment,attachment,store,store])
assert(local.attachedFiles.count==2 && !local.attachedFiles[0].hasDirectoryPath && local.attachedFiles[1].hasDirectoryPath)
let prompt=Channel.promptWithFiles("Read the file",files:local.attachedFiles)
assert(prompt.hasPrefix("Read the file\n\n附件") && !prompt.contains("file contents"))
let decodedPaths=try prompt.split(separator:"\n").suffix(2).map { try JSONDecoder().decode(String.self,from:Data($0.dropFirst(2).utf8)) }
assert(decodedPaths == local.attachedFiles.map(\.path))
let renderedAttachment = Channel.render(["role":"user", "content": [["type":"text", "text":prompt]]])
assert(renderedAttachment?.text == "Read the file" && renderedAttachment?.attachmentPaths == decodedPaths)
let attachmentOnly = Channel.render(["role":"user", "content":Channel.promptWithFiles("",files:local.attachedFiles)])
assert(attachmentOnly?.text == "" && attachmentOnly?.attachmentPaths == decodedPaths)
assert(Channel.render(["role":"assistant", "content":prompt])?.text == prompt)
assert(Channel.promptWithFiles("1",files:[]) == "1")
assert(Channel.promptWithFiles("@notes.md",files:[]) == "@notes.md")
let root=store.appendingPathComponent("backend-sessions"), project=root.appendingPathComponent("--test--")
try FileManager.default.createDirectory(at:project,withIntermediateDirectories:true)
let backendID=UUID(), backendFile=project.appendingPathComponent("named.jsonl")
let header="{\"type\":\"session\",\"id\":\"\(backendID)\",\"cwd\":\"\(store.path)\"}\n"
let user="{\"type\":\"message\",\"message\":{\"role\":\"user\"}}\n"
let title="{\"type\":\"session_info\",\"name\":\"Backend History\"}\n"
try (header+user+title).write(to:backendFile,atomically:true,encoding:.utf8)
try header.write(to:project.appendingPathComponent("empty.jsonl"),atomically:true,encoding:.utf8)
w.chats=[parent];w.selected=parent.id
w.importBackendSessions(from:root)
waitFor("discover backend conversation") { w.chats.contains { $0.id == backendID } }
assert(w.chats.count==2 && w.chats.first?.title=="Backend History" && w.selected==parent.id)
let late=project.appendingPathComponent("late.jsonl")
try (header+user+"{\"type\":").write(to:late,atomically:true,encoding:.utf8)
w.importBackendSessions(from:root)
waitFor("discover new backend conversation without re-importing known path") { w.chats.count >= 3 }
assert(w.chats.count==3 && Set(w.chats.map(\.id)).count==3)
let unchanged=try String(contentsOf:backendFile,encoding:.utf8)
assert(unchanged == header+user+title)
w.chats=[parent];w.selected=parent.id
func entry(_ id:String,_ parent:Any,_ role:String,_ text:String)->Obj{
    var msg:Obj=["role":role,"timestamp":1000,"content":[["type":"text","text":text]]];if role=="assistant"{msg["model"]="test";msg["api"]="openai-completions";msg["provider"]="test";msg["stopReason"]="stop";msg["usage"]=["input":0,"output":0,"totalTokens":0,"cacheRead":0,"cacheWrite":0,"cost":["input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0]] as Obj};return ["id":id,"parentId":parent,"type":"message","message":msg,"timestamp":"2025-01-01T00:00:00Z"]
}
let file=store.appendingPathComponent(parent.id.uuidString+".jsonl")
try Workspace.writeClone(parent,[entry("00000001",NSNull(),"user","question"),entry("00000002","00000001","assistant","branch A"),entry("00000003","00000001","assistant","branch B")],"00000003",to:file)
func start(_ c:Chat)->Channel{let ch=w.channel(c);ch.start();waitFor("start"){ch.ready && ch.canWriteSession};return ch}
func send(_ ch:Channel,_ cmd:String){ch.draft=cmd;ch.send()}
func tree(_ ch:Channel,_ id:String){send(ch,"/tree");waitFor("tree"){ch.modelMenu};if let header=ch.modelOptions.first(where:{$0.modelID==id && $0.branchOpen==false}){ch.applyPicker(header)};guard let row=ch.modelOptions.first(where:{$0.id==id}) else{fatalError("missing \(id): \(ch.modelOptions.map(\.id))")};ch.applyPicker(row);waitFor("navigate"){!ch.contextChanging && !ch.modelMenu}}
func copy(_ ch:Channel,_ cmd:String)->Channel{let n=w.chats.count;send(ch,cmd);waitFor("copy"){w.chats.count==n+1};return start(w.chats[0])}
func texts(_ ch:Channel)->[String]{ch.messages.filter{$0.role=="Pi"}.map(\.text)}
// Check live /compact, a null stats refresh, reopening the saved projection and leaving that branch.
let meterChat=Chat(folder:store.path,title:"Meter",awaitingFirstSend:false)
let meterFile=store.appendingPathComponent(meterChat.id.uuidString+".jsonl")
let large=String(repeating:"x",count:140_000)
let fixture=[entry("u1",NSNull(),"user",large),entry("a1","u1","assistant","first reply"),entry("u2","a1","user",large),entry("a2","u2","assistant","second reply"),entry("u3","a2","user","tail")]
try Workspace.writeClone(meterChat,fixture,"u3",to:meterFile)
let meter=Channel(meterChat);meter.start();waitFor("initial context"){meter.ready && meter.canWriteSession && !meter.contextLabel.contains("—")}
let original=meter.contextLabel
send(meter,"/compact");meter.refreshContextUsage();assert(meter.compacting && meter.contextLabel==original)
waitFor("real compaction completes without a model call"){if meter.compacting { precondition(meter.contextLabel==original) };return meter.messages.contains{$0.text=="压缩完毕"} && meter.contextLabel.hasPrefix("≈")}
let after=meter.contextLabel;meter.handle(["type":"agent_settled"])
send(meter,"/session");waitFor("session stats agree with composer"){meter.messages.last?.text.contains("上下文 "+after)==true}
let reader=Channel(meterChat);reader.start();waitFor("reopened post-compaction estimate"){reader.ready && reader.contextLabel==after};reader.conn?.close()
tree(meter,"a1");waitFor("old branch has its own reading"){!meter.contextLabel.contains("—") && !meter.contextLabel.hasPrefix("≈")};meter.conn?.close()
assert(Channel.formatContextUsage(["tokens":6144,"contextWindow":128000],estimate:512)==Channel.formatContextUsage(["tokens":6144,"contextWindow":128000]))
let left=start(parent)
for prompt in ["/", "/comp", "/compact后还剩多少上下文？", "/del.txt", "/Users/example/请看这里\n以及下一行"] {
    assert(left.slashCommand(in:prompt) == nil)
    send(left,prompt);waitFor("unknown slash reached input hook unchanged"){!left.busy && left.messages.last?.text == "fixture prompt: "+prompt}
}
left.attachFiles([attachment]);send(left,"/test/path please inspect")
waitFor("unknown slash with file"){!left.busy && left.messages.last?.text == "fixture prompt: "+Channel.promptWithFiles("/test/path please inspect",files:[attachment])}
assert(left.attachedFiles.isEmpty && left.slashCommand(in:"/compact\n要点")?.argument == "要点")
send(left,"/help");assert(left.messages.last?.title == "命令")
assert(left.queuedGuides.isEmpty)
left.handle(["type":"queue_update","steering":["先核对数据"],"followUp":["最后列出结论"]])
assert(left.queuedGuides == ["中途引导：先核对数据", "结束引导：最后列出结论"])
left.handle(["type":"queue_update","steering":[String](),"followUp":["最后列出结论"]])
assert(left.queuedGuides == ["结束引导：最后列出结论"])
left.handle(["type":"agent_settled"])
assert(left.queuedGuides.isEmpty)
// Native queues can be populated by steer/follow_up while idle; no provider call is needed.
func queue(_ ch:Channel,_ kind:String,_ text:String){var done=false;ch.rpc(kind,["message":text]){_ in done=true};waitFor("queue accepted"){done}}
left.draft="不要改动的草稿";assert(!left.cancelLatestGuide())
queue(left,"follow_up","same");queue(left,"steer","other");queue(left,"steer","same");queue(left,"follow_up","same")
waitFor("chronological guide rows"){left.queuedGuides == ["结束引导：same","中途引导：other","中途引导：same","结束引导：same"]}
assert(left.cancelLatestGuide());assert(left.cancelLatestGuide());waitFor("two separate cancellations"){left.queuedGuides == ["结束引导：same","中途引导：other"]}
assert(left.cancelLatestGuide());waitFor("cancel latest across lanes"){left.queuedGuides == ["结束引导：same"]}
var remaining:Obj?;left.rpc("clear_queue"){remaining=$0};waitFor("backend kept only the first duplicate"){remaining != nil && left.queuedGuides.isEmpty}
assert(remaining?["steering"] as? [String] == [] && remaining?["followUp"] as? [String] == ["same"])
assert(left.draft=="不要改动的草稿" && !left.cancelLatestGuide());left.draft=""
let realReloadAction = left.reloadAction
var reloadCalls = 0
left.reloadAction = { reloadCalls += 1 }
send(left,"/reload")
assert(reloadCalls == 1 && left.draft.isEmpty && !left.busy)
left.reloadAction = realReloadAction
send(left,"/tree");send(left,"/del");assert(left.draft=="/del" && w.chats.contains{$0.id==parent.id});waitFor("tree race"){left.modelMenu};left.modelMenu=false;left.draft="";tree(left,"00000002");assert(texts(left)==["branch A"])
let right=copy(left,"/side");assert(texts(right)==texts(left));tree(right,"00000003");assert(texts(right)==["branch B"] && texts(left)==["branch A"])
let count=w.chats.count;send(left,"/side");send(right,"/side");assert(w.chats.count==count && !left.cloning && !right.cloning);let clone=copy(right,"/clone");assert(w.selected==clone.chat.id && texts(clone)==["branch B"]);let independentSide=copy(clone,"/side");assert(w.sideDescendants(clone.chat.id).count==1 && w.sideDescendants(parent.id).count==1);send(independentSide,"/del");waitFor("independent side deletion"){w.sideDescendants(clone.chat.id).isEmpty};w.selected=parent.id
let reopened=Channel(parent);reopened.start();waitFor("conflicting window is read-only"){reopened.ready && reopened.sessionWriteNotice?.contains("只读") == true};assert(texts(reopened)==["branch A"] && !reopened.canWriteSession);send(reopened,"/tree");assert(reopened.draft=="/tree" && !reopened.modelMenu);send(reopened,"blocked message");assert(reopened.draft=="blocked message" && !reopened.busy);reopened.conn?.close()
send(right,"/del");waitFor("delete side"){!w.chats.contains{$0.id==right.chat.id}};assert(w.selected==parent.id && !FileManager.default.fileExists(atPath:right.chat.sideDirectory.path));let replacement=copy(left,"/side");send(left,"/del");waitFor("delete main"){!w.chats.contains{$0.id==parent.id}};assert(w.selected==replacement.chat.id && replacement.chat.sideOf==nil && texts(clone)==["branch B"]);send(replacement,"/del");waitFor("select existing main"){w.selected==clone.chat.id};send(clone,"/del");waitFor("last pane creates blank"){w.chats.count==1 && w.chats.first?.isBlankDraft==true && w.selected==w.chats.first?.id};RunLoop.current.run(until:Date().addingTimeInterval(1));print("PASS: tree -> side -> tree -> side/clone; restart; side del -> main del; surviving histories")
