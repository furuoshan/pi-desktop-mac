import SwiftUI
import AppKit

typealias ViewState<Value> = SwiftUI.State<Value>

struct PickerCard: View {
    let d: Dialog
    let close: (String?) -> Void
    @ViewState var value = ""
    @ViewState var choice: String?
    @ViewState var hovered: String?
    private var isTrust: Bool { d.kind == "trust" }
    private var isSelect: Bool { d.kind == "select" || isTrust }
    var opts: [String] { isTrust ? d.options : d.options.filter { value.isEmpty || $0.localizedCaseInsensitiveContains(value) } }
    var body: some View {
        if isTrust {
            card.onMoveCommand { direction in
                guard let directionStep = direction == .up ? -1 : direction == .down ? 1 : nil,
                      let index = opts.firstIndex(where: { $0 == choice }), !opts.isEmpty else { return }
                choice = opts[max(0, min(opts.count - 1, index + directionStep))]
            }
        } else { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("PI").font(Type.mono(9, 500)).tracked(1.8).foregroundStyle(Tone.faint)
                Text(d.title).font(Type.zh(19, 400)).foregroundStyle(Tone.text)
                if let detail = d.detail {
                    Text(verbatim: detail).font(Type.ui(12)).foregroundStyle(Tone.dim)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.top, 4)
                }
            }
            if d.kind == "editor" {
                TextEditor(text: $value).font(Type.mono(12.5)).scrollContentBackground(.hidden)
                    .padding(8).frame(height: 150).frostPanel(radius: 10, tint: 0.04)
            } else if d.kind != "confirm" && !isTrust {
                TextField(d.kind == "select" ? "筛选选项…" : "请输入内容", text: $value)
                    .textFieldStyle(.plain).font(Type.ui(13)).padding(.horizontal, 10).frame(height: 32).frostPanel(radius: 9, tint: 0.05)
            }
            if isSelect {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(opts, id: \.self) { s in
                            Button { if isTrust { choice = s } else { close(s) } } label: {
                                HStack(spacing: 6) {
                                    Text(verbatim: s).font(Type.ui(13)).lineLimit(isTrust ? 3 : 1)
                                    Spacer(minLength: 0)
                                    if s == choice { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Tone.ice) }
                                }
                                .padding(.horizontal, 9).padding(.vertical, isTrust ? 6 : 0)
                                .frame(minHeight: 28).contentShape(Rectangle())
                                .background(s == hovered || (isTrust && s == choice) ? Color.white.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                            .onHover { inside in hovered = inside ? s : (hovered == s ? nil : hovered) }
                        }
                    }
                }
                .frame(height: isTrust ? 112 : 200)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("取消") { close(nil) }.buttonStyle(.plain).font(Type.ui(12.5)).foregroundStyle(Tone.dim).keyboardShortcut(.cancelAction)
                Button(isTrust ? "保存" : "确定") { close(isSelect ? (choice ?? opts.first) : value) }
                    .buttonStyle(.plain).font(Type.ui(12.5, 500)).foregroundStyle(Tone.abyss)
                    .padding(.horizontal, 14).frame(height: 28)
                    .background(LinearGradient(colors: [Tone.ice, Tone.glacier], startPoint: .top, endPoint: .bottom), in: Capsule())
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSelect && opts.isEmpty)
                    .opacity(isSelect && opts.isEmpty ? 0.4 : 1)
            }
        }
        .padding(24).frame(width: isTrust ? 520 : 470)
        .frostPanel(radius: 24)
        .preferredColorScheme(.dark)
        .onAppear { if !isTrust { value = d.initial }; choice = d.options.first(where: { $0 == d.initial }) ?? d.options.first }
        .onChange(of: value) { _ in if d.kind == "select", let first = opts.first { choice = first } }
    }
}

// MARK: - Transcript

