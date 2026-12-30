import Foundation
import Combine
import Darwin

// MARK: - Chế độ tải: mỗi mục ứng với đúng một hàm trong Resources/commands.zsh

enum Mode: String, CaseIterable, Identifiable {
    case ytpr, yt264, yt, ytmp3, gdl
    var id: String { rawValue }
    var function: String { "_lam_" + rawValue }

    var title: String {
        switch self {
        case .yt264: "H.264 nhanh (tới 1080p)"
        case .yt: "Video gốc nét nhất"
        case .ytpr: "Nét nhất cho Premiere"
        case .ytmp3: "Chỉ âm thanh MP3"
        case .gdl: "Ảnh / bộ sưu tập"
        }
    }
    var detail: String {
        switch self {
        case .yt264: "Kéo thẳng vào Premiere, không phải chờ encode."
        case .yt: "Giữ nguyên file, không encode. Có thể ra VP9/AV1."
        case .ytpr: "Ví dụ YouTube 4K. Chỉ encode khi Premiere không đọc được."
        case .ytmp3: "Tách tiếng, chất lượng VBR cao nhất."
        case .gdl: "X, Instagram, album, trang cá nhân, web ảnh."
        }
    }
    var icon: String {
        switch self {
        case .yt264: "film"
        case .yt: "sparkles.tv"
        case .ytpr: "film.stack"
        case .ytmp3: "waveform"
        case .gdl: "photo.stack"
        }
    }
    var usesYtDlp: Bool { self != .gdl }
    var hasQuality: Bool { [.yt, .yt264, .ytpr].contains(self) }
    var hasPlaylist: Bool { [.yt, .yt264, .ytpr, .ytmp3].contains(self) }
    var hasCookieToggle: Bool { [.yt, .yt264, .ytpr].contains(self) }
    var hasSections: Bool { usesYtDlp }

    static func host(_ url: String, in domains: [String]) -> Bool {
        let host = (URL(string: url)?.host ?? "").lowercased()
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }
    /// Facebook, Instagram: hầu như luôn cần đăng nhập.
    static func needsLogin(_ url: String) -> Bool { host(url, in: ["facebook.com", "fb.watch", "instagram.com"]) }

    /// Gợi ý khi link và kiểu tải không hợp nhau.
    static func suggestion(for url: String, current: Mode) -> Mode? {
        if current == .yt264 && needsLogin(url) { return .ytpr }   // nhiều bản không ghi codec nên bộ lọc H.264 bỏ sót
        if current == .gdl && host(url, in: ["youtube.com", "youtu.be"]) { return .ytpr }
        return nil
    }

    /// Kiểu tải của các bản trước, đã gộp.
    static func migrate(_ d: UserDefaults = .standard) {
        switch d.string(forKey: "mode") {
        case "ytfb": d.set(Mode.ytpr.rawValue, forKey: "mode")
        case "img": d.set(Mode.gdl.rawValue, forKey: "mode"); d.set(true, forKey: "photosOnly")
        case "dl": d.set(Mode.gdl.rawValue, forKey: "mode")
        default: break
        }
    }
}

struct DownloadOptions {
    var maxHeight = 0            // 0 = cao nhất
    var playlist = false
    var browserCookies = false
    var browser = "chrome"       // rỗng = không dùng đăng nhập
    var loginAlways = false      // riêng một mục: dùng đăng nhập dù là trang nào
    var section: Section?
    var exactCut = false
    var photosOnly = false       // chỉ dùng cho gdl
    var name = NameStyle()
    var extra = ""

