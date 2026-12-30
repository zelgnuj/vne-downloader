import AppKit

/// Trình duyệt nhân Chromium ngoài danh sách yt-dlp biết sẵn (Cốc Cốc, Cra, Arc, Vivaldi…), tự tìm trong máy.
struct ExtraBrowser: Identifiable {
    let id: String, name: String, folder: String, keychain: String
    /// Dạng yt-dlp và gallery-dl cùng hiểu; khoá đúng do Resources/security lấy theo LAM_KEYCHAIN.
    var spec: String { "chromium:" + folder }

    static let all: [ExtraBrowser] = find()
    static func named(_ id: String) -> ExtraBrowser? { all.first { $0.id == id } }

    private static func find() -> [ExtraBrowser] {
        let known = ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser"], suffix = " Framework.framework"
        var out: [ExtraBrowser] = []
        for app in NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!) {
            guard let b = Bundle(url: app), let id = b.bundleIdentifier, !known.contains(id), !out.contains(where: { $0.id == id }),
                  let inside = try? FileManager.default.contentsOfDirectory(atPath: app.path + "/Contents/Frameworks"),
                  let core = inside.first(where: { $0.hasSuffix(suffix) })?.dropLast(suffix.count) else { continue }
            let title = b.object(forInfoDictionaryKey: "CFBundleName") as? String ?? String(core)
            for n in [String(core), title] {
                let places = [n, n + "/User Data", n + "/Chromium", n + "/Browser", id].map { Tools.home + "/Library/Application Support/" + $0 }
                guard let folder = places.first(where: { exists($0 + "/Local State") }) else { continue }
                out.append(.init(id: id, name: title, folder: folder, keychain: n + " Safe Storage")); break
            }
        }
        return out.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }
    /// macOS chặn thì vẫn tính là có, để app hiện được "Cấp quyền…".
    private static func exists(_ path: String) -> Bool {
        var s = stat()
        return stat(path, &s) == 0 || errno == EPERM || errno == EACCES
    }
}

/// App có đọc được nơi trình duyệt lưu đăng nhập không. macOS có thể chặn, và khi đó yt-dlp chỉ báo "could not find".
enum BrowserAccess {
    case ok, missing, blocked

    private static let folders = [
        "chrome": "Application Support/Google/Chrome", "edge": "Application Support/Microsoft Edge",
        "brave": "Application Support/BraveSoftware/Brave-Browser", "firefox": "Application Support/Firefox/Profiles",
        "safari": "Containers/com.apple.Safari/Data/Library/Cookies",
    ]
    static func check(_ browser: String) -> BrowserAccess {
        if browser.isEmpty { return .ok }
        guard let path = path(browser) else { return .missing }
        // Chỉ liệt kê tên trong thư mục để biết có quyền hay không, không đọc nội dung.
        guard let d = opendir(path) else { return errno == ENOENT ? .missing : .blocked }
        closedir(d)
        return .ok
    }
    static func path(_ browser: String) -> String? {
        ExtraBrowser.named(browser)?.folder ?? folders[browser].map { Tools.home + "/Library/" + $0 }
    }
    static func name(_ browser: String) -> String {
        ExtraBrowser.named(browser)?.name ?? (folders[browser] == nil ? "trình duyệt đã chọn" : browser.capitalized)
    }
    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}

/// Đổi link về dạng yt-dlp nhận ra.
enum Link {
    static func normalize(_ url: String) -> String {
        // Bài trong nhóm Facebook mở từ thông báo: /groups/<nhóm>/?multi_permalinks=<bài>
        guard Mode.host(url, in: ["facebook.com"]), let c = URLComponents(string: url),
              let post = c.queryItems?.first(where: { $0.name == "multi_permalinks" })?.value?.split(separator: ",").first,
              post.allSatisfy(\.isNumber), let m = c.path.firstMatch(of: /^\/groups\/([^\/]+)/) else { return url }
        return "https://www.facebook.com/groups/\(m.1)/permalink/\(post)/"
    }
}