struct MessageRow: View, Equatable {
    let m: Msg
    static func ==(lhs:Self,rhs:Self)->Bool{
        let a=lhs.m,b=rhs.m;return a.id==b.id && a.role==b.role && a.title==b.title && a.text==b.text && a.attachmentPaths==b.attachmentPaths && a.images.elementsEqual(b.images,by:{$0.id==$1.id})
    }
    private var isUser: Bool { m.role == "你" }
    private var isStatus: Bool { m.role == "状态" }
    private var isResult: Bool { m.role == "结果" }
    private var isTool: Bool { !isUser && !isStatus && !isResult && m.role != "Pi" }
    @ViewState private var expanded=false
    private var preview:String {
        let first=m.text.prefix(240).split(whereSeparator:{$0.isNewline}).first.map(String.init) ?? ""
        return first.isEmpty && !m.images.isEmpty ? "图片（\(m.images.count)）" : first
    }
    var body: some View {
        if isUser {
            detail()
                .padding(.leading, 36)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else if m.role == "Pi" || (isTool && m.text.isEmpty && !m.images.isEmpty) {
            detail().frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment:.leading,spacing:6){
                Button{expanded.toggle()} label:{HStack(spacing:7){
                    Image(systemName:expanded ? "chevron.down":"chevron.right").font(.system(size:9,weight:.semibold))
                    Text(m.title ?? m.role).font(Type.mono(10,500)).lineLimit(1)
                    if !expanded{Text(verbatim:preview).font(Type.ui(12)).lineLimit(1).truncationMode(.tail)}
                    Spacer(minLength:0)
                }.foregroundStyle(Tone.dim).padding(.vertical,5).contentShape(Rectangle())}.buttonStyle(.plain).help(expanded ? "收起":"展开")
                // Tool logs are optional; image outputs belong in the transcript.
                if isTool { imagePreviews }
                if expanded { detail(includesImages: !isTool) }
            }
        }
    }
    private var imagePreviews: some View {
        ForEach(m.images) { image in InlineChatImage(image: image) }
    }
    private func detail(includesImages: Bool = true) -> some View {
        VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
            if !isStatus && !isResult {
                HStack(spacing: 7) {
                    if isUser || m.role == "Pi" {
                        Circle().fill(isUser ? Tone.faint : Tone.ice).frame(width: 4, height: 4)
                            .shadow(color: isUser ? .clear : Tone.ice.opacity(0.8), radius: 4)
                    }
                    Text(m.role).font(Type.mono(9.5, 500)).tracked(1.5).foregroundStyle(isUser ? Tone.faint : Tone.dim)
                }
            }
            if includesImages { imagePreviews }
            ForEach(Array(m.attachmentPaths.enumerated()), id: \.offset) { _, path in
                AttachmentPathLabel(path: path)
            }
            if m.text.isEmpty && (!m.images.isEmpty || !m.attachmentPaths.isEmpty) { EmptyView() } else if isStatus {
                Text(verbatim: m.text).font(Type.mono(11)).foregroundStyle(Tone.faint).lineSpacing(3)
            } else if isResult {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Image(systemName: "snowflake").font(.system(size: 9, weight: .light)).foregroundStyle(Tone.ice.opacity(0.75))
                        Text(m.title ?? "结果").font(Type.mono(9.5, 500)).tracked(1.4).foregroundStyle(Tone.dim)
                    }
                    Text(verbatim: m.text).font(Type.mono(12)).foregroundStyle(Tone.text)
                        .lineSpacing(4).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 13).padding(.vertical, 11)
                .background(LinearGradient(colors: [Color.white.opacity(0.045), Color.white.opacity(0.018)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.09), lineWidth: 1))
            } else if isTool {
                Text(verbatim: m.text).font(Type.mono(11.5)).foregroundStyle(Tone.dim)
                    .lineSpacing(3).textSelection(.enabled)
                    .padding(.vertical, 8).padding(.leading, 11).padding(.trailing, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.028), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(alignment: .leading) { Rectangle().fill(LinearGradient(colors: [Tone.ice.opacity(0.55), Tone.glacier.opacity(0.05)], startPoint: .top, endPoint: .bottom)).frame(width: 1.5).padding(.vertical, 7) }
            } else if isUser {
                MessageProse(text:m.text)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    .background(LinearGradient(colors: [Color.white.opacity(0.075), Color.white.opacity(0.038)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.10), lineWidth: 1))
            } else {
                MessageProse(text:m.text)
            }
        }
    }
}

private struct Welcome: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "snowflake").font(.system(size: 10, weight: .light)).foregroundStyle(Tone.ice.opacity(0.8))
                Text("PI · DESKTOP").font(Type.mono(9.5, 500)).tracked(2.4).foregroundStyle(Tone.faint)
            }
            .padding(.bottom, 18)
            Text("欢迎回来。").font(Type.zh(30, 300)).tracked(0.5).foregroundStyle(Tone.text).padding(.bottom, 8)
            Text("冰雪之下，思路清晰。从哪里开始？").font(Type.zh(13.5, 300)).foregroundStyle(Tone.dim).padding(.bottom, 26)
            LinearGradient(colors: [Tone.ice.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing).frame(width: 220, height: 1).padding(.bottom, 22)
            HStack(spacing: 8) {
                ForEach(Array([("/", "浏览命令"), ("⇧ ↵", "换行"), ("⌥ ↵", "排队跟进")].enumerated()), id: \.offset) { _, hint in
                    HStack(spacing: 6) {
                        Text(hint.0).font(Type.mono(10, 500)).foregroundStyle(Tone.ice.opacity(0.9))
                        Text(hint.1).font(Type.zh(11, 300)).foregroundStyle(Tone.dim)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(Color.white.opacity(0.035), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.07), lineWidth: 1))
                }
            }
        }
        .frame(maxWidth: 780, alignment: .leading)
    }
}