    func arguments(for mode: Mode, url: String) -> [String] {
        var a: [String] = []
        if mode.hasQuality && maxHeight > 0 {
            let rest = [Mode.yt: ",ext", .ytpr: ",fps,hdr:SDR,vcodec:h264,ext"][mode] ?? ""
            a += ["-S", "res:\(maxHeight)" + rest]
        }
        // Mốc thời gian chỉ có nghĩa với một video, nên cắt đoạn thì không lấy playlist.
        if mode.hasPlaylist && (!playlist || section != nil) { a.append("--no-playlist") }
        let login = Mode.needsLogin(url)
        if mode.hasCookieToggle && (browserCookies || loginAlways || (login && BrowserAccess.check(browser) == .ok)) && !browser.isEmpty { a += ["--cookies-from-browser", ExtraBrowser.named(browser)?.spec ?? browser] }
        if mode.hasCookieToggle && login { a += ["--referer", "https://www.facebook.com/"] }
        if mode.hasSections, let section {
            a += ["--download-sections", section.argument]
            // Tiếng WebM chỉ cắt được ở mốc cách nhau ~10 giây; M4A cắt đúng chỗ.
            if mode == .ytmp3 { a += ["-f", "ba[ext=m4a]/ba/b"] }
            if exactCut && mode != .ytmp3 {
                // ytpr thêm "-f mp4": trang chỉ có WebM không chứa được H.264; bước sau sẽ đổi vỏ thành .mp4.
                a += ["--force-keyframes-at-cuts", "--merge-output-format", "mp4",
                      "--downloader-args", "ffmpeg_o:-c:v libx264 -preset veryfast -crf 18 -pix_fmt yuv420p -c:a aac -b:a 192k" + (mode == .ytpr ? " -f mp4" : "")]
            }
        }
        a += splitArguments(extra)
        return a
    }
}

/// Một đoạn của video, tính bằng giây. `end == nil` là tới hết video.
struct Section: Equatable {
    var start: Double
    var end: Double?

    var argument: String { "*\(Self.number(start))-\(end.map(Self.number) ?? "inf")" }
    var label: String { "\(Self.clock(start)) – \(end.map(Self.clock) ?? "hết")" }
    /// Gắn vào tên file để các đoạn của cùng video không ghi đè nhau.
    var suffix: String { "_" + (Self.clock(start) + "-" + (end.map(Self.clock) ?? "het")).replacingOccurrences(of: ":", with: ".") }

    static func number(_ t: Double) -> String { t == t.rounded() ? String(Int(t)) : String(format: "%.3f", t) }
    static func clock(_ t: Double) -> String {
        let whole = Int(t), ms = Int(((t - Double(whole)) * 1000).rounded())
        let base = whole >= 3600 ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
                                 : String(format: "%d:%02d", whole / 60, whole % 60)
        return ms > 0 ? base + String(format: "_%03d", ms) : base
    }

    /// "83", "1:23", "1:02:03.5" → giây.
    static func seconds(_ s: String) -> Double? {
        let parts = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var total = 0.0
        for (i, p) in parts.enumerated() {
            guard !p.isEmpty, p.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let v = Double(p) else { return nil }
            if i > 0 && v >= 60 { return nil }
            total = total * 60 + v
        }
        return total
    }

    /// Ô "Từ" trống = từ đầu, ô "Đến" trống = tới hết. nil = nhập sai.
    static func parse(from: String, to: String) -> Section? {
        func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !(blank(from) && blank(to)) else { return nil }
        guard let a = blank(from) ? 0 : seconds(from) else { return nil }
        if blank(to) { return Section(start: a, end: nil) }
        guard let b = seconds(to), b > a else { return nil }
        return Section(start: a, end: b)
    }
}

/// Tách tham số kiểu shell (hiểu nháy đơn, nháy kép, \) mà không thực thi gì.
func splitArguments(_ s: String) -> [String] {
    var out: [String] = [], cur = "", has = false, quote: Character? = nil, escaped = false
    for c in s {
        if escaped { cur.append(c); escaped = false; continue }
        if c == "\\" && quote != "'" { escaped = true; has = true; continue }
        if let q = quote { if c == q { quote = nil } else { cur.append(c) }; continue }
        if c == "'" || c == "\"" { quote = c; has = true; continue }
        if c.isWhitespace { if has { out.append(cur); cur = ""; has = false }; continue }
        cur.append(c); has = true
    }
    if has { out.append(cur) }
    return out
}

