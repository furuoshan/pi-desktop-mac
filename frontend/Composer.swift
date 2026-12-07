import AppKit
import SwiftUI

final class DraftText: NSTextView {
    var key:(UInt16,Bool)->Bool={_,_ in false}
    var widthChanged:()->Void={}
    override func setFrameSize(_ size:NSSize){let old=frame.width;super.setFrameSize(size);if size.width != old{widthChanged()}}
    var importImages:(NSPasteboard)->Bool={_ in false}
    override func paste(_ sender:Any?){if !importImages(.general){super.paste(sender)}}
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation{if sender.draggingPasteboard.availableType(from:[.fileURL,.png,.tiff]) != nil{return .copy};return super.draggingEntered(sender)}
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool{importImages(sender.draggingPasteboard) || super.performDragOperation(sender)}
    var recall:(Bool)->Bool={_ in false}
    private func onOuterLine(up:Bool)->Bool{
        guard selectedRange().length==0 else{return false};if string.isEmpty{return true}
        guard let lm=layoutManager,let tc=textContainer else{return false};lm.ensureLayout(for:tc)
        let pos=selectedRange().location,end=(string as NSString).length
        if pos==end,lm.extraLineFragmentTextContainer != nil{return !up}
        let glyph=lm.glyphIndexForCharacter(at:min(pos,end-1));var line=NSRange();_=lm.lineFragmentRect(forGlyphAt:glyph,effectiveRange:&line)
        return up ? line.location==0 : NSMaxRange(line)==lm.numberOfGlyphs && lm.extraLineFragmentTextContainer==nil
    }
    // Drive deletion only from physical key-repeat events: no timer can outlive key-up.
    private var repeatStart:TimeInterval?, previousRepeat:TimeInterval?, deleteCredit=0.0
    private func resetDelete(){repeatStart=nil;previousRepeat=nil;deleteCredit=0}
    override func keyUp(with event:NSEvent){if event.keyCode==51{resetDelete()};super.keyUp(with:event)}
    override func resignFirstResponder()->Bool{resetDelete();return super.resignFirstResponder()}
    private func repeatingDelete(_ e:NSEvent)->Bool{
        guard e.keyCode==51,!hasMarkedText(),e.modifierFlags.intersection([.command,.control,.option,.shift,.function]).isEmpty else{resetDelete();return false}
        guard e.isARepeat else{resetDelete();return false} // Single press and initial delay stay native.
        let now=e.timestamp;let start=repeatStart ?? now;repeatStart=start
        let rate=min(60,12+24*max(0,now-start));deleteCredit += previousRepeat.map{min(0.1,max(0,now-$0))*rate} ?? 1;previousRepeat=now
        let count=Int(deleteCredit);deleteCredit-=Double(count)
        for _ in 0..<count{let r=selectedRange();guard r.location>0 || r.length>0 else{break};deleteBackward(nil)};return true
    }
    override func keyDown(with event:NSEvent){if repeatingDelete(event){return};if event.keyCode == 53 {
        // Escape belongs to the IME and sheets first. Suppress held-key repeats.
        if !hasMarkedText(), event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty, window?.attachedSheet == nil {
            if event.isARepeat || key(53,false) { return }
        }
        super.keyDown(with:event);return
    };if !hasMarkedText(), !event.modifierFlags.contains(.command){if [36,76].contains(event.keyCode){if event.modifierFlags.contains(.shift){insertNewlineIgnoringFieldEditor(nil);return};if key(36,event.modifierFlags.contains(.option)){return}}else if [125,126].contains(event.keyCode){let up=event.keyCode==126;if event.modifierFlags.intersection([.option,.shift,.control]).isEmpty{if key(event.keyCode,false){return};if onOuterLine(up:up),recall(up){return}}}else if key(event.keyCode,false){return}};super.keyDown(with:event)}
}

