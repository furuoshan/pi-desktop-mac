import SwiftUI
import AppKit
import Darwin

typealias Obj = [String:Any]
let home=FileManager.default.homeDirectoryForCurrentUser
let store=home.appendingPathComponent("Library/Application Support/PiDesktopMac")
private let runtime = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/runtime", isDirectory: true)
private let defaultFolder: String = {
    let folder = home.appendingPathComponent("Documents/pi", isDirectory: true)
    do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); return folder.path }
    catch { return store.path }
}()
struct Chat:Identifiable,Codable {var id=UUID();var folder:String;var title="新对话";var session:String?;var awaitingFirstSend:Bool?;var draftModel:String?;var draftThinking:String?;var submitted:Bool?;var isBlankDraft:Bool{awaitingFirstSend==true && submitted != true};var sideOf:UUID?;var sideDirectory:URL{store.appendingPathComponent("side-"+id.uuidString,isDirectory:true)};var draftArguments:[String]{guard awaitingFirstSend == true else{return []};return (draftModel.map{["--model",$0]} ?? []) + (draftThinking.map{["--thinking",$0]} ?? [])}}
struct Msg:Identifiable {let id=UUID();var role:String;var text:String;var title:String?=nil;var images:[ChatImage]=[];var attachmentPaths:[String]=[]}
struct Command:Identifiable {let name:String;let detail:String;var id:String{name}}
struct Dialog:Identifiable {let id=UUID();let title:String;let kind:String;var options:[String]=[];var initial="";var detail:String?=nil;let finish:(String?)->Void}
enum ProjectTrustStatus: Equatable {
    case unknown, saved(Bool), resolved(Bool)

    var isTrusted: Bool {
        switch self {
        case .saved(let trusted), .resolved(let trusted): return trusted
        case .unknown: return false
        }
    }

    var label: String {
        switch self {
        case .unknown: return "项目：信任状态未确认"
        case .saved(true): return "项目：已保存信任（尚未确认）"
        case .saved(false): return "项目：已保存为不信任（尚未确认）"
        case .resolved(true): return "项目：当前会话已信任"
        case .resolved(false): return "项目：当前会话未信任"
        }
    }

    // A blank draft has no RPC process yet. Preview saved decisions without loading project code.
    static func savedDecision(for folder: String, agentDirectory: URL) -> Self {
        let url = agentDirectory.appendingPathComponent("trust.json")
        guard let data = try? Data(contentsOf: url),
              let decisions = try? JSONDecoder().decode([String: Bool?].self, from: data) else { return .unknown }
        var path = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL.path
        // Match Pi's realpath keys; Foundation can strip /private from the path.
        if let canonical = realpath(path, nil) {
            path = String(cString: canonical)
            free(canonical)
        }
        while true {
            if let entry = decisions[path], let trusted = entry { return .saved(trusted) }
            let parent = (path as NSString).deletingLastPathComponent
            guard !parent.isEmpty, parent != path else { return .unknown }
            path = parent
        }
    }
}
private func desktopEnvironment() -> [String: String] {
    var env = ProcessInfo.processInfo.environment
    let bundledBin = runtime.appendingPathComponent("bin").path
    let base = home.appendingPathComponent(".nvm/versions/node")
    let bins = ((try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? [])
        .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        .map { base.appendingPathComponent($0 + "/bin").path }
    env["PATH"] = ([bundledBin, home.appendingPathComponent(".pi/agent/bin").path] + bins
        + ["/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
    return env
}

private struct ProjectTrustCLI {
    struct Info: Decodable {
        struct Entry: Decodable { let path: String; let decision: Bool }
        let cwd: String
        let parent: String?
        let saved: Entry?
    }

    static func run(folder: String, action: String, expected: String) throws -> Info {
        guard let script = Bundle.main.path(forResource: "project-trust", ofType: "mjs") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let install = runtime.appendingPathComponent("install", isDirectory: true)
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.currentDirectoryURL = home
        process.arguments = ["node", script, install.path, folder, action, expected]
        process.environment = desktopEnvironment()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "PiDesktop.ProjectTrust", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)])
        }
        return try JSONDecoder().decode(Info.self, from: data)
    }
}

