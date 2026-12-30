import Foundation

/// yt-dlp và gallery-dl nằm ở ~/Library/Application Support/VnE Downloader, do `uv` đi kèm app cài và nâng cấp.
/// ffmpeg, ffprobe, uv nằm sẵn trong app; ffmpeg mới hơn (xem FFmpegUpdate) được đặt ở thư mục trên và dùng thay.
/// App không dùng công cụ cài ngoài.
@MainActor
final class Tools: ObservableObject {
    enum State: Equatable { case checking, installing, updating, ready, failed(String) }
    /// Kết quả của một thành phần sau khi kiểm tra.
    struct Report { let name: String; var old: String?; var new: String?; var problem: String? }

    @Published var state: State = .checking
    @Published var versions: [String: String] = [:]
    @Published var activity: String?

    var isBusy: Bool { state == .checking || state == .installing || state == .updating }

    nonisolated static let packages = [("yt-dlp", "yt-dlp[default,curl-cffi,deno]"), ("gallery-dl", "gallery-dl")]
    /// Các gói chạy cùng yt-dlp, được nâng theo nó.
    nonisolated static let companions = ["deno", "curl-cffi", "yt-dlp-ejs"]
    nonisolated static let home = NSHomeDirectory()
    nonisolated static let support = home + "/Library/Application Support/VnE Downloader"
    nonisolated static let resources = Bundle.main.resourcePath ?? ""

    nonisolated static let environment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = home
        env["PATH"] = ["\(support)/bin", "\(resources)/bin", "\(support)/tools/yt-dlp/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        env["LANG"] = "en_US.UTF-8"
        env["PYTHONUNBUFFERED"] = "1"
        env["LAM_RESOURCES"] = resources
        env["LAM_APP"] = Bundle.main.executablePath ?? ""
        env["UV_TOOL_DIR"] = support + "/tools"
        env["UV_TOOL_BIN_DIR"] = support + "/bin"
        env["UV_PYTHON_INSTALL_DIR"] = support + "/python"
        env["UV_CACHE_DIR"] = support + "/cache"
        env["UV_PYTHON_PREFERENCE"] = "only-managed"
        env["UV_PYTHON_INSTALL_BIN"] = "0"
        env["UV_NO_CONFIG"] = "1"
        env["UV_NO_PROGRESS"] = "1"
        return env
    }()

    /// Cài phần còn thiếu. Lần đầu cần mạng, khoảng nửa phút.
    func prepare() async {
        await readVersions()
        let missing = Self.packages.filter { versions[$0.0] == nil }
        guard !missing.isEmpty else { state = .ready; return }
        state = .installing
        for (_, spec) in missing {
            let r = await Self.run("uv", ["tool", "install", "--force", "--python", "3.13", spec])
            guard r.code == 0 else { state = .failed(Self.reason(r.output)); return }
        }
        await readVersions()
        await Self.cleanCache()
        state = Self.packages.allSatisfy { versions[$0.0] != nil } ? .ready : .failed("Đã cài nhưng công cụ không chạy được.")
    }

    /// Nâng yt-dlp, gallery-dl, các gói đi kèm và ffmpeg. Mỗi phần lỗi riêng, không chặn phần khác.
    func upgrade() async -> [Report] {
        guard state == .ready else { return [] }
        state = .updating
        defer { state = .ready; activity = nil }
        let before = versions

        activity = "Đang kiểm tra yt-dlp, gallery-dl và các gói đi kèm…"
        let r = await Self.run("uv", ["tool", "upgrade", "--all"])
        let packageProblem = r.code == 0 ? nil : Self.reason(r.output)

        activity = "Đang kiểm tra ffmpeg…"
        var ffmpegProblem: String?
        do {
            let latest = try await FFmpegUpdate.latest()
            if Updater.isNewer(latest.version, than: before["ffmpeg"] ?? "0") {
                activity = "Đang tải ffmpeg \(latest.version)…"
                try await FFmpegUpdate.install(latest)
            }
        } catch { ffmpegProblem = error.localizedDescription }

        await readVersions()
        if versions != before { await Self.cleanCache() }
        return (Self.packages.map(\.0) + Self.companions + ["ffmpeg"]).map {
            Report(name: $0, old: before[$0], new: versions[$0], problem: $0 == "ffmpeg" ? ffmpegProblem : packageProblem)
        }
    }