// Observe this pane's native clip view, not token arrivals: wrapping, images and
// composer resizing can all change the actual bottom after SwiftUI lays out.
private final class TranscriptPosition:ObservableObject {
    @Published var away=false
    var didReveal=false
    weak var probe:TranscriptAnchor.Probe?
}
private struct TranscriptAnchor:NSViewRepresentable {
    let position:TranscriptPosition
    let reduceMotion:Bool
    let onReachTop:((CGFloat?)->Void)?
    final class Probe:NSView {
        weak var position:TranscriptPosition?
        var reduceMotion=false
        var onReachTop:((CGFloat?)->Void)?
        var reporting=false
        func report(){guard !reporting,let position,position.away == atBottom else{return};reporting=true;DispatchQueue.main.async{[weak self] in guard let self else{return};reporting=false;guard position.probe===self,scroll != nil else{return};let away = !atBottom;if away != position.away{position.away=away}}}
        func jump(){guard let s=scroll,let doc=s.documentView else{return};following=true;let clip=s.contentView;var p=clip.bounds.origin;p.y=doc.isFlipped ? max(doc.frame.minY,doc.frame.maxY-clip.bounds.height):doc.frame.minY;clip.scroll(to:p);s.reflectScrolledClipView(clip);report()}
        weak var scroll:NSScrollView?
        var observers:[NSObjectProtocol]=[]
        var following=true,queued=false,live=false
        private var topQueued=false
        private var lastTopDistance:CGFloat?
        var lastDoc:CGFloat = -1,lastClip:CGFloat = -1
        override func viewDidMoveToWindow(){super.viewDidMoveToWindow();if window==nil{detach()}else{attach()}}
        func detach(){observers.forEach(NotificationCenter.default.removeObserver);observers=[];scroll=nil;lastTopDistance=nil;topQueued=false}
        func attach(){guard let s=enclosingScrollView,s !== scroll,let doc=s.documentView else{return};detach();scroll=s;following=true;live=false;lastDoc = -1;lastClip = -1
            // Use a real track and thumb, not the transient overlay indicator. Limit
            // the preference to this transcript (not the composer or model menus).
            s.hasVerticalScroller=true;s.scrollerStyle = .legacy;s.autohidesScrollers=true
            // Animate the native layer once without making transcript visibility depend
            // on a SwiftUI state update during mounting or streaming.
            if let position,!position.didReveal{
                position.didReveal=true
                if !reduceMotion{
                    let reveal=CABasicAnimation(keyPath:"opacity")
                    reveal.fromValue=0.60;reveal.toValue=1;reveal.duration=0.48
                    reveal.timingFunction=CAMediaTimingFunction(name:.easeInEaseOut)
                    s.layer?.add(reveal,forKey:"pi.transcript.reveal")
                }
            }
            let clip=s.contentView;clip.postsBoundsChangedNotifications=true;clip.postsFrameChangedNotifications=true;doc.postsFrameChangedNotifications=true
            func watch(_ name:Notification.Name,_ object:AnyObject,_ action:@escaping(Probe)->Void){observers.append(NotificationCenter.default.addObserver(forName:name,object:object,queue:nil){[weak self] _ in if let self{action(self)}})}
            watch(NSView.boundsDidChangeNotification,clip){$0.changed()};watch(NSView.frameDidChangeNotification,clip){$0.changed()};watch(NSView.frameDidChangeNotification,doc){$0.changed()}
            watch(NSScrollView.willStartLiveScrollNotification,s){$0.live=true};watch(NSScrollView.didLiveScrollNotification,s){$0.following=$0.atBottom};watch(NSScrollView.didEndLiveScrollNotification,s){$0.live=false;$0.following=$0.atBottom;$0.checkTop()};changed()
        }
        var atBottom:Bool{guard let s=scroll,let doc=s.documentView else{return true};let visible=s.contentView.documentVisibleRect;return (doc.isFlipped ? doc.bounds.maxY-visible.maxY : visible.minY-doc.bounds.minY)<=2}
        private func topDistance(in s:NSScrollView,_ doc:NSView)->CGFloat {
            let visible=s.contentView.documentVisibleRect
            return doc.isFlipped ? visible.minY-doc.bounds.minY : doc.bounds.maxY-visible.maxY
        }
        func checkTop(fillViewport:Bool=false){
            guard let s=scroll,let doc=s.documentView,onReachTop != nil,!topQueued,
                  doc.bounds.height>0,s.contentView.bounds.height>0,atBottom==fillViewport,topDistance(in:s,doc)<=2 else{return}
            topQueued=true
            DispatchQueue.main.async{[weak self,weak s] in
                guard let self,let s,s===scroll,let doc=s.documentView else{return}
                topQueued=false
                // A fast reversal (or jumping to the latest message) cancels the request.
                let distance=topDistance(in:s,doc)
                if atBottom==fillViewport,distance<=2{onReachTop?(fillViewport ? nil : max(0,distance))}
            }
        }
        func restoreRow(top:CGFloat,gap:CGFloat){
            guard let s=scroll,let doc=s.documentView else{return}
            let clip=s.contentView;var bounds=clip.bounds
            let delta=top-gap-topDistance(in:s,doc)
            bounds.origin.y += doc.isFlipped ? delta : -delta
            clip.scroll(to:clip.constrainBoundsRect(bounds).origin);s.reflectScrolledClipView(clip)
        }
        func changed(){defer{report()};guard let s=scroll,let doc=s.documentView else{return};let h=doc.bounds.height,v=s.contentView.bounds.height
            let viewportResized=lastClip >= 0 && v != lastClip
            let resized=h != lastDoc || v != lastClip;lastDoc=h;lastClip=v
            let top=topDistance(in:s,doc),previousTop=lastTopDistance
            lastTopDistance=top
            if !resized {
                if live || !queued{following=atBottom}
                if let previousTop,previousTop>2,top<=2{checkTop()}
                return
            }
            if !live{checkTop(fillViewport:true)}
            guard following,!live else{return}
            // Track the moving input edge during layout, not only after its resize animation.
            if viewportResized && !atBottom { jump() }
            guard !queued else{return};queued=true
            DispatchQueue.main.async{[weak self,weak s] in guard let self else{return};queued=false;guard let s,s===scroll,following,!live,!atBottom else{return};jump()}
        }
        deinit{detach()}
    }
    func makeNSView(context:Context)->Probe{let v=Probe();v.identifier=NSUserInterfaceItemIdentifier("pi.transcript.rows");v.position=position;v.reduceMotion=reduceMotion;v.onReachTop=onReachTop;position.probe=v;return v}
    func updateNSView(_ v:Probe,context:Context){
        v.reduceMotion=reduceMotion;v.onReachTop=onReachTop
        if v.scroll==nil{DispatchQueue.main.async{[weak v] in v?.attach()}}else{v.checkTop(fillViewport:true)}
    }
    static func dismantleNSView(_ v:Probe,coordinator:()){v.detach()}
}