struct DraftField:NSViewRepresentable {
    @Binding var text:String;let key:(UInt16,Bool)->Bool;var importImages:(NSPasteboard)->Bool={_ in false};var recall:(Bool)->Bool={_ in false};let focus:(Bool)->Void;let measured:(CGFloat)->Void;var changed:(String)->Void={_ in}
    var editable = true
    class Coordinator:NSObject,NSTextViewDelegate{
        var owner:DraftField;init(_ o:DraftField){owner=o}
        private var scheduled=false
        func requestReport(_ v:DraftText){guard !scheduled else{return};scheduled=true;DispatchQueue.main.async{[weak self,weak v] in guard let self else{return};scheduled=false;if let v{report(v)}}}
        func report(_ v:DraftText){
            guard let container=v.textContainer,let layout=v.layoutManager else{return}
            layout.ensureLayout(for:container)
            let used=layout.usedRect(for:container).height+v.textContainerInset.height*2
            owner.measured(max(30,ceil(used)+2))
        }
        func textDidChange(_ n:Notification){if let v=n.object as? DraftText{owner.text=v.string;owner.changed(v.string);report(v)}}
        // During IME composition only the selection changes; textDidChange waits for commit.
        func textViewDidChangeSelection(_ n:Notification){if let v=n.object as? DraftText,v.hasMarkedText(){owner.changed(v.string)}}
        func textDidBeginEditing(_ n:Notification){owner.focus(true)}
        func textDidEndEditing(_ n:Notification){owner.focus(false)}
    }
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeNSView(context:Context)->NSScrollView{
        let scroll=NSScrollView();let v=DraftText();v.isEditable=editable;v.isRichText=false;v.isAutomaticQuoteSubstitutionEnabled=false;v.isAutomaticDashSubstitutionEnabled=false
        v.drawsBackground=false;v.textColor=NSColor(calibratedRed:0.933,green:0.957,blue:0.980,alpha:1);v.insertionPointColor=NSColor(calibratedRed:0.678,green:0.871,blue:0.976,alpha:1)
        v.font=Type.uiFont(15);v.typingAttributes=[.font:Type.uiFont(15),.foregroundColor:NSColor(calibratedRed:0.933,green:0.957,blue:0.980,alpha:1)]
        v.registerForDraggedTypes([.fileURL,.png,.tiff]);v.delegate=context.coordinator;v.widthChanged={[weak v,weak coord=context.coordinator] in if let v{coord?.requestReport(v)}};v.textContainerInset=NSSize(width:0,height:3);v.isVerticallyResizable=true;v.autoresizingMask=[.width];v.textContainer?.widthTracksTextView=true
        scroll.drawsBackground=false;scroll.documentView=v;scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true
        DispatchQueue.main.async{v.window?.makeFirstResponder(v)}
        return scroll
    }
    func updateNSView(_ view:NSScrollView,context:Context){
        context.coordinator.owner=self;guard let v=view.documentView as? DraftText else{return};v.isEditable=editable;v.key=key;v.importImages=editable ? importImages : { _ in false };v.recall=editable ? recall : { _ in false }
        if v.string != text && !v.hasMarkedText(){v.string=text;v.setSelectedRange(NSRange(location:(text as NSString).length,length:0));context.coordinator.requestReport(v)}
    }
}

struct PillAnchor:PreferenceKey {
    static var defaultValue:Anchor<CGRect>? {nil}
    static func reduce(value:inout Anchor<CGRect>?,nextValue:()->Anchor<CGRect>?){value=nextValue() ?? value}
}
func levelLabel(_ s:String)->String { ["off":"关闭","minimal":"最低","low":"低","medium":"中","high":"高","xhigh":"极高","max":"最高"][s] ?? s }

/// Model name plus thinking depth as one bare label — no frame, no arrow.
private struct ModelBadge:View {
    let name:String, level:String
    var body:some View {HStack(spacing:7){Text(name).font(Type.ui(12,500)).foregroundStyle(Tone.text.opacity(0.92));Rectangle().fill(Tone.faint.opacity(0.55)).frame(width:1,height:9);Text(level).font(Type.zh(11.5,300)).foregroundStyle(Tone.ice.opacity(0.75))}.lineLimit(1).contentShape(Rectangle())}
}

private struct ModelPill:View {
    @ObservedObject var c:Channel
    var body:some View {
        ModelBadge(name:Channel.modelLabel(c.model,c.modelProvider),level:levelLabel(c.thinking))
            .help("/model 切换模型 · /scoped-models 设置循环范围 · /thinking 切换思考深度")
            .anchorPreference(key:PillAnchor.self,value:.bounds){$0}
    }
}

