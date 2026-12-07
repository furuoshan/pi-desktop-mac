import AppKit
import Foundation
import SwiftUI
// UI-only dependencies of Channel, not needed for this persistence test.
typealias ViewState<Value> = SwiftUI.State<Value>
enum Tone { static let depth=Color.black }
func levelLabel(_ s:String)->String{s}
let base=URL(fileURLWithPath:ProcessInfo.processInfo.environment["D"]!)
let defaults=UserDefaults(suiteName:"RestoreTest-"+base.lastPathComponent)!
let id=UUID(uuidString:"F42DD6D0-C9CA-40EC-8CA5-A821FB6DD6EB")!, side=UUID()
let text="  草稿\n第二行 👩‍💻  \n"
switch CommandLine.arguments[1] {
case "write":
    let w=Workspace(); let a=w.chats[0];let b=Chat(id:id,folder:base.path,title:"测试 B",awaitingFirstSend:false,submitted:true)
    w.chats.append(b);w.channel(a).draft="独立草稿";w.channel(b).draft=text;w.selected=b.id;w.checkpoint();defaults.synchronize()
case "read":
    let w=Workspace();precondition(w.selected==id && w.channels.isEmpty);precondition(w.channel(w.chats.first{$0.id==id}!).draft==text)
    let b=w.channel(w.chats.first{$0.id==id}!);precondition(b.conn==nil && b.firstSend==nil);b.draft="";w.checkpoint() // A has not been opened in this process
case "clear":
    let w=Workspace();precondition(w.selected==id && w.drafts[id].isEmpty);precondition(w.channel(w.chats.first{$0.id != id}!).draft=="独立草稿")
    let attrs=try FileManager.default.attributesOfItem(atPath:base.appendingPathComponent("PrivateUI/drafts.json").path);assert((attrs[.posixPermissions] as? NSNumber)?.intValue==0o600)
case "window":
    _=NSApplication.shared
    let r=CGRect(x:120,y:130,width:902,height:590),box=CGRect(x:0,y:0,width:1400,height:950)
    let p=WindowPlacement(frame:r,display:nil,visible:box,fullscreen:false);precondition(p.fitted(to:box,translate:true)==r)
    let small=CGRect(x:-800,y:40,width:800,height:520);precondition(p.fitted(to:small,translate:true)==small)
    let window=NSWindow(contentRect:r,styleMask:[.titled,.resizable,.closable],backing:.buffered,defer:false)
    let tracker=WindowMemory(defaults:defaults);let center=NotificationCenter.default; tracker.attach(window);center.post(name:NSWindow.didBecomeKeyNotification,object:window)
    window.setFrame(r,display:false);center.post(name:NSWindow.didMoveNotification,object:window);let stable=tracker.placement!.frame
    center.post(name:NSWindow.willEnterFullScreenNotification,object:window);window.setFrame(box,display:false);center.post(name:NSWindow.didResizeNotification,object:window)
    precondition(tracker.placement?.fullscreen==true && tracker.placement?.frame==stable)
    let loaded=WindowMemory(defaults:defaults);precondition(loaded.placement==tracker.placement)
    center.post(name:NSWindow.willExitFullScreenNotification,object:window);window.setFrame(stable,display:false);center.post(name:NSWindow.didExitFullScreenNotification,object:window);precondition(tracker.placement?.fullscreen==false)
    var closed=false;tracker.checkpoint={closed=true};center.post(name:NSWindow.willCloseNotification,object:window);precondition(closed)
    let reopened=NSWindow(contentRect:.init(x:0,y:0,width:990,height:650),styleMask:[.titled,.resizable],backing:.buffered,defer:false);let fresh=WindowMemory(defaults:defaults);fresh.attach(reopened);center.post(name:NSWindow.didBecomeKeyNotification,object:reopened);precondition(reopened.frame==fresh.placement!.frame)
    defaults.removePersistentDomain(forName:"RestoreTest-"+base.lastPathComponent);defaults.synchronize()
default: fatalError()
}
print("PASS",CommandLine.arguments[1])