private extension View {
    @ViewBuilder func historyInitialAnchor()->some View {
        if #available(macOS 15.0,*) { self.defaultScrollAnchor(.bottom,for:.initialOffset) } else { self }
    }
}

// Lay out the newest page eagerly for stable scroll geometry, without paying
// the cost of constructing every older Markdown/image row on open.
private struct TranscriptHistory: View {
    private static let pageSize=32
    private static let topInset:CGFloat=26
    private enum ScrollSpace:Hashable {case document}
    private struct PrependAnchor { let previousFirst:UUID; let newFirst:UUID; let gap:CGFloat }
    let rows:[Msg]
    @ObservedObject var position:TranscriptPosition
    let reduceMotion:Bool
    @ViewState private var oldest:UUID
    @ViewState private var prependAnchor:PrependAnchor?

    init(rows:[Msg],position:TranscriptPosition,reduceMotion:Bool){
        self.rows=rows;self.position=position;self.reduceMotion=reduceMotion
        _oldest=ViewState(initialValue:rows[max(0,rows.count-Self.pageSize)].id)
    }
    private func loadEarlier(from start:Int,topDistance:CGFloat?){
        guard start>0,prependAnchor==nil,oldest==rows[start].id else{return}
        let first=rows[max(0,start-Self.pageSize)].id
        if let topDistance {
            prependAnchor=PrependAnchor(previousFirst:rows[start].id,newFirst:first,gap:Self.topInset-topDistance)
            position.probe?.following=false
        } else {
            // The whole page fits; keep filling at the bottom so there is a scrollable edge.
            position.probe?.following=true
        }
        oldest=first
    }

