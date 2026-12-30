import AppKit
import SQLite3

/// Trang cần đăng nhập: vì sao không tải được và làm gì tiếp.
struct LoginIssue: Equatable {
    enum Cause { case noBrowser, missing, blocked, keychain, signedOut, unused, noPermission }
    let cause: Cause
    let site: String, browser: String, url: String
    var bot = false                 // YouTube nghi là máy tự động, không phải bài riêng tư
    var suggestion: String?         // trình duyệt có đăng nhập trang này, dùng thay được ngay

    private var name: String { BrowserAccess.name(browser) }
    private var isGroup: Bool { site == "Facebook" && url.contains("/groups/") }

    /// Một câu cho hàng trong danh sách.
    var summary: String {
        if bot { return "YouTube đang tạm chặn mạng này. " + (cause == .noPermission ? "Đợi một lúc rồi thử lại." : "Dùng đăng nhập YouTube, hoặc đợi một lúc rồi thử lại.") }
        let need = "Cần đăng nhập \(site)"
        switch cause {
        case .noBrowser: return "\(need), nhưng app đang để “Không dùng” đăng nhập."
        case .missing: return "\(need), nhưng không thấy \(name) trên máy này."
        case .blocked: return "\(need), nhưng macOS chưa cho app đọc \(name)."
        case .keychain: return "\(need), nhưng app chưa được mở khoá đăng nhập của \(name)."
        case .signedOut: return "\(need), nhưng \(name) chưa đăng nhập \(site)."
        case .unused: return "\(need), nhưng app chưa dùng đăng nhập cho link này."
        case .noPermission:
            return isGroup ? "Tài khoản trong \(name) không xem được bài này. Có thể chưa vào nhóm."
                           : "Tài khoản trong \(name) không xem được bài này."
        }
    }

    var steps: [String] {
        let retry = "Bấm Thử lại (mũi tên tròn) ở mục này."
        let member = isGroup ? ["Bài trong nhóm kín: tài khoản đó phải là thành viên của nhóm."] : []
        switch cause {
        case .noBrowser, .missing:
            return ["Đăng nhập \(site) trong một trình duyệt."] + member + ["Dán lại link, chọn trình duyệt đó ở “Lấy đăng nhập từ”, rồi tải lại."]
        case .blocked:
            return ["Bấm “Cấp quyền…”, bật VnE Downloader trong danh sách. Nếu đã bật sẵn, tắt đi rồi bật lại.",
                    "Mở lại VnE Downloader.", "Dán lại link rồi tải."] + member
        case .keychain:
            return [retry, "Khi macOS hỏi mật khẩu, nhập mật khẩu máy rồi bấm “Luôn cho phép”."]
        case .signedOut:
            return ["Mở link trong \(name) và đăng nhập \(site)."] + member + [retry]
        case .unused:
            return ["Đăng nhập \(site) trong \(name) nếu chưa."] + ["Bấm “Dùng \(name) và thử lại”."]
        case .noPermission:
            if bot { return ["Đợi một lúc, hoặc đổi sang mạng khác.", retry] }
            return ["Mở link trong \(name) để xem tài khoản có thấy bài không."]
                + (isGroup ? ["Không thấy: xin vào nhóm, hoặc đăng nhập tài khoản đã ở trong nhóm."] : ["Không thấy: đăng nhập tài khoản xem được bài, hoặc bài đã bị xoá."])
                + ["Vẫn thấy bài: đăng nhập có thể đã hết hạn. Đăng xuất, đăng nhập lại rồi bấm Thử lại.",
                   "Bài không có video thì chọn kiểu “Ảnh / bộ sưu tập”."]
        }
    }

