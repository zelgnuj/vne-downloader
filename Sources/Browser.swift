import AppKit

/// App có đọc được nơi trình duyệt lưu đăng nhập không. macOS có thể chặn, và khi đó yt-dlp chỉ báo "could not find".
enum BrowserAccess {
    case ok, missing, blocked

    private static let folders = [
        "chrome": "Application Support/Google/Chrome", "edge": "Application Support/Microsoft Edge",
        "brave": "Application Support/BraveSoftware/Brave-Browser", "firefox": "Application Support/Firefox/Profiles",
        "safari": "Containers/com.apple.Safari/Data/Library/Cookies",
    ]
    static func check(_ browser: String) -> BrowserAccess {
        guard let f = folders[browser] else { return .ok }
        // Chỉ liệt kê tên trong thư mục để biết có quyền hay không, không đọc nội dung.
        guard let d = opendir(Tools.home + "/Library/" + f) else { return errno == ENOENT ? .missing : .blocked }
        closedir(d)
        return .ok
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
