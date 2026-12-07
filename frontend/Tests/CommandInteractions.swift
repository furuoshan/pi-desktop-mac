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
let toolDisplay=Channel(parent)
toolDisplay.handle(["type":"tool_execution_start","toolName":"bash","args":["command":"pwd"]])
assert(toolDisplay.messages.isEmpty)
toolDisplay.handle(["type":"message_end","message":["role":"toolResult","toolName":"bash","content":"/project"]])
assert(toolDisplay.messages.map(\.text)==["/project"])
func statusEvent(_ key: String, _ value: String? = nil) -> Obj {
    var event: Obj = ["type":"extension_ui_request", "method":"setStatus", "statusKey":key]
    if let value { event["statusText"] = value }
    return event
}
assert(local.speedStatus.isEmpty)
local.handle(statusEvent("fast-mode", "(fast)"))
assert(local.speedStatus == "速度 · — tok/s (fast)" && Channel(parent).speedStatus.isEmpty)
local.handle(statusEvent("token-speed", "速度 · 120 tok/s"))
assert(local.speedStatus == "速度 · 120 tok/s (fast)")
local.handle(statusEvent("fast-mode", "(ultrafast)"))
assert(local.speedStatus == "速度 · 120 tok/s (ultrafast)")
local.handle(statusEvent("fast-mode"))
assert(local.speedStatus == "速度 · 120 tok/s")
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
let terminalDraft=w.channel(Chat(folder:store.appendingPathComponent("absent-terminal-folder").path,awaitingFirstSend:true))
assert(terminalDraft.commands.contains{$0.name=="terminal"} && terminalDraft.slashCommand(in:"/term")==nil)
send(terminalDraft,"/terminal other-folder")
assert(terminalDraft.messages.last?.text=="用法：/terminal")
send(terminalDraft,"/terminal")
waitFor("terminal uses the channel directory without starting Pi"){terminalDraft.messages.last?.text.hasPrefix("无法打开系统终端：")==true}
assert(terminalDraft.conn==nil && terminalDraft.chat.isBlankDraft && terminalDraft.draft.isEmpty && terminalDraft.messages.allSatisfy{$0.role != "你"})
func tree(_ ch:Channel,_ id:String){send(ch,"/tree");waitFor("tree"){ch.modelMenu};if let header=ch.modelOptions.first(where:{$0.modelID==id && $0.branchOpen==false}){ch.applyPicker(header)};guard let row=ch.modelOptions.first(where:{$0.id==id}) else{fatalError("missing \(id): \(ch.modelOptions.map(\.id))")};ch.applyPicker(row);waitFor("navigate"){!ch.contextChanging && !ch.modelMenu}}
func copy(_ ch:Channel,_ cmd:String)->Channel{let n=w.chats.count;send(ch,cmd);waitFor("copy"){w.chats.count==n+1};return start(w.chats[0])}
func texts(_ ch:Channel)->[String]{ch.messages.filter{$0.role=="Pi"}.map(\.text)}
// Take real RPC snapshots during the very first (deliberately paused) assistant reply.
func checkStreamingCopies() {
    let liveChat=Chat(folder:store.path,title:"Streaming",awaitingFirstSend:true,draftModel:"fixture-copy/gated",draftThinking:"off")
    w.setScreenPresented(true);w.chats.insert(liveChat,at:0);w.selected=liveChat.id
    let live=start(liveChat)
    waitFor("local test model selected"){live.currentModelID=="fixture-copy/gated"}
    assert(w.generatingSidebarIDs.isEmpty)
    var named=false;live.rpc("set_session_name",["name":"Streaming"]){_ in named=true};waitFor("name before first prompt"){named}
    send(live,"stream-copy question");waitFor("first partial delta"){live.busy && texts(live)==["partial"]}
    assert(w.generatingSidebarIDs==[liveChat.id])
    func chooseThinking(_ level:String) {
        send(live,"/thinking")
        waitFor("thinking choices available mid-stream"){live.modelMenu && live.thinkingPicker && live.modelOptions.contains{$0.id==level}}
        live.applyPicker(live.modelOptions.first{$0.id==level}!)
        assert(!live.modelMenu)
    }
    chooseThinking("low");assert(live.pendingThinkingLevel=="low" && live.thinking=="off")
    chooseThinking("off");assert(live.pendingThinkingLevel==nil && live.thinking=="off")
    chooseThinking("medium");chooseThinking("high")
    assert(live.pendingThinkingLevel=="high" && !live.settingLevel && live.thinking=="off")
    var actualThinking: String?
    live.rpc("get_state", done:{actualThinking=$0["thinkingLevel"] as? String})
    waitFor("read Pi's thinking level during the gated stream"){actualThinking != nil}
    assert(actualThinking=="off" && live.busy)
    live.draft="pending guide";live.send(followUp:true);waitFor("guide waiting"){!live.queuedGuides.isEmpty}
    for cmd in ["/tree","/del"] {send(live,cmd);assert(live.draft==cmd && !live.modelMenu)}
    let side=copy(live,"/side"), clone=copy(live,"/clone")
    assert(side.chat.sideOf==liveChat.id && clone.chat.sideOf==nil && w.selected==clone.chat.id)
    for snapshot in [side,clone] {
        assert(snapshot.messages.filter{$0.role=="你"}.map(\.text)==["stream-copy question"] && texts(snapshot).isEmpty && snapshot.queuedGuides.isEmpty)
    }
    assert(live.busy && texts(live)==["partial"] && live.queuedGuides==["结束引导：pending guide"] && w.unreadSidebarIDs.isEmpty)
    assert(w.generatingSidebarIDs==[liveChat.id]) // Selection has moved to the clone.
    live.draft="already typing"
    assert(live.cancelLatestGuide());waitFor("guide returns to the source editor"){live.queuedGuides.isEmpty && live.draft=="already typing\npending guide"}
    assert(live.busy && texts(live)==["partial"])
    live.rpc("prompt",["message":"/fixture-release-copy"])
    waitFor("source finishes independently and applies the last selected thinking level"){
        !live.busy && texts(live)==["partial complete"] && live.thinking=="high" && !live.settingLevel
    }
    actualThinking=nil
    live.rpc("get_state", done:{actualThinking=$0["thinkingLevel"] as? String})
    waitFor("read Pi's thinking level after the run"){actualThinking != nil}
    assert(actualThinking=="high" && live.pendingThinkingLevel==nil && side.thinking=="off" && clone.thinking=="off")
    print("PASS: thinking picker during a gated stream, replace and cancel pending choice, apply only once the run settles")
    assert(texts(side).isEmpty && texts(clone).isEmpty)
    assert(w.generatingSidebarIDs.isEmpty && w.unreadSidebarIDs == [liveChat.id])
    func savedUnread() -> [UUID] { (try! JSONDecoder().decode([Chat].self,from:Data(contentsOf:w.index))).filter{$0.unreadReply == true}.map(\.id) }
    assert(savedUnread()==[liveChat.id]);w.selected=liveChat.id;assert(w.unreadSidebarIDs.isEmpty && savedUnread().isEmpty)
    func finishSide(_ reason:String) {
        side.handle(["type":"agent_start"])
        assert(w.generatingSidebarIDs==[liveChat.id]) // Side panes share the main row, even before the first delta.
        side.handle(["type":"message_start","message":["role":"assistant"]]);side.handle(["type":"message_end","message":["role":"assistant","content":"测试输出","stopReason":reason]])
        side.handle(["type":"agent_settled"])
        assert(w.generatingSidebarIDs.isEmpty)
    }
    finishSide("stop");assert(w.unreadSidebarIDs.isEmpty) // Both panes are open.
    w.selected=clone.chat.id
    for reason in ["toolUse","aborted","error"] {finishSide(reason);assert(w.unreadSidebarIDs.isEmpty)}
    finishSide("stop");assert(w.unreadSidebarIDs==[liveChat.id] && savedUnread()==[side.chat.id])
    w.selected=liveChat.id;assert(w.unreadSidebarIDs.isEmpty && savedUnread().isEmpty)
    print("PASS: sidebar generation follows background runs and side panes; stops on settle and preserves unread behavior")
    for ch in [live,side,clone]{ch.conn?.close();w.channels.removeValue(forKey:ch.chat.id);w.chats.removeAll{$0.id==ch.chat.id}}
    w.selected=parent.id
    print("PASS: /side and /clone while streaming snapshot the active user leaf, without partial text, queue transfer or source interruption")
}
checkStreamingCopies()
// Open scope from a blank draft, then return to the ordinary model picker.
let scopeDraft=Channel(Chat(folder:store.path,title:"New draft",awaitingFirstSend:true))
assert(scopeDraft.conn == nil && scopeDraft.slashCommand(in:"/scoped-models")?.name == "scoped-models")
send(scopeDraft,"/scoped-models __no_matching_models__")
waitFor("scoped model editor opens from a blank draft") { scopeDraft.modelMenu && scopeDraft.scopePicker && !scopeDraft.scopeSummary.isEmpty }
assert(scopeDraft.modelOptions.isEmpty && scopeDraft.messages.isEmpty && scopeDraft.chat.isBlankDraft)
scopeDraft.scopeFilter=""
if let first=scopeDraft.modelOptions.first(where:{!$0.provider.isEmpty}) {
    let wasEnabled=scopeDraft.scopeEnabled.contains(first.id)
    scopeDraft.applyPicker(first)
    waitFor("toggle model for the current session") { !scopeDraft.scopePending && scopeDraft.scopeEnabled.contains(first.id) != wasEnabled }
    assert(scopeDraft.modelMenu && scopeDraft.scopeSummary.contains("未保存"))
}
scopeDraft.modelMenu=false
send(scopeDraft,"/model")
waitFor("normal model picker remains available") { scopeDraft.modelMenu && !scopeDraft.scopePicker && scopeDraft.modelMenuStatus != "正在读取模型…" }
assert(!scopeDraft.modelMenuStatus.contains("失败") && !scopeDraft.modelMenuStatus.contains("未能"))
scopeDraft.conn?.close()
func checkDesktopDefaults() {
    let defaults = UserDefaults(suiteName: "test-" + store.lastPathComponent)!
    defer { for key in ["PiDesktop.defaultModel", "PiDesktop.defaultModelThinking"] { defaults.removeObject(forKey: key) } }
    func blank() -> Chat { Chat(folder:store.path,awaitingFirstSend:true) }
    let gated="fixture-copy/gated", maximal="fixture-copy/maximal"
    let untouched=blank().initialModel
    let ch=start(Chat(folder:store.path,awaitingFirstSend:true,draftModel:gated,draftThinking:"off"))
    // Ignore any user model scope so the fixture rows are visible through get_available_models.
    ch.handle(statusEvent("pi-desktop:model-scope", "[]"))
    defer { ch.conn?.close() }
    func pickModel(_ id:String, _ asDefault:Bool = false) {
        send(ch,"/model fixture-copy/")
        waitFor("model in picker") { ch.modelMenu && ch.modelOptions.contains{$0.id==id} }
        ch.applyPicker(ch.modelOptions.first{$0.id==id}!,asDefault:asDefault)
        waitFor("model choice completed") { !ch.modelMenu && !ch.changingModel && ch.currentModelID==id }
    }
    func pickThinking(_ level:String, _ asDefault:Bool = false) {
        send(ch,"/thinking")
        waitFor("level in picker") { ch.thinkingPicker && ch.modelMenu && ch.modelOptions.contains{$0.id==level} }
        ch.applyPicker(ch.modelOptions.first{$0.id==level}!,asDefault:asDefault)
        waitFor("thinking choice settled") { !ch.modelMenu && !ch.settingLevel && (ch.busy || ch.thinking==level) }
    }
    // Fresh installations let Pi choose the model until a desktop model is saved.
    assert(untouched.isEmpty)
    let automatic = start(blank())
    waitFor("Pi chose the first authenticated fixture model") { automatic.currentModelID == gated }
    pickThinking("low",true)
    let reopenedAutomatic = start(blank())
    waitFor("saved level applies to Pi's automatically selected model") { reopenedAutomatic.currentModelID == gated && reopenedAutomatic.thinking == "low" }
    defaults.removeObject(forKey:"PiDesktop.defaultModelThinking")
    automatic.conn?.close(); reopenedAutomatic.conn?.close()
    pickModel(maximal)
    assert(ch.thinking=="max" && blank().initialModel==untouched)
    pickModel(maximal,true) // The already active row can be saved, without changing the session.
    assert(blank().initialModel==maximal && blank().initialThinking=="max")
    pickThinking("low")
    assert(blank().initialThinking=="max")
    pickThinking("low",true)
    assert(blank().initialThinking=="low" && ch.pickerDefault=="low")
    ch.handle(["type":"agent_start"])
    pickThinking("medium",true)
    assert(ch.thinking=="low" && ch.pendingThinkingLevel=="medium" && blank().initialThinking=="low")
    ch.handle(["type":"agent_settled"])
    waitFor("Cmd choice saved only after settle") { ch.thinking=="medium" && !ch.settingLevel && blank().initialThinking=="medium" }
    let fresh=start(blank())
    assert(fresh.currentModelID==maximal && fresh.thinking=="medium")
    fresh.conn?.close()
    pickModel(gated)
    assert(ch.thinking=="high" && blank().initialThinking=="medium")
    pickModel(maximal)
    assert(ch.thinking=="max" && blank().initialThinking=="medium") // A session switch does not recall the saved level.
    pickModel(gated,true)
    assert(ch.thinking=="high" && blank().initialModel==gated && blank().initialThinking=="max")
    let freshGated=start(blank())
    assert(freshGated.currentModelID==gated && freshGated.thinking=="high")
    freshGated.conn?.close()
    print("PASS: desktop default model and one model-specific thinking preference; ordinary switches use each model's maximum")
}
checkDesktopDefaults()
// Check live /compact, a null stats refresh, reopening the saved projection and leaving that branch.
let meterChat=Chat(folder:store.path,title:"Meter",awaitingFirstSend:false)
let meterFile=store.appendingPathComponent(meterChat.id.uuidString+".jsonl")
let large=String(repeating:"x",count:140_000)
let fixture=[entry("u1",NSNull(),"user",large),entry("a1","u1","assistant","first reply"),entry("u2","a1","user",large),entry("a2","u2","assistant","second reply"),entry("u3","a2","user","tail")]
try Workspace.writeClone(meterChat,fixture,"u3",to:meterFile)
let meter=Channel(meterChat);meter.start();waitFor("initial context"){meter.ready && meter.canWriteSession && !meter.contextLabel.contains("—")}
let original=meter.contextLabel
send(meter,"/compact fixture gated");meter.refreshContextUsage();assert(meter.compacting && meter.contextLabel==original)
waitFor("Pi is inside real compaction"){meter.messages.contains{$0.text=="fixture compaction started"}}
let beforeQueue=try Data(contentsOf:meterFile), beforeRows=meter.messages.map(\.id), beforeScroll=meter.transcriptBottomRequest
send(meter,"/session")
meter.draft="/fixture-guide second";meter.send(followUp:true)
send(meter,"/fixture-guide cancelled")
assert(meter.queuedGuides==["结束引导：/session","结束引导：/fixture-guide second","结束引导：/fixture-guide cancelled"] && meter.draft.isEmpty)
meter.draft="untouched draft"
assert(meter.cancelLatestGuide() && meter.draft=="untouched draft\n/fixture-guide cancelled")
RunLoop.current.run(until:Date().addingTimeInterval(0.1))
let stillCompacting=try Data(contentsOf:meterFile)
assert(meter.compacting && meter.contextLabel==original && meter.messages.map(\.id)==beforeRows && beforeQueue==stillCompacting)
try Data().write(to:store.appendingPathComponent("release-compaction"))
waitFor("real compaction and queued commands complete in order"){
    !meter.compacting && meter.queuedGuides.isEmpty && meter.contextLabel.hasPrefix("≈") && meter.messages.last?.text=="fixture command: second"
}
let after=meter.contextLabel
let completed=meter.messages.firstIndex{$0.text=="压缩完毕"}!, stats=meter.messages.firstIndex{$0.text.contains("上下文 "+after)}!
assert(completed<stats && stats<meter.messages.count-1 && !meter.messages.contains{$0.role=="你" && $0.text.hasPrefix("/") || $0.text=="fixture command: cancelled"})
assert(meter.draft=="untouched draft\n/fixture-guide cancelled" && meter.transcriptBottomRequest==beforeScroll)
// Model the RPC ordering of automatic compaction, where the original run is still active after compaction_end.
meter.handle(["type":"agent_start"]);meter.handle(["type":"compaction_start","reason":"overflow"])
send(meter,"/fixture-guide after settled")
meter.handle(["type":"compaction_end","reason":"overflow","willRetry":true])
RunLoop.current.run(until:Date().addingTimeInterval(0.1))
assert(meter.queuedGuides==["结束引导：/fixture-guide after settled"] && meter.messages.last?.text=="fixture command: second")
meter.handle(["type":"agent_settled"])
waitFor("auto-compaction command waits for the original run to settle"){meter.messages.last?.text=="fixture command: after settled" && !meter.busy && meter.queuedGuides.isEmpty}
print("PASS: compaction defers commands in order without writing history; Esc, draft, context meter and scroll are preserved")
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
// Receive the exact payload from Channel.send, then let Pi expand it in its idle
// follow-up queue. Clearing the queue returns the real expanded prompt without a model call.
func review(_ ch: Channel, _ text: String, files: [URL], expected: String) {
    let prefix = "fixture prompt: "
    ch.attachFiles(files)
    let paths = ch.attachedFiles.map(\.path)
    let count = ch.messages.count
    send(ch, text)
    waitFor("review reaches RPC") { !ch.busy && ch.messages.count > count && ch.messages.last?.text.hasPrefix(prefix) == true }
    assert(ch.draft.isEmpty && ch.attachedFiles.isEmpty)
    let payload = String(ch.messages.last!.text.dropFirst(prefix.count))
    var expanded: String?
    ch.rpc("follow_up", ["message": "fixture expand:\n" + payload]) { _ in
        ch.rpc("clear_queue") { expanded = ($0["followUp"] as? [String])?.first }
    }
    waitFor("Pi expanded review in the queue") { expanded != nil && ch.queuedGuides.isEmpty }
    let row = Channel.render(["role": "user", "content": expanded!])
    assert(row?.text.contains("Research Problem") == true && row?.text.hasSuffix(expected) == true)
    assert(row?.attachmentPaths == paths && row?.text.contains("file contents must not be in the RPC prompt") == false)
}
let reviewDraft = Channel(Chat(folder:store.path,title:"Review draft",awaitingFirstSend:true))
assert(reviewDraft.conn == nil && reviewDraft.commands.isEmpty)
review(reviewDraft, "/review", files: [attachment], expected: "使用本条消息中的附件。")
reviewDraft.conn?.close()
let paper = store.appendingPathComponent("论文 2.pdf")
try Data().write(to:paper)
let focus = "重点讲解\"方法\"\n再对比实验"
review(left, "/review\n" + focus, files: [attachment, paper], expected: focus)
review(left, "/review \"A paper\"", files: [], expected: "A paper")
left.attachFiles([attachment]);send(left,"/help")
assert(left.draft == "/help" && left.attachedFiles.count == 1 && left.messages.last?.text == "请将附件作为普通消息发送")
left.attachedFiles=[]
send(left,"/help");assert(left.messages.last?.title == "命令")
assert(left.queuedGuides.isEmpty)
left.handle(["type":"agent_settled"]) // Reset bridge tracking before testing the native fallback.
left.handle(["type":"queue_update","steering":["先核对数据"],"followUp":["最后列出结论"]])
assert(left.queuedGuides == ["中途引导：先核对数据", "结束引导：最后列出结论"])
left.handle(["type":"queue_update","steering":[String](),"followUp":["最后列出结论"]])
assert(left.queuedGuides == ["结束引导：最后列出结论"])
left.handle(["type":"agent_settled"])
assert(left.queuedGuides.isEmpty)
// Native queues can be populated by steer/follow_up while idle; no provider call is needed.
func queue(_ ch:Channel,_ kind:String,_ text:String){var done=false;ch.rpc(kind,["message":text]){_ in done=true};waitFor("queue accepted"){done}}
left.draft="已有草稿\n";assert(!left.cancelLatestGuide())
queue(left,"follow_up","same");queue(left,"steer","other");queue(left,"steer","same");queue(left,"follow_up","same")
waitFor("chronological guide rows"){left.queuedGuides == ["结束引导：same","中途引导：other","中途引导：same","结束引导：same"]}
assert(left.cancelLatestGuide());assert(left.cancelLatestGuide());waitFor("two separate cancellations append each payload once"){
    left.queuedGuides == ["结束引导：same","中途引导：other"] && left.draft=="已有草稿\nsame\nsame"
}
assert(left.cancelLatestGuide());waitFor("cancel latest across lanes"){left.queuedGuides == ["结束引导：same"] && left.draft=="已有草稿\nsame\nsame\nother"}
var remaining:Obj?;left.rpc("clear_queue"){remaining=$0};waitFor("backend kept only the first duplicate"){remaining != nil && left.queuedGuides.isEmpty}
assert(remaining?["steering"] as? [String] == [] && remaining?["followUp"] as? [String] == ["same"])
assert(left.draft=="已有草稿\nsame\nsame\nother" && !left.cancelLatestGuide());left.draft=""
let originalGuide="fixture expand:\n原始输入"
queue(left,"steer",Channel.promptWithFiles(originalGuide,files:[attachment]))
waitFor("backend shows transformed guide"){left.queuedGuides==["中途引导：原始输入"]}
assert(left.cancelLatestGuide())
waitFor("restore original editable text rather than expanded payload or attachment footer"){
    left.queuedGuides.isEmpty && left.draft==originalGuide
}
left.draft=""
print("PASS: Esc returns only actually cancelled guides to the end of the draft, preserving original text and the active run")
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