func extractURLs(_ text: String) -> [String] {
    var seen = Set<String>()
    return text.components(separatedBy: .whitespacesAndNewlines)
        .filter { ($0.hasPrefix("http://") || $0.hasPrefix("https://")) && URL(string: $0)?.host != nil }
        .filter { seen.insert($0).inserted }
}

// MARK: - Shell

enum Shell {
    static let script = """
    source "$LAM_RESOURCES/commands.zsh" || exit 1
    cd -- "$1" || exit 1
    fn="$2"; shift 2
    "$fn" "$@"
    """

    static func process(_ script: String, _ args: [String], environment extra: [String: String] = [:]) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-f", "-c", script, "VnEDownloader"] + args
        p.environment = Tools.environment.merging(extra) { $1 }
        p.standardInput = FileHandle.nullDevice
        return p
    }

    static func descendants(of pid: pid_t) -> [pid_t] {
        var buf = [pid_t](repeating: 0, count: 512)
        let n = proc_listchildpids(pid, &buf, Int32(buf.count * MemoryLayout<pid_t>.size))
        guard n > 0 else { return [] }
        let kids = buf.prefix(Int(n)).filter { $0 > 0 }
        return kids + kids.flatMap(descendants)
    }
}

// MARK: - Job

@MainActor
final class Job: ObservableObject, Identifiable {
    enum Kind {
        case download(Mode, url: String)
        case convert(file: String)
        case batch(folder: String, dryRun: Bool)
    }
    enum State { case waiting, running, done, failed, cancelled }

    let id = UUID()
    let kind: Kind
    let folder: String
    let function: String
    private(set) var arguments: [String]
    private var options: DownloadOptions?
    var section: Section?
    var environment: [String: String] = [:]
    private var browser = ""

    @Published var state: State = .waiting
    @Published var progress: Double?
    @Published var status = "Đang chờ"
    @Published var speed = ""
    @Published var files: [String] = []
    @Published var log: [String] = []
    @Published var login: LoginIssue?          // cần đăng nhập: lý do và cách xử lý
    var needsAccess: Bool { login?.cause == .blocked }

    var onFinish: (() -> Void)?
    private var process: Process?
    private var candidates: [String] = []
    private var lastError: String?
    private var lastLineWasProgress = false
    private var parts = 1, part = 0
    private var item = ""
    private var duration = 0.0
    private var counts: [String: Int] = [:]
    private var pathFile: URL?
    private var cancelRequested = false
    private var originalNote = ""
    private var converting = false          // ytpr: đã tải xong, đang chuyển H.264
    private var converted: [String] = []

    init(kind: Kind, folder: String, function: String, arguments: [String]) {
        self.kind = kind; self.folder = folder; self.function = function; self.arguments = arguments
    }

    static func download(_ mode: Mode, url: String, folder: String, options: DownloadOptions) -> Job {
        let url = Link.normalize(url)
        let j = Job(kind: .download(mode, url: url), folder: folder, function: mode.function,
                    arguments: [url] + options.arguments(for: mode, url: url))
        j.section = mode.hasSections ? options.section : nil
        j.options = options
        // Không đọc được đăng nhập thì vẫn thử tải: nhiều bài công khai không cần. Người dùng tự bật đăng nhập thì giữ nguyên để báo lỗi rõ.
        let usable = !mode.hasCookieToggle && BrowserAccess.check(options.browser) == .ok
        j.browser = options.browser
        let extra = ExtraBrowser.named(options.browser)
        j.environment = ["LAM_BROWSER": usable ? extra?.spec ?? options.browser : "", "LAM_KEYCHAIN": extra?.keychain ?? "",
                         "LAM_LOGIN_ALL": options.loginAlways ? "1" : "", "LAM_SUFFIX": j.section?.suffix ?? "",
                         "LAM_PHOTOS_ONLY": options.photosOnly ? "1" : "",
                         "LAM_NAME": options.name.ytDlp(), "LAM_GDL_NAME": options.name.galleryDl(url: url),
                         "LAM_LETTERS": options.name.letters.rawValue]
        return j
    }
    static func convert(file: String, trashOriginal: Bool) -> Job {
        Job(kind: .convert(file: file), folder: (file as NSString).deletingLastPathComponent,
            function: trashOriginal ? "ff264_trash" : "ff264", arguments: [file])
    }
    static func batch(folder: String, recursive: Bool, onlyVP9: Bool, deleteOriginals: Bool, dryRun: Bool) -> Job {
        var a: [String] = []
        if recursive { a.append("-r") }
        if dryRun { a.append("-n") }
        if onlyVP9 { a.append("-v") }
        if !deleteOriginals { a.append("-k") }
        return Job(kind: .batch(folder: folder, dryRun: dryRun), folder: folder, function: "ff264_batch", arguments: a + [folder])
    }