final class PipeClient {
    let p=Process(), input=Pipe(), output=Pipe()
    init(_ chat:Chat,event:@escaping(Obj)->Void,end:@escaping()->Void)throws {
        p.executableURL=runtime.appendingPathComponent("bin/pi");p.currentDirectoryURL=URL(fileURLWithPath:chat.folder);guard let scopeBridge=Bundle.main.path(forResource:"model-scope",ofType:"ts") else{throw CocoaError(.fileNoSuchFile)};p.arguments=["--mode","rpc","-e",scopeBridge,"--session",chat.session ?? store.appendingPathComponent(chat.id.uuidString+".jsonl").path]+chat.draftArguments; if let editor=Bundle.main.path(forResource:"scope-editor",ofType:"ts"){p.arguments?.append(contentsOf:["-e",editor])}; if let share=Bundle.main.path(forResource:"session-share",ofType:"ts"){p.arguments?.append(contentsOf:["-e",share])}; if chat.sideOf != nil{p.arguments?.append(contentsOf:["--session-dir",chat.sideDirectory.path])}
        if let queueControl = Bundle.main.path(forResource:"queue-control",ofType:"ts") { p.arguments?.append(contentsOf:["-e",queueControl]) }
        var env = desktopEnvironment();env["PI_DESKTOP_RPC"]="1";p.environment=env;p.standardInput=input;p.standardOutput=output;try p.run()
        DispatchQueue.global().async{[output] in
            var buf=Data(), scanned=0
            while true {
                let d=output.fileHandleForReading.availableData
                if d.isEmpty{break}
                buf.append(d)
                // A full history response can be many megabytes on a single line.
                // Don't search the already scanned prefix again for every pipe read.
                while let i=buf.dropFirst(scanned).firstIndex(of:10){
                    if let obj=(try? JSONSerialization.jsonObject(with:buf[..<i])) as? Obj{DispatchQueue.main.async{event(obj)}}
                    buf.removeSubrange(...i);scanned=0
                }
                scanned=buf.count
            }
            DispatchQueue.main.async{end()}
        }
    }
    func write(_ obj:Obj)throws{var d=try JSONSerialization.data(withJSONObject:obj);d.append(10);try input.fileHandleForWriting.write(contentsOf:d)}
    func close(){try? input.fileHandleForWriting.close();if p.isRunning{p.terminate()}}
}
final class Channel:ObservableObject {
    @Published var messages:[Msg]=[];@Published var commands:[Command]=[];@Published var dialogs:[Dialog]=[];@Published var busy=false;@Published var draft=""{didSet{if !recalling && draft != oldValue{resetRecall()}}};@Published var quota="正在查询额度…";@Published var model="Pi";@Published var ready=false
    static func modelLabel(_ name:String,_ provider:String)->String {
        guard !provider.isEmpty else{return name};let n=name.lowercased(),p=provider.lowercased();return n.hasSuffix("（\(p)）") || n.hasSuffix("(\(p))") ? name : "\(name)（\(provider)）"
    }
    @Published var modelProvider=""
    @Published private(set) var projectTrust: ProjectTrustStatus = .unknown
    private func refreshProjectTrustPreview() {
        projectTrust = chat.isBlankDraft ? .savedDecision(for: chat.folder, agentDirectory: Workspace.backendAgentDirectory) : .unknown
    }
    @Published private var sessionWriteState = "pending"
    @Published private var sessionOwner = ""
    private let readonlyRPC: Set<String> = ["get_state", "get_commands", "get_available_thinking_levels", "get_available_models", "get_session_stats", "get_messages", "get_tree", "get_last_assistant_text"]
    var canWriteSession: Bool { sessionWriteState == "writable" || (pendingFolder && conn == nil) }
    var isLockedByTerminal: Bool { sessionWriteState == "readonly" && sessionOwner == "terminal" }
    var sessionWriteNotice: String? {
        switch sessionWriteState {
        case "readonly":
            let location = sessionOwner == "terminal" ? "终端" : sessionOwner == "desktop" ? "另一个桌面窗口" : "另一个 Pi 进程"
            return "此对话已在\(location)打开，当前窗口只读。"
        case "error": return "无法确认会话写入权限，当前窗口只读。"
        case "reopen": return "正在重新连接会话…"
        default: return nil
        }
    }
    private func receiveSessionAccess(_ status: String) {
        guard let data = status.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? Obj,
              let state = object["state"] as? String else { return }
        sessionOwner = object["owner"] as? String ?? ""
        sessionWriteState = state
        if state == "writable" { sendPendingDraft(); tick(force: true) }
        else if state == "reopen" {
            // Re-read the file before allowing writes; the other process may have advanced the branch.
            connectionEpoch = UUID()
            conn?.close(); conn = nil; ready = false; wait.removeAll(); pendingQuota = false; commands = []
            start()
        } else if firstSend != nil {
            restorePendingDraft()
        }
    }
    private func restorePendingDraft() {
        guard let (text, _, images, files) = firstSend else { return }
        firstSend = nil
        draft = text + draft
        attachments = images + attachments
        attachedFiles = files + attachedFiles
    }
    private func sendPendingDraft() {
        guard ready, canWriteSession, let (text, follow, images, files) = firstSend else { return }
        firstSend = nil
        let later = draft, moreImages = attachments, moreFiles = attachedFiles
        draft = text; attachments = images; attachedFiles = files
        send(followUp: follow)
        draft += later; attachments += moreImages; attachedFiles += moreFiles
    }
    @Published private(set) var contextLabel = "— / —"
    private var compactedEstimate: Int?
    private var usageRefresh = 0
    private func beginCompaction() {
        // Freeze the last displayed reading, including against a stats RPC already in flight.
        compacting = true
        usageRefresh += 1
    }
    func refreshContextUsage() {
        guard conn != nil, !compacting else { return }
        usageRefresh += 1
        let request = usageRefresh
        rpc("get_session_stats", done: { [weak self] data in
            guard let self, request == usageRefresh else { return }
            let usage = data["contextUsage"] as? Obj
            if usage?["tokens"] is Int { compactedEstimate = nil }
            let label = Self.formatContextUsage(usage, estimate: compactedEstimate)
            if contextLabel != label { contextLabel = label }
        })
    }
    private func refreshAfterCompaction(_ result: Obj?) {
        if let result { compactedEstimate = result["estimatedTokensAfter"] as? Int }
        refreshContextUsage()
    }
    static func formatContextUsage(_ usage: Obj?, estimate: Int? = nil) -> String {
        guard let total = usage?["contextWindow"] as? Int, total > 0 else { return "— / —" }
        func inThousands(_ tokens: Int) -> String {
            let decimals = tokens < 1_000 ? 3 : 1
            return (Double(tokens) / 1_000).formatted(.number.grouping(.never).precision(.fractionLength(0...decimals))) + "k"
        }
        let used = (usage?["tokens"] as? Int).map(inThousands) ?? estimate.map { "≈" + inThousands($0) } ?? "—"
        return "\(used) / \(inThousands(total))"
    }
    struct ModelOption:Identifiable { let provider:String; let modelID:String; let name:String; var assistantNode=false;var branchOpen:Bool?=nil; var id:String{if branchOpen != nil{return "group/"+modelID};return provider.isEmpty ? modelID:provider+"/"+modelID} }
    @Published var modelMenu=false; @Published var modelOptions:[ModelOption]=[]; @Published var currentModelID=""; @Published var modelMenuStatus=""; @Published var changingModel=false
    @Published private(set) var queuedGuides: [String] = []
    private struct QueuedGuide: Decodable { let id, lane, text: String }
    private var guideIDs: [String]? // nil for backends without single-guide cancellation
    private var cancellingGuides = Set<String>()
    @discardableResult func cancelLatestGuide() -> Bool {
        guard ready, canWriteSession, !modelMenu, dialogs.isEmpty,
              let id = guideIDs?.last(where: { !cancellingGuides.contains($0) }) else { return false }
        cancellingGuides.insert(id)
        rpc("prompt", ["message":"/pi-desktop-cancel-guide "+id], failed: { [weak self] in self?.cancellingGuides.remove(id) })
        return true
    }
    @Published private(set) var transcriptBottomRequest = 0
    @Published var tokenSpeed="速度 · — tok/s";@Published var firstTextLatency="平均首字 · —"
    private var firstTextStart:TimeInterval?,firstTextSamples:[TimeInterval]=[]
    private var metricsSession:String?
    private func seedMetrics(_ json:String){
        guard let r=(try? JSONSerialization.jsonObject(with:Data(json.utf8))) as? Obj,let id=r["id"] as? String else{return};let same=(id==metricsSession);metricsSession=id
        let waits=(r["waits"] as? [Double] ?? []).filter{$0.isFinite && $0>=0}.suffix(5)
        if !same || !waits.isEmpty{firstTextStart=nil;firstTextSamples=waits.map{$0/1000};firstTextLatency=firstTextSamples.isEmpty ? "平均首字 · —":String(format:"平均首字 · %.2f s",firstTextSamples.reduce(0,+)/Double(firstTextSamples.count))}
        if let speed=r["speed"] as? String,!same || !speed.contains("—"){tokenSpeed=speed}
    }
    private func observeFirstOutput(){guard let start=firstTextStart else{return};firstTextStart=nil;firstTextSamples.append(ProcessInfo.processInfo.systemUptime-start);if firstTextSamples.count>5{firstTextSamples.removeFirst()};firstTextLatency=String(format:"平均首字 · %.2f s",firstTextSamples.reduce(0,+)/Double(firstTextSamples.count))}
    @Published var focused=false
    @Published var thinking=""; @Published var levels:[String]=[]; @Published var settingLevel=false
    func refreshControls(){
        rpc("get_state"){[weak self] d in let m=d["model"] as? Obj;self?.model=m?["name"] as? String ?? m?["id"] as? String ?? "Pi";self?.modelProvider=m?["provider"] as? String ?? "";self?.currentModelID=(m?["provider"] as? String ?? "")+"/"+(m?["id"] as? String ?? "");self?.thinking=d["thinkingLevel"] as? String ?? ""}
        rpc("get_available_thinking_levels"){[weak self] d in self?.levels=d["levels"] as? [String] ?? []}
        refreshContextUsage()
    }
    func setLevel(_ value:String){guard ready,!busy,!settingLevel,levels.contains(value),value != thinking else{return};settingLevel=true
        rpc("set_thinking_level",["level":value],failed:{[weak self] in self?.settingLevel=false;self?.modelMenuStatus="切换失败，请重试";self?.refreshControls()}){[weak self] _ in guard let self else{return};thinking=value;if pendingFolder{chat.draftThinking=value;persistFolder(chat)};settingLevel=false;if thinkingPicker{modelMenu=false};refreshControls()}
    }
    @Published var chat:Chat {
        didSet { if chat.folder != oldValue.folder { refreshProjectTrustPreview() } }
    }
    var persistFolder:(Chat)->Void={_ in};var firstSend:(String,Bool,[ChatImage],[URL])?
    @Published var attachments:[ChatImage]=[]
    @Published var attachedFiles: [URL] = []
    private static func readableAttachment(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let properties = try? target.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey]),
              properties.isRegularFile == true || properties.isDirectory == true,
              FileManager.default.isReadableFile(atPath: target.path) else { return nil }
        return URL(fileURLWithPath: target.path, isDirectory: properties.isDirectory == true)
    }
    func attachFiles(_ urls: [URL]) {
        var known = Set(attachedFiles.map(\.path))
        for url in urls {
            if let target = Self.readableAttachment(url), known.insert(target.path).inserted { attachedFiles.append(target) }
        }
    }
    private static let attachmentHeading = "附件（本地文件或文件夹路径，请按需查看）："
    static func promptWithFiles(_ text: String, files: [URL]) -> String {
        guard !files.isEmpty else { return text }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let paths = files.compactMap { file in
            (try? encoder.encode(file.path)).flatMap { String(data: $0, encoding: .utf8) }
        }
        let references = attachmentHeading + "\n" + paths.map { "- " + $0 }.joined(separator: "\n")
        return text.isEmpty ? references : text + "\n\n" + references
    }
    private static func queuedPromptLabel(_ text: String) -> String {
        let (body, paths) = splitAttachmentFooter(text)
        return body.isEmpty && !paths.isEmpty ? paths.joined(separator: "、") : body
    }

    private static func splitAttachmentFooter(_ text: String) -> (body: String, paths: [String]) {
        for heading in [attachmentHeading, "附件（本地文件路径，请按需读取）："] {
            let marker = heading + "\n"
            let body: String, footer: Substring
            if text.hasPrefix(marker) {
                body = ""
                footer = text.dropFirst(marker.count)
            } else if let range = text.range(of: "\n\n" + marker, options: .backwards) {
                body = String(text[..<range.lowerBound])
                footer = text[range.upperBound...]
            } else { continue }
            let lines = footer.split(separator: "\n", omittingEmptySubsequences: false)
            let decoder = JSONDecoder()
            let paths = lines.compactMap { line -> String? in
                guard line.hasPrefix("- "), let path = try? decoder.decode(String.self, from: Data(line.dropFirst(2).utf8)), path.hasPrefix("/") else { return nil }
                return path
            }
            if !paths.isEmpty && paths.count == lines.count { return (body, paths) }
        }
        return (text, [])
    }
    var pendingFolder:Bool{chat.awaitingFirstSend == true}
    private var connectionEpoch=UUID()
    func changeFolder(_ path:String){guard pendingFolder,!busy,firstSend==nil,!changingModel,!trustCommandPending,conn==nil || ready,path != chat.folder else{return};connectionEpoch=UUID();conn?.close();conn=nil;ready=false;wait.removeAll();pendingQuota=false;dialogs=[];scopedModels=nil;modelMenu=false;chat.folder=path;persistFolder(chat)}
    private static var folderPanel:NSOpenPanel?
    static func prepareFolderPanel(){
        guard folderPanel == nil else{return};let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.prompt="使用此目录"
        panel.appearance=NSAppearance(named:.darkAqua);panel.title="选择工作目录"
        panel.backgroundColor=NSColor(Tone.depth);folderPanel=panel
    }
    func chooseFolder(){
        guard pendingFolder,conn==nil,let window=NSApp.keyWindow,window.attachedSheet==nil else{return}
        Self.prepareFolderPanel();guard let panel=Self.folderPanel,!panel.isVisible else{return}
        panel.directoryURL=URL(fileURLWithPath:chat.folder,isDirectory:true)
        panel.beginSheetModal(for:window){[weak self] response in
            guard response == .OK,let self,pendingFolder,let path=panel.url?.path else{return}
            chat.folder=path;persistFolder(chat)
        }
    }
    var conn:PipeClient? {
        didSet { if conn == nil { guideIDs=nil; cancellingGuides.removeAll(); queuedGuides=[]; refreshProjectTrustPreview() } }
    }
    var wait:[String:(Obj)->Void]=[:];var pendingQuota=false;var last=Date.distantPast;var partial:UUID?;var status="";var title:(String)->Void={_ in};var new:()->Void={}
    var deleted:()->Void={};private var expectingDeletion=false,loadingTree=false;var closing=false
    private var trustCommandPending = false
    var contextChanging:Bool{cloning || changingModel || settingLevel || scopePending || loadingTree || expectingDeletion || sharing || trustCommandPending || closing}
    var deleteSideAction:(()->Bool)?;var sideAction:()->Void={};var cloneAction:()->Void={};var cloning=false
    var reloadAction:()->Void={};var compacting=false
    let hidden:Set<String>=["mcp","llama","settings","import","bug","changelog","debug","quit","arminsayshi","dementedelves","login","logout","resume"]
    let builtins=["reload":"重新加载 Pi 资源并重启桌面前端","trust":"查看或保存项目的信任决定","model":"选择模型","thinking":"选择思考深度","new":"新建对话","name":"重命名对话","session":"会话统计","tree":"会话分支","fork":"从某条消息分叉","clone":"克隆当前会话","side":"在右侧独立继续当前对话", "compact":"压缩上下文","export":"导出 HTML","share":"上传会话并生成分享链接","copy":"复制最后一条回复","scoped-models":"编辑会话的模型范围","help":"命令一览","hotkeys":"快捷键"]
    // A blank draft has no RPC command list yet. Preview the installed review template;
    // once connected, get_commands supplies the actual Pi template and description.
    func draftCommands(inheriting available: [Command]?) -> [Command] {
        var result = available ?? builtins.map { Command(name: $0.key, detail: $0.value) }
        let review = Workspace.backendAgentDirectory.appendingPathComponent("prompts/review.md")
        if !result.contains(where: { $0.name == "review" }), FileManager.default.isReadableFile(atPath: review.path) {
            result.append(Command(name: "review", detail: "从审稿人的视角讲解论文"))
        }
        return result.sorted { $0.name < $1.name }
    }
    init(_ chat:Chat){self.chat=chat;if !chat.isBlankDraft{tokenSpeed="";firstTextLatency=""};if chat.awaitingFirstSend==true{thinking=chat.draftThinking ?? "";if let id=chat.draftModel,!id.isEmpty{currentModelID=id;let parts=id.split(separator:"/",maxSplits:1);modelProvider=parts.count>1 ? String(parts[0]) : "";model=parts.last.map(String.init) ?? id}};refreshProjectTrustPreview()}
    func start(){guard conn==nil else{return};sessionWriteState="pending";connectionEpoch=UUID();let epoch=connectionEpoch;do{conn=try PipeClient(chat,event:{[weak self] e in guard let self,connectionEpoch==epoch else{return};handle(e)},end:{[weak self] in guard let self,connectionEpoch==epoch else{return};deltaRefresh?.cancel();paintDelta();resetDelta();ready=false;busy=false;queuedGuides=[];pendingQuota=false;changingModel=false;settingLevel=false;loadingTree=false;scopePending=false;expectingDeletion=false;sharing=false;cloning=false;wait.removeAll();dialogs=[];conn=nil;sessionWriteState="error";restorePendingDraft();quota="Pi 已断开";note("连接已关闭。")});rpc("get_commands"){[weak self] d in guard let self else{return};var all=builtins;for c in d["commands"] as? [Obj] ?? []{if let n=c["name"] as? String{if n=="pi-desktop-scope"{hasScopeEditor=true;continue};if n=="pi-desktop-tree"{hasTreeBridge=true;continue};if n=="pi-desktop-share"{hasShareBridge=true;continue};if n=="pi-desktop-reload" || n=="pi-desktop-cancel-guide"{continue};all[n]=c["description"] as? String ?? "Pi 命令"}};all=all.filter{ !self.hidden.contains($0.key) && !self.hidden.contains($0.key.split(separator:":").first.map(String.init) ?? "") }
                commands=all.map{Command(name:$0.key,detail:$0.value)}.sorted{$0.name<$1.name};tick()};refreshControls();loadInitialHistory(epoch)}catch{note(error.localizedDescription);quota="无法连接 Pi"}}
    private static let skillBlock = try! NSRegularExpression(pattern: #"\A<skill name="([^"\r\n]+)" location="[^"\r\n]+">\n[\s\S]*?\n</skill>(?:\n\n[\s\S]+)?\z"#)
    static func userLabel(_ text:String)->String{
        guard text.hasPrefix("<skill name="),let match=skillBlock.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),let name=Range(match.range(at:1),in:text) else{return text}
        return "/skill:"+text[name]
    }
    private func loadInitialHistory(_ epoch:UUID){
        rpc("get_messages",done:{[weak self] d in
            guard let self,connectionEpoch==epoch else{return}
            let folder=chat.folder, snapshot=d["messages"] as? [Obj] ?? [], before=messages.count
            DispatchQueue.global(qos:.userInitiated).async{[weak self] in
                let rows=snapshot.compactMap{Self.renderMessage($0,folder:folder)}
                DispatchQueue.main.async{[weak self] in
                    guard let self,connectionEpoch==epoch,conn != nil else{return}
                    messages=rows + Array(messages.dropFirst(before))
                    ready=true;sendPendingDraft()
                }
            }
        })
    }
    func renderMessage(_ m:Obj)->Msg?{Self.renderMessage(m,folder:chat.folder)}
    private static func renderMessage(_ m:Obj,folder:String)->Msg?{guard var row=render(m) else{return nil};if m["role"] as? String=="assistant",row.images.isEmpty{row.images=ChatImage.markdownImages(row.text,folder:folder)};return row}
    static func render(_ m: Obj) -> Msg? {
        let role = m["role"] as? String ?? ""
        guard ["user", "assistant", "toolResult", "custom"].contains(role) else { return nil }
        let blocks = m["content"] as? [Obj] ?? []
        let text = m["content"] as? String ?? blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
        let images = blocks.compactMap(ChatImage.fromBlock)
        let (body, paths) = role == "user" ? splitAttachmentFooter(text) : (text, [])
        guard !body.isEmpty || !images.isEmpty || !paths.isEmpty else { return nil }
        return Msg(role: role == "user" ? "你" : role == "assistant" ? "Pi" : m["toolName"] as? String ?? "工具",
                   text: role == "user" ? userLabel(body) : body, images: images, attachmentPaths: paths)
    }
    func note(_ s:String){messages.append(Msg(role:"状态",text:s))}
    func result(_ title:String,_ body:String){messages.append(Msg(role:"结果",text:body,title:title))}
    func reloadMessages(done:@escaping()->Void={}){rpc("get_messages",failed:done){[weak self] d in guard let self else{return};resetRecall();resetDelta();messages=(d["messages"] as? [Obj] ?? []).compactMap(renderMessage);partial=nil;done()}}
    func rpc(_ type:String,_ args:Obj=[:],failed:@escaping()->Void={},done:@escaping(Obj)->Void={_ in}){guard sessionWriteState == "writable" || readonlyRPC.contains(type) else{failed();return};let key=UUID().uuidString;var obj=args;obj["type"]=type;obj["id"]=key;wait[key]={d in if d["__failed"] as? Bool==true{failed()}else{done(d)}};do{guard let conn else{throw CocoaError(.fileReadUnknown)};try conn.write(obj)}catch{wait[key]=nil;note(error.localizedDescription);failed()}}
    func tick(force:Bool=false){guard sessionWriteState == "writable",!commands.isEmpty,!pendingQuota,(force || Date().timeIntervalSince(last)>=299) else{return};guard commands.contains(where:{$0.name=="quota"}) else{quota="额度不可用";return};pendingQuota=true;last=Date();rpc("prompt",["message":"/quota"],failed:{[weak self] in self?.pendingQuota=false}){[weak self] _ in self?.pendingQuota=false}}
    func ask(_ title:String,_ kind:String,_ opts:[String]=[],initial:String="",detail:String?=nil,done:@escaping(String?)->Void){dialogs.append(Dialog(title:title,kind:kind,options:opts,initial:initial,detail:detail,finish:done))}
    private var scopedModels:[Obj]?
    @Published var scopePicker=false;@Published var scopePending=false
    @Published var scopeFilter="" {didSet{if scopePicker{filterScope()}}}
    @Published var scopeEnabled:Set<String>=[]
    private var scopeRows:[ModelOption]=[],scopeRequest=UUID(),hasScopeEditor=false
    private func filterScope(){modelOptions=scopeRows.filter{scopeFilter.isEmpty || ($0.id+" "+$0.name).localizedCaseInsensitiveContains(scopeFilter)}}
    func scopeAction(_ op:String,id:String?=nil){
        guard ready,!busy,!compacting,!scopePending,scopePicker,modelMenu else{return};var req:Obj=["op":op];if let id{req["id"]=id};if op=="all" || op=="clear"{req["targets"]=modelOptions.map(\.id)}
        guard hasScopeEditor else{modelMenuStatus="Pi 未加载范围编辑桥接扩展";return};let token=UUID();scopeRequest=token;guard let data=try? JSONSerialization.data(withJSONObject:req) else{return};scopePending=true
        rpc("prompt",["message":"/pi-desktop-scope "+data.base64EncodedString()],failed:{[weak self] in self?.scopePending=false;self?.modelMenuStatus="模型范围操作失败"}){[weak self] d in guard self?.scopeRequest==token else{return};if d["disposition"] as? String != "handled" || self?.scopePending==true{self?.scopePending=false;self?.modelMenuStatus="Pi 未确认范围操作"}}
    }
    private func scopeResult(_ r:Obj){scopePending=false;guard scopePicker,modelMenu else{return};guard r["ok"] as? Bool==true,let models=r["models"] as? [Obj],let ids=r["enabled"] as? [String] else{modelMenuStatus=r["error"] as? String ?? "读取范围失败";return};let rows=models.compactMap{m -> ModelOption? in guard let p=m["provider"] as? String,let id=m["id"] as? String else{return nil};return ModelOption(provider:p,modelID:id,name:m["name"] as? String ?? id)};let map=Dictionary(rows.map{($0.id,$0)},uniquingKeysWith:{a,_ in a});scopeEnabled=Set(ids);scopeRows=ids.map{map[$0] ?? ModelOption(provider:"",modelID:$0,name:$0+"（不可用）")}+rows.filter{!scopeEnabled.contains($0.id)};filterScope();modelMenuStatus=(r["saved"] as? Bool==true ? "已保存到 Pi 设置":"当前会话")+" · 已选 \(ids.count)/\(rows.count)"}
    private func chooseScope(_ filter:String){guard ready,!busy,!compacting else{note("请等待当前任务结束");return};scopePicker=true;thinkingPicker=false;treePicker=false;scopeRows=[];scopeFilter=filter;modelMenuStatus="读取模型范围…";modelMenu=true;scopeAction("get")} 
    @Published var thinkingPicker=false
    @Published var treePicker=false;@Published var treeLeaf=""
    private var hasTreeBridge = false
    private var treeRoots:[Obj]=[],expandedBranches:Set<String>=[],leafAncestors:Set<String>=[]
    var pickerCurrent:String{thinkingPicker ? thinking:treePicker ? visibleLeaf:currentModelID}
    private var visibleLeaf=""
    func chooseModel(filter:String="") {
        scopePicker=false;thinkingPicker=false;treePicker=false
        guard ready, !busy else{return}
        modelOptions=[]; modelMenuStatus="正在读取模型…"; modelMenu=true
        guard let scope=scopedModels else {modelMenuStatus="未能读取 Pi 的模型范围";return}
        func show(_ models:[Obj]) {
            modelOptions=models.compactMap { m -> ModelOption? in
                guard let p=m["provider"] as? String,let id=m["id"] as? String else{return nil}
                let row=ModelOption(provider:p,modelID:id,name:m["name"] as? String ?? id)
                return filter.isEmpty || (row.id+row.name).localizedCaseInsensitiveContains(filter) ? row:nil
            }; modelMenuStatus=modelOptions.isEmpty ? "没有可选模型":""
        }
        if !scope.isEmpty {show(scope);return}
        rpc("get_available_models",failed:{[weak self] in self?.modelMenuStatus="模型列表读取失败"}){d in show(d["models"] as? [Obj] ?? [])}
    }
    func applyModel(_ m:ModelOption){
        guard !changingModel,ready,!busy else{return};if m.id==currentModelID{modelMenu=false;return};changingModel=true
        rpc("set_model",["provider":m.provider,"modelId":m.modelID],failed:{[weak self] in self?.changingModel=false;self?.modelMenuStatus="未能切换，请重试"}){[weak self] _ in
            guard let self else{return};changingModel=false;if pendingFolder{chat.draftModel=m.id;persistFolder(chat)};model=m.name;modelProvider=m.provider;currentModelID=m.id;modelMenu=false;refreshControls();tick(force:true)
        }
    }
    private func number(_ v:Any?)->String{
        if let i=v as? Int{return i.formatted()}
        if let d=v as? Double{return Int(d).formatted()}
        return "0"
    }
    func showStats(_ d:Obj){
        let tokens=d["tokens"] as? Obj ?? [:]
        let ctx=d["contextUsage"] as? Obj ?? [:]
        let cost=(d["cost"] as? Double) ?? Double(d["cost"] as? Int ?? 0)
        let contextLine: String
        if let used = ctx["tokens"] as? Int, let percent = ctx["percent"] as? Double {
            contextLine = "\(number(used)) / \(number(ctx["contextWindow"]))（\(String(format:"%.1f",percent))%）"
        } else { contextLine = Self.formatContextUsage(ctx, estimate: compactedEstimate) }
        result("会话统计",[
            "消息 \(number(d["totalMessages"])) · 你 \(number(d["userMessages"])) · Pi \(number(d["assistantMessages"])) · 工具 \(number(d["toolCalls"]))",
            "Token 输入 \(number(tokens["input"])) · 输出 \(number(tokens["output"])) · 缓存读 \(number(tokens["cacheRead"])) · 写 \(number(tokens["cacheWrite"]))",
            "上下文 \(contextLine)",
            String(format:"累计费用 $%.4f",cost)
        ].joined(separator:"\n"))
    }
    private func treeLines(_ nodes:[Obj],_ depth:Int)->[ModelOption]{
        var out:[ModelOption]=[]
        for node in nodes {
            let entry=node["entry"] as? Obj ?? [:]
            let type=entry["type"] as? String ?? "?"
            var label=type,assistantNode=false
            if type=="message" {
                let m=entry["message"] as? Obj ?? [:];assistantNode=m["role"] as? String=="assistant"
                let text=(m["content"] as? String) ?? ((m["content"] as? [Obj])?.compactMap{$0["text"] as? String}.joined(separator:" ") ?? "")
                let preview=m["role"] as? String=="user" ? Self.userLabel(text):text
                label="\(m["role"] as? String ?? "?")：\(preview.replacingOccurrences(of:"\n",with:" ").prefix(50))"
            } else if type=="model_change" {
                label="模型 \(entry["provider"] as? String ?? "")/\(entry["modelId"] as? String ?? "")"
            } else if type=="thinking_level_change" {
                label="思考 \(entry["level"] as? String ?? "")"
            } else if type=="compaction" {
                label="压缩上下文"
            }
            let children=node["children"] as? [Obj] ?? []
            if let id=entry["id"] as? String{
                let indent=String(repeating:"  ",count:min(depth,8))
                if nodes.count>1 && !children.isEmpty{
                    let open=expandedBranches.contains(id)
                    let header=ModelOption(provider:"",modelID:id,name:indent+(open ? "▾ ":"▸ ")+(open && assistantNode ? "收起分支":label),assistantNode:assistantNode && !open,branchOpen:open);out.append(header)
                    if !open{if leafAncestors.contains(id){visibleLeaf=header.id};continue}
                    if assistantNode{out.append(ModelOption(provider:"",modelID:id,name:indent+"  ↳ "+label,assistantNode:true))}else if id==treeLeaf{visibleLeaf=header.id}
                }else{out.append(ModelOption(provider:"",modelID:id,name:indent+(depth>0 ? "↳ ":"")+label,assistantNode:assistantNode))}
            }
            out+=treeLines(children,depth+(children.count>1 ? 1:0))
        }
        return out
    }
    func showTree(_ d:Obj){
        scopePicker=false;thinkingPicker=false;treePicker=true;treeLeaf=d["leafId"] as? String ?? "";func visible(_ nodes:[Obj])->[Obj]{nodes.flatMap{n -> [Obj] in var row=n;let children=visible(n["children"] as? [Obj] ?? []);if let e=n["entry"] as? Obj,e["customType"] as? String=="pi-desktop:tree-cursor"{if e["id"] as? String==treeLeaf{treeLeaf=e["parentId"] as? String ?? treeLeaf};return children};row["children"]=children;return [row]}};treeRoots=visible(d["tree"] as? [Obj] ?? []);expandedBranches=[];leafAncestors=[]
        func findLeaf(_ nodes:[Obj])->Bool{for n in nodes{if let id=(n["entry"] as? Obj)?["id"] as? String,id==treeLeaf || findLeaf(n["children"] as? [Obj] ?? []){leafAncestors.insert(id);return true}};return false};_=findLeaf(treeRoots)
        visibleLeaf=treeLeaf;modelOptions=treeLines(treeRoots,0);modelMenuStatus=modelOptions.isEmpty ? "当前会话还没有分支记录":"";modelMenu=true
    }
    func applyPicker(_ m:ModelOption){
        if scopePicker{scopeAction("toggle",id:m.id);return};if thinkingPicker{guard !settingLevel else{return};if m.id==thinking{modelMenu=false}else{setLevel(m.id)};return}
        guard treePicker else{applyModel(m);return};guard ready,!busy,!contextChanging,!compacting else{return};if let open=m.branchOpen{if open{expandedBranches.remove(m.modelID)}else{expandedBranches.insert(m.modelID)};visibleLeaf=treeLeaf;modelOptions=treeLines(treeRoots,0);return};guard m.assistantNode else{return};guard hasTreeBridge else { modelMenuStatus = "分支导航未加载，请重启 Pi 桌面版"; return };changingModel=true
        rpc("prompt",["message":"/pi-desktop-tree "+m.id],failed:{[weak self] in self?.changingModel=false;self?.modelMenuStatus="分支切换失败"}){[weak self] r in if r["disposition"] as? String != "handled"{self?.changingModel=false;self?.modelMenuStatus="分支导航未执行"}}
    }
    func copyLast(){
        rpc("get_last_assistant_text"){[weak self] d in
            guard let self else{return}
            let text=d["text"] as? String ?? ""
            guard !text.isEmpty else{note("还没有可复制的回复");return}
            NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string)
            result("已复制", "最后一条回复 \(text.count) 字已放入剪贴板")
        }
    }
    func forkAt(){
        rpc("get_fork_messages"){[weak self] d in
            guard let self else{return}
            let list=d["messages"] as? [Obj] ?? []
            let labels=list.enumerated().map{ i,m in "\(i+1) · "+String(Self.userLabel(m["text"] as? String ?? "").replacingOccurrences(of:"\n",with:" ").prefix(52)) }
            guard !labels.isEmpty else{note("还没有可以分叉的消息");return}
            ask("从哪条消息分叉","select",labels){[weak self] picked in
                guard let self,let picked,let index=labels.firstIndex(of:picked),let id=list[index]["entryId"] as? String else{return}
                rpc("fork",["entryId":id],failed:{[weak self] in self?.note("分叉失败")}){[weak self] _ in
                    if let self,chat.sideOf != nil{rpc("get_state"){[weak self] d in if let self,let file=d["sessionFile"] as? String{chat.session=file;persistFolder(chat)}}};self?.reloadMessages();self?.refreshContextUsage();self?.result("已分叉","当前会话已切换到所选消息之后的分支")
                }
            }
        }
    }
    private var hasShareBridge=false,sharing=false
    private func shareSession(){
        guard ready,hasShareBridge else{note("Pi 分享功能尚未就绪");return}
        guard !busy,!compacting,queuedGuides.isEmpty,dialogs.isEmpty else{note("请等当前任务结束后再分享");return}
        guard messages.contains(where:{$0.role=="你"}) else{note("当前对话还没有可分享的内容");return}
        let upload="上传并生成链接"
        ask("分享会把会话内容（可能含工具输出和系统提示）上传至 Pi 设置的 Radius 或 GitHub Gist。持有 Gist 链接的人可访问。", "select",["取消",upload]){[weak self] option in
            guard let self,option==upload,ready,!busy,!compacting,queuedGuides.isEmpty,!contextChanging else{return}
            sharing=true;note("正在分享会话…")
            rpc("prompt",["message":"/pi-desktop-share"],failed:{[weak self] in self?.shareFailed()}){[weak self] d in if d["disposition"] as? String != "handled"{self?.shareFailed()}}
        }
    }
    private func shareFailed(){if sharing{sharing=false;note("Pi 分享操作未完成")}}
    private func receiveShare(_ json:String){
        guard sharing else{return};sharing=false
        let r=(try? JSONSerialization.jsonObject(with:Data(json.utf8))) as? Obj ?? [:]
        guard let url=r["url"] as? String else{note("分享失败："+(r["error"] as? String ?? "未收到分享链接"));return}
        NSPasteboard.general.clearContents();NSPasteboard.general.setString(url,forType:.string)
        result("分享链接已复制",url + ((r["gist"] as? String).map{"\nGist: "+$0} ?? ""))
    }
    private func projectTrustOperation(folder: String, action: String, expected: String = "", done: @escaping (Channel, ProjectTrustCLI.Info) -> Void) {
        trustCommandPending = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try ProjectTrustCLI.run(folder: folder, action: action, expected: expected) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.trustCommandPending = false
                guard self.chat.folder == folder else { return }
                switch result {
                case .success(let info): done(self, info)
                case .failure(let error): self.note("无法\(action == "read" ? "读取" : "保存")项目信任：\(error.localizedDescription)")
                }
            }
        }
    }

    private func showProjectTrust() {
        guard !busy, !compacting, !contextChanging, dialogs.isEmpty else {
            note("请等待当前任务结束后再设置项目信任。")
            return
        }
        let folder = chat.folder
        projectTrustOperation(folder: folder, action: "read") { channel, info in
            let trusted = "信任当前目录", denied = "不信任当前目录"
            let trustParent = info.parent.map { "信任父目录（\($0)）" }
            let options = [trusted] + (trustParent.map { [$0] } ?? []) + [denied]
            var initial = "", savedText = "无"
            if let saved = info.saved {
                let decision = saved.decision ? "信任" : "不信任"
                savedText = saved.path == info.cwd ? decision : "\(decision)（继承自 \(saved.path)）"
                if saved.path == info.cwd { initial = saved.decision ? trusted : denied }
                else if saved.decision, saved.path == info.parent { initial = trustParent ?? "" }
            }
            let current: String
            switch channel.projectTrust {
            case .resolved(true): current = "已信任"
            case .resolved(false): current = "未信任"
            default: current = "尚未确认"
            }
            let detail = "\(info.cwd)\n已保存的决定：\(savedText)\n当前会话：\(current)\n\n信任后，新启动的 Pi 进程可加载项目配置和扩展。"
            channel.ask("项目信任", "trust", options, initial: initial, detail: detail) { [weak channel] option in
                guard let channel, channel.chat.folder == folder, let option else { return }
                let action: String
                if option == trusted { action = "trust" }
                else if option == denied { action = "deny" }
                else if option == trustParent { action = "parent" }
                else { return }
                channel.projectTrustOperation(folder: folder, action: action, expected: info.cwd) { channel, saved in
                    if channel.conn == nil { channel.refreshProjectTrustPreview() }
                    if let entry = saved.saved {
                        channel.note("已保存信任决定：\(entry.decision ? "信任" : "不信任") \(entry.path)。新启动的 Pi 进程生效；当前会话请用 /reload 重启。")
                    }
                }
            }
        }
    }

    func runBuiltin(_ name:String,_ arg:String)->Bool{
        switch name {
        case "quota":tick(force:true)
        case "new":new()
        case "reload":reloadAction()
        case "trust":if arg.isEmpty{showProjectTrust()}else{note("用法：/trust")}
        case "model":chooseModel(filter:arg)
        case "thinking":
            scopePicker=false;treePicker=false;thinkingPicker=true;modelOptions=[];modelMenuStatus="正在读取思考强度…";modelMenu=true
            rpc("get_available_thinking_levels",failed:{[weak self] in if self?.thinkingPicker==true{self?.modelMenuStatus="无法读取思考强度"}}){[weak self] d in
                guard let self,modelMenu,thinkingPicker else{return};levels=d["levels"] as? [String] ?? []
                modelOptions=levels.map{ModelOption(provider:"",modelID:$0,name:"\(levelLabel($0)) · \($0)")};modelMenuStatus=levels.isEmpty ? "当前模型没有可选思考强度":""
            }
        case "name":
            let rename:(String?)->Void={[weak self] v in guard let v,!v.isEmpty else{return};self?.rpc("set_session_name",["name":v]){_ in self?.title(v)}}
            if arg.isEmpty{ask("重命名对话","input",done:rename)}else{rename(arg)}
        case "export":
            rpc("export_html",failed:{[weak self] in self?.note("导出失败：当前会话还没有可导出的内容")}){[weak self] d in
                let raw=(d["path"] as? String) ?? ""
                let shown=raw.replacingOccurrences(of:NSHomeDirectory(),with:"~")
                self?.result("已导出",shown.isEmpty ? "已生成 HTML 文件" : shown)
            }
        case "share","pi-desktop-share":shareSession()
        case "compact":
            guard !compacting else { return true }
            beginCompaction()
            note("正在压缩上下文，请稍后")
            rpc("compact",arg.isEmpty ? [:]:["customInstructions":arg],failed:{[weak self] in self?.compacting=false}){[weak self] result in
                self?.compacting=false;self?.refreshAfterCompaction(result);self?.note("压缩完毕")
            }
        case "session":rpc("get_session_stats"){[weak self] d in self?.showStats(d)}
        case "tree":loadingTree=true;rpc("get_tree",failed:{[weak self] in self?.loadingTree=false;self?.note("无法读取分支列表，请重试")}){[weak self] d in self?.loadingTree=false;self?.showTree(d)}
        case "copy":copyLast()
        case "fork":forkAt()
        case "del":return deleteSideAction?() ?? false
        case "side":sideAction()
        case "clone":cloneAction()
        case "scoped-models":chooseScope(arg)
        case "help":
            result("命令","/model 模型 · /thinking 思考深度 · /name 重命名 · /session 统计 · /tree 分支 · /fork 分叉 · /clone 克隆 · /side 右侧对话 · /compact 压缩 · /export 导出 · /share 分享 · /copy 复制回复 · /trust 项目信任 · /reload 重载 · /new 新对话 · /scoped-models 编辑模型范围 · /hotkeys 快捷键\n论文讲解：/review [论文标题、链接或路径]\n命令来源：Pi 内置、提示词模板、扩展和 Skill。")
        case "hotkeys":
            result("快捷键","Enter 发送 · ⇧Enter 换行 · ⌥Enter 排队跟进 · Esc 撤销最新待发引导 · / 命令 · ⌘Q 退出")
        default:
            if hidden.contains(name){note("该命令已从桌面端移除，需要时请在终端执行 /"+name);return true}
            return false
        }
        return true
    }
    private var recallRows:[String]=[],recallIndex=0,savedDraft="",recalling=false
    var browsingPrompts:Bool{!recallRows.isEmpty}
    private func resetRecall(){recallRows=[];recallIndex=0;savedDraft=""}
    func recallPrompt(_ up:Bool)->Bool{
        guard !modelMenu,dialogs.isEmpty else{return false}
        if !browsingPrompts{guard up else{return false};recallRows=messages.filter{$0.role=="你" && !$0.text.isEmpty}.map(\.text);guard browsingPrompts else{return false};savedDraft=draft;recallIndex=recallRows.count}
        recallIndex=max(0,min(recallRows.count,recallIndex+(up ? -1:1)));recalling=true;defer{recalling=false}
        if recallIndex==recallRows.count{draft=savedDraft;resetRecall()}else{draft=recallRows[recallIndex]};return true
    }
    // Suggestions may match a prefix; sending requires the complete first word.
    func slashCommand(in text: String) -> (name: String, argument: String)? {
        guard text.first == "/" else { return nil }
        let words = text.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard let word = words.first else { return nil }
        let name = String(word.dropFirst())
        guard builtins[name] != nil || commands.contains(where: { $0.name == name }) || hidden.contains(name) || reservedBridgeCommands.contains(name) else { return nil }
        return (name, words.dropFirst().first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "")
    }
    private let reservedBridgeCommands: Set<String> = ["pi-desktop-tree", "pi-desktop-scope", "pi-desktop-share", "pi-desktop-reload", "pi-desktop-cancel-guide"]
    func send(followUp:Bool=false){
        guard canWriteSession else { return }
        resetRecall()
        let s=draft.trimmingCharacters(in:.whitespacesAndNewlines)
        if s == "/reload" && attachments.isEmpty && attachedFiles.isEmpty {
            draft = ""
            reloadAction()
            return
        }
        guard !s.isEmpty || !attachments.isEmpty || !attachedFiles.isEmpty else{return}
        let command = slashCommand(in: s)
        let name = command?.name
        if name == "resume" {
            draft = ""
            note("请在侧边栏切换对话。")
            return
        }
        if command != nil, !attachedFiles.isEmpty { note("请将附件作为普通消息发送"); return }
        if let name, !attachments.isEmpty, !name.hasPrefix("skill:") {note("请将图片作为普通消息发送");return}
        if name == "trust" {
            draft = ""
            _ = runBuiltin("trust", s == "/trust" ? "" : s)
            return
        }
        if pendingFolder,conn==nil{do{try FileManager.default.createDirectory(atPath:chat.folder,withIntermediateDirectories:true)}catch{note(error.localizedDescription);return};firstSend=(s,followUp,attachments,attachedFiles);attachments=[];attachedFiles=[];draft="";start();if conn == nil{attachments=firstSend?.2 ?? [];attachedFiles=firstSend?.3 ?? [];firstSend=nil;draft=s};return}
        guard ready else{return}
        if chat.isBlankDraft && name != "new" && name != "del" {chat.submitted=true;persistFolder(chat);title(s.isEmpty ? (attachedFiles.first?.lastPathComponent ?? "图片消息") : String((name.map { "/"+$0 } ?? s).prefix(32)))}
        guard !contextChanging else{note("当前会话操作尚未完成，请稍后再试");return};if let name,["tree","side","clone","del"].contains(name),(busy || compacting || !queuedGuides.isEmpty){note("请等当前回复、队列或压缩结束后再操作");return}
        draft=""
        if let command {
            if runBuiltin(command.name,command.argument){return}
            if reservedBridgeCommands.contains(command.name) { note("该命令仅供桌面端内部使用"); return }
        }
        if name=="del"{expectingDeletion=true}
        let wasBusy=busy
        let returnToBottom = !wasBusy && !compacting && !followUp && command == nil
        busy=true
        let sent=attachments, sentFiles=attachedFiles
        // Pi's extension dispatcher expects an ASCII space between the command and arguments.
        let payload = command.map { "/" + $0.name + ($0.argument.isEmpty ? "" : " " + $0.argument) } ?? s
        attachments=[];attachedFiles=[];var args:Obj=["message":Self.promptWithFiles(payload, files: sentFiles),"streamingBehavior":followUp ? "followUp":"steer"];if !sent.isEmpty{args["images"]=sent.map(\.block)}
        rpc("prompt",args,failed:{[weak self] in
            guard let self else{return}
            if name=="del"{expectingDeletion=false};if !wasBusy{busy=false}
            attachments=sent+attachments;attachedFiles=sentFiles+attachedFiles;draft=draft.isEmpty ? s:s+"\n"+draft
        }){[weak self] d in
            if returnToBottom && d["disposition"] as? String == "started" {
                self?.transcriptBottomRequest &+= 1
            }
            if name=="del",let self,expectingDeletion{expectingDeletion=false;note("未收到删除成功确认，已保留当前窗口")};if !wasBusy && d["disposition"] as? String=="handled"{self?.busy=false}
        }
    }
    // Publish the first visible token immediately, then coalesce just the UI text
    // updates. RPC events, first-output timing and the stored transcript stay untouched.
    private var pendingDelta="",deltaRefresh:DispatchWorkItem?,nextDeltaPaint=0.0
    private func resetDelta(){deltaRefresh?.cancel();deltaRefresh=nil;pendingDelta="";nextDeltaPaint=0}
    private func paintDelta(){deltaRefresh=nil;guard !pendingDelta.isEmpty else{return};if let row=messages.lastIndex(where:{$0.id==partial}){messages[row].text+=pendingDelta};pendingDelta="";nextDeltaPaint=ProcessInfo.processInfo.systemUptime+1.0/30}
    private func receiveDelta(_ delta:String){guard partial != nil,!delta.isEmpty else{return};pendingDelta+=delta;guard deltaRefresh==nil else{return};let wait=nextDeltaPaint-ProcessInfo.processInfo.systemUptime;if wait<=0{paintDelta();return};let work=DispatchWorkItem{[weak self] in self?.paintDelta()};deltaRefresh=work;DispatchQueue.main.asyncAfter(deadline:.now()+wait,execute:work)}
    func handle(_ e:Obj){let m=e["message"] as? Obj ?? [:];switch e["type"] as? String{
    case "response":let cb=wait.removeValue(forKey:e["id"] as? String ?? "");if e["success"] as? Bool==false{note(e["error"] as? String ?? "请求失败");cb?(["__failed":true])}else{cb?(e["data"] as? Obj ?? [:])}
    case "turn_start":firstTextStart=ProcessInfo.processInfo.systemUptime
    case "message_start" where m["role"] as? String=="user":if pendingFolder{chat.awaitingFirstSend=false;persistFolder(chat)}
    case "message_start" where m["role"] as? String=="assistant":resetDelta();if firstTextStart==nil{firstTextStart=ProcessInfo.processInfo.systemUptime};let row=Msg(role:"Pi",text:"");partial=row.id;messages.append(row)
    case "message_update":if let a=e["assistantMessageEvent"] as? Obj,let kind=a["type"] as? String{let delta=a["delta"] as? String ?? "";if kind=="thinking_start" || kind=="toolcall_start" || (["text_delta","thinking_delta","toolcall_delta"].contains(kind) && !delta.isEmpty){observeFirstOutput()};if kind=="text_delta"{receiveDelta(delta)}}
    case "message_end":if m["role"] as? String=="assistant"{resetDelta();if (m["content"] as? [Obj] ?? []).contains(where:{b in b["type"] as? String=="toolCall" || !(b["text"] as? String ?? "").isEmpty || !(b["thinking"] as? String ?? "").isEmpty}) || !(m["content"] as? String ?? "").isEmpty{observeFirstOutput()};if let i=messages.lastIndex(where:{$0.id==partial}){if let final=renderMessage(m){messages[i].text=final.text;messages[i].images=final.images}else{messages.remove(at:i)}};firstTextStart=nil;partial=nil;if let err=m["errorMessage"] as? String{note(err)}}else if let row=Self.render(m){messages.append(row)}
    case "tool_execution_start":
        let running="正在运行 "+(e["toolName"] as? String ?? "工具")
        if let last=messages.last,last.role=="状态",last.text.hasPrefix("正在运行 "){messages[messages.count-1].text=running}else{note(running)}
    case "thinking_level_changed":if let l=e["level"] as? String{thinking=l}
    case "compaction_start", "auto_compaction_start": beginCompaction()
    case "compaction_end", "auto_compaction_end":
        compacting=false;refreshAfterCompaction(e["result"] as? Obj)
    case "agent_start":busy=true
    case "extension_ui_request" where e["method"] as? String == "setStatus" && e["statusKey"] as? String == "pi-desktop:queued-guides":
        guard let json = e["statusText"] as? String, let rows = try? JSONDecoder().decode([QueuedGuide].self, from: Data(json.utf8)) else { break }
        let ids = rows.map(\.id); guideIDs = ids; cancellingGuides.formIntersection(ids)
        queuedGuides = rows.map { ($0.lane == "steering" ? "中途引导：" : "结束引导：") + Self.queuedPromptLabel($0.text) }
    case "queue_update" where guideIDs == nil:
        let steering = e["steering"] as? [String] ?? []
        let followUp = e["followUp"] as? [String] ?? []
        queuedGuides = steering.map { "中途引导：" + Self.queuedPromptLabel($0) }
            + followUp.map { "结束引导：" + Self.queuedPromptLabel($0) }
    case "agent_settled":busy=false;guideIDs=nil;cancellingGuides.removeAll();queuedGuides=[];messages.removeAll{$0.role=="状态" && $0.text.hasPrefix("正在运行 ")};refreshContextUsage()
    case "extension_ui_request" where e["method"] as? String == "setStatus" && e["statusKey"] as? String == "pi-desktop:context-seed":
        compactedEstimate = (e["statusText"] as? String).flatMap(Int.init)
        refreshContextUsage()
    case "extension_ui_request" where e["method"] as? String == "setStatus" && e["statusKey"] as? String == "pi-desktop:project-trust":
        switch e["statusText"] as? String {
        case "trusted": projectTrust = .resolved(true)
        case "untrusted": projectTrust = .resolved(false)
        default: projectTrust = .unknown
        }
    case "extension_ui_request":let method=e["method"] as? String ?? "";if method=="setStatus",e["statusKey"] as? String=="pi:session-writer",let status=e["statusText"] as? String{receiveSessionAccess(status)}else if method=="setStatus",e["statusKey"] as? String=="pi-desktop:scope-editor",let json=e["statusText"] as? String,let r=(try? JSONSerialization.jsonObject(with:Data(json.utf8))) as? Obj{scopeResult(r)}else if method=="setStatus",e["statusKey"] as? String=="pi-desktop:share-result",let json=e["statusText"] as? String{receiveShare(json)}else if method=="setStatus",e["statusKey"] as? String=="pi-desktop:metric-seed",let json=e["statusText"] as? String{seedMetrics(json)}else if method=="setStatus",e["statusKey"] as? String=="token-speed",let s=e["statusText"] as? String,!s.isEmpty,!s.contains("—"){tokenSpeed=s}else if method=="setStatus",e["statusKey"] as? String=="pi-desktop:tree-result",let json=e["statusText"] as? String,let r=(try? JSONSerialization.jsonObject(with:Data(json.utf8))) as? Obj{if r["ok"] as? Bool==true{modelMenu=false;if draft.isEmpty,let editor=r["editorText"] as? String{draft=editor};reloadMessages{[weak self] in self?.changingModel=false};refreshControls()}else{changingModel=false;modelMenuStatus=r["error"] as? String ?? "分支切换失败"}}else if method=="setStatus",e["statusKey"] as? String=="pi-desktop:title",let value=e["statusText"] as? String,!value.isEmpty{title(value)}else if method=="setStatus",e["statusKey"] as? String=="pi-desktop:model-scope",let s=e["statusText"] as? String{scopedModels=(try? JSONSerialization.jsonObject(with:Data(s.utf8))) as? [Obj]}else if method=="notify",let s=e["message"] as? String{if expectingDeletion,s=="已新建空白对话，原会话记录已清除。"{expectingDeletion=false;deleted();return};if s.hasPrefix("已取消新建对话") || s.hasPrefix("已新建对话，但删除原会话失败"){expectingDeletion=false};if s.hasPrefix("OpenAI API（本月组织费用）· 已使用：") || s.hasPrefix("codex:") || s.contains("：无法查询") || s.hasPrefix("IF API：账户剩余"){quota=s}else{note(s)}}else if method=="set_editor_text"{draft=e["text"] as? String ?? ""}else if ["select","confirm","input","editor"].contains(method),let id=e["id"] as? String{ask([e["title"],e["message"]].compactMap{$0 as? String}.joined(separator:"\n"),method,e["options"] as? [String] ?? [],initial:e["prefill"] as? String ?? ""){[weak self] value in var r:Obj=["type":"extension_ui_response","id":id];if let value{if method=="confirm"{r["confirmed"]=true}else{r["value"]=value}}else{r["cancelled"]=true};try? self?.conn?.write(r)};if let ms=e["timeout"] as? Double,let uid=dialogs.last?.id{DispatchQueue.main.asyncAfter(deadline:.now()+ms/1000){[weak self] in self?.dialogs.removeAll{$0.id==uid}}}}
    default:break}}
}
final class Workspace:ObservableObject {
    @Published var chats:[Chat]{didSet{cachedGroups=nil}};@Published var selected:UUID?{didSet{UserDefaults.standard.set(selected?.uuidString,forKey:"PiDesktop.selectedChat")}};var channels:[UUID:Channel]=[:];let index=store.appendingPathComponent("threads.json")
    init(){try? FileManager.default.createDirectory(at:store,withIntermediateDirectories:true);chats=(try? JSONDecoder().decode([Chat].self,from:Data(contentsOf:index))) ?? [];for i in chats.indices where chats[i].session==nil{if let data=try? Data(contentsOf:store.appendingPathComponent(chats[i].id.uuidString+".desktop.json")),let m=(try? JSONSerialization.jsonObject(with:data)) as? Obj{chats[i].session=m["session"] as? String}};normalizeDrafts();normalizeSidePanes();if chats.isEmpty{chats=[Chat(folder:defaultFolder,awaitingFirstSend:true)]};let previous=UserDefaults.standard.string(forKey:"reloadChat") ?? UserDefaults.standard.string(forKey:"PiDesktop.selectedChat");selected=mainChats.first{$0.id.uuidString==previous}?.id ?? mainChats.first?.id;UserDefaults.standard.removeObject(forKey:"reloadChat");save()}
    func save(){try? JSONEncoder().encode(chats).write(to:index,options:.atomic);UserDefaults.standard.set(selected?.uuidString,forKey:"PiDesktop.selectedChat")}