    var body: some View {
        GeometryReader { viewport in history(minHeight: viewport.size.height) }
    }
    private func history(minHeight: CGFloat) -> some View {
        let start=rows.firstIndex(where:{$0.id==oldest}) ?? max(0,rows.count-Self.pageSize)
        return ScrollView {
            VStack(alignment:.leading,spacing:22) {
                ForEach(rows[start...]) { m in
                    MessageRow(m:m).equatable().id(m.id)
                        .background {
                            if let anchor=prependAnchor,m.id==anchor.previousFirst {
                                Color.clear.onGeometryChange(for:CGFloat.self,of:{ $0.frame(in:.named(ScrollSpace.document)).minY }){ top in
                                    restore(anchor,top:top)
                                }
                            }
                        }
                }
            }
            .frame(maxWidth:780,alignment:.leading)
            .background(TranscriptAnchor(position:position,reduceMotion:reduceMotion,onReachTop:start>0 && prependAnchor==nil ? {loadEarlier(from:start,topDistance:$0)} : nil))
            // Empty space belongs above short histories; keep the final row inset from the clip edge.
            .padding(.horizontal,34).padding(.top,Self.topInset).padding(.bottom,6)
            .frame(maxWidth:.infinity,minHeight:minHeight,alignment:.bottom)
            .coordinateSpace(name:ScrollSpace.document)
        }
        .historyInitialAnchor()
        .onChange(of:rows[start].id) { id in
            if oldest != id { oldest=id }
            if let anchor=prependAnchor,anchor.newFirst != id{prependAnchor=nil}
        }
        .transaction { $0.animation=nil }
        .overlay(alignment:.bottom){if position.away{Button{prependAnchor=nil;position.probe?.jump()} label:{Image(systemName:"arrow.down").font(.system(size:12,weight:.semibold)).foregroundStyle(.white).frame(width:28,height:28).background(Tone.depth,in:Circle()).overlay(Circle().strokeBorder(.white.opacity(0.2))).contentShape(Circle())}.buttonStyle(.plain).help("返回底部").accessibilityLabel("返回底部").padding(.bottom,6)}}
    }
    private func restore(_ anchor:PrependAnchor,top:CGFloat){
        guard top>Self.topInset else{return}
        // Use the old first row's new position, not the document's height delta:
        // streamed content below it may also have grown during the prepend.
        DispatchQueue.main.async{
            guard prependAnchor?.newFirst==anchor.newFirst else{return}
            position.probe?.restoreRow(top:top,gap:anchor.gap)
            prependAnchor=nil
        }
    }
}

struct Conversation: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var position=TranscriptPosition()
    @ObservedObject var c: Channel
    var body: some View {
        let rows=c.messages.filter{!$0.text.isEmpty || !$0.images.isEmpty || !$0.attachmentPaths.isEmpty}
        return VStack(spacing: 0) {
            if !rows.isEmpty {
                TranscriptHistory(rows:rows,position:position,reduceMotion:reduceMotion)
                    .padding(.bottom, 18) // One extra line outside the scrolling history.
            } else if !c.chat.isBlankDraft {
                // A saved session is loading, not an empty welcome screen.
                VStack(spacing:10) {
                    if !c.ready { ProgressView().controlSize(.small).accessibilityHidden(true) }
                    Text(c.ready ? "此对话暂无可显示的消息" : "正在读取对话历史…")
                        .font(Type.ui(12)).foregroundStyle(Tone.dim)
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                VStack(alignment: .leading) {
                    Spacer(minLength: 0)
                    Reveal { Welcome() }
                    Spacer(minLength: 0)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 48)
            }
            Composer(c: c).frame(maxWidth: 800).padding(.horizontal, 26).padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) { Rime().frame(width: 320, height: 260).opacity(0.75) }
        .overlayPreferenceValue(PillAnchor.self) { anchor in
            if let anchor, c.modelMenu {
                GeometryReader { g in
                    let pill = g[anchor]
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { c.modelMenu = false }
                        .overlay(alignment: .topLeading) {
                            ModelPanel(c: c).frame(width: pill.maxX, height: max(0, pill.minY - 8), alignment: .bottomTrailing)
                        }
                }
            }
        }
        .onAppear { if !c.chat.isBlankDraft { c.start(); c.tick() } }
        .onChange(of: c.transcriptBottomRequest) { _ in position.probe?.jump() }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in c.tick() }
        .sheet(item: Binding(get: { c.dialogs.first }, set: { _ in })) { d in
            PickerCard(d: d) { v in c.dialogs.removeAll { $0.id == d.id }; d.finish(v) }
                .interactiveDismissDisabled()
        }
    }
}

// MARK: - Shell

private struct ChatRow: View {
    let chat: Chat
    let active, generating, unread: Bool
    var body: some View {
        HStack(spacing: 8) {
            FrostSelectionMark(active: active)
            Text(chat.title).font(Type.zh(12.5, active ? 400 : 300)).lineLimit(1)
                .foregroundStyle(active ? Tone.text : Tone.dim)
            Spacer(minLength: 0)
            if generating || unread { SidebarSnowflake(pulsing: generating) }
        }
        .padding(.leading, 7).padding(.trailing, 8).frame(height: 29)
        .frostSelectionBackground(active)
        .contentShape(Rectangle())
    }
}