    var isActive: Bool { state == .waiting || state == .running }
    var badge: String {
        switch kind {
        case .download(let m, _): m.rawValue
        case .convert: "ff264"
        case .batch: "ff264_batch"
        }
    }
    var title: String {
        switch kind {
        case .download(_, let url):
            guard let f = files.first else { return url }
            let name = (f as NSString).lastPathComponent
            return files.count > 1 ? "\(name)  +\(files.count - 1) file" : name
        case .convert(let f): return ((files.first ?? f) as NSString).lastPathComponent
        case .batch(let f, _): return (f as NSString).lastPathComponent + "/"
        }
    }

    func reset() {
        state = .waiting; progress = nil; status = "Đang chờ"; speed = ""; files = []; log = []
        candidates = []; lastError = nil; lastLineWasProgress = false
        parts = 1; part = 0; item = ""; duration = 0; counts = [:]; cancelRequested = false; originalNote = ""; converting = false; converted = []; login = nil
    }

    /// Tính lại lệnh khi thử lại: quyền đọc trình duyệt có thể đã đổi, hoặc dùng trình duyệt khác.
    func refresh(browser new: String? = nil) {
        guard case .download(let mode, let url) = kind, var o = options else { return }
        if let new { o.browser = new; o.loginAlways = true }
        let j = Job.download(mode, url: url, folder: folder, options: o)
        options = o; arguments = j.arguments; environment = j.environment; browser = j.browser
    }

