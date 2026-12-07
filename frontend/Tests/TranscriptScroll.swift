import AppKit
import SwiftUI
import QuartzCore
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
Type.load()
let w=NSWindow(contentRect:NSMakeRect(30,40,890,700),styleMask:[.titled],backing:.buffered,defer:false);w.title="Pi · 隔离滚动测试"
let chat=Channel(Chat(folder:NSTemporaryDirectory(),awaitingFirstSend:true))
// A burst should not publish a separate full transcript for every tiny delta.
func checkStreaming(){
    let c=Channel(Chat(folder:NSTemporaryDirectory(),awaitingFirstSend:true))
    func delta(_ text:String){c.handle(["type":"message_update","assistantMessageEvent":["type":"text_delta","delta":text]])}
    c.handle(["type":"message_start","message":["role":"assistant"]]);var paints=0;let sub=c.$messages.dropFirst().sink{_ in paints+=1}
    delta("首");precondition(c.messages.last?.text=="首");for _ in 0..<250{delta("字")};RunLoop.current.run(until:Date().addingTimeInterval(0.10))
    let text="首"+String(repeating:"字",count:250);precondition(c.messages.last?.text==text && paints<10)
    delta("！");c.handle(["type":"message_end","message":["role":"assistant","content":text+"！"]]);RunLoop.current.run(until:Date().addingTimeInterval(0.08));precondition(c.messages.last?.text==text+"！");sub.cancel()
}
checkStreaming()

func checkToolImagePreviews() {
    let c = Channel(Chat(folder: NSTemporaryDirectory(), awaitingFirstSend: true))
    let fixture = NSImage(size: NSSize(width: 320, height: 200), flipped: false) { rect in
        NSColor.systemBlue.setFill()
        rect.fill()
        return true
    }
    let png = NSBitmapImageRep(data: fixture.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    let log = String(repeating: "生成工具日志，不应自动展开。\n", count: 70)
    let textBlock: Obj = ["type": "text", "text": log]
    let imageBlock: Obj = ["type": "image", "mimeType": "image/png", "data": png.base64EncodedString()]
    func receive(_ content: [Obj]) -> Msg {
        c.handle(["type": "message_end", "message": ["role": "toolResult", "toolName": "codemode", "content": content]])
        return c.messages.last!
    }
    func height(_ row: Msg) -> CGFloat {
        NSHostingView(rootView: MessageRow(m: row).frame(width: 500)).fittingSize.height
    }
    let logOnly = receive([textBlock])
    let withImage = receive([textBlock, imageBlock])
    let imageOnly = receive([imageBlock])
    precondition(withImage.images.count == 1 && withImage.text == log)
    precondition(height(logOnly) < 50, "text-only tool output must stay collapsed")
    let imageHeight = height(withImage)
    precondition(imageHeight > height(logOnly) + 100 && imageHeight < 340,
                 "tool image must show without opening the log; row height: \(imageHeight)")
    precondition(height(imageOnly) > 100, "image-only tool output must show without interaction")
    print("tool images: inline previews with logs still collapsed")
}
checkToolImagePreviews()

func checkImageZoom() {
    let viewport = NSSize(width: 600, height: 360)
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: viewport),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1 }
    for size in [NSSize(width: 1200, height: 450), NSSize(width: 450, height: 1200)] {
        let image = NSImage(size: size, flipped: false) { _ in true }
        let viewer = ImageZoomScrollView(image: image)
        window.contentView = viewer
        viewer.layoutSubtreeIfNeeded()
        let clip = viewer.contentView, document = viewer.documentView!.frame
        precondition(viewer.allowsMagnification && near(viewer.magnification, 1))
        precondition(document.width <= viewport.width && document.height <= viewport.height)
        precondition(near(document.width, viewport.width) || near(document.height, viewport.height))
        precondition(near(clip.bounds.midX, document.midX) && near(clip.bounds.midY, document.midY))

        let anchor = NSPoint(x: document.midX * 0.9, y: document.midY * 1.1)
        let before = viewer.convert(anchor, from: clip)
        viewer.setMagnification(5, centeredAt: anchor)
        let after = viewer.convert(anchor, from: clip)
        precondition(near(viewer.magnification, 5) && near(before.x, after.x) && near(before.y, after.y),
                     "magnifying should keep the image point under the pointer")
        let previous = clip.bounds.origin
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: .zero, size: clip.bounds.size)).origin)
        precondition(previous.x > clip.bounds.minX && previous.y > clip.bounds.minY,
                     "both axes should pan when magnified")
        viewer.setMagnification(0.1, centeredAt: anchor)
        precondition(viewer.magnification == viewer.minMagnification && viewer.minMagnification == 1)
        precondition(near(clip.bounds.midX, document.midX) && near(clip.bounds.midY, document.midY))
    }
    print("image viewer: native magnification enabled; fit, zoom anchor, pan, and zoom out passed")
}
checkImageZoom()