    private var importingBackendSessions = false
    static var backendAgentDirectory: URL {
        let override = ProcessInfo.processInfo.environment["PI_CODING_AGENT_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        return override.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? home.appendingPathComponent(".pi/agent", isDirectory: true)
    }
    static var backendSessionRoot: URL { backendAgentDirectory.appendingPathComponent("sessions", isDirectory: true) }
    private var indexedSessionPaths: Set<String> {
        Set(chats.map { chat in
            let file = chat.session.map { URL(fileURLWithPath: $0) } ?? store.appendingPathComponent(chat.id.uuidString + ".jsonl")
            return file.resolvingSymlinksInPath().path
        })
    }
    func importBackendSessions(from root: URL = Workspace.backendSessionRoot) {
        guard !importingBackendSessions else { return }
        importingBackendSessions = true
        let known = indexedSessionPaths
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = Self.findBackendSessions(in: root, excluding: known)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.importingBackendSessions = false
                var paths = self.indexedSessionPaths
                var ids = Set(self.chats.map(\.id))
                let newChats = found.compactMap { candidate -> Chat? in
                    guard let path = candidate.session, paths.insert(path).inserted else { return nil }
                    var chat = candidate
                    if !ids.insert(chat.id).inserted {
                        chat.id = UUID()
                        ids.insert(chat.id)
                    }
                    return chat
                }
                guard !newChats.isEmpty else { return }
                self.chats.insert(contentsOf: newChats, at: 0)
                self.save()
            }
        }
    }
    private static func findBackendSessions(in root: URL, excluding known: Set<String>) -> [Chat] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        let candidates: [(URL, Date)] = files.compactMap { item in
            guard let url = item as? URL, url.pathExtension == "jsonl",
                  let properties = try? url.resourceValues(forKeys: keys), properties.isRegularFile == true, properties.isSymbolicLink != true else { return nil }
            let file = url.resolvingSymlinksInPath()
            guard !known.contains(file.path) else { return nil }
            return (file, properties.contentModificationDate ?? .distantPast)
        }
        return candidates.sorted { a, b in a.1 == b.1 ? a.0.path < b.0.path : a.1 > b.1 }.compactMap { file, _ in
            guard let data = try? Data(contentsOf: file) else { return nil }
            func decode(_ line: Data.SubSequence) -> Obj? { try? JSONSerialization.jsonObject(with: Data(line)) as? Obj }
            let lines = data.split(separator: 0x0A)
            guard let first = lines.first, let header = decode(first), header["type"] as? String == "session",
                  let cwd = header["cwd"] as? String, cwd.hasPrefix("/") else { return nil }
            var hasUser = false
            var title: String?
            for line in lines.dropFirst() {
                // A running backend may be in the middle of writing its last entry.
                guard let entry = decode(line) else { continue }
                if entry["type"] as? String == "message", (entry["message"] as? Obj)?["role"] as? String == "user" { hasUser = true }
                if entry["type"] as? String == "session_info", let name = entry["name"] as? String, !name.isEmpty { title = name }
            }
            guard hasUser else { return nil }
            let timestamp = header["timestamp"] as? String ?? ""
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let date = iso.date(from: timestamp) ?? ISO8601DateFormatter().date(from: timestamp)
            let fallback = date.map { "Pi 对话 · " + $0.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()) } ?? "Pi 对话"
            let id = (header["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
            return Chat(id: id, folder: cwd, title: title ?? fallback, session: file.path, awaitingFirstSend: false, submitted: true)
        }
    }

    private func normalizeDrafts(){
        var kept=false
        chats=chats.compactMap{original in var c=original;let url=c.session.map{URL(fileURLWithPath:$0)} ?? store.appendingPathComponent(c.id.uuidString+".jsonl");let fm=FileManager.default
            if let text=try? String(contentsOf:url,encoding:.utf8){var sent=false;var valid=true;for line in text.split(separator:"\n"){guard let obj=(try? JSONSerialization.jsonObject(with:Data(line.utf8))) as? Obj else{valid=false;break};if (obj["message"] as? Obj)?["role"] as? String=="user"{sent=true;break}};if valid{c.awaitingFirstSend = !sent}}else if !fm.fileExists(atPath:url.path),c.session==nil{c.awaitingFirstSend=true}
            if c.isBlankDraft{if kept{return nil};kept=true};return c}
    }
    func new(){if let existing=chats.first(where:{$0.isBlankDraft}){selected=existing.id;return};let c=Chat(folder:defaultFolder,awaitingFirstSend:true);chats.insert(c,at:0);selected=c.id;save()}
    private var reloading=false
    private func safeToRestart()->Bool { !channels.values.contains{$0.contextChanging || $0.busy || $0.compacting || !$0.queuedGuides.isEmpty || !$0.dialogs.isEmpty || !$0.draft.isEmpty || !$0.attachments.isEmpty || !$0.attachedFiles.isEmpty || $0.firstSend != nil} }
    func reloadFromMenu() {
        if let chat = mainChats.first(where: { $0.id == selected }) { reload(channel(chat)) }
    }
    func reload(_ ch: Channel) {
        guard !reloading else { return }
        guard safeToRestart() else {
            ch.note("请等待各对话的任务结束，关闭弹窗并处理未发送的草稿，再重新加载桌面版。")
            return
        }
        // Restarting the app also restarts its Pi processes. Avoid reloading extensions
        // inside a session immediately before exit, which would release and reacquire its lock.
        let app = Bundle.main.bundleURL
        guard FileManager.default.fileExists(atPath: app.path) else {
            ch.note("找不到 Pi 桌面版，请从应用程序目录重新打开。")
            return
        }
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "pi-relaunch", String(ProcessInfo.processInfo.processIdentifier), app.path]
        reloading = true
        do {
            try helper.run()
            UserDefaults.standard.set(selected?.uuidString, forKey: "reloadChat")
            save()
            NSApp.terminate(nil)
        } catch {
            reloading = false
            ch.note("无法重启桌面版：" + error.localizedDescription)
        }
    }
    var mainChats:[Chat]{chats.filter{c in c.sideOf==nil || !chats.contains(where:{$0.id==c.sideOf})}}
    var historyChats:[Chat]{mainChats.filter{!$0.isBlankDraft}}
    struct ProjectGroup:Identifiable {let id:String;let label:String;let rows:[Chat]}
    private var cachedGroups:[ProjectGroup]?
    var projectGroups:[ProjectGroup]{
        if let cachedGroups{return cachedGroups}
        let groups=Self.groupByProject(historyChats);cachedGroups=groups;return groups
    }
    static func groupByProject(_ chats:[Chat])->[ProjectGroup]{
        let locale=Locale(identifier:"en_US_POSIX")
        func key(_ s:String)->String{(s.applyingTransform(.mandarinToLatin,reverse:false) ?? s).folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:locale).trimmingCharacters(in:.whitespacesAndNewlines)}
        func order(_ a:String,_ b:String)->ComparisonResult{a.compare(b,options:.numeric,range:nil,locale:locale)}
        let buckets=Dictionary(grouping:chats){URL(fileURLWithPath:($0.folder as NSString).expandingTildeInPath).standardizedFileURL.path}
        let names=buckets.keys.map{path in (path:path,name:URL(fileURLWithPath:path).lastPathComponent)}
        let counts=Dictionary(grouping:names,by:{$0.name}).mapValues(\.count)
        return names.map{($0.path,$0.name,key($0.name))}.sorted{let cmp=order($0.2,$1.2);return cmp == .orderedSame ? $0.0<$1.0 : cmp == .orderedAscending}.map{path,name,_ in
            let rows=(buckets[path] ?? []).map{($0,key($0.title))}.sorted{let cmp=order($0.1,$1.1);return cmp == .orderedSame ? $0.0.id.uuidString<$1.0.id.uuidString : cmp == .orderedAscending}.map(\.0)
            return ProjectGroup(id:path,label:counts[name]==1 ? name:(path as NSString).abbreviatingWithTildeInPath,rows:rows)
        }
    }
    func sideDescendants(_ root:UUID)->[Chat]{
        let children=Dictionary(grouping:chats.reversed().filter{$0.sideOf != nil},by:{$0.sideOf!});var result:[Chat]=[],seen:Set<UUID>=[root]
        func visit(_ id:UUID){for child in children[id] ?? [] where seen.insert(child.id).inserted{result.append(child);visit(child.id)}};visit(root);return result
    }
    private func normalizeSidePanes(){
        let roots=Set(chats.filter{$0.sideOf==nil}.map(\.id));var occupied=Set<UUID>()
        // Oldest direct side stays on the right. Detach surplus and nested panes without touching their files.
        for i in chats.indices.reversed(){if let parent=chats[i].sideOf,(!roots.contains(parent) || !occupied.insert(parent).inserted){chats[i].sideOf=nil}}
    }
    private var closingSides=Set<UUID>()
    func deleteSide(id:UUID){
        guard let side=chats.first(where:{$0.id==id && $0.sideOf != nil}),!closingSides.contains(side.id) else{return};let ch=channel(side);guard !ch.cloning else{ch.note("请等待副本创建完成");return};closingSides.insert(side.id);ch.closing=true
        let conn=ch.conn;conn?.close();DispatchQueue.global(qos:.utility).async{conn?.p.waitUntilExit();DispatchQueue.main.async{
            defer{self.closingSides.remove(side.id);ch.closing=false};let parent=self.chats.first(where:{$0.id==side.id})?.sideOf;do{if FileManager.default.fileExists(atPath:side.sideDirectory.path){try FileManager.default.removeItem(at:side.sideDirectory)};self.channels.removeValue(forKey:side.id);for i in self.chats.indices where self.chats[i].sideOf==side.id{self.chats[i].sideOf=parent;self.channels[self.chats[i].id]?.chat.sideOf=parent};self.chats.removeAll{$0.id==side.id};self.save()}catch{ch.note("删除侧聊失败："+error.localizedDescription)}
        }}
    }
    func openSide(_ source:Channel){
        let id=source.chat.id
        guard !closingSides.contains(id) else{return}
        guard !source.pendingFolder else{source.note("请先发送第一条消息，再打开右侧对话");return}
        cloneChat(source,side:true)
    }
    func cloneChat(_ source:Channel,side:Bool=false){
        guard !source.cloning else{return};guard !source.busy,!source.compacting else{source.note("请等当前回复或压缩结束后再克隆");return}
        guard let original=chats.first(where:{$0.id==source.chat.id}) else{return};if side{guard original.sideOf==nil else{source.note("侧聊不能再打开侧聊");return};guard !chats.contains(where:{$0.sideOf==original.id}) else{source.note("此主对话已经有一个侧聊");return}};source.cloning=true
        source.rpc("get_entries",failed:{source.cloning=false}){[weak self,weak source] snapshot in
            guard let self,let source else{return};guard let entries=snapshot["entries"] as? [Obj],entries.contains(where:{($0["message"] as? Obj)?["role"] as? String=="user"}) else{source.cloning=false;source.note("还没有用户消息可以复制");return}
            var target=Chat(folder:original.folder,title:original.title,awaitingFirstSend:false,sideOf:side ? original.id:nil);if side{target.session=target.sideDirectory.appendingPathComponent("session.jsonl").path};let copy=target;let leaf=snapshot["leafId"] as? String
            DispatchQueue.global(qos:.userInitiated).async{
                do{if side{try FileManager.default.createDirectory(at:copy.sideDirectory,withIntermediateDirectories:true)};try Self.writeClone(copy,entries,leaf,to:copy.session.map{URL(fileURLWithPath:$0)} ?? store.appendingPathComponent(copy.id.uuidString+".jsonl"));DispatchQueue.main.async{source.cloning=false;self.chats.insert(copy,at:0);if !side,let root=self.selected,root==original.id || self.sideDescendants(root).contains(where:{$0.id==original.id}){self.selected=copy.id};self.save()}}
                catch{DispatchQueue.main.async{source.cloning=false;source.note("无法创建对话副本："+error.localizedDescription)}}
            }
        }
    }
    static func writeClone(_ copy:Chat,_ entries:[Obj],_ leaf:String?,to url:URL)throws{
        let now=ISO8601DateFormatter().string(from:Date());let header:Obj=["type":"session","version":3,"id":copy.id.uuidString,"timestamp":now,"cwd":copy.folder]
        // Last entry determines the leaf when Pi reopens a JSONL. Parent the copy's name at the active node, not necessarily the last recorded branch.
        let info:Obj=["type":"session_info","id":UUID().uuidString,"parentId":leaf as Any? ?? NSNull(),"timestamp":now,"name":copy.title];var data=Data()
        for row in [header]+entries+[info]{data.append(try JSONSerialization.data(withJSONObject:row));data.append(10)};try data.write(to:url,options:.atomic)
    }
    private func finishMainDeletion(_ id:UUID){
        guard let removed=chats.first(where:{$0.id==id}) else{return}
        // The first surviving column takes the deleted root's place. Keep its siblings on screen.
        let successor=chats.reversed().first{$0.sideOf==id && !closingSides.contains($0.id)}?.id
        channels.removeValue(forKey:id)?.conn?.close();chats.removeAll{$0.id==id}
        if removed.session?.hasPrefix(removed.sideDirectory.path+"/")==true{try? FileManager.default.removeItem(at:removed.sideDirectory)}
        for i in chats.indices where chats[i].sideOf==id{let parent=chats[i].id==successor ? nil:successor;chats[i].sideOf=parent;channels[chats[i].id]?.chat.sideOf=parent}
        if selected==id{if let next=successor ?? historyChats.first?.id{selected=next}else{new()}};save()
    }
    func channel(_ c:Chat)->Channel{if let ch=channels[c.id]{return ch};let ch=Channel(c);if ch.pendingFolder{ch.commands=ch.draftCommands(inheriting:channels.values.first(where:{$0.ready})?.commands)};channels[c.id]=ch;ch.deleteSideAction={[weak self] in guard let self,chats.first(where:{$0.id==c.id})?.sideOf != nil else{return false};deleteSide(id:c.id);return true};ch.sideAction={[weak self,weak ch] in if let ch{self?.openSide(ch)}};ch.cloneAction={[weak self,weak ch] in if let ch{self?.cloneChat(ch)}};ch.deleted={[weak self] in self?.finishMainDeletion(c.id)};ch.persistFolder={[weak self] updated in guard let self,let i=chats.firstIndex(where:{$0.id==updated.id}) else{return};chats[i].session=updated.session;chats[i].folder=updated.folder;chats[i].submitted=updated.submitted;chats[i].awaitingFirstSend=updated.awaitingFirstSend;chats[i].draftModel=updated.draftModel;chats[i].draftThinking=updated.draftThinking;save()};ch.reloadAction={[weak self,weak ch] in if let ch{self?.reload(ch)}};ch.title={[weak self] s in guard let self,let i=chats.firstIndex(where:{$0.id==c.id}) else{return};chats[i].title=s;save()};ch.new={[weak self] in self?.new()};return ch}
}