private struct SplitHandle:NSViewRepresentable {
    let start:()->Void, move:(CGFloat)->Void
    final class Handle:NSView {
        var start:()->Void={}, move:(CGFloat)->Void={_ in};private var origin:CGFloat=0
        override func resetCursorRects(){super.resetCursorRects();addCursorRect(bounds,cursor:.resizeLeftRight)}
        override func mouseDown(with e:NSEvent){origin=e.locationInWindow.x;start()}
        override func mouseDragged(with e:NSEvent){NSCursor.resizeLeftRight.set();move(e.locationInWindow.x-origin)}
        override func mouseUp(with e:NSEvent){move(e.locationInWindow.x-origin);window?.invalidateCursorRects(for:self)}
    }
    func makeNSView(context:Context)->Handle{let v=Handle();v.toolTip="拖动调整两边对话宽度";return v}
    func updateNSView(_ v:Handle,context:Context){v.start=start;v.move=move}
}

/// Divide the conversation area (excluding the sidebar) evenly on first display.
private struct ChatSplit<Left: View, Right: View>: View {
    let left: Left, right: Right
    @ViewState private var fraction: CGFloat = 0.5
    @ViewState private var initialWidth:CGFloat=0
    private func clamped(_ x:CGFloat,_ width:CGFloat)->CGFloat {
        let floor=min(310,width/2);return min(max(floor,x),width-floor)
    }
    var body: some View {
        GeometryReader { g in
            let available=max(0,g.size.width-7), width=clamped(available*fraction,available)
            HStack(spacing:0){
                left.frame(width:width)
                SplitHandle(start:{initialWidth=width},move:{delta in if available>0{fraction=clamped(initialWidth+delta,available)/available}})
                    .frame(width:7).overlay(Divider().allowsHitTesting(false))
                right.frame(width:available-width)
            }.frame(height:g.size.height)
        }
    }
}

struct Screen: View {
    @ObservedObject var w: Workspace
    var body: some View {
        HStack(spacing: 0) {
            Sidebar(groups: w.projectGroups, selected: $w.selected, onNew: w.new,
                    unreadIDs: w.unreadSidebarIDs, generatingIDs: w.generatingSidebarIDs)
            Rule()
            if let c = w.chats.first(where: { $0.id == w.selected }) {
                if let side=w.chats.first(where:{$0.sideOf==c.id}) {
                    ChatSplit(left:Conversation(c:w.channel(c)).id(c.id),right:Conversation(c:w.channel(side)).id(side.id)).id(side.id)
                } else { Conversation(c:w.channel(c)).id(c.id) }
            }
        }
        .background(Aurora())
        .overlay(FrostGrain().allowsHitTesting(false))
        .overlay(alignment: .top) {
            LinearGradient(colors: [.white.opacity(0.028), .clear], startPoint: .top, endPoint: .bottom).frame(height: 90).allowsHitTesting(false)
        }
        .preferredColorScheme(.dark)
        .frame(minWidth: 860, minHeight: 540)
        .onAppear { w.setScreenPresented(true) }
        .onDisappear { w.setScreenPresented(false) }
    }
}

// Keep a native draggable scrollbar available when the sidebar overflows, even
// when the system prefers transient overlay indicators.
private struct SidebarScrollTrack: NSViewRepresentable {
    final class Probe: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { configureLater() }
        }
        func configureLater() {
            DispatchQueue.main.async { [weak self] in
                guard let self, window != nil, let scroll = enclosingScrollView else { return }
                if scroll.scrollerStyle != .legacy { scroll.scrollerStyle = .legacy }
                if !scroll.autohidesScrollers { scroll.autohidesScrollers = true }
                if !scroll.hasVerticalScroller { scroll.hasVerticalScroller = true }
            }
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.configureLater() }
}

struct Sidebar: View {
    let groups: [Workspace.ProjectGroup]
    @Binding var selected: UUID?
    let onNew: () -> Void
    var unreadIDs: Set<UUID> = []
    var generatingIDs: Set<UUID> = []
    @ViewState private var hovered: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(LinearGradient(colors: [Tone.ice.opacity(0.95), Tone.glacier.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 22, height: 22)
                    Text("π").font(Type.serif(14)).foregroundStyle(Tone.abyss)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("工作台").font(Type.zh(12.5, 400)).foregroundStyle(Tone.text)
                    Text("PI RUNTIME").font(Type.mono(7.5, 500)).tracked(1.5).foregroundStyle(Tone.faint)
                }
            }
            .padding(.bottom, 22)

