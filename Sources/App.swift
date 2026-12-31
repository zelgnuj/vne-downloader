import SwiftUI
import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

@main
enum Main {
    static func main() {
        Trash.handleCommandLine()
        Mode.migrate()
        VnEDownloaderApp.main()
    }
}

struct VnEDownloaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Window("VnE Downloader", id: "main") {
            ContentView(queue: AppDelegate.queue, tools: AppDelegate.tools, updater: AppDelegate.updater).frame(minWidth: 860, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1040, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Kiểm tra cập nhật…") { Task { await AppDelegate.updater.check(userInitiated: true) } }
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let queue = JobQueue()
    static let tools = Tools()
    static let updater = Updater(queue: queue, tools: tools)
    func applicationDidFinishLaunching(_ n: Notification) {
        Task { await Self.updater.launch(); await Self.updater.watch() }
        Self.queue.onIdle = { if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        let q = Self.queue
        guard q.active > 0 else { return .terminateNow }
        let a = NSAlert()
        a.messageText = "Còn \(q.active) việc chưa xong"
        a.informativeText = "Thoát sẽ dừng chúng. Tải lại cùng link sẽ tiếp tục từ phần đã có."
        a.addButton(withTitle: "Ở lại")
        a.addButton(withTitle: "Dừng và thoát")
        guard a.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        q.cancelAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

struct ContentView: View {
    @ObservedObject var queue: JobQueue
    @ObservedObject var tools: Tools
    @ObservedObject var updater: Updater
    @AppStorage("tab") private var tab = 0
    @AppStorage("limit") private var limit = 2
    @StateObject private var preview = CommandPreview()
    var body: some View {
        VStack(spacing: 0) {
        BrandHeader(tab: $tab)
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                SetupBanner(tools: tools, updater: updater)
                if tab == 0 { DownloadForm(queue: queue, preview: preview) } else { ConvertForm(queue: queue, preview: preview) }
            }
            .padding(.top, 14)
            .frame(width: 390)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            VStack(spacing: 0) {
                QueueView(queue: queue, preview: preview, limit: $limit)
                Divider()
                UpdateBar(tools: tools, updater: updater)
            }
        }
        }
        .ignoresSafeArea(edges: .top)
        .tint(Brand.accent)
        .toggleStyle(BrandCheckbox())
        .onChange(of: limit, initial: true) { queue.limit = limit }
    }
}

/// Chỉ hiện khi đang cài công cụ lần đầu hoặc cài lỗi.
struct SetupBanner: View {
    @ObservedObject var tools: Tools
    let updater: Updater
    var body: some View {
        switch tools.state {
        case .installing:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Đang cài công cụ tải lần đầu, khoảng nửa phút. Link bạn thêm sẽ tự chạy sau đó.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.font(.callout).padding(.horizontal, 14).padding(.bottom, 10)
        case .failed(let why):
            HStack(spacing: 10) {
                Label("Chưa cài được công cụ tải. \(why)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Thử lại") { Task { await updater.launch() } }.controlSize(.small)
            }.font(.callout).padding(.horizontal, 14).padding(.bottom, 10)
        default: EmptyView()
        }
    }
}

struct UpdateBar: View {
    @ObservedObject var tools: Tools
    @ObservedObject var updater: Updater
    private var text: String {
        if let m = tools.activity ?? updater.message { return m }
        let v = ["yt-dlp", "gallery-dl", "ffmpeg"].compactMap { n in tools.versions[n].map { "\(n) \($0)" } }
        return (["VnE Downloader \(Updater.currentVersion)"] + v).joined(separator: " · ")
    }
    var body: some View {
        HStack {
            Text(text).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
            Spacer()
            if updater.message != nil { ProgressView().controlSize(.small) }
            Button("Kiểm tra cập nhật") { Task { await updater.check(userInitiated: true) } }
                .controlSize(.small).disabled(updater.message != nil || tools.isBusy)
        }
        .font(.callout).padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Tải về

struct DownloadForm: View {
    @ObservedObject var queue: JobQueue
    let preview: CommandPreview
    @AppStorage("mode") private var mode: Mode = .yt264
    @AppStorage("folder") private var folder = NSHomeDirectory() + "/Downloads"
    @AppStorage("maxHeight") private var maxHeight = 0
    @AppStorage("browserCookies") private var browserCookies = false
    @AppStorage("browser") private var browser = "chrome"
    @AppStorage("exactCut") private var exactCut = false
    @AppStorage("photosOnly") private var photosOnly = false
    @AppStorage("namePreset") private var namePreset = NameStyle.Preset.channelID
    @AppStorage("nameCustom") private var nameCustom = "{ngày} {tiêu đề} [{id}]"
    @AppStorage("nameLetters") private var nameLetters = NameStyle.Letters.underscore
    @AppStorage("nameLength") private var nameLength = 80
    @State private var cuts: [CutInput] = []
    @State private var playlist = false
    @State private var extra = ""
    @State private var text = ""

    private var urls: [String] { extractURLs(text) }
    private var activeCuts: [CutInput] { mode.hasSections ? cuts : [] }
    private var ready: Bool { !urls.isEmpty && activeCuts.allSatisfy { $0.section != nil } }
    private var jobCount: Int { urls.count * max(1, activeCuts.count) }
    private var buttonTitle: String {
        if !activeCuts.isEmpty { return "Tải \(jobCount) đoạn" }
        return urls.count > 1 ? "Tải \(urls.count) link" : "Tải về"
    }
    private var hint: Mode? { urls.lazy.compactMap { Mode.suggestion(for: $0, current: mode) }.first }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Lưu vào").font(.headline)
                        Button { if let p = pickFolder(folder) { folder = p } } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "folder.fill").foregroundStyle(Brand.accent)
                                Text((folder as NSString).abbreviatingWithTildeInPath)
                                    .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 8)
                                Text("Đổi…").foregroundStyle(Brand.accent)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain).help(folder)
                        .accessibilityLabel("Thư mục lưu: \(folder). Bấm để đổi")
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Link").font(.headline)
                            Spacer()
                            Button("Dán", systemImage: "doc.on.clipboard") { paste() }
                                .controlSize(.small)
                        }
                        TextEditor(text: $text)
                            .font(.system(.body, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(6).frame(height: 84)
                            .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
                            .overlay(alignment: .topLeading) {
                                if text.isEmpty {
                                    Text("Mỗi dòng một link: YouTube, Facebook, Instagram, TikTok, X…").foregroundStyle(.tertiary)
                                        .padding(.leading, 12).padding(.top, 7).allowsHitTesting(false)
                                }
                            }
                            .accessibilityLabel("Danh sách link")
                        if let hint {
                            HStack {
                                Text("Link này hợp với “\(hint.title)” hơn.").font(.callout)
                                Spacer()
                                Button("Đổi") { mode = hint }.controlSize(.small)
                            }.foregroundStyle(.orange)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Kiểu tải").font(.headline)
                        VStack(spacing: 2) { ForEach(Mode.allCases) { ModeRow(mode: $0, selection: $mode) } }
                    }

                    if mode.hasSections {
                        SectionEditor(cuts: $cuts, exactCut: $exactCut, canBeExact: mode != .ytmp3, manyLinks: urls.count > 1)
                    }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Tuỳ chọn").font(.headline)
                            if mode.hasQuality {
                                Picker("Độ phân giải tối đa", selection: $maxHeight) {
                                    Text("Cao nhất").tag(0)
                                    ForEach([2160, 1440, 1080, 720], id: \.self) { Text("\(String($0))p").tag($0) }
                                }
                            }
                            if mode.hasPlaylist {
                                Toggle("Tải cả playlist nếu link có kèm", isOn: $playlist).disabled(!cuts.isEmpty)
                            }
                            if mode.hasCookieToggle { Toggle("Dùng đăng nhập của trình duyệt", isOn: $browserCookies) }
                            if mode == .gdl { Toggle("Chỉ lấy ảnh, bỏ video", isOn: $photosOnly) }
                            if mode.hasCookieToggle && !browserCookies && urls.contains(where: Mode.needsLogin) {
                                if BrowserAccess.check(browser) == .blocked {
                                    HStack {
                                        Text("macOS chưa cho app đọc \(BrowserAccess.name(browser)), nên chỉ tải được bài công khai.")
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer()
                                        Button("Cấp quyền…") { BrowserAccess.openSettings() }.controlSize(.small)
                                    }.font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Text(urls.contains { $0.contains("facebook.com/groups/") } ? "Bài trong nhóm kín cần tài khoản đã vào nhóm. App tự dùng đăng nhập bên dưới." : "Link Facebook, Instagram tự dùng đăng nhập bên dưới.").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            if !mode.hasCookieToggle || browserCookies || urls.contains(where: Mode.needsLogin) {
                                Picker("Lấy đăng nhập từ", selection: $browser) {
                                    Text("Chrome").tag("chrome")
                                    Text("Safari").tag("safari")
                                    Text("Firefox").tag("firefox")
                                    Text("Edge").tag("edge")
                                    Text("Brave").tag("brave")
                                    ForEach(ExtraBrowser.all) { Text($0.name).tag($0.id) }
                                    Divider()
                                    Text("Không dùng").tag("")
                                }
                            }
                            Text("Tham số thêm").padding(.top, 2)
                            TextField("Tham số thêm", text: $extra, prompt: Text(mode.usesYtDlp ? "Ví dụ: --write-subs" : "Ví dụ: --range 1-20"))
                                .font(.system(.body, design: .monospaced)).textFieldStyle(.roundedBorder)
                                .help("Nối thẳng vào sau lệnh, giống khi gõ trong Terminal")
                        }
                }
                .padding(.horizontal, 14).padding(.bottom, 14)
            }
            Divider()
            VStack(spacing: 10) {
                NameRow(style: nameStyle, preset: $namePreset, custom: $nameCustom, letters: $nameLetters, length: $nameLength)
                Button { start(urls); text = ""; cuts = [] } label: {
                    Text(buttonTitle).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(Brand.red).controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!ready)
            }.padding(14)
        }
        .task(id: previewRequest) { await preview.show(previewRequest) }
    }

    private func paste() {
        let new = extractURLs(NSPasteboard.general.string(forType: .string) ?? "").filter { !urls.contains($0) }
        guard !new.isEmpty else { NSSound.beep(); return }
        text = (urls + new).joined(separator: "\n") + "\n"
    }
    private var nameStyle: NameStyle { .init(preset: namePreset, custom: nameCustom, letters: nameLetters, titleLength: nameLength) }
    private func job(_ url: String, _ section: Section?) -> Job {
        Job.download(mode, url: url, folder: folder, options: DownloadOptions(
            maxHeight: maxHeight, playlist: playlist, browserCookies: browserCookies, browser: browser,
            section: section, exactCut: exactCut, photosOnly: photosOnly, name: nameStyle, extra: extra))
    }
    /// Lệnh của link và đoạn đầu tiên; các lượt còn lại chỉ khác link hoặc mốc thời gian.
    private var previewRequest: CommandPreview.Request {
        CommandPreview.Request(job(urls.first ?? "LINK", activeCuts.first?.section),
                               note: jobCount > 1 ? "Lượt 1 trong \(jobCount), các lượt sau tương tự" : "")
    }
    private func start(_ urls: [String]) {
        let sections: [Section?] = activeCuts.isEmpty ? [nil] : activeCuts.map(\.section)
        queue.add(urls.flatMap { url in sections.map { job(url, $0) } }.reversed())
    }
}