let n=Int(CommandLine.arguments.dropFirst().first ?? "90") ?? 90
chat.messages=(0..<n).map{i in switch i%4{case 0:return Msg(role:"你",text:"示例问题 \(i)");case 1:return Msg(role:"工具",text:String(repeating:"测试一行工具输出\n",count:64));case 2:return Msg(role:"Pi",text:"第\(i)行。"+String(repeating:"这是一段用于测试历史记录滚动的文字。 **加粗文字** and some text.\n",count:2+i%5));default:return Msg(role:"Pi",text:"\(i) "+String(repeating:"简短回复，确认文字排版。",count:i%6+1))}}
let host=NSHostingView(rootView:Conversation(c:chat).background(Aurora()).overlay(FrostGrain().allowsHitTesting(false)).preferredColorScheme(.dark));w.contentView=host;w.orderFront(nil)
func scrolls(_ v:NSView)->[NSScrollView]{(v as? NSScrollView).map{[$0]} ?? v.subviews.flatMap(scrolls)}
func stamp()->Double{ProcessInfo.processInfo.systemUptime}

@MainActor func checkSidebarScrolling() async {
    let window=NSWindow(contentRect:NSMakeRect(40,50,218,540),styleMask:[.titled],backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false
    let rows=(1...180).map { Chat(folder:"/tmp/项目 \(($0-1)/20)",title:"对话 \($0)",awaitingFirstSend:false) }
    func sidebar(_ rows:[Chat])->some View {
        Sidebar(groups:Workspace.groupByProject(rows),selected:.constant(nil),onNew:{}).preferredColorScheme(.dark)
    }
    let view=NSHostingView(rootView:sidebar(rows));window.contentView=view;window.orderFront(nil)
    defer { window.close() }
    func settle() async {
        try? await Task.sleep(for:.milliseconds(200));view.layoutSubtreeIfNeeded();window.displayIfNeeded()
    }
    await settle()
    guard let scroll=scrolls(view).first,let doc=scroll.documentView,let bar=scroll.verticalScroller, let superview=view.superview else {
        fatalError("Missing sidebar scroller")
    }
    func require(_ ok:Bool,_ reason:String){
        if !ok { FileHandle.standardError.write(Data("Sidebar test failed: \(reason)\n".utf8));exit(3) }
    }
    let clip=scroll.contentView
    require(doc.isFlipped && doc.bounds.height>clip.bounds.height*5, "expected overflow; doc=\(doc.bounds), clip=\(clip.bounds)")
    require(scroll.frame.height<view.bounds.height-100, "header should stay outside the scroll view")
    require(scroll.scrollerStyle == .legacy && !bar.isHidden && bar.isEnabled, "expected an enabled legacy scrollbar (style=\(scroll.scrollerStyle), hidden=\(bar.isHidden), enabled=\(bar.isEnabled))")
    let knob=bar.rect(for:.knob)
    let point=bar.convert(NSPoint(x:knob.midX,y:knob.midY),to:superview)
    require(view.hitTest(point) === bar, "decoration blocks scrollbar, hit=\(String(describing:view.hitTest(point)))")
    let initialY=clip.documentVisibleRect.minY
    let cg=CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:-220,wheel2:0,wheel3:0)!
    scroll.scrollWheel(with:NSEvent(cgEvent:cg)!)
    await settle()
    require(clip.documentVisibleRect.minY>initialY+50, "did not scroll with wheel input, y=\(clip.documentVisibleRect.minY) initial=\(initialY)")
    // Dragging to the end is equivalent to moving the clip to the scrollbar's maximum.
    clip.scroll(to:NSPoint(x:0,y:doc.bounds.maxY-clip.bounds.height));scroll.reflectScrolledClipView(clip)
    await settle()
    require(abs(clip.documentVisibleRect.maxY-doc.bounds.maxY)<3, "cannot reach the last chat: \(clip.documentVisibleRect.maxY) != \(doc.bounds.maxY)")
    view.rootView=sidebar(Array(rows.prefix(2)))
    await settle()
    require(scrolls(view).first?.verticalScroller?.isHidden != false, "short list should hide the scrollbar")
    print("sidebar: wheel input, draggable scrollbar hit target, last row and autohide passed")
}