    /// Mở link bằng chính trình duyệt đang chọn, để người dùng đăng nhập hoặc xem tài khoản có thấy bài không.
    var canOpen: Bool { cause != .blocked && cause != .keychain && appURL != nil }
    private var appURL: URL? {
        let ids = ["chrome": "com.google.Chrome", "safari": "com.apple.Safari", "firefox": "org.mozilla.firefox",
                   "edge": "com.microsoft.edgemac", "brave": "com.brave.Browser"]
        return browser.isEmpty ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: ids[browser] ?? browser)
    }
    func open() {
        guard let app = appURL, let link = URL(string: url) else { return }
        NSWorkspace.shared.open([link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: Nhận dạng

    /// Câu lỗi của yt-dlp và gallery-dl nói rằng cần đăng nhập hoặc tài khoản không đủ quyền.
    static func matches(_ error: String) -> Bool {
        let l = error.lowercased()
        return ["sign in", "log in", "log into", "login", "logged-in", "logged in", "cookies", "private video", "is private", "are private",
                "registered users", "requires authentication", "not authorized", "age-restricted", "confirm your age", "members-only",
                "join this channel", "content is unreachable", "permission to view", "authrequired", "authorizationerror", "authenticationerror",
                "insufficient privileges", "credentials required", "redirect to home page", "not a bot", "unsupported browser"].contains { l.contains($0) }
    }

    static func diagnose(error: String, log: [String], url: String, browser: String, used: Bool) -> LoginIssue {
        let site = Site.of(url), bot = error.lowercased().contains("not a bot")
        let signedIn = browser.isEmpty ? nil : site.flatMap { BrowserLogin.exists($0, in: browser) }
        let locked = log.contains { l in ["cannot decrypt v10", "find-generic-password", "failed to decrypt"].contains { l.lowercased().contains($0) } }
        let cause: Cause = if browser.isEmpty { .noBrowser }
            else { switch BrowserAccess.check(browser) {
                case .blocked: .blocked
                case .missing: .missing
                case .ok: error.lowercased().contains("could not find") ? .signedOut : used && locked ? .keychain : signedIn == false ? .signedOut : used ? .noPermission : .unused
            } }
        var i = LoginIssue(cause: cause, site: site?.name ?? URL(string: url)?.host ?? "trang này", browser: browser, url: url, bot: bot)
        if cause == .unused { i.suggestion = browser }
        else if cause != .keychain, let site {
            i.suggestion = BrowserLogin.candidates.first { $0 != browser && BrowserLogin.exists(site, in: $0) == true }
        }
        return i
    }
}

/// Trang quen thuộc và tên cookie chỉ có khi đã đăng nhập.
struct Site {
    let name: String, hosts: [String], cookie: String
    static let all = [
        Site(name: "Facebook", hosts: ["facebook.com", "fb.watch"], cookie: "c_user"),
        Site(name: "Instagram", hosts: ["instagram.com"], cookie: "sessionid"),
        Site(name: "TikTok", hosts: ["tiktok.com"], cookie: "sessionid"),
        Site(name: "X", hosts: ["x.com", "twitter.com"], cookie: "auth_token"),
        Site(name: "YouTube", hosts: ["youtube.com", "youtu.be"], cookie: "LOGIN_INFO"),
    ]
    static func of(_ url: String) -> Site? { all.first { Mode.host(url, in: $0.hosts) } }
}

/// Trình duyệt đã đăng nhập trang này chưa. Chỉ hỏi cookie có tên đó có tồn tại không, không đọc giá trị.
enum BrowserLogin {
    static var candidates: [String] { ["chrome", "firefox", "edge", "brave"] + ExtraBrowser.all.map(\.id) }

    /// nil = không biết được (Safari dùng định dạng riêng, hoặc không đọc được).
    static func exists(_ site: Site, in browser: String) -> Bool? {
        guard browser != "safari", BrowserAccess.check(browser) == .ok, let root = BrowserAccess.path(browser) else { return nil }
        let firefox = browser == "firefox"
        guard let db = newest(root, firefox ? ["cookies.sqlite"] : ["Cookies", "Network/Cookies"]) else { return nil }
        let sql = firefox ? "SELECT host FROM moz_cookies WHERE name = ?" : "SELECT host_key FROM cookies WHERE name = ?"
        // Trình duyệt đang mở có thể khoá file; với Chromium đọc bỏ qua khoá vẫn đúng.
        return query(db, sql, site, "mode=ro") ?? (firefox ? nil : query(db, sql, site, "immutable=1"))
    }

    /// yt-dlp dùng hồ sơ được sửa gần nhất, ở đây cũng vậy.
    private static func newest(_ root: String, _ names: [String]) -> String? {
        let fm = FileManager.default
        let folders = [root] + ((try? fm.contentsOfDirectory(atPath: root)) ?? []).map { root + "/" + $0 }
        func date(_ p: String) -> Date { (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date ?? .distantPast }
        return folders.flatMap { f in names.map { f + "/" + $0 } }.filter { fm.isReadableFile(atPath: $0) }.max { date($0) < date($1) }
    }

    private static func query(_ path: String, _ sql: String, _ site: Site, _ mode: String) -> Bool? {
        var db: OpaquePointer?, st: OpaquePointer?
        defer { sqlite3_finalize(st); sqlite3_close(db) }
        guard sqlite3_open_v2(URL(fileURLWithPath: path).absoluteString + "?" + mode, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(st, 1, site.cookie, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        while true {
            switch sqlite3_step(st) {
            case SQLITE_ROW:
                guard let c = sqlite3_column_text(st, 0) else { continue }
                let host = String(cString: c)
                if site.hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return true }
            case SQLITE_DONE: return false
            default: return nil
            }
        }
    }
}