struct CutInput: Identifiable {
    let id = UUID()
    var from = "", to = ""
    var section: Section? { Section.parse(from: from, to: to) }
    var isBlank: Bool { (from + to).trimmingCharacters(in: .whitespaces).isEmpty }
}

struct SectionEditor: View {
    @Binding var cuts: [CutInput]
    @Binding var exactCut: Bool
    let canBeExact: Bool
    let manyLinks: Bool

    /// Tìm đoạn theo id, không theo vị trí: ô đang có con trỏ còn đọc lại giá trị một lần sau khi đoạn bị xoá,
    /// nếu dùng ForEach($cuts) thì lần đọc đó vượt quá mảng và app văng.
    private func field(_ id: UUID, _ part: WritableKeyPath<CutInput, String>) -> Binding<String> {
        Binding { cuts.first { $0.id == id }?[keyPath: part] ?? "" }
        set: { v in if let i = cuts.firstIndex(where: { $0.id == id }) { cuts[i][keyPath: part] = v } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Chỉ tải một đoạn").font(.headline)
                Spacer()
                Button(cuts.isEmpty ? "Chọn đoạn" : "Thêm đoạn", systemImage: "plus") { cuts.append(.init()) }.controlSize(.small)
            }
            ForEach(cuts) { cut in
                HStack(spacing: 8) {
                    TextField("Từ", text: field(cut.id, \.from), prompt: Text("Từ đầu"))
                    Text("đến").foregroundStyle(.secondary)
                    TextField("Đến", text: field(cut.id, \.to), prompt: Text("Tới hết"))
                    Button { cuts.removeAll { $0.id == cut.id } } label: { Image(systemName: "xmark").frame(width: 20, height: 20).contentShape(.rect) }
                        .buttonStyle(.borderless).help("Bỏ đoạn này").accessibilityLabel("Bỏ đoạn này")
                }
                .textFieldStyle(.roundedBorder).monospacedDigit()
                if !cut.isBlank && cut.section == nil {
                    Text("Nhập dạng 1:23 hoặc 1:02:03, mốc sau phải lớn hơn mốc đầu.").font(.caption).foregroundStyle(.red)
                }
            }
            if !cuts.isEmpty {
                if canBeExact {
                    Toggle("Cắt chính xác từng khung hình", isOn: $exactCut)
                    Text(exactCut ? "Mã hoá lại thành H.264 nên chậm hơn." : "Giữ nguyên chất lượng gốc, điểm đầu có thể sớm hơn vài giây.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if manyLinks { Text("Các đoạn này áp dụng cho mọi link.").font(.caption).foregroundStyle(.orange) }
            }
        }
    }
}

struct ModeRow: View {
    let mode: Mode
    @Binding var selection: Mode
    @State private var hover = false
    var body: some View {
        let on = selection == mode
        Button { selection = mode } label: {
            HStack(spacing: 10) {
                Image(systemName: mode.icon).frame(width: 24).font(.title3)
                    .foregroundStyle(on ? Brand.accent : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    HStack {
                        Text(mode.title).fontWeight(on ? .semibold : .regular)
                        Spacer()
                        Text(mode.rawValue).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    if on { Text(mode.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(on ? Brand.accent.opacity(0.14) : hover ? Color.primary.opacity(0.05) : .clear, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(mode.detail)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Chuyển H.264

struct ConvertForm: View {
    @ObservedObject var queue: JobQueue
    let preview: CommandPreview
    @State private var folder: String?
    @State private var recursive = false
    @State private var onlyVP9 = false
    @AppStorage("trashOriginals") private var trashOriginals = false
    @State private var confirming = false
    @State private var targeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 8) {
                    Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Thả video hoặc thư mục vào đây")
                    Button("Chọn…") { pick() }
                }
                .frame(maxWidth: .infinity).frame(height: 150)
                .background(targeted ? Brand.accent.opacity(0.12) : Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(targeted ? Brand.accent : Color(nsColor: .separatorColor), style: .init(lineWidth: 1.5, dash: [6])))
                .dropDestination(for: URL.self) { items, _ in accept(items); return true } isTargeted: { targeted = $0 }
                Text("Video lẻ chuyển ngay, ra file _encoded.mp4 cạnh bản gốc.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Xoá file gốc sau khi chuyển", isOn: $trashOriginals)
                    Text(trashOriginals
                         ? "Bản gốc vào Thùng rác khi bản mới khớp thời lượng và số luồng hình, tiếng. Nút → H.264 ở hàng đợi cũng theo cài đặt này."
                         : "Bản gốc được giữ nguyên.")
                        .font(.callout).foregroundStyle(trashOriginals ? .orange : .secondary).fixedSize(horizontal: false, vertical: true)
                }

                if let folder {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Cả thư mục").font(.headline)
                        Label((folder as NSString).abbreviatingWithTildeInPath, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                        Toggle("Gồm cả thư mục con", isOn: $recursive)
                        Toggle("Chỉ video VP9", isOn: $onlyVP9)
                        HStack {
                            Button("Chạy thử") { run(folder, dry: true) }
                                .help("Chỉ liệt kê file sẽ được chuyển, không thay đổi gì")
                            Button("Chuyển thư mục") { if trashOriginals { confirming = true } else { run(folder, dry: false) } }
                                .buttonStyle(.borderedProminent).tint(Brand.red)
                        }.padding(.top, 4)
                    }
                    .confirmationDialog("Chuyển và đưa vào Thùng rác các bản gốc trong “\((folder as NSString).lastPathComponent)”\(recursive ? " và các thư mục con" : "")?", isPresented: $confirming) {
                        Button("Chuyển và xoá bản gốc", role: .destructive) { run(folder, dry: false) }
                        Button("Huỷ", role: .cancel) {}
                    }
                }
            }.padding(.horizontal, 14).padding(.bottom, 14)
        }
        .task(id: previewRequest) { await preview.show(previewRequest) }
    }

    private var previewRequest: CommandPreview.Request {
        .init(.convert(file: CommandPreview.sample, trashOriginal: trashOriginals),
              note: folder == nil ? "Chạy cho từng video thả vào" : "Chạy cho từng video. Trong thư mục, hình đã là H.264 thì được giữ nguyên")
    }
    private func run(_ f: String, dry: Bool) {
        queue.add([.batch(folder: f, recursive: recursive, onlyVP9: onlyVP9, deleteOriginals: trashOriginals, dryRun: dry)])
    }
    private func accept(_ urls: [URL]) {
        var files: [Job] = []
        for u in urls where u.isFileURL {
            if u.hasDirectoryPath { folder = u.path } else { files.append(.convert(file: u.path, trashOriginal: trashOriginals)) }
        }
        if !files.isEmpty { queue.add(files.reversed()) }
    }
    private func pick() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = true; p.allowsMultipleSelection = true
        p.allowedContentTypes = [.movie, .folder]
        if p.runModal() == .OK { accept(p.urls) }
    }
}

// MARK: - Hàng đợi

struct QueueView: View {
    @ObservedObject var queue: JobQueue
    let preview: CommandPreview
    @Binding var limit: Int
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(queue.active > 0 ? "Còn \(queue.active) việc" : "Hàng đợi").font(.headline)
                Spacer()
                Stepper("Chạy cùng lúc: \(limit)", value: $limit, in: 1...6)
                Button("Dọn mục đã xong") { queue.clearFinished() }
                    .disabled(queue.jobs.allSatisfy(\.isActive))
            }.padding(14)
            Divider()
            ZStack(alignment: .topLeading) {
                CodeBackdrop(preview: preview)
                if queue.jobs.isEmpty {
                    Label("Chưa có gì. Dán link ở bên trái rồi bấm Tải về (⌘↩).", systemImage: "arrow.down.circle")
                        .foregroundStyle(.secondary).padding(14)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            // Nền đặc để chữ của hàng không lẫn với lệnh phía sau.
                            ForEach(queue.jobs) { JobRow(job: $0, queue: queue).background(Color(nsColor: .textBackgroundColor)); Divider() }
                        }
                    }
                }
            }
            .contextMenu {
                Button("Sao chép lệnh") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(preview.lines.map(\.plain).joined(separator: "\n"), forType: .string)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct JobRow: View {
    @ObservedObject var job: Job
    let queue: JobQueue
    @State private var showLog = false
    @State private var showLogin = false
    @AppStorage("trashOriginals") private var trashOriginals = false

    private var statusColor: Color {
        switch job.state { case .failed: .red; case .done: .green; default: .secondary }
    }
    private var canConvert: Bool {
        guard job.state == .done, case .download(let m, _) = job.kind, m != .yt264, m != .ytpr, job.files.count == 1,
              FileManager.default.fileExists(atPath: job.files[0]) else { return false }
        return UTType(filenameExtension: (job.files[0] as NSString).pathExtension)?.conforms(to: .audiovisualContent) == true && m != .ytmp3
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                draggableThumb
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(job.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(job.title)
                        Text(job.badge).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.quaternary, in: .rect(cornerRadius: 4)).fixedSize()
                        if let s = job.section {
                            Label(s.label, systemImage: "scissors").font(.caption).foregroundStyle(.secondary).fixedSize()
                        }
                    }
                    if job.state == .running {
                        if let p = job.progress { ProgressView(value: p).tint(Brand.accent) } else { ProgressView().progressViewStyle(.linear).tint(Brand.accent) }
                    }
                    HStack {
                        Text(job.status).foregroundStyle(statusColor).lineLimit(2).help(job.status)
                        Spacer()
                        Text(job.speed).foregroundStyle(.secondary).monospacedDigit()
                    }.font(.callout)
                }
                actions
            }
            if showLog { LogView(lines: job.log) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    @ViewBuilder private var draggableThumb: some View {
        let t = Thumb(path: job.state == .done ? job.files.first : nil, running: job.state == .running)
        if job.state == .done, let f = job.files.first {
            t.onDrag { NSItemProvider(contentsOf: URL(fileURLWithPath: f)) ?? NSItemProvider() }
                .onTapGesture(count: 2) { NSWorkspace.shared.open(URL(fileURLWithPath: f)) }
                .help("Kéo sang Premiere hoặc After Effects, bấm đúp để mở")
        } else { t }
    }

    private var actions: some View {
        HStack(spacing: 4) {
            if canConvert {
                Button("→ H.264") { queue.add([.convert(file: job.files[0], trashOriginal: trashOriginals)]) }
                    .controlSize(.small).help(trashOriginals ? "Chuyển H.264 rồi đưa bản gốc vào Thùng rác" : "Chuyển H.264, giữ bản gốc")
            }
            if !job.files.isEmpty {
                icon("magnifyingglass", "Hiện trong Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(job.files.map { URL(fileURLWithPath: $0) })
                }
            }
            if job.state == .failed, let issue = job.login {
                Button("Cách xử lý…") { showLogin = true }.controlSize(.small)
                    .popover(isPresented: $showLogin, arrowEdge: .bottom) { LoginHelp(issue: issue, job: job, queue: queue) }
            }
            if job.state == .failed || job.state == .cancelled { icon("arrow.clockwise", "Thử lại") { queue.retry(job) } }
            icon(showLog ? "text.alignleft" : "text.justify.left", "Nhật ký") { showLog.toggle() }
            if job.isActive { icon("stop.fill", "Dừng") { job.cancel() } }
            else { icon("xmark", "Bỏ khỏi danh sách (không xoá file)") { queue.remove(job) } }
        }
    }
    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).frame(width: 22, height: 22).contentShape(.rect) }
            .buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }
}

