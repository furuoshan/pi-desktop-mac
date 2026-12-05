import AppKit
import SwiftUI
import SwiftMath

// Skip fenced and inline code (including unfinished fences during streaming).
// Only complete, unescaped formula delimiters are eligible for replacement.
enum MessageMath {
    static let tokens = try! NSRegularExpression(pattern: #"(?ms)(?:^ {0,3}(`{3,}|~{3,})[^\n]*\n.*?(?:^ {0,3}\1[ \t]*(?=\n|\z)|\z)|(`+)[^\n]*?\2|(?<!\\)\$\$(.+?)(?<!\\)\$\$|(?<!\\)\\\[(.+?)\\\]|(?<!\\)\\\((.+?)\\\)|(?<![\\$])\$(?![\s$])([^\n$]+?)(?<![\s\\])\$(?![\d$]))"#)
    struct Piece {let range:NSRange, latex:String, block:Bool}
    static func parse(_ text:String)->[Piece]{
        guard text.contains("$") || text.contains("\\(") || text.contains("\\[") else{return []}
        let ns=text as NSString;return tokens.matches(in:text,range:NSRange(location:0,length:ns.length)).compactMap{m in
            for i in 3...6 where m.range(at:i).location != NSNotFound{let r=m.range(at:i);guard r.length<=4096 else{return nil};return Piece(range:m.range,latex:ns.substring(with:r).trimmingCharacters(in:.whitespacesAndNewlines),block:i<=4)};return nil
        }
    }
    private static let cache:NSCache<NSString,NSTextAttachment>={let c=NSCache<NSString,NSTextAttachment>();c.countLimit=256;return c}()
    static func attachment(_ p:Piece)->NSTextAttachment?{
        let key=((p.block ? "B:":"I:")+p.latex) as NSString;if let a=cache.object(forKey:key){return a}
        guard !p.latex.isEmpty else{return nil};var renderer=MathImage(latex:p.latex,fontSize:p.block ? 19:15,textColor:.white,labelMode:p.block ? .display:.text)
        let (err,img,layout)=renderer.asImage();guard err==nil,let img,let layout,img.size.width>0,img.size.height>0 else{return nil}
        let a=NSTextAttachment();a.image=img;a.bounds=CGRect(x:0,y:-layout.descent,width:img.size.width,height:img.size.height);cache.setObject(a,forKey:key);return a
    }
}
enum MessageBold {
    private static let marker=NSAttributedString.Key("PiDesktop.boldDelimiter")
    private static let stars=try! NSRegularExpression(pattern:#"(?<![\\*])\*\*(?!\*)"#)
    static func mark(_ s:NSMutableAttributedString){
        let text=s.string, ns=text as NSString;guard text.contains("**") else{return};let all=NSRange(location:0,length:ns.length)
        let protected=MessageMath.tokens.matches(in:text,range:all).map(\.range);var i=0,open:NSRange?
        for m in stars.matches(in:text,range:all){let r=m.range;while i<protected.count && NSMaxRange(protected[i])<=r.location{i+=1};if i<protected.count && NSIntersectionRange(protected[i],r).length>0{continue}
            if let a=open, r.location>NSMaxRange(a), !CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(ns.character(at:r.location-1)) ?? " "){
                let body=NSRange(location:NSMaxRange(a),length:r.location-NSMaxRange(a));s.addAttributes([.font:Type.uiFont(14.5,700),.strokeWidth:-1.2,.foregroundColor:NSColor(Tone.text)],range:body);for delimiter in [a,r]{s.addAttribute(marker,value:true,range:delimiter)};open=nil
            }else if NSMaxRange(r)<ns.length && !CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(ns.character(at:NSMaxRange(r))) ?? " "){open=r}
        }
    }
    static func finish(_ s:NSMutableAttributedString){var ranges:[NSRange]=[];s.enumerateAttribute(marker,in:NSRange(location:0,length:s.length)){value,r,_ in if value != nil{ranges.append(r)}};for r in ranges.reversed(){s.deleteCharacters(in:r)}}
}
// Bold-only prose can share the lightweight, selectable SwiftUI Text path with
// plain messages. TextKit views are only needed for actual equation attachments.
private final class BoldRuns:NSObject {
    let value:AttributedString
    private static let cache:NSCache<NSString,BoldRuns>={let c=NSCache<NSString,BoldRuns>();c.countLimit=128;c.totalCostLimit=2*1024*1024;return c}()
    private init(_ text:String){
        let s=NSMutableAttributedString(string:text);MessageBold.mark(s);MessageBold.finish(s)
        let ns=s.string as NSString;var runs=AttributedString()
        s.enumerateAttribute(.strokeWidth,in:NSRange(location:0,length:s.length)){stroke,r,_ in
            var span=AttributedString(ns.substring(with:r));if stroke != nil{span.font=Type.ui(14.5,700).bold();span.foregroundColor=Tone.text};runs.append(span)
        };value=runs
    }
    static func get(_ text:String)->AttributedString{let key=text as NSString;if let hit=cache.object(forKey:key){return hit.value};let item=BoldRuns(text);cache.setObject(item,forKey:key,cost:max(256,key.length*8));return item.value}
}
struct MessageProse:View {
    let text:String
    var body:some View{let parts=MessageMath.parse(text);if parts.isEmpty{(text.contains("**") ? Text(BoldRuns.get(text)):Text(verbatim:text)).font(Type.ui(14.5)).foregroundStyle(Tone.prose).lineSpacing(4).textSelection(.enabled)}else{MathText(text:text,parts:parts)}}
}
private struct MathText:NSViewRepresentable {
    let text:String,parts:[MessageMath.Piece]
    final class Coordinator{var previous="";var width:CGFloat=0}
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->NSTextView{let v=NSTextView();v.isEditable=false;v.isSelectable=true;v.drawsBackground=false;v.textContainerInset = .zero;v.textContainer?.lineFragmentPadding=0;v.textContainer?.widthTracksTextView=false;return v}
    // LazyVStack may recreate the text view when a message re-enters the viewport.
    // Reuse immutable formatting, but keep TextKit storage and selection per view.
    private static let formatted:NSCache<NSString,NSAttributedString>={let c=NSCache<NSString,NSAttributedString>();c.countLimit=96;c.totalCostLimit=4*1024*1024;return c}()
    private func layout(_ v:NSTextView,_ c:Coordinator,_ width:CGFloat){
        guard width>0,(text != c.previous || width != c.width) else{return};c.previous=text;c.width=width
        let key=((parts.isEmpty ? "plain:":"math:\(width):")+text) as NSString
        v.textContainer?.containerSize=CGSize(width:width,height:CGFloat.greatestFiniteMagnitude)
        if let cached=Self.formatted.object(forKey:key){v.textStorage?.setAttributedString(cached);return}
        let style=NSMutableParagraphStyle();style.lineSpacing=4;let attrs:[NSAttributedString.Key:Any]=[.font:Type.uiFont(14.5),.foregroundColor:NSColor(Tone.prose),.paragraphStyle:style];let s=NSMutableAttributedString(string:text,attributes:attrs),ns=text as NSString
        MessageBold.mark(s)
        for p in parts.reversed(){guard let a=MessageMath.attachment(p) else{continue};let scaled=NSTextAttachment();scaled.image=a.image;let factor=min(1,width/max(1,a.bounds.width));scaled.bounds=CGRect(x:0,y:a.bounds.origin.y*factor,width:a.bounds.width*factor,height:a.bounds.height*factor);let repl=NSMutableAttributedString(attachment:scaled);if p.block{if p.range.location>0 && ns.character(at:p.range.location-1) != 10{repl.insert(NSAttributedString(string:"\n",attributes:attrs),at:0)};let end=NSMaxRange(p.range);if end<ns.length && ns.character(at:end) != 10{repl.append(NSAttributedString(string:"\n",attributes:attrs))}};s.replaceCharacters(in:p.range,with:repl)}
        MessageBold.finish(s)
        Self.formatted.setObject(NSAttributedString(attributedString:s),forKey:key,cost:max(256,s.length*8+parts.count*512));v.textStorage?.setAttributedString(s)
    }
    func updateNSView(_ v:NSTextView,context:Context){layout(v,context.coordinator,context.coordinator.width)}
    func sizeThatFits(_ proposal:ProposedViewSize,nsView v:NSTextView,context:Context)->CGSize?{guard let w=proposal.width,w>0,w.isFinite,let lm=v.layoutManager,let tc=v.textContainer else{return nil};layout(v,context.coordinator,w);lm.ensureLayout(for:tc);return CGSize(width:w,height:ceil(lm.usedRect(for:tc).height)+2)}
}
