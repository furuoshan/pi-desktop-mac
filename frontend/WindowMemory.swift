import AppKit
import SwiftUI

struct WindowPlacement: Codable, Equatable {
    var frame: CGRect       // Always the last *windowed* frame, in AppKit screen coordinates.
    var display: UInt32?
    var visible: CGRect?
    var fullscreen: Bool

    func fitted(to bounds: CGRect, translate: Bool) -> CGRect {
        var r=frame
        if translate, let old=visible { r.origin.x += bounds.minX-old.minX; r.origin.y += bounds.maxY-old.maxY }
        r.size.width=min(max(860,r.width),bounds.width); r.size.height=min(max(540,r.height),bounds.height)
        r.origin.x=min(max(bounds.minX,r.minX),bounds.maxX-r.width)
        r.origin.y=min(max(bounds.minY,r.minY),bounds.maxY-r.height)
        return r
    }
}

final class WindowMemory: ObservableObject {
    private let defaults:UserDefaults
    private let key="PiDesktop.windowPlacement.v1"
    private(set) var placement:WindowPlacement?
    private weak var tracked:NSWindow?
    private var observers:[NSObjectProtocol]=[]
    private var applied=false, transition=false
    private var afterExit:CGRect?
    var checkpoint:(()->Void)?

    init(defaults:UserDefaults = .standard) {
        self.defaults=defaults
        if let data=defaults.data(forKey:key), let p=try? JSONDecoder().decode(WindowPlacement.self,from:data),
           [p.frame.minX,p.frame.minY,p.frame.width,p.frame.height].allSatisfy({$0.isFinite}), !p.frame.isEmpty {placement=p}
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    private func persist(_ p:WindowPlacement?) {
        guard let p,p != placement,let data=try? JSONEncoder().encode(p) else{return};placement=p;defaults.set(data,forKey:key)
    }
    private func screenID(_ screen:NSScreen?) -> UInt32? { (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
    private func capture(_ w:NSWindow) {
        guard applied,!transition,!w.styleMask.contains(.fullScreen),!w.isMiniaturized,!w.frame.isEmpty else{return}
        persist(.init(frame:w.frame,display:screenID(w.screen),visible:w.screen?.visibleFrame,fullscreen:false))
    }
    private func fullscreen(_ on:Bool) { var p=placement;p?.fullscreen=on;persist(p) }
    func attach(_ w:NSWindow) {
        guard tracked !== w else{return};observers.forEach(NotificationCenter.default.removeObserver);observers.removeAll()
        tracked=w;applied=false;transition=false;afterExit=nil
        func observe(_ name:Notification.Name,_ action:@escaping (WindowMemory, NSWindow)->Void) {
            observers.append(NotificationCenter.default.addObserver(forName:name,object:w,queue:.main){[weak self,weak w] _ in
                guard let self,let w,self.tracked === w else{return};action(self,w)
            })
        }
        observe(NSWindow.didBecomeKeyNotification){ s,w in s.restore(w) }
        for n in [NSWindow.didMoveNotification,NSWindow.didResizeNotification,NSWindow.didChangeScreenNotification] {observe(n){s,w in s.capture(w)}}
        observe(NSWindow.willEnterFullScreenNotification){s,w in s.capture(w);s.transition=true;if s.applied{s.fullscreen(true)}}
        observe(NSWindow.didEnterFullScreenNotification){s,_ in s.transition=false;if s.applied{s.fullscreen(true)}}
        observe(NSWindow.willExitFullScreenNotification){s,_ in s.transition=true}
        observe(NSWindow.didExitFullScreenNotification){s,w in s.transition=false;if let r=s.afterExit{s.afterExit=nil;w.setFrame(r,display:true)};s.capture(w)}
        observe(NSWindow.willCloseNotification){s,w in s.capture(w);s.checkpoint?();s.tracked=nil}
        DispatchQueue.main.async{[weak self,weak w] in if let w,w.isVisible{self?.restore(w)}}
    }
    private func restore(_ w:NSWindow) {
        guard tracked === w,!applied else{return};applied=true
        guard let p=placement else {
            if w.styleMask.contains(.fullScreen),let s=w.screen {
                // The first launch after upgrading may already be restored to a fullscreen Space by macOS.
                let b=s.visibleFrame,size=CGSize(width:min(1120,b.width),height:min(760,b.height))
                let normal=CGRect(x:b.midX-size.width/2,y:b.midY-size.height/2,width:size.width,height:size.height)
                persist(.init(frame:normal,display:screenID(s),visible:b,fullscreen:true))
            } else {capture(w)}
            return
        }
        let screens=NSScreen.screens
        guard let s=screens.first(where:{p.display != nil && screenID($0)==p.display}) ?? w.screen ?? NSScreen.main else{return}
        let frame=p.fitted(to:s.visibleFrame,translate:true)
        let alreadyFull=w.styleMask.contains(.fullScreen)
        // Ignore resize/move events while installing the saved frame or animating into a Space.
        transition=true
        if !alreadyFull {w.setFrame(frame,display:true)}
        guard alreadyFull != p.fullscreen else {transition=false;if !alreadyFull{capture(w)};return}
        if alreadyFull {afterExit=frame}
        DispatchQueue.main.async{[weak self,weak w] in
            guard let self,let w,self.tracked === w else{return}
            if w.styleMask.contains(.fullScreen) != p.fullscreen {w.toggleFullScreen(nil)} else {self.transition=false}
        }
    }
}

struct WindowStateProbe:NSViewRepresentable {
    let memory:WindowMemory
    final class Probe:NSView {
        weak var memory:WindowMemory?
        override func viewDidMoveToWindow(){super.viewDidMoveToWindow();if let window{memory?.attach(window)}}
    }
    func makeNSView(context:Context)->Probe{let p=Probe();p.memory=memory;return p}
    func updateNSView(_ p:Probe,context:Context){if let w=p.window{memory.attach(w)}}
}