/// Hướng dẫn khi bài cần đăng nhập, kèm nút làm ngay được.
struct LoginHelp: View {
    let issue: LoginIssue
    let job: Job
    let queue: JobQueue
    @AppStorage("browser") private var browser = "chrome"
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(issue.summary).font(.headline).fixedSize(horizontal: false, vertical: true)
            if let s = issue.suggestion {
                VStack(alignment: .leading, spacing: 6) {
                    if issue.cause != .unused {
                        Text("\(BrowserAccess.name(s)) trên máy này đang đăng nhập \(issue.site).").fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Dùng \(BrowserAccess.name(s)) và thử lại") {
                        browser = s; dismiss(); queue.retry(job, browser: s)
                    }.buttonStyle(.borderedProminent).tint(Brand.red)
                }
                if issue.cause != .unused { Text("Hoặc:").foregroundStyle(.secondary) }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(issue.steps.enumerated()), id: \.offset) { n, step in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(n + 1).").foregroundStyle(.secondary).monospacedDigit()
                        Text(step).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                if issue.cause == .blocked {
                    Button("Cấp quyền…") { BrowserAccess.openSettings() }.help("Mở Cài đặt hệ thống, mục Quyền truy cập toàn bộ ổ đĩa")
                }
                if issue.canOpen { Button("Mở link trong \(BrowserAccess.name(issue.browser))") { issue.open() } }
                Button("Sao chép link") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(issue.url, forType: .string)
                }
            }.controlSize(.small)
        }
        .padding(16).frame(width: 360, alignment: .leading)
    }
}

struct LogView: View {
    let lines: [String]
    var body: some View {
        ScrollView {
            Text(lines.isEmpty ? "Chưa có nhật ký" : lines.joined(separator: "\n"))
                .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
        }
        .defaultScrollAnchor(.bottom).frame(height: 180)
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 6))
    }
}

struct Thumb: View {
    let path: String?
    let running: Bool
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(.quaternary)
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            else { Image(systemName: running ? "arrow.down" : "doc").foregroundStyle(.secondary) }
        }
        .frame(width: 72, height: 42).clipShape(.rect(cornerRadius: 5))
        .task(id: path) {
            image = nil
            guard let path else { return }
            let r = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: .init(width: 72, height: 42), scale: 2, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: r).nsImage
        }
    }
}

@MainActor func pickFolder(_ start: String) -> String? {
    let p = NSOpenPanel()
    p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
    p.directoryURL = URL(fileURLWithPath: start)
    return p.runModal() == .OK ? p.url?.path : nil
}