@MainActor func checkLongHistoryOpen(count:Int,pages:Int) async {
    let window=NSWindow(contentRect:NSMakeRect(40,50,890,700),styleMask:[.titled],backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false
    let mock=Channel(Chat(folder:NSTemporaryDirectory(),awaitingFirstSend:true))
    let saved=(1...count).map { Msg(role:"Pi",text:"历史 \($0) **样例**") }
    let view=NSHostingView(rootView:Conversation(c:mock).preferredColorScheme(.dark))
    window.contentView=view;window.makeKeyAndOrderFront(nil)
    defer {window.close()}
    func settle() async {
        try? await Task.sleep(for:.milliseconds(180));view.layoutSubtreeIfNeeded();window.displayIfNeeded()
    }
    func require(_ ok:Bool,_ reason:String){
        if !ok {FileHandle.standardError.write(Data("Long history test failed: \(reason)\n".utf8));exit(4)}
    }
    // Deliver the saved messages asynchronously, as the RPC normally would.
    await settle()
    mock.messages=saved
    await settle()
    guard let scroll=scrolls(view).max(by:{($0.documentView?.bounds.height ?? 0)<($1.documentView?.bounds.height ?? 0)}), let doc=scroll.documentView else {
        fatalError("No long-history viewport")
    }
    let clip=scroll.contentView, oldHeight=doc.bounds.height
    require(oldHeight > clip.bounds.height && oldHeight < 3_000, "expected only one page, got \(oldHeight) points")
    require(abs(doc.bounds.maxY-clip.documentVisibleRect.maxY)<3 && scroll.alphaValue>0.99, "first page must be visible at bottom")
    func scrollTo(_ y:CGFloat){clip.scroll(to:NSPoint(x:0,y:y));scroll.reflectScrolledClipView(clip)}
    scrollTo(doc.bounds.minY+60)
    await settle()
    require(abs(doc.bounds.height-oldHeight)<3, "scrolling near the top must not load a page yet")
    // All fixture rows have equal height. Check batch size and the exact reading offset.
    let padding:CGFloat=26+6
    let rowAndSpacing=(oldHeight-padding+22)/32
    for page in 1...pages {
        let before=doc.bounds.height
        if page==1 {
            let wheel=CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:300,wheel2:0,wheel3:0)!
            scroll.scrollWheel(with:NSEvent(cgEvent:wheel)!)
        } else {
            scrollTo(doc.bounds.minY)
        }
        for _ in 0..<12 { await settle(); if doc.bounds.height>before+3 {break} }
        await settle()
        let expected=padding+rowAndSpacing*CGFloat(min(count,32*(page+1)))-22
        require(abs(doc.bounds.height-expected)<4, "top should automatically reveal exactly one page (\(page)); expected height \(expected), got \(doc.bounds.height)")
        let added=doc.bounds.height-before
        require(abs(clip.documentVisibleRect.minY-added)<4, "prepend moved the old first row: expected \(added), offset \(clip.documentVisibleRect.minY)")
    }
    if 32*(pages+1)>=count {
        let fullHeight=doc.bounds.height
        scrollTo(doc.bounds.minY);await settle()
        require(abs(clip.documentVisibleRect.minY-doc.bounds.minY)<3 && doc.bounds.height==fullHeight, "oldest row not reachable after final page")
    }
    require(mock.messages.count==saved.count, "expanding must not truncate history")
    print("long history \(count) rows: latest 32 mounted first; top triggered \(pages) pages with the reading position preserved")
}