    func start() {
        state = .running; status = "Đang bắt đầu…"
        var args = arguments
        if case .download(let mode, _) = kind, mode.usesYtDlp {
            let f = FileManager.default.temporaryDirectory.appendingPathComponent("vnedownloader-\(id.uuidString).txt")
            pathFile = f
            args += ["--newline", "--print-to-file", "after_move:filepath", f.path]
        }
        let p = Shell.process(Shell.script, [folder, function] + args, environment: environment)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let group = DispatchGroup()
        group.enter(); group.enter()
        let splitter = LineSplitter()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            let lines = data.isEmpty ? splitter.flush() : splitter.feed(data)
            if !lines.isEmpty {
                DispatchQueue.main.async { MainActor.assumeIsolated { lines.forEach { self?.consume($0) } } }
            }
            if data.isEmpty { h.readabilityHandler = nil; group.leave() }
        }
        p.terminationHandler = { _ in group.leave() }
        do { try p.run() } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            state = .failed; status = error.localizedDescription
            onFinish?(); return
        }
        process = p
        group.notify(queue: .main) { MainActor.assumeIsolated { self.finish(p.terminationStatus) } }
    }

    func cancel() {
        guard isActive else { return }
        if state == .waiting { state = .cancelled; status = "Đã huỷ"; onFinish?(); return }
        guard let p = process, p.isRunning else { return }
        cancelRequested = true
        status = "Đang dừng…"
        // Dừng cả cây tiến trình (yt-dlp, aria2c, ffmpeg), không chỉ zsh.
        for pid in [p.processIdentifier] + Shell.descendants(of: p.processIdentifier) { kill(pid, SIGTERM) }
    }

    // MARK: Đọc log

    private func consume(_ raw: String) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }
        let isProgress = parse(line)
        if isProgress && lastLineWasProgress && !log.isEmpty { log[log.count - 1] = line } else { log.append(line) }
        lastLineWasProgress = isProgress
        if log.count > 1500 { log.removeFirst(300) }
    }

    private func path(_ s: String) -> String {
        s.hasPrefix("/") ? s : ((folder as NSString).appendingPathComponent(s) as NSString).standardizingPath
    }
    private func add(_ s: String) {
        let p = path(s)
        if !candidates.contains(p) { candidates.append(p) }
    }
    private func setStatus(_ s: String) {
        if !cancelRequested { status = item.isEmpty ? s : "\(item) · \(s)" }
    }

    /// Trả về true nếu là dòng tiến độ.
    private func parse(_ line: String) -> Bool {
        if let m = line.firstMatch(of: /^\[download\]\s+([\d.]+)% of\s+~?\s*(\S+)(?:.*? at\s+(\S+))?(?:.*?ETA\s+(\S+))?/) {
            let raw = (Double(m.1) ?? 0) / 100
            // Phần đầu là hình (nặng), phần sau là tiếng (nhẹ).
            progress = parts > 1 ? (part <= 1 ? raw * 0.9 : 0.9 + raw * 0.1) : raw
            let rate = m.3.map(String.init) ?? ""
            speed = rate.contains("/s") ? rate : ""
            setStatus("Đang tải \(m.2)")
            return true
        }
        if let m = line.firstMatch(of: /^\[#\w+ .*?\((\d+)%\).*?DL:(\S+?)[\s\]]/) {
            progress = (Double(m.1) ?? 0) / 100
            speed = "\(m.2)/s"
            setStatus("Đang tải")
            return true
        }
        if let m = line.firstMatch(of: /time=(\d+):(\d+):([\d.]+).*?speed=\s*(\S+)/) {
            let t = (Double(m.1) ?? 0) * 3600 + (Double(m.2) ?? 0) * 60 + (Double(m.3) ?? 0)
            if duration > 0 { progress = min(1, t / duration) }
            speed = String(m.4)
            setStatus(section == nil || converting ? "Đang chuyển H.264" : "Đang tải đoạn")
            return true
        }
        if let m = line.firstMatch(of: /^Duration: (\d+):(\d+):([\d.]+)/) {
            duration = (Double(m.1) ?? 0) * 3600 + (Double(m.2) ?? 0) * 60 + (Double(m.3) ?? 0)
            if let section, !converting { duration = min(duration, section.end ?? duration) - section.start }
        } else if let m = line.firstMatch(of: /^\[download\] Downloading item (\d+) of (\d+)/) {
            item = "Mục \(m.1)/\(m.2)"; progress = nil; part = 0
        } else if let m = line.firstMatch(of: /Downloading \d+ format\(s\): (\S+)/) {
            parts = m.1.split(separator: "+").count; part = 0
        } else if let m = line.firstMatch(of: /^\[(\w+)\] Destination: (.+)$/) {
            part += 1; add(String(m.2))
            if m.1 == "ExtractAudio" { progress = nil; speed = ""; setStatus("Đang xuất MP3…") }
        } else if let m = line.firstMatch(of: /^\[Merger\] Merging formats into "(.+)"$/) {
            add(String(m.1)); progress = nil; speed = ""; setStatus("Đang ghép hình và tiếng…")
        } else if let m = line.firstMatch(of: /^\[download\] (.+) has already been downloaded/) {
            add(String(m.1))
        } else if let m = line.firstMatch(of: /^\[(encode|remux|audio)\] (.+)$/) {
            converting = true
            item = function == "ff264_batch" ? (String(m.2) as NSString).lastPathComponent : ""
            progress = nil; speed = ""; duration = 0; setStatus("Đang chuyển H.264")
        } else if let m = line.firstMatch(of: /^-> (\/.+)$/) {
            add(String(m.1)); converted.append(String(m.1))
        } else if let m = line.firstMatch(of: /^(Planned|Converted|Originals deleted|Originals kept|Skipped|Failed):\s+(\d+)$/) {
            counts[String(m.1)] = Int(m.2)
        } else if let m = line.firstMatch(of: /^(?:# )?(\.?\/.+)$/) {
            // gallery-dl in ra đường dẫn từng file ("# " = đã có sẵn).
            add(String(m.1)); files = candidates; setStatus("Đã tải \(candidates.count) file")
        } else if line.hasPrefix("[") && !line.contains("Destination") && status == "Đang bắt đầu…" {
            setStatus("Đang đọc thông tin…")
        }
        if line.hasPrefix("DELETED:") { originalNote = " · bản gốc đã vào Thùng rác" }
        if line.hasPrefix("KEPT (duration") { originalNote = " · giữ bản gốc vì thời lượng hoặc số luồng không khớp" }
        else if line.hasPrefix("KEPT (already there") { originalNote = " · đã chuyển cho Premiere, giữ bản gốc có từ trước" }
        else if line.hasPrefix("KEPT (") { originalNote = " · giữ bản gốc vì không chuyển được vào Thùng rác" }
        if line.hasPrefix("File not found") || line.hasPrefix("ERROR:") || line.hasPrefix("yt-dlp: error:") || line.contains("[error]") || line.hasPrefix("FAILED") || line.hasPrefix("Skip (output exists)") {
            lastError = line
        }
        return false
    }

    private func finish(_ code: Int32) {
        process = nil; speed = ""
        if let f = pathFile {
            if let s = try? String(contentsOf: f, encoding: .utf8) {
                let printed = s.split(separator: "\n").map { path(String($0)) }
                if !printed.isEmpty { candidates = converted + printed }
            }
            try? FileManager.default.removeItem(at: f)
            pathFile = nil
        }
        if case .convert(let f) = kind { candidates = [(f as NSString).deletingPathExtension + "_encoded.mp4"] }
        var seen = Set<String>()
        files = candidates.filter { FileManager.default.fileExists(atPath: $0) && seen.insert($0).inserted }

        if cancelRequested {
            state = .cancelled; status = "Đã dừng"; progress = nil
        } else if case .batch(_, let dry) = kind, !counts.isEmpty {
            let failed = counts["Failed"] ?? 0
            state = code == 0 ? .done : .failed
            status = dry
                ? "Chạy thử: \(counts["Planned"] ?? 0) file sẽ được chuyển, \(counts["Skipped"] ?? 0) bỏ qua"
                : "Đã chuyển \(counts["Converted"] ?? 0) · bỏ bản gốc \(counts["Originals deleted"] ?? 0) · bỏ qua \(counts["Skipped"] ?? 0) · lỗi \(failed)"
        } else if code != 0 {
            state = .failed
            status = explain(lastError) + (files.isEmpty || !isDownload ? "" : " (đã có \(files.count) file)")
        } else if files.isEmpty {
            state = .failed; status = "Lệnh chạy xong nhưng không có file nào. Mở nhật ký để xem."
        } else {
            state = .done
            let bytes = files.reduce(Int64(0)) { $0 + (((try? FileManager.default.attributesOfItem(atPath: $1))?[.size] as? Int64) ?? 0) }
            if case .download(.ytpr, _) = kind, originalNote.isEmpty {
                originalNote = converted.isEmpty ? " · Premiere đọc được sẵn" : " · đã chuyển cho Premiere"
            }
            status = "Xong · " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + originalNote
        }
        progress = state == .done ? 1 : nil
        onFinish?()
    }

    private var isDownload: Bool { if case .download = kind { return true }; return false }

    private func loginProblem(_ error: String) -> String? {
        guard case .download(let mode, let url) = kind else { return nil }
        let used = mode.hasCookieToggle ? arguments.contains("--cookies-from-browser")
            : environment["LAM_BROWSER"]?.isEmpty == false && (Mode.needsLogin(url) || options?.loginAlways == true)
        let i = LoginIssue.diagnose(error: error, log: log, url: url, browser: browser, used: used)
        login = i
        return i.summary
    }

    private func explain(_ e: String?) -> String {
        guard let e else { return "Lệnh báo lỗi. Mở nhật ký để xem." }
        let l = e.lowercased()
        if l.hasPrefix("file not found") { return "Không còn file gốc để chuyển." }
        if l.contains("requested format is not available") { return "Video này không có bản phù hợp. Thử “Nét nhất cho Premiere”." }
        if l.contains("unsupported url") { return "Công cụ này không hỗ trợ link đó. Thử kiểu tải khác." }
        if l.contains("keyring") || (l.contains("could not find") && l.contains("cookies"))
            || (l.contains("operation not permitted") && BrowserAccess.check(browser) == .blocked), let m = loginProblem(e) { return m }
        if l.contains("no video in this post") || l.contains("no video formats") { return "Bài này không có video. Thử “Ảnh / bộ sưu tập”." }
        if l.contains("file name too long") { return "Tên file quá dài với ổ này. Giảm “Tiêu đề dài tối đa” ở phần Tên file." }
        if LoginIssue.matches(e), let m = loginProblem(e) { return m }
        if l.contains("(convert)") { return "Chuyển H.264 không thành, đã giữ bản tải về. Mở nhật ký để xem." }
        if l.contains("(probe)") { return "File tải về không đọc được. Mở nhật ký để xem." }
        if l.contains("output exists") { return "Đã có bản _encoded.mp4, không ghi đè." }
        return e.replacingOccurrences(of: "ERROR: ", with: "")
    }
}

/// Tách dòng theo \n và \r (ffmpeg dùng \r để cập nhật tiến độ).
final class LineSplitter {
    private var buffer = Data()
    func feed(_ d: Data) -> [String] {
        buffer.append(d)
        guard let end = buffer.lastIndex(where: { $0 == 10 || $0 == 13 }) else { return [] }
        let ready = buffer[..<end]
        let lines = ready.split(whereSeparator: { $0 == 10 || $0 == 13 }).map { String(decoding: $0, as: UTF8.self) }
        buffer = Data(buffer[buffer.index(after: end)...])
        return lines
    }
    func flush() -> [String] {
        defer { buffer = Data() }
        return buffer.isEmpty ? [] : [String(decoding: buffer, as: UTF8.self)]
    }
}

// MARK: - Hàng đợi

@MainActor
final class JobQueue: ObservableObject {
    @Published var jobs: [Job] = []
    var limit = 2 { didSet { pump() } }
    /// Tạm giữ hàng đợi khi đang cài hoặc nâng cấp công cụ.
    var held = false { didSet { if !held { pump() } } }
    var onIdle: (() -> Void)?

    var running: Int { jobs.filter { $0.state == .running }.count }
    var active: Int { jobs.filter(\.isActive).count }

    func add(_ new: [Job]) {
        for j in new { j.onFinish = { [weak self] in self?.finished() } }
        jobs.insert(contentsOf: new, at: 0)
        pump()
    }
    func retry(_ j: Job, browser: String? = nil) {
        // Vừa được hướng dẫn đăng nhập thì lần này phải dùng đăng nhập đó, dù là trang nào.
        let use = browser ?? (j.login?.cause == .signedOut ? j.login?.browser : nil)
        j.reset(); j.refresh(browser: use); objectWillChange.send(); pump() }
    func remove(_ j: Job) { guard !j.isActive else { return }; jobs.removeAll { $0.id == j.id } }
    func clearFinished() { jobs.removeAll { !$0.isActive } }
    func cancelAll() {
        // Huỷ mục đang chờ trước để không mục nào kịp chạy.
        jobs.filter { $0.state == .waiting }.forEach { $0.cancel() }
        jobs.filter { $0.state == .running }.forEach { $0.cancel() }
    }
    private func finished() {
        objectWillChange.send(); pump()
        if active == 0 { onIdle?() }
    }
    private func pump() {
        // Mục thêm trước chạy trước; danh sách hiển thị mới nhất ở trên.
        while !held, running < limit, let next = jobs.last(where: { $0.state == .waiting }) { next.start() }
        objectWillChange.send()
    }
}
