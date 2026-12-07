import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct ChatImage: Identifiable {
    let id = UUID()
    let data: Data, mime: String, thumbnail: NSImage
    var block: Obj { ["type":"image", "mimeType":mime, "data":data.base64EncodedString()] }
    init?(_ data: Data) {
        guard data.count <= 20*1024*1024, let src=CGImageSourceCreateWithData(data as CFData,nil), let format=CGImageSourceGetType(src), let mime=UTType(format as String)?.preferredMIMEType, mime.hasPrefix("image/"), let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:960] as CFDictionary) else{return nil}
        self.data=data;self.mime=mime;thumbnail=NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))
    }
    // Only explicit Markdown images inside the working directory. Never fetch URLs or
    // interpret arbitrary paths in generated prose as permission to open a file.
    static func markdownImages(_ text:String,folder:String)->[Self]{
        guard text.contains("![") else{return []};let root=URL(fileURLWithPath:folder).standardizedFileURL.resolvingSymlinksInPath(),ns=text as NSString
        let pattern = #"!\[[^\]\n]*\]\((?:<([^>\n]+)>|([^\s)]+))\)"#
        guard let regex=try? NSRegularExpression(pattern:pattern) else{return []};var images:[Self]=[];var bytes=0
        regex.enumerateMatches(in:text,range:NSRange(location:0,length:ns.length)){match,_,stop in
            guard let m=match else{return};let raw=ns.substring(with:m.range(at:m.range(at:1).location==NSNotFound ? 2:1));guard URL(string:raw)?.scheme==nil,!raw.hasPrefix("//") else{return};let path=raw.removingPercentEncoding ?? raw
            let u=(path.hasPrefix("/") ? URL(fileURLWithPath:path):root.appendingPathComponent(path)).standardizedFileURL.resolvingSymlinksInPath();guard u.path.hasPrefix(root.path=="/" ? "/":root.path+"/"),["png","jpg","jpeg","gif","webp"].contains(u.pathExtension.lowercased()),let props=try? u.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),props.isRegularFile==true,let size=props.fileSize,bytes+size<=20*1024*1024,let data=try? Data(contentsOf:u,options:.mappedIfSafe),let img=Self(data) else{return};images.append(img);bytes+=size;if images.count>=6{stop.pointee=true}
        };return images
    }
    static func fromBlock(_ block:Obj)->Self? {
        guard block["type"] as? String=="image",let b64=block["data"] as? String,b64.utf8.count<=28_000_000,let data=Data(base64Encoded:b64) else{return nil};return Self(data)
    }
}
extension Channel {
    func attachImage(_ data:Data){guard attachments.count<6,attachments.reduce(data.count,{$0+$1.data.count})<=20*1024*1024,let image=ChatImage(data) else{note("图片无法读取，或超过限制（最多 6 张，共 20 MB）");return};guard ["image/jpeg","image/png","image/gif","image/webp"].contains(image.mime) else{note("请使用 PNG、JPEG、GIF 或 WebP 图片");return};attachments.append(image)}
    func attachFile(_ url:URL){guard url.isFileURL,let size=(try? url.resourceValues(forKeys:[.fileSizeKey]))?.fileSize,size<=20*1024*1024,let data=try? Data(contentsOf:url,options:.mappedIfSafe) else{note("图片过大或无法读取");return};attachImage(data)}
    func pickImages(){let p=NSOpenPanel();p.allowedContentTypes=[.png,.jpeg,.gif,.webP];p.allowsMultipleSelection=true;p.canChooseDirectories=false;guard let window=NSApp.keyWindow else{return};p.beginSheetModal(for:window){[weak self] r in if r == .OK{p.urls.forEach{self?.attachFile($0)}}}}
    func pasteImages(_ pb:NSPasteboard)->Bool {
        if let files=pb.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]{let imgs=files.filter{UTType(filenameExtension:$0.pathExtension)?.conforms(to:.image)==true};if !imgs.isEmpty{imgs.forEach(attachFile);return true}}
        if let data=pb.data(forType:.png){attachImage(data);return true};if let tiff=pb.data(forType:.tiff),let rep=NSBitmapImageRep(data:tiff),let png=rep.representation(using:.png,properties:[:]){attachImage(png);return true};return false
    }
}
struct InlineChatImage: View {
    let image: ChatImage
    @ViewState private var enlarged = false

    var body: some View {
        Button { enlarged = true } label: {
            Image(nsImage: image.thumbnail)
                .resizable().scaledToFit()
                .frame(maxWidth: 420, maxHeight: 280, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help("查看图片")
        .sheet(isPresented: $enlarged) {
            VStack(spacing: 12) {
                ZoomableChatImage(image: image).id(image.id)
                Button("关闭") { enlarged = false }
                    .keyboardShortcut(.cancelAction)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding().frame(width: 680, height: 490).background(Tone.depth)
        }
    }
}

private struct ZoomableChatImage: NSViewRepresentable {
    let image: ChatImage

    func makeNSView(context: Context) -> ImageZoomScrollView {
        ImageZoomScrollView(image: NSImage(data: image.data) ?? image.thumbnail)
    }

    func updateNSView(_ view: ImageZoomScrollView, context: Context) {}
}

final class ImageZoomScrollView: NSScrollView {
    private let imageView: NSImageView
    private let imageSize: NSSize
    private var fittedViewport = NSSize.zero

    init(image: NSImage) {
        imageView = NSImageView(image: image)
        imageSize = image.size
        super.init(frame: .zero)
        contentView = CenteredImageClipView()
        automaticallyAdjustsContentInsets = false
        drawsBackground = false
        scrollerStyle = .overlay
        hasHorizontalScroller = true
        hasVerticalScroller = true
        autohidesScrollers = true
        allowsMagnification = true
        minMagnification = 1
        maxMagnification = 5
        imageView.imageScaling = .scaleProportionallyUpOrDown
        documentView = imageView
    }

    required init?(coder: NSCoder) { return nil }

    override func layout() {
        super.layout()
        let viewport = contentView.frame.size
        guard viewport != fittedViewport, viewport.width > 0, viewport.height > 0,
              imageSize.width > 0, imageSize.height > 0 else { return }
        // The fit size is the document's 1× scale. Pinching is handled by AppKit.
        fittedViewport = viewport
        let fit = min(viewport.width / imageSize.width, viewport.height / imageSize.height)
        imageView.setFrameSize(NSSize(width: imageSize.width * fit, height: imageSize.height * fit))
        contentView.scroll(to: contentView.constrainBoundsRect(contentView.bounds).origin)
        reflectScrolledClipView(contentView)
    }
}

private final class CenteredImageClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        guard let document = documentView?.frame else { return bounds }
        if document.width < bounds.width { bounds.origin.x = document.midX - bounds.width / 2 }
        if document.height < bounds.height { bounds.origin.y = document.midY - bounds.height / 2 }
        return bounds
    }
}