@MainActor func checkHistoryFillsTallViewport() async {
    let frame=NSRect(x:30,y:40,width:890,height:2280)
    let window=NSWindow(contentRect:frame,styleMask:[.titled],backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false
    let mock=Channel(Chat(folder:NSTemporaryDirectory(),awaitingFirstSend:true))
    mock.messages=(1...200).map { Msg(role:"Pi",text:"第 \($0) 条 **记录**") }
    let view=NSHostingView(rootView:Conversation(c:mock))
    window.contentView=view;window.setContentSize(frame.size);window.orderFront(nil)
    defer {window.close()}
    try? await Task.sleep(for:.milliseconds(400));view.layoutSubtreeIfNeeded()
    guard let scroll=scrolls(view).max(by:{($0.documentView?.bounds.height ?? 0)<($1.documentView?.bounds.height ?? 0)}),let doc=scroll.documentView else{fatalError("No tall transcript")}
    let clip=scroll.contentView
    precondition(clip.bounds.height>1930 && doc.bounds.height==3850,"viewport should fill only until it overflows: \(clip.bounds.height), \(doc.bounds.height)")
    precondition(abs(clip.documentVisibleRect.maxY-doc.bounds.maxY)<3,"filling the viewport moved away from the latest message")
    print("long history: tall viewport fills only until it can scroll, while showing the latest message")
}

@MainActor func checkComposerResize() async {
    let window=NSWindow(contentRect:NSMakeRect(40,50,890,700),styleMask:[.titled],backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false
    let mock=Channel(Chat(folder:NSTemporaryDirectory(),awaitingFirstSend:true))
    mock.commands=(0..<12).map { Command(name:"test\($0)", detail:"选项") }
    mock.messages=[Msg(role:"Pi",text:"最后一行")]
    let view=NSHostingView(rootView:Conversation(c:mock));window.contentView=view;window.makeKeyAndOrderFront(nil)
    defer {window.close()}
    func settle() async {try? await Task.sleep(for:.milliseconds(340));view.layoutSubtreeIfNeeded();window.displayIfNeeded()}
    func rows(_ v:NSView)->NSView? {
        if v.identifier?.rawValue == "pi.transcript.rows" { return v };for sub in v.subviews { if let found=rows(sub){return found} };return nil
    }
    await settle()
    guard let group=rows(view),let scroll=group.enclosingScrollView else{fatalError("No history rows")}
    let clip=scroll.contentView
    // Coordinates in the window (bottom-up): the actual last row, not just the scroll offset.
    func checkGap(_ state:String)->CGFloat {
        let bottom=group.convert(group.bounds,to:nil).minY, edge=clip.convert(clip.bounds,to:nil).minY
        precondition(abs(bottom-edge-6)<3,"\(state): last row at \(bottom), viewport bottom \(edge)")
        return bottom
    }
    for count in [1,64] {
        if count>1 {mock.messages=(0..<count).map{Msg(role:"Pi",text:"第 \($0) 条")};await settle()}
        let base=checkGap("baseline \(count)")
        mock.draft="/";await settle();precondition(checkGap("slash choices")>base+70)
        mock.draft=Array(repeating:"输入一行文字",count:8).joined(separator:"\n");await settle();precondition(checkGap("multiline")>base+70)
        mock.draft="";await settle();precondition(abs(checkGap("collapsed")-base)<3)
    }
    clip.scroll(to:NSPoint(x:0,y:120));scroll.reflectScrolledClipView(clip)
    NotificationCenter.default.post(name:NSScrollView.didEndLiveScrollNotification,object:scroll)
    await settle();let readY=clip.documentVisibleRect.minY;mock.draft="/";await settle()
    precondition(abs(clip.documentVisibleRect.minY-readY)<3,"Composer resize interrupted history browsing")
    print("composer: last row follows expanding/collapsing options and multiline input for short and overflowing histories; reading position preserved")
}

// Exercise layout changes at the bottom and while reading history in the same pane.
@MainActor func checkVisibleDuringStreaming(_ s:NSScrollView, _ doc:NSView) async {
    func settle() async {try? await Task.sleep(for:.milliseconds(90));host.layoutSubtreeIfNeeded();w.displayIfNeeded()}
    func visible()->NSRect {
        precondition(s.documentView === doc)
        let rect=s.contentView.documentVisibleRect
        precondition(rect.intersection(doc.bounds).height >= rect.height-2, "Transcript viewport escaped its document: \(rect), \(doc.bounds)")
        precondition(s.alphaValue > 0.99)
        return rect
    }
    precondition(doc.isFlipped)
    let originalIDs=chat.messages.map(\.id)
    let clip=s.contentView
    func scroll(to y:CGFloat){clip.scroll(to:NSPoint(x:0,y:y));s.reflectScrolledClipView(clip)}
    scroll(to:doc.bounds.maxY - clip.bounds.height)
    NotificationCenter.default.post(name:NSScrollView.didEndLiveScrollNotification,object:s)
    chat.handle(["type":"message_start","message":["role":"assistant"]]);await settle()
    var reply=""
    for _ in 0..<8 {
        let chunk=String(repeating:"逐段输出，检查可见区域和末尾跟随。 **加粗**\n",count:5)
        chat.handle(["type":"message_update","assistantMessageEvent":["type":"text_delta","delta":chunk]])
        reply+=chunk;await settle()
        precondition(abs(visible().maxY-doc.bounds.maxY)<=3, "Streaming stopped following the bottom")
    }
    NotificationCenter.default.post(name:NSScrollView.willStartLiveScrollNotification,object:s)
    scroll(to:300)
    NotificationCenter.default.post(name:NSScrollView.didEndLiveScrollNotification,object:s)
    await settle();let oldY=visible().minY
    reply+="完成。";chat.handle(["type":"message_end","message":["role":"assistant","content":reply]])
    chat.handle(["type":"agent_settled"]);await settle()
    precondition(abs(visible().minY-oldY)<=3, "Completing a reply moved the reader")
    precondition(Array(chat.messages.dropLast().map(\.id))==originalIDs && chat.messages.last?.text==reply)
    print("streaming viewport, history retention and follow behavior passed")
}
var timer:Timer?,intervals=[Double](),costs=[Double](),prev=0.0,frame=0
Task { @MainActor in
 await checkSidebarScrolling()
 await checkLongHistoryOpen(count:1600,pages:2)
 await checkLongHistoryOpen(count:72,pages:2)
 await checkHistoryFillsTallViewport()
 await checkComposerResize()
 try? await Task.sleep(for:.seconds(1));guard let s=scrolls(host).max(by:{($0.documentView?.bounds.height ?? 0)<($1.documentView?.bounds.height ?? 0)}),let doc=s.documentView,doc.bounds.height>1000 else{print("no transcript");exit(2)};let clip=s.contentView;print("doc \(doc.bounds.size)");await checkVisibleDuringStreaming(s,doc);clip.scroll(to:NSPoint(x:0,y:0));s.reflectScrolledClipView(clip);NotificationCenter.default.post(name:NSScrollView.willStartLiveScrollNotification,object:s)
 timer=Timer.scheduledTimer(withTimeInterval:1/120,repeats:true){t in let now=stamp();if frame>0{intervals.append((now-prev)*1000)};prev=now;let step=frame%240,dist=CGFloat(step<=120 ? step:240-step)*48;clip.scroll(to:NSPoint(x:0,y:min(dist,doc.bounds.height-clip.bounds.height)));s.reflectScrolledClipView(clip);host.layoutSubtreeIfNeeded();w.displayIfNeeded();CATransaction.flush();costs.append((stamp()-now)*1000);frame+=1;if frame==480{t.invalidate();func stats(_ a:[Double])->String{let x=a.sorted();return String(format:"mean %.2f p95 %.2f p99 %.2f",x.reduce(0,+)/Double(x.count),x[Int(Double(x.count)*0.95)],x[Int(Double(x.count)*0.99)])};print("rows \(n) step(ms) \(stats(costs)), callback(ms) \(stats(intervals)), >16.7ms \(intervals.filter{$0>16.7}.count)/\(intervals.count)");exit(0)}}
};app.run()
