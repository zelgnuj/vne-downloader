import AppKit

/// Kiểm tra bản mới của app trên GitHub Releases và của các công cụ (yt-dlp, gallery-dl, ffmpeg và gói đi kèm).
/// Bản app mới phát hành bằng ./release.sh (tệp: VnE-Downloader.zip).
@MainActor
final class Updater: ObservableObject {
    static let repo = "zelgnuj/vne-downloader"
    static let assetName = "VnE-Downloader.zip"
    static let releasesPage = URL(string: "https://github.com/\(repo)/releases/latest")!

    let queue: JobQueue
    let tools: Tools
    @Published var message: String?          // việc đang làm, hiện ở chân cửa sổ
    private let defaults: UserDefaults

    init(queue: JobQueue, tools: Tools, defaults: UserDefaults = .standard) { self.queue = queue; self.tools = tools; self.defaults = defaults }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    struct Release { let version: String, notes: String, zip: URL }

    /// Khi mở app: cài công cụ nếu thiếu, rồi kiểm tra cập nhật nếu đã đến hạn.
    func launch() async {
        queue.held = true
        await tools.prepare()
        queue.held = false
        await checkIfDue()
    }

    /// Chạy suốt lúc app mở: cứ mỗi giờ xem đã đến hạn kiểm tra hằng ngày chưa.
    /// Đang có việc tải hoặc mất mạng thì giờ sau thử lại.
    func watch(every interval: Duration = .seconds(3600)) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: interval)
            await checkIfDue()
        }
    }

    private func checkIfDue() async {
        guard tools.state == .ready, queue.active == 0,
              Self.isDue(last: defaults.object(forKey: "lastUpdateCheck") as? Date) else { return }
        await check(userInitiated: false)
    }

    /// Hạn 20 giờ để người mở app mỗi sáng sớm muộn khác nhau vẫn được kiểm tra hằng ngày.
    nonisolated static func isDue(last: Date?, now: Date = Date()) -> Bool {
        guard let last else { return true }
        return abs(now.timeIntervalSince(last)) >= 20 * 3600
    }

    func check(userInitiated: Bool) async {
        guard message == nil, !tools.isBusy else { return }
        guard queue.running == 0 else {
            if userInitiated { info("Đang có việc chạy", "Đợi hàng đợi xong rồi kiểm tra lại.") }
            return
        }
        message = "Đang kiểm tra cập nhật…"
        queue.held = true
        let reports = await tools.upgrade()
        queue.held = false
        let release: Result<Release?, Error>
        do { release = .success(try await latest()) } catch { release = .failure(error) }
        message = nil

        if reports.allSatisfy({ $0.problem == nil }), case .success = release { defaults.set(Date(), forKey: "lastUpdateCheck") }

        if case .success(let r?) = release, Self.isNewer(r.version, than: Self.currentVersion),
           userInitiated || defaults.string(forKey: "skippedVersion") != r.version {
            offer(r); return
        }
        guard userInitiated else { return }
        var lines: [String] = []
        switch release {
        case .success: lines.append("VnE Downloader \(Self.currentVersion): chưa có bản mới hơn.")
        case .failure(let e): lines.append("Không kiểm tra được bản mới của app: \(e.localizedDescription)")
        }
        lines.append(Self.summary(reports))
        info("Kiểm tra cập nhật", lines.joined(separator: "\n\n"))
    }

    static func summary(_ reports: [Tools.Report]) -> String {
        var rows = reports.map { r -> String in
            let new = r.new ?? "chưa có"
            if let old = r.old, old != new { return "\(r.name): \(old) → \(new)" }
            return "\(r.name) \(new): " + (r.problem == nil ? "mới nhất" : "chưa kiểm tra được")
        }
        var seen = Set<String>()
        rows += reports.compactMap(\.problem).filter { seen.insert($0).inserted }.map { "\n" + $0 }
        return rows.joined(separator: "\n")
    }

    private func latest() async throws -> Release? {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("VnEDownloader-Updater", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { return nil }         // chưa phát hành bản nào
        guard code == 200 else { throw UpdateError.server(code) }
        return Self.parse(data)
    }

    nonisolated static func parse(_ data: Data) -> Release? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let asset = (obj["assets"] as? [[String: Any]])?.first(where: { $0["name"] as? String == "VnE-Downloader.zip" }),
              let s = asset["browser_download_url"] as? String, let url = URL(string: s) else { return nil }
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, notes: obj["body"] as? String ?? "", zip: url)
    }

    /// "1.10" > "1.9"; phần thiếu tính là 0.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    private func offer(_ r: Release) {
        let a = NSAlert()
        a.messageText = "Đã có VnE Downloader \(r.version)"
        let notes = r.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        a.informativeText = "Bạn đang dùng bản \(Self.currentVersion)." + (notes.isEmpty ? "" : "\n\n" + String(notes.prefix(800)))
        a.addButton(withTitle: "Cập nhật ngay")
        a.addButton(withTitle: "Để sau")
        a.addButton(withTitle: "Bỏ qua bản này")
        switch a.runModal() {
        case .alertFirstButtonReturn: Task { await install(r) }
        case .alertThirdButtonReturn: defaults.set(r.version, forKey: "skippedVersion")
        default: break
        }
    }

    private func install(_ r: Release) async {
        guard queue.active == 0 else { info("Đang có việc chạy", "Đợi hàng đợi xong rồi cập nhật lại."); return }
        message = "Đang tải bản \(r.version)…"
        queue.held = true
        defer { message = nil; queue.held = false }
        do {
            let (zip, resp) = try await URLSession.shared.download(from: r.zip)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.download }
            try await Self.replace(Bundle.main.bundleURL, withZip: zip)
            relaunch(Bundle.main.bundleURL)
        } catch {
            let a = NSAlert()
            a.messageText = "Cập nhật không thành công"
            a.informativeText = error.localizedDescription + "\n\nBạn có thể tải bản mới từ trang phát hành."
            a.addButton(withTitle: "Mở trang tải")
            a.addButton(withTitle: "Đóng")
            if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(Self.releasesPage) }
        }
    }

    /// Giải nén, kiểm tra đúng app và chữ ký còn nguyên, rồi tráo. Bản cũ vào Thùng rác.
    nonisolated static func replace(_ current: URL, withZip zip: URL) async throws {
        let fm = FileManager.default
        let parent = current.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parent.path) else { throw UpdateError.notWritable }
        let work = fm.temporaryDirectory.appendingPathComponent("vnedownloader-update-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        guard await Tools.run("ditto", ["-x", "-k", zip.path, work.path]).code == 0,
              let new = (fm.enumerator(at: work, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL })?.first(where: { $0.pathExtension == "app" }),
              let id = Bundle(url: new)?.bundleIdentifier, id == Bundle(url: current)?.bundleIdentifier,
              await Tools.run("codesign", ["--verify", "--deep", "--strict", new.path]).code == 0
        else { throw UpdateError.badPackage }
        _ = await Tools.run("xattr", ["-cr", new.path])
        let old = work.appendingPathComponent("VnE Downloader (bản cũ).app")
        try fm.moveItem(at: current, to: old)
        do { try fm.moveItem(at: new, to: current) } catch {
            try? fm.moveItem(at: old, to: current)
            throw error
        }
        try? fm.trashItem(at: old, resultingItemURL: nil)
    }

    private func relaunch(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; open \"$0\"", app.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    private func info(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    enum UpdateError: LocalizedError {
        case download, badPackage, notWritable, server(Int)
        var errorDescription: String? {
            switch self {
            case .download: "Không tải được tệp cập nhật."
            case .badPackage: "Tệp cập nhật không hợp lệ."
            case .notWritable: "App đang nằm ở nơi không ghi được. Kéo VnE Downloader vào thư mục Applications rồi mở lại."
            case .server(let c): "GitHub trả về mã \(c)."
            }
        }
    }
}