    private func readVersions() async {
        var found: [String: String] = [:]
        for (name, _) in Self.packages {
            let r = await Self.run(name, ["--version"])
            if r.code == 0 { found[name] = r.output.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        let list = await Self.run("uv", ["pip", "list", "--quiet", "--format", "json", "--python", Self.support + "/tools/yt-dlp/bin/python"])
        if list.code == 0, let rows = try? JSONSerialization.jsonObject(with: Data(list.output.utf8)) as? [[String: Any]] {
            for row in rows {
                if let n = row["name"] as? String, Self.companions.contains(n) { found[n] = row["version"] as? String }
            }
        }
        found["ffmpeg"] = await FFmpegUpdate.version(of: "ffmpeg")
        versions = found
    }

    nonisolated private static func cleanCache() async { _ = await run("uv", ["cache", "clean"]) }

    nonisolated private static func reason(_ output: String) -> String {
        let l = output.lowercased()
        if l.contains("dns") || l.contains("connect") || l.contains("timed out") || l.contains("sending request") {
            return "Không kết nối được máy chủ. Kiểm tra mạng rồi thử lại."
        }
        return output.split(separator: "\n").suffix(2).joined(separator: " ")
    }

    /// Chạy một công cụ trong PATH của app, gom cả stdout lẫn stderr.
    nonisolated static func run(_ tool: String, _ args: [String]) async -> (code: Int32, output: String) {
        await withCheckedContinuation { c in
            DispatchQueue.global().async {
                let p = Process(), pipe = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                p.arguments = [tool] + args
                p.environment = environment
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = pipe
                p.standardError = pipe
                do { try p.run() } catch { c.resume(returning: (-1, error.localizedDescription)); return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                c.resume(returning: (p.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }
}

/// Bản ffmpeg tĩnh cho Mac chip Apple của Martin Riedl (đã được Apple công chứng).
/// Chỉ nhận khi khớp mã băm, đúng chữ ký của tác giả và chạy được đủ bộ mã hoá app cần.
enum FFmpegUpdate {
    struct Build { let version: String, folder: URL }
    static let latestURL = URL(string: "https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/ffmpeg.zip")!
    static let requirement = "anchor apple generic and certificate leaf[subject.OU] = \"KU3N25YGLU\""

    enum Problem: LocalizedError {
        case unreachable, corrupt, untrusted, unusable
        var errorDescription: String? {
            switch self {
            case .unreachable: "Không tải được từ máy chủ ffmpeg."
            case .corrupt: "Tệp tải về không khớp mã băm, đã bỏ."
            case .untrusted: "Chữ ký của tệp không đúng, đã bỏ."
            case .unusable: "Bản mới không chạy được với app, giữ bản cũ."
            }
        }
    }

    /// "ffmpeg version 9.1-https://… Copyright" → "9.1"
    static func version(of tool: String) async -> String? {
        let r = await Tools.run(tool, ["-version"])
        guard r.code == 0, let m = r.output.firstMatch(of: /version n?(\d+(?:\.\d+)*)/) else { return nil }
        return String(m.1)
    }

    /// ".../arm64/1795207104_9.1/ffmpeg.zip" → 9.1
    static func parse(_ url: URL) -> Build? {
        let folder = url.deletingLastPathComponent()
        guard url.scheme == "https", url.host == latestURL.host,
              let m = folder.lastPathComponent.wholeMatch(of: /\d+_(\d+(?:\.\d+)*)/) else { return nil }
        return Build(version: String(m.1), folder: folder)
    }

    static func latest() async throws -> Build {
        final class Stop: NSObject, URLSessionTaskDelegate {
            func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }
        }
        var req = URLRequest(url: latestURL)
        req.timeoutInterval = 15
        guard let (_, resp) = try? await URLSession.shared.data(for: req, delegate: Stop()),
              let to = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location"),
              let url = URL(string: to, relativeTo: latestURL)?.absoluteURL, let build = parse(url) else { throw Problem.unreachable }
        return build
    }

    static func isTrusted(_ path: String) async -> Bool {
        await Tools.run("codesign", ["--verify", "--strict", "-R=" + requirement, path]).code == 0
    }

    static func install(_ build: Build) async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("vnedownloader-ffmpeg-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let names = ["ffmpeg", "ffprobe"]
        try await withThrowingTaskGroup(of: Void.self) { g in
            for n in names { g.addTask { try await fetch(n, from: build.folder, into: work) } }
            try await g.waitForAll()
        }
        let encoders = await Tools.run(work.path + "/ffmpeg", ["-hide_banner", "-encoders"])
        let probe = await Tools.run(work.path + "/ffprobe", ["-version"])
        guard encoders.code == 0, probe.code == 0, encoders.output.contains("libx264"), encoders.output.contains("libmp3lame") else { throw Problem.unusable }
        // Cả hai đã đạt mới thay.
        try fm.createDirectory(atPath: Tools.support + "/bin", withIntermediateDirectories: true)
        for n in names {
            let dst = URL(fileURLWithPath: Tools.support + "/bin/" + n)
            if fm.fileExists(atPath: dst.path) { _ = try fm.replaceItemAt(dst, withItemAt: work.appendingPathComponent(n)) }
            else { try fm.moveItem(at: work.appendingPathComponent(n), to: dst) }
        }
    }

    private static func fetch(_ name: String, from folder: URL, into work: URL) async throws {
        let remote = folder.appendingPathComponent(name + ".zip")
        guard let (sum, r1) = try? await URLSession.shared.data(from: remote.appendingPathExtension("sha256")),
              let (tmp, r2) = try? await URLSession.shared.download(from: remote),
              (r1 as? HTTPURLResponse)?.statusCode == 200, (r2 as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.unreachable }
        let expected = String(decoding: sum, as: UTF8.self).split(separator: " ").first.map(String.init) ?? "?"
        guard await Tools.run("shasum", ["-a", "256", tmp.path]).output.hasPrefix(expected + " ") else { throw Problem.corrupt }
        guard await Tools.run("ditto", ["-x", "-k", tmp.path, work.path]).code == 0 else { throw Problem.corrupt }
        guard await isTrusted(work.appendingPathComponent(name).path) else { throw Problem.untrusted }
    }
}

/// `VnEDownloader --trash <file>`: để các lệnh zsh đưa file vào Thùng rác.
enum Trash {
    static func handleCommandLine() {
        let a = CommandLine.arguments
        guard a.count == 3, a[1] == "--trash" else { return }
        do { try FileManager.default.trashItem(at: URL(fileURLWithPath: a[2]), resultingItemURL: nil); exit(0) } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1)
        }
    }
}