            Button(action: onNew) {
                HStack(spacing: 7) {
                    Image(systemName: "plus").font(.system(size: 9.5, weight: .semibold))
                    Text("新对话").font(Type.zh(12, 400))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Tone.text)
                .padding(.horizontal, 10).frame(height: 31)
                .background(LinearGradient(colors: [.white.opacity(0.075), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.18)).frame(height: 0.5).padding(.horizontal, 9) }
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.09), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 22)

            Text("对话").font(Type.mono(8.5, 500)).tracked(1.8).foregroundStyle(Tone.faint).padding(.leading, 8).padding(.bottom, 7)

            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    ForEach(groups) { group in
                        Label(group.label,systemImage:"folder").font(Type.ui(10.5,500)).foregroundStyle(Tone.dim).lineLimit(1).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading).padding(.leading,8).padding(.top,8).help(group.id)
                        ForEach(group.rows) { chat in
                            let generating = generatingIDs.contains(chat.id), unread = unreadIDs.contains(chat.id)
                            Button { selected = chat.id } label: {
                                ChatRow(chat: chat, active: selected == chat.id, generating: generating, unread: unread)
                                    .background(selected == chat.id ? .clear : (hovered == chat.id ? Color.white.opacity(0.035) : .clear), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(verbatim: chat.title + (generating ? "，正在生成" : unread ? "，有未读回复" : "")))
                            .onHover { inside in hovered = inside ? chat.id : (hovered == chat.id ? nil : hovered) }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .background(SidebarScrollTrack().accessibilityHidden(true))
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 14).padding(.top, 20).padding(.bottom, 14)
        .frame(width: 218)
        .background {
            AuroraLayer(animated: !reduceMotion, sidebar: true)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background {
            GeometryReader { geometry in
                CrystalCorner(sidebar: true)
                    .frame(width: geometry.size.width, height: geometry.size.height / 3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            .allowsHitTesting(false)
        }
        .background(Color(red: 0.024, green: 0.033, blue: 0.045).opacity(0.62))
        .background(.ultraThinMaterial)
        .overlay(alignment: .trailing) {
            Rectangle().fill(LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .leading, endPoint: .trailing))
                .frame(width: 40)
                .allowsHitTesting(false)
        }
    }
}

private struct LaunchAperture: Shape {
    var progress: CGFloat
    static let iconSide: CGFloat = 108

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func opening(in rect: CGRect) -> (bounds: CGRect, radius: CGFloat) {
        let t = min(1, max(0, progress))
        // The artwork has a transparent border; its visible tile spans 82% of the icon.
        let tileSide = min(Self.iconSide * 0.82, rect.width, rect.height)
        let side = tileSide + (max(rect.width, rect.height) - tileSide) * t
        return (CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side),
                min(side / 2, 22 * (1 - t)))
    }

    func path(in rect: CGRect) -> Path {
        let (bounds, radius) = opening(in: rect)
        return Path(roundedRect: bounds, cornerRadius: radius)
    }
}

