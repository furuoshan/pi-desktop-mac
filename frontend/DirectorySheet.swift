import AppKit
import SwiftUI

// Keep native keyboard, click and multi-selection behavior, but draw the highlight ourselves.
private struct AttachmentSelectionAppearance: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            var ancestor = superview
            while let view = ancestor {
                if let table = view as? NSTableView {
                    if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
                    return
                }
                ancestor = view.superview
            }
            if let table = enclosingScrollView?.documentView as? NSTableView,
               table.selectionHighlightStyle != .none {
                table.selectionHighlightStyle = .none
            }
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.apply() }
}

struct DirectorySheet: View {
    enum Mode { case directory, files }
    private struct Row: Identifiable {
        let url: URL
        let isDirectory: Bool
        var id: URL { url }
    }

    let initial: String
    let mode: Mode
    let cancel: () -> Void
    let apply: ([URL]) -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var translucent: Bool { mode == .files && !reduceTransparency }
    private var captionFont: Font { mode == .files ? Type.ui(11) : .caption }
    @ViewState private var folder = URL(fileURLWithPath: NSHomeDirectory())
    @ViewState private var selection: Set<URL> = []
    @ViewState private var rows: [Row] = []
    @ViewState private var back: [URL] = []
    @ViewState private var forward: [URL] = []
    @ViewState private var path = ""
    @ViewState private var error = ""
    @ViewState private var loading = false
    @ViewState private var editing = false
    @ViewState private var revision = 0

    private var chosenItems: [URL] { rows.filter { selection.contains($0.url) }.map(\.url) }
    private var directorySelection: Binding<URL?> {
        Binding(get: { selection.first }, set: { selection = Set([$0].compactMap { $0 }) })
    }
    private var footerText: String {
        if mode == .directory { return (selection.first ?? folder).path }
        let items = chosenItems
        if items.count > 1 { return "已选 \(items.count) 项" }
        return items.first?.path ?? "单击选择，双击进入文件夹，⌘ 单击多选"
    }