struct ModelPanel:View {
    @ObservedObject var c:Channel
    @ViewState var hovered:String?=nil
    @FocusState private var filterFocused:Bool
    @ViewState private var cursor:String?
    @ViewState private var monitor:Any?
    @ViewState private var previousDraft:DraftText?
    private func selectable(_ m:Channel.ModelOption)->Bool{!c.treePicker || m.branchOpen != nil || m.assistantNode}
    private var selectionBlocked: Bool {
        if c.thinkingPicker { return !c.canWriteSession || c.contextChanging }
        return c.busy || c.changingModel || c.settingLevel || c.scopePending
    }
    private func resetCursor(){let rows=c.modelOptions.filter(selectable);cursor=rows.first(where:{$0.id==c.pickerCurrent})?.id ?? rows.first?.id}
    private func watchKeys(){
        resetCursor();guard monitor==nil else{return};let window=NSApp.keyWindow
        if c.scopePicker {
            previousDraft = window?.firstResponder as? DraftText
            DispatchQueue.main.async { if c.modelMenu, c.scopePicker { filterFocused = true } }
        }
        monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){e in
            guard c.modelMenu,(c.focused || (c.scopePicker && filterFocused)),e.window===window,window?.attachedSheet==nil else{return e};if (window?.firstResponder as? NSTextView)?.hasMarkedText()==true{return e};let mods=e.modifierFlags.intersection([.command,.option,.control,.shift]);if c.scopePicker{
                if mods == .control, let key = e.charactersIgnoringModifiers?.lowercased() {
                    if let op = ["s":"save", "a":"all", "x":"clear", "p":"provider"][key] {
                        if !e.isARepeat { c.scopeAction(op, id: cursor) }; return nil
                    }
                    if key == "c" { if c.scopeFilter.isEmpty { c.modelMenu = false } else { c.scopeFilter = "" }; return nil }
                }
                if mods == .option, [125,126].contains(e.keyCode) { c.scopeAction(e.keyCode == 126 ? "up" : "down", id: cursor); return nil }
            }
            let asDefault = c.pickerCanSetDefault && mods == .command && [36,76].contains(e.keyCode)
            guard mods.isEmpty || asDefault else{return e}
            if e.keyCode==53{c.modelMenu=false;return nil}
            let page = c.scopePicker && [116,121].contains(e.keyCode)
            guard page || [125,126,36,76].contains(e.keyCode) else{return e};let options=c.modelOptions.filter(selectable)
            guard !options.isEmpty,!selectionBlocked else{return nil};let i=options.firstIndex(where:{$0.id==cursor}) ?? options.firstIndex(where:{$0.id==c.pickerCurrent}) ?? 0
            if page || e.keyCode==125 || e.keyCode==126 {
                let delta = e.keyCode == 116 ? -8 : e.keyCode == 121 ? 8 : e.keyCode == 125 ? 1 : -1
                cursor=options[max(0,min(options.count-1,i+delta))].id;hovered=nil
            } else if !e.isARepeat { c.applyPicker(options[i],asDefault:asDefault) };return nil
        }
    }
    private var scopeSearch: some View {
        HStack(spacing:6) {
            Image(systemName:"magnifyingglass").font(.system(size:10)).foregroundStyle(Tone.faint).accessibilityHidden(true)
            TextField("筛选模型或提供商",text:$c.scopeFilter).textFieldStyle(.plain)
                .font(Type.ui(11.5)).foregroundStyle(Tone.text).focused($filterFocused)
        }
        .padding(.horizontal,8).frame(height:26)
        .background(Color.white.opacity(0.055),in:RoundedRectangle(cornerRadius:7,style:.continuous))
        .padding(.horizontal,5).padding(.bottom,3)
    }
    private func scopeButton(_ label: String, _ op: String, shortcut: String) -> some View {
        Button { c.scopeAction(op, id: cursor) } label: {
            Text(label).font(Type.zh(11,400)).foregroundStyle(op == "save" ? Tone.ice : Tone.dim)
                .padding(.horizontal,6).frame(height:23)
                .background(Color.white.opacity(0.055),in:RoundedRectangle(cornerRadius:6,style:.continuous))
        }
        .buttonStyle(.plain).help(shortcut)
    }
    private var scopeFooter: some View {
        VStack(alignment:.leading,spacing:4) {
            Divider().overlay(Tone.faint.opacity(0.18)).padding(.vertical,2)
            HStack(spacing:5) {
                scopeButton("全选", "all", shortcut:"⌃A：勾选全部匹配项")
                scopeButton("清空", "clear", shortcut:"⌃X：取消勾选全部匹配项")
                scopeButton("提供商", "provider", shortcut:"⌃P：切换当前提供商的全部模型")
                    .disabled(!c.modelOptions.contains(where:{ $0.id == cursor && !$0.provider.isEmpty }))
                Spacer(minLength:0)
                scopeButton("保存", "save", shortcut:"⌃S：保存到 Pi 设置")
            }
            .disabled(c.scopePending || c.busy || c.scopeSummary.isEmpty)
            if !c.scopeSummary.isEmpty {
                Text(c.scopeSummary).font(Type.zh(10,300)).foregroundStyle(Tone.dim)
                    .fixedSize(horizontal:false,vertical:true)
            }
            Text("↵ 勾选 · ⌥↑↓ 排序 · ⌃S 保存 · Esc 关闭").font(Type.ui(10)).foregroundStyle(Tone.faint)
        }
        .padding(.horizontal,5).padding(.bottom,4)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:1){
            HStack(spacing:6){Text(c.scopePicker ? "编辑模型范围":c.thinkingPicker ? "选择思考强度":c.treePicker ? "选择会话分支":"选择模型").font(Type.mono(8.5,500)).tracked(1.7).foregroundStyle(Tone.faint);Spacer(minLength:0)}
                .padding(.horizontal,9).padding(.top,7).padding(.bottom,6)
            if c.scopePicker { scopeSearch }
            if !c.modelMenuStatus.isEmpty{Text(c.modelMenuStatus).font(Type.zh(11,300)).foregroundStyle(Tone.dim).padding(.horizontal,9).padding(.vertical,6)}
            else if c.scopePicker && c.modelOptions.isEmpty {
                Text("没有匹配的模型").font(Type.zh(11,300)).foregroundStyle(Tone.dim).padding(.horizontal,9).padding(.vertical,6)
            }
            if !c.modelOptions.isEmpty{ScrollViewReader{proxy in ScrollView{
                LazyVStack(spacing:0){ForEach(c.modelOptions){m in
                    Button {
                        cursor=m.id
                        let asDefault = c.pickerCanSetDefault && NSApp.currentEvent?.modifierFlags.contains(.command) == true
                        c.applyPicker(m,asDefault:asDefault)
                    } label:{
                        HStack(spacing:6){
                            Text(Channel.modelLabel(m.name,m.provider)).font(Type.ui(12.5,400)).lineLimit(1)
                                .foregroundStyle(c.treePicker ? (m.assistantNode ? Color.white:Tone.dim) : (m.id==c.pickerCurrent ? Tone.text:Tone.dim))
                                .strikethrough(c.scopePicker && m.provider.isEmpty)
                            Spacer(minLength:0)
                            if m.id == c.pickerDefault { Text("默认").font(Type.zh(10,400)).foregroundStyle(Tone.faint).fixedSize() }
                            if (c.scopePicker ? c.scopeEnabled.contains(m.id):m.id==c.pickerCurrent){Image(systemName:"checkmark").font(.system(size:9,weight:.bold)).foregroundStyle(Tone.ice)}
                        }
                        .padding(.horizontal,9).frame(height:29).contentShape(Rectangle())
                        .background((hovered==m.id || cursor==m.id) ? LinearGradient(colors:[Tone.ice.opacity(0.12),Tone.ice.opacity(0.02)],startPoint:.leading,endPoint:.trailing) : LinearGradient(colors:[.clear,.clear],startPoint:.leading,endPoint:.trailing),in:RoundedRectangle(cornerRadius:7,style:.continuous))
                    }.buttonStyle(.plain).disabled(selectionBlocked || !selectable(m)).help(m.id)
                        .onHover{inside in if inside{hovered=m.id}else if hovered==m.id{hovered=nil}}.id(m.id)
                }}
            }.frame(height:CGFloat(min(c.scopePicker ? 8 : 10,c.modelOptions.count))*29).onAppear{proxy.scrollTo(cursor ?? c.pickerCurrent)}.onChange(of:cursor){id in if let id{proxy.scrollTo(id)}}}}
            if c.scopePicker { scopeFooter }
            else if c.pickerCanSetDefault && !c.modelOptions.isEmpty {
                Text("⌘ 点击或 ⌘Enter 设为桌面默认").font(Type.ui(10)).foregroundStyle(Tone.faint)
                    .padding(.horizontal,9).padding(.vertical,5)
            }
        }
        .padding(5).frame(width:c.treePicker ? 356:262)
        .frostPanel(radius:20,highlight:c.thinkingPicker || c.treePicker)
        .preferredColorScheme(.dark)
        .fixedSize().onAppear{watchKeys()}
        .onChange(of:c.modelOptions.map(\.id)){ids in if (!c.treePicker && !c.scopePicker) || !ids.contains(cursor ?? ""){resetCursor()}}
        .onChange(of:c.scopeFilter){_ in if c.scopePicker { cursor = c.modelOptions.first?.id; hovered = nil }}
        .onDisappear{
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            if c.scopePicker, !c.modelMenu, let draft = previousDraft {
                DispatchQueue.main.async { [weak draft] in
                    if let draft, let window = draft.window, window.isKeyWindow, window.attachedSheet == nil, !c.modelMenu {
                        window.makeFirstResponder(draft)
                    }
                }
            }
            previousDraft = nil
        }
    }
}