private struct LaunchSnowEdge: View, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let t = min(1, max(0, progress))
            let strength = Double(min(1, t / 0.10) * min(1, (1 - t) / 0.22))
            guard strength > 0 else { return }
            let rect = CGRect(origin: .zero, size: size)
            let aperture = LaunchAperture(progress: t)
            let (bounds, radius) = aperture.opening(in: rect)
            let edge = aperture.path(in: rect)
            var mist = context
            mist.addFilter(.blur(radius: 8))
            mist.stroke(edge, with: .color(.white.opacity(0.32 * strength)), lineWidth: 17)
            context.stroke(edge, with: .color(.white.opacity(0.45 * strength)), lineWidth: 1)

            // Keep the snow tied to the moving rim, with a slight diagonal gust.
            let scatter: [(normal: CGVector, tangent: CGVector, origin: CGPoint)] = [
                (.init(dx: 0, dy: -1), .init(dx: 1, dy: 0), .init(x: bounds.minX + radius, y: bounds.minY)),
                (.init(dx: 0, dy: 1), .init(dx: 1, dy: 0), .init(x: bounds.minX + radius, y: bounds.maxY)),
                (.init(dx: -1, dy: 0), .init(dx: 0, dy: 1), .init(x: bounds.minX, y: bounds.minY + radius)),
                (.init(dx: 1, dy: 0), .init(dx: 0, dy: 1), .init(x: bounds.maxX, y: bounds.minY + radius))
            ]
            let length = bounds.width - 2 * radius
            let visible = rect.insetBy(dx: -32, dy: -32)
            var seed: UInt64 = 124901
            func next() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1
                return CGFloat((seed >> 40) & 0xFFFF) / 65535
            }
            for side in scatter {
                for i in 0..<38 {
                    let along = next() * length
                    let phase = (next() + t * 1.8).truncatingRemainder(dividingBy: 1)
                    let lift = phase * 26 - 7
                    let flake = 0.7 + next() * 1.8
                    let drift = phase * 15
                    let x = side.origin.x + side.tangent.dx * along + side.normal.dx * lift + drift
                    let y = side.origin.y + side.tangent.dy * along + side.normal.dy * lift - drift * 0.42
                    guard visible.contains(CGPoint(x: x, y: y)) else { continue }
                    let brightness = i.isMultiple(of: 4) ? 0.95 : 0.72
                    let color = Color.white.opacity(strength * Double(sin(.pi * phase)) * brightness)
                    if i.isMultiple(of: 7) {
                        var streak = Path()
                        streak.move(to: CGPoint(x: x - flake * 2.6, y: y + flake))
                        streak.addLine(to: CGPoint(x: x, y: y))
                        context.stroke(streak, with: .color(color), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
                    } else {
                        context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: flake, height: flake)), with: .color(color))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct LaunchReveal: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var progress: CGFloat = 0
    @ViewState private var iconVisible = true
    @ViewState private var finished = false
    private static let icon: NSImage = {
        if let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
           let url = Bundle.main.resourceURL?.appendingPathComponent(name),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApplication.shared.applicationIconImage ?? NSImage()
    }()

    func body(content: Content) -> some View {
        content
            .mask { LaunchAperture(progress: reduceMotion ? 1 : progress) }
            .background(Tone.abyss)
            .allowsHitTesting(finished)
            .accessibilityHidden(!finished)
            .overlay {
                if !finished {
                    ZStack {
                        // Keep the icon over a clean background before the reveal begins.
                        Tone.abyss
                        Image(nsImage: Self.icon)
                            .resizable()
                            .scaledToFit()
                            .frame(width: LaunchAperture.iconSide, height: LaunchAperture.iconSide)
                            .scaleEffect(reduceMotion ? 1 : 1 + 0.16 * progress)
                    }
                    .opacity(iconVisible ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    if !reduceMotion { LaunchSnowEdge(progress: progress) }
                }
            }
            .task {
                guard !finished else { return }
                do {
                    try await Task.sleep(nanoseconds: 700_000_000)
                    let duration = reduceMotion ? 0.16 : 1.2
                    let reveal = reduceMotion ? Animation.easeInOut(duration: duration)
                        : .timingCurve(0.58, 0.02, 0.27, 1, duration: duration)
                    withAnimation(reveal) { progress = 1 }
                    withAnimation(.easeOut(duration: reduceMotion ? duration : duration * 0.49)) { iconVisible = false }
                    try await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
                    finished = true
                } catch { /* The view went away before the launch animation finished. */ }
            }
    }
}

private struct OpaqueWindowTitleBar: NSViewRepresentable {
    final class Probe: NSView {
        private final class Strip: NSView {
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }

        private let strip = Strip()
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window, let content = window.contentView else { return }
            strip.wantsLayer = true
            strip.layer?.backgroundColor = NSColor.black.cgColor
            strip.setAccessibilityElement(false)
            content.addSubview(strip, positioned: .above, relativeTo: nil)
            for name in [NSWindow.didResizeNotification, NSWindow.didEnterFullScreenNotification,
                         NSWindow.didExitFullScreenNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
                    self?.positionStrip()
                })
            }
            positionStrip()
            DispatchQueue.main.async { [weak self] in self?.positionStrip() }
        }

        private func positionStrip() {
            guard let window, let content = strip.superview else { return }
            let bounds = content.bounds
            let layout = content.convert(window.contentLayoutRect, from: nil)
            let edge = content.isFlipped ? layout.minY : layout.maxY
            let height = max(0, min(bounds.height, content.isFlipped ? edge - bounds.minY : bounds.maxY - edge))
            strip.frame = NSRect(x: bounds.minX, y: content.isFlipped ? bounds.minY : bounds.maxY - height,
                                 width: bounds.width, height: height)
        }

        func detach() {
            strip.removeFromSuperview()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.detach() }
}

@main struct PiDesktop: App {
    @StateObject var w = Workspace()
    @StateObject private var windowMemory = WindowMemory()
    init() { Type.load() }
    var body: some Scene {
        Window("Pi 工作台", id: "main") {
            Screen(w: w)
                .modifier(LaunchReveal())
                .background { OpaqueWindowTitleBar().allowsHitTesting(false).accessibilityHidden(true) }
                .font(Type.ui(13))
                .background { WindowStateProbe(memory:windowMemory).allowsHitTesting(false).accessibilityHidden(true) }
                .onAppear { windowMemory.checkpoint = { [weak w] in w?.checkpoint() }; w.importBackendSessions() }
                .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { _ in
                    w.importBackendSessions()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    w.checkpoint()
                    for c in w.channels.values { c.conn?.close() }
                }
        }
        .defaultSize(width: 1120, height: 760)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("重新加载 Pi") { w.reloadFromMenu() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}