    private func open(_ url: URL, record: Bool = true) {
        if record && folder.path != url.path { back.append(folder); forward = [] }
        folder = url; selection = []; path = url.path; error = ""; rows = []; loading = true; editing = false
        revision += 1
        let token = revision, showFiles = mode == .files
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey]
                return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
                    .compactMap { entry -> Row? in
                        let values = try? entry.resolvingSymlinksInPath().resourceValues(forKeys: keys)
                        let isDirectory = values?.isDirectory == true
                        guard isDirectory || (showFiles && values?.isRegularFile == true) else { return nil }
                        return Row(url: entry, isDirectory: isDirectory)
                    }
                    .sorted { lhs, rhs in
                        if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                        return lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
                    }
            }
            DispatchQueue.main.async {
                guard revision == token else { return }
                loading = false
                switch result {
                case .success(let value): rows = value
                case .failure(let failure): error = failure.localizedDescription
                }
            }
        }
    }

    private func place(_ title: String, _ icon: String, _ url: URL) -> some View {
        Button { open(url) } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                .background(folder.path == url.path ? Tone.glacier.opacity(0.23) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var sidebar: some View {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return VStack(alignment: .leading, spacing: 3) {
            Text("常用位置").foregroundStyle(Tone.dim).font(captionFont)
            place("个人目录", "house", home)
            place("桌面", "desktopcomputer", home.appendingPathComponent("Desktop"))
            place("文稿", "doc", home.appendingPathComponent("Documents"))
            place("下载", "arrow.down.circle", home.appendingPathComponent("Downloads"))
            Divider()
            place("磁盘", "internaldrive", URL(fileURLWithPath: "/"))
            Spacer()
        }.padding(12).frame(width: 144).background(Tone.glass.opacity(translucent ? 0.13 : 0.75))
    }
    private var toolbar: some View {
        HStack {
            Button { if let url = back.popLast() { forward.append(folder); open(url, record: false) } } label: { Image(systemName: "chevron.left") }.disabled(back.isEmpty)
            Button { if let url = forward.popLast() { back.append(folder); open(url, record: false) } } label: { Image(systemName: "chevron.right") }.disabled(forward.isEmpty)
            Button { open(folder.deletingLastPathComponent()) } label: { Image(systemName: "arrow.up") }.disabled(folder.path == "/")
            Label(folder.lastPathComponent.isEmpty ? "/" : folder.lastPathComponent, systemImage: "folder")
            Spacer()
            Button("前往文件夹…") { editing.toggle(); path = folder.path }.keyboardShortcut("g", modifiers: [.command, .shift])
        }.padding(10)
    }
    private var fileRows: some View {
        ForEach(rows) { row in
            if mode == .files {
                let active = selection.contains(row.url)
                HStack(spacing: 8) {
                    FrostSelectionMark(active: active)
                    Label(row.url.lastPathComponent, systemImage: row.isDirectory ? "folder.fill" : "doc")
                        .font(Type.ui(12.5, active ? 400 : 300))
                        .foregroundStyle(active ? Tone.text : row.isDirectory ? Tone.ice : Tone.dim)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7).frame(minHeight: 27)
                .frostSelectionBackground(active)
                .background { AttachmentSelectionAppearance().allowsHitTesting(false) }
                .contentShape(Rectangle())
                .tag(row.url)
            } else {
                Label(row.url.lastPathComponent, systemImage: "folder.fill")
                    .foregroundStyle(selection.contains(row.url) ? Color.white : Tone.ice)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3).contentShape(Rectangle())
                    .tag(row.url)
            }
        }
    }
    private func selectedFolder(_ items: Set<URL>) -> URL? {
        guard items.count == 1, let url = items.first,
              rows.contains(where: { $0.url == url && $0.isDirectory }) else { return nil }
        return url
    }
    private func navigableList(_ list: some View) -> some View {
        list.contextMenu(forSelectionType: URL.self) { items in
            if let url = selectedFolder(items) { Button("进入文件夹") { open(url) } }
        } primaryAction: { items in
            if let url = selectedFolder(items) { open(url) }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
    }
    var body: some View {
        if #available(macOS 13.3, *), translucent {
            // Let the entire picker share one translucent surface instead of stacking
            // a material backing beneath its tint. Keep text and controls fully opaque.
            panel.presentationBackground(.clear)
        } else {
            panel
        }
    }
    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    toolbar
                    Divider()
                    if editing {
                        TextField("输入绝对路径", text: $path).onSubmit {
                            let path = (path as NSString).expandingTildeInPath
                            if path.hasPrefix("/") { open(URL(fileURLWithPath: path).standardizedFileURL) }
                        }.padding(8)
                    }
                    Text("名称").font(captionFont).foregroundStyle(Tone.dim).padding(8)
                    Divider()
                    if loading { ProgressView().padding() }
                    else if !error.isEmpty || rows.isEmpty {
                        Text(error.isEmpty ? (mode == .files ? "此处没有文件或文件夹" : "此处没有子文件夹") : error).foregroundStyle(Tone.dim).padding()
                    }
                    if mode == .files { navigableList(List(selection: $selection) { fileRows }) }
                    else { navigableList(List(selection: directorySelection) { fileRows }) }
                    Spacer(minLength: 0)
                }
            }
            Divider()
            HStack {
                Text(footerText).font(captionFont).foregroundStyle(Tone.dim).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("取消", action: cancel).keyboardShortcut(.cancelAction)
                if mode == .files {
                    Button("添加当前文件夹") { apply([folder]) }
                        .buttonStyle(.borderedProminent).tint(Tone.glacier)
                        .disabled(loading || !error.isEmpty || editing)
                }
                Button(mode == .files ? "添加" : "选择") {
                    apply(mode == .files ? chosenItems : [selection.first ?? folder])
                }.buttonStyle(.borderedProminent).tint(Tone.glacier)
                    .disabled(loading || !error.isEmpty || editing || (mode == .files && chosenItems.isEmpty))
            }.padding(12)
        }
        .frame(width: 640, height: 418).foregroundStyle(Tone.text)
        .font(mode == .files ? Type.ui(13) : nil)
        .background {
            if translucent {
                LinearGradient(colors: [Tone.depth.opacity(0.64), Tone.abyss.opacity(0.73)], startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                LinearGradient(colors: [Tone.depth, Tone.abyss], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            let token = revision
            loading = true
            DispatchQueue.global(qos: .userInitiated).async {
                var url = URL(fileURLWithPath: initial)
                while url.path != "/" && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true { url = url.deletingLastPathComponent() }
                let start = url
                DispatchQueue.main.async { if revision == token { open(start, record: false) } }
            }
        }
    }
}