struct AttachmentPathLabel: View {
    let path: String
    var remove: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder").accessibilityHidden(true)
            Text(verbatim: path).lineLimit(1).truncationMode(.middle)
            if let remove {
                Button(action: remove) { Image(systemName: "xmark.circle") }
                    .buttonStyle(.plain).accessibilityLabel("移除附件 \(path)")
            }
        }
        .font(Type.ui(11)).foregroundStyle(Tone.dim)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
        .help(path)
    }
}

struct Composer:View {
    private enum Browser: String, Identifiable {
        case directory, files
        var id: String { rawValue }
    }
    @ViewState private var browser: Browser?
    @ViewState private var queuedGuideHeight: CGFloat = 16
    @ObservedObject var c:Channel;@ViewState var index=0;@ViewState private var choseSuggestion=false;@ViewState var hidden=false;@ViewState var fieldHeight:CGFloat=30
    // Ranked search: prefix > substring > subsequence > description.
    private func rank(_ cmd:Command,_ q:String)->Int?{
        let name=cmd.name.lowercased()
        if name.hasPrefix(q){return 0}
        // Slash completion searches command prefixes only.
        return nil
    }
    static func matches(_ needle:String,_ haystack:String)->Bool{
        var index=haystack.startIndex
        for ch in needle{
            guard let hit=haystack[index...].firstIndex(of:ch) else{return false}
            index=haystack.index(after:hit)
        }
        return true
    }
    private var draft:String{c.draft}
    var choices:[Command]{
        guard c.canWriteSession,!c.browsingPrompts,!hidden,draft.hasPrefix("/"),!draft.contains(where:{$0.isWhitespace}) else{return []}
        let q:String=draft.dropFirst().lowercased()
        guard !q.isEmpty else{return c.commands}
        var scored:[(command:Command,rank:Int)]=[]
        for cmd in c.commands{ if let r=rank(cmd,q){scored.append((cmd,r))} }
        scored.sort{ left,right in
            if left.rank != right.rank {return left.rank < right.rank}
            return left.command.name < right.command.name
        }
        return scored.map{ $0.command }
    }
    func key(_ k:UInt16,_ followUp:Bool)->Bool {
        if k==36 && followUp { c.send(followUp:true);return true }
        if k==53 && c.cancelLatestGuide() { return true }
        let list=choices
        if !list.isEmpty {
            switch k {
            case 125: index=min(index+1,list.count-1);choseSuggestion=true;return true
            case 126: index=max(0,index-1);choseSuggestion=true;return true
            case 53: hidden=true;return true
            case 48: fill("/"+list[min(index,list.count-1)].name+" ");return true
            case 36 where choseSuggestion || draft != "/":
                let candidate = "/" + list[min(index,list.count-1)].name
                if draft != candidate { fill(candidate); return true } // Complete first; never execute a partial command.
            default: break
            }
        }
        if k==36 { c.send();return true };return false
    }
    private func fill(_ text:String){c.draft=text}
    private var canSend:Bool{!c.attachments.isEmpty || !c.attachedFiles.isEmpty || !c.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    private var fileChips: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(c.attachedFiles, id: \.self) { file in
                    AttachmentPathLabel(path: file.path) { c.attachedFiles.removeAll { $0 == file } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: CGFloat(min(c.attachedFiles.count, 4)) * 28)
    }
    private var folderChip: some View {
        HStack(spacing:6){
            Image(systemName:"folder").font(.system(size:10,weight:.medium))
            Text(URL(fileURLWithPath:c.chat.folder).lastPathComponent).font(Type.ui(11.5,400)).lineLimit(1)
        }
        .foregroundStyle(Tone.dim)
        .padding(.horizontal,8).padding(.vertical,5)
        .background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:7,style:.continuous))
    }
    private var tools: some View {
        let stopping = c.busy && !c.compacting
        return HStack(spacing:10){
            Button{browser = .files} label:{
                Image(systemName:"plus").font(.system(size:12,weight:.medium)).foregroundStyle(Tone.dim)
                    .frame(width:24,height:24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("添加文件或文件夹").accessibilityLabel("添加文件或文件夹")
            Button(action:c.pickImages){Image(systemName:"photo").foregroundStyle(Tone.dim)}.buttonStyle(.plain).help("添加图片")
            ModelPill(c:c)
            Text(c.contextLabel)
                .font(Type.mono(10)).foregroundStyle(Tone.dim)
                .lineLimit(1).minimumScaleFactor(0.8)
                .help("当前占用 / 模型上下文窗口（1k = 1,000 tokens）。≈ 表示按压缩后保留的上下文估算，模型返回用量后更新。")
                .accessibilityLabel("上下文 \(c.contextLabel)")
            if !c.busy && !c.ready && !c.pendingFolder { Text("连接中…").font(Type.mono(9.5)).foregroundStyle(Tone.faint) }
            Spacer(minLength:8)
            Button{if stopping{c.rpc("abort")}else{c.send()}} label:{
                Image(systemName:stopping ? "stop.fill":"arrow.up").font(.system(size:12,weight:.semibold))
                    .foregroundStyle(canSend || stopping ? Color.black.opacity(0.82) : Color.white.opacity(0.72))
                    .frame(width:28,height:28)
                    .background{ Circle().fill(Color.white).opacity(canSend || stopping ? 0.96 : 0.26) }
                    .overlay(Circle().strokeBorder(.white.opacity(canSend || stopping ? 0.20 : 0.12),lineWidth:0.5))
            }
            .buttonStyle(.plain).disabled(!stopping && ((!c.ready && !c.pendingFolder) || !canSend))
            .help(stopping ? "停止" : c.compacting ? "加入结束引导" : "发送")
        }
    }
    private var queuedGuides: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(c.queuedGuides.enumerated()), id: \.offset) { _, guide in
                Text(guide)
                    .font(Type.zh(12, 400))
                    .foregroundStyle(Tone.ice)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Esc 将最新一条待发引导的文字撤回输入框末尾，不中断当前回复")
    }

    var body:some View{VStack(spacing:0){
        VStack(spacing:9){
            HStack(spacing:10){
                Button{browser = .directory} label:{folderChip}.buttonStyle(.plain).disabled(!c.pendingFolder || c.busy || c.changingModel || (c.conn != nil && !c.ready)).help(c.pendingFolder ? "选择工作目录":"当前会话工作目录")
                GenerationSnowflake(active: c.busy, projectTrust: c.projectTrust)
                if let notice = c.sessionWriteNotice {
                    Label(notice, systemImage: "lock").font(Type.ui(11)).foregroundStyle(Tone.ice).lineLimit(1).help(notice)
                }
                Spacer(minLength:0)
            }
            .padding(.horizontal,14).padding(.top,12)
            VStack(spacing:8){
                if !c.queuedGuides.isEmpty {
                    ScrollView {
                        queuedGuides.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                            queuedGuideHeight = min(96, ceil(height))
                        }
                    }
                    .frame(height: queuedGuideHeight)
                    .padding(.leading, 3)
                }
                if !c.attachedFiles.isEmpty { fileChips }
                if !c.attachments.isEmpty{ScrollView(.horizontal){HStack{ForEach(c.attachments){img in HStack{Image(nsImage:img.thumbnail).resizable().scaledToFit().frame(width:58,height:46);Button{c.attachments.removeAll{$0.id==img.id}}label:{Image(systemName:"xmark.circle")}.buttonStyle(.plain).help("移除图片")}.padding(3)}}}}
                ZStack(alignment:.topLeading){
                    if c.isLockedByTerminal || (c.draft.isEmpty && c.canWriteSession) {
                        Text(c.isLockedByTerminal ? "请先关闭终端会话" : "给 Pi 发消息，输入 / 查看命令…")
                            .font(Type.zh(13.5,300)).foregroundStyle(Tone.faint.opacity(0.9)).padding(.top,3).padding(.leading,3)
                    }
                    DraftField(text:$c.draft,key:key,importImages:c.pasteImages,recall:c.recallPrompt,focus:{v in c.focused=v},measured:{h in if abs(h-fieldHeight)>0.5{withAnimation(.easeOut(duration:0.16)){fieldHeight=min(190,h)}}},changed:{t in if c.draft != t{c.draft=t}},editable:c.canWriteSession)
                        .frame(height:c.isLockedByTerminal ? 30 : min(190,fieldHeight))
                        .opacity(c.isLockedByTerminal ? 0 : 1)
                        .allowsHitTesting(c.canWriteSession)
                        .accessibilityHidden(c.isLockedByTerminal)
                }
                if !choices.isEmpty{
                    ScrollViewReader{proxy in
                        ScrollView{
                            VStack(spacing:1){ForEach(Array(choices.enumerated()),id:\.element.id){i,cmd in
                                Button{fill("/"+cmd.name+" ")} label:{
                                    HStack(spacing:9){
                                        Text("/"+cmd.name).font(Type.mono(11.5,500)).foregroundStyle(i==index ? Tone.ice:Tone.dim)
                                        Text(cmd.detail).font(Type.zh(11,300)).foregroundStyle(Tone.faint).lineLimit(1)
                                        Spacer(minLength:0)
                                    }
                                    .padding(.horizontal,8).frame(height:25).contentShape(Rectangle())
                                    .background(i==index ? Color.white.opacity(0.07):.clear,in:RoundedRectangle(cornerRadius:6,style:.continuous))
                                }.buttonStyle(.plain).id(cmd.name)
                            }}
                        }.id(draft).frame(height:min(CGFloat(choices.count*27),120)).onChange(of:index){i in if choices.indices.contains(i){proxy.scrollTo(choices[i].name)}}
                    }
                }
                tools.disabled(!c.canWriteSession)
            }
            .padding(.horizontal,12).padding(.vertical,10)
            .background(ZStack{
                RoundedRectangle(cornerRadius:18,style:.continuous).fill(Tone.input)
                CrystalCorner().frame(width:250,height:86).clipShape(RoundedRectangle(cornerRadius:18,style:.continuous))
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottomTrailing)
            })
            .overlay(alignment:.top){Rectangle().fill(LinearGradient(colors:[.white.opacity(0.05),.white.opacity(0.20),.white.opacity(0.05)],startPoint:.leading,endPoint:.trailing)).frame(height:1).padding(.horizontal,18).offset(y:0.5)}
            .overlay(RoundedRectangle(cornerRadius:18,style:.continuous).strokeBorder(Color.white.opacity(0.07),lineWidth:1))
            .padding(.horizontal,6).padding(.bottom,6)
        }
        .background(RoundedRectangle(cornerRadius:26,style:.continuous).fill(Tone.slot))
        .overlay(RoundedRectangle(cornerRadius:26,style:.continuous).strokeBorder(Color.white.opacity(0.05),lineWidth:1))
        .overlay(alignment:.top){SnowCap().frame(height:5).padding(.horizontal,30).offset(y:-2.5)}
        .overlay(alignment:.topLeading){Sheen(duration:12).frame(height:1).opacity(0.30).padding(.horizontal,40).offset(y:0.5).mask(LinearGradient(colors:[.clear,.white,.clear],startPoint:.leading,endPoint:.trailing))}
        .shadow(color:.black.opacity(0.35),radius:18,y:10)
        Text([c.quota,c.speedStatus,c.firstTextLatency].filter{!$0.isEmpty}.joined(separator:"   ·   ")).font(Type.mono(9.5)).foregroundStyle(Tone.faint.opacity(0.9)).padding(.top,7)
    }
    .sheet(item: $browser) { mode in
        DirectorySheet(initial: c.chat.folder, mode: mode == .files ? .files : .directory, cancel: { browser = nil }) { urls in
            if mode == .files { c.attachFiles(urls) }
            else if let directory = urls.first { c.changeFolder(directory.path) }
            browser = nil
        }
    }
    .onChange(of:c.draft){_ in index=0;choseSuggestion=false;hidden=false}}

}
