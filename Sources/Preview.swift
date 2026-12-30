import SwiftUI

/// Lệnh mà app sẽ chạy với lựa chọn hiện tại, chỉ để xem, chìm trong nền hàng đợi.
///
/// Lệnh không được viết lại ở đây. App chạy đúng hàm trong commands.zsh, nhưng PATH chỉ có các
/// chương trình giả ghi lại tham số, nên không có gì được tải và phần hiện ra không thể lệch với lệnh thật.
@MainActor
final class CommandPreview: ObservableObject {
    struct Request: Equatable {
        var folder: String, function: String, arguments: [String], environment: [String: String]
        var note = ""
        @MainActor init(_ job: Job, note: String = "") {
            folder = job.folder; function = job.function; arguments = job.arguments
            environment = job.environment; self.note = note
        }
    }
    @Published private(set) var lines: [CodeLine] = []

    func show(_ r: Request) async {
        try? await Task.sleep(for: .milliseconds(120))      // chờ gõ xong
        guard !Task.isCancelled else { return }
        let commands = await Self.record(r)
        guard !Task.isCancelled else { return }
        lines = Self.render(r, commands)
    }

    // MARK: Ghi lại lệnh

    nonisolated static let sample = "video.webm"
    private nonisolated static let recorder = #"""
    #!/bin/zsh -f
    # Không chạy gì: chỉ ghi tên lệnh và tham số.
    name="${0:t}"
    if [[ "$name" == ffprobe ]]; then
      case "$*" in
        *pix_fmt*) print yuv420p ;;
        *"V:0"*codec_name*) print vp9 ;;
        *codec_name*) print opus ;;
      esac
      exit 0
    fi
    args=()
    while (( $# )); do
      if [[ "$1" == --print-to-file && "$2" == after_move:filepath ]]; then
        # App dùng để biết tên file vừa tải; giả như đã tải xong một video VP9.
        print -r -- "$PREVIEW_WORK/video.webm" > "$3"; shift 3
      else args+=("$1"); shift; fi
    done
    { print -rn -- "$name"; for a in "${args[@]}"; do print -rn -- $'\x1f'"$a"; done; print -rn -- $'\x1e' } >> "$PREVIEW_LOG"
    [[ "$name" == yt-dlp ]]
    """#

    nonisolated static func record(_ r: Request) async -> [[String]] {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("vnepreview-\(UUID().uuidString)").path
        let bin = root + "/bin", work = root + "/work", log = root + "/log"
        defer { try? fm.removeItem(atPath: root) }
        do {
            try fm.createDirectory(atPath: bin, withIntermediateDirectories: true)
            try fm.createDirectory(atPath: work, withIntermediateDirectories: true)
            fm.createFile(atPath: work + "/" + sample, contents: Data())
            for name in ["yt-dlp", "gallery-dl", "ffmpeg", "ffprobe"] {
                fm.createFile(atPath: bin + "/" + name, contents: Data(recorder.utf8), attributes: [.posixPermissions: 0o755])
            }
        } catch { return [] }
        let args = r.arguments.map { $0 == sample ? work + "/" + sample : $0 }
        // PATH không có thư mục công cụ thật, nên dù hỏng cũng không tải nhầm.
        let env = r.environment.merging(["PATH": bin + ":/usr/bin:/bin", "PREVIEW_LOG": log, "PREVIEW_WORK": work, "TMPDIR": root, "LAM_APP": "/usr/bin/true"]) { $1 }
        let p = Shell.process(Shell.script, [work, r.function] + args, environment: env)
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            p.terminationHandler = { _ in c.resume() }
            do { try p.run() } catch { p.terminationHandler = nil; c.resume() }
        }
        let raw = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
        return raw.split(separator: "\u{1e}").map { line in
            line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map { a in
                if a == work { return r.folder }
                return a.replacingOccurrences(of: work + "/", with: "")
                    .replacing(/_encoded\.mp4\.tmp\.\w+\/output\.mp4$/, with: "_encoded.mp4")
            }
        }
    }

    // MARK: Trình bày

    nonisolated static func quote(_ s: String) -> String {
        if !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_./:,=+@%".contains($0)) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Mỗi tuỳ chọn đi cùng giá trị của nó. yt-dlp, gallery-dl: mỗi tuỳ chọn một dòng; ffmpeg có nhiều cờ ngắn nên dồn dòng.
    nonisolated static func lines(_ command: [String]) -> [[String]] {
        var groups: [[String]] = []
        var takesValue = false
        for a in command.dropFirst() {
            let option = a.hasPrefix("-") && a.count > 1
            if takesValue && !option && (!a.hasPrefix("http") || groups.last == ["--referer"]) { groups[groups.count - 1].append(a); takesValue = false }
            else { groups.append([a]); takesValue = option }
        }
        guard command.first == "ffmpeg" else { return [[command.first ?? ""]] + groups }
        var out = [["ffmpeg"]]
        for g in groups {
            let width = (out[out.count - 1] + g).reduce(0) { $0 + quote($1).count + 1 }
            if width <= 46 { out[out.count - 1] += g } else { out.append(g) }
        }
        return out
    }

    private static func render(_ r: Request, _ commands: [[String]]) -> [CodeLine] {
        guard !commands.isEmpty else { return [] }
        var out = [CodeLine([.init("# Lệnh sẽ chạy" + (r.note.isEmpty ? "" : " · " + r.note), .comment)])]
        if !r.function.hasPrefix("ff264") { out.append(CodeLine([.init("cd ", .program)] + tokens(r.folder))) }
        for (i, c) in commands.enumerated() {
            if i > 0 {
                out.append(CodeLine([]))
                out.append(CodeLine([.init(c[0] == "ffmpeg" ? "# Chỉ khi Premiere không đọc được file vừa tải" : "# Chỉ khi lệnh trên không ra file nào", .comment)]))
            }
            let l = lines(c)
            for (n, args) in l.enumerated() {
                var t: [CodeToken] = []
                for (k, a) in args.enumerated() {
                    if k > 0 { t.append(.init(" ", .value)) }
                    if n == 0 && k == 0 { t.append(.init(a, .program)) } else { t += tokens(a) }
                }
                if n < l.count - 1 { t.append(.init(" \\", .dim)) }
                out.append(CodeLine(t, indent: n > 0))
            }
        }
        if r.function == "ff264_trash" { out += [CodeLine([]), CodeLine([.init("# Rồi đưa bản gốc vào Thùng rác nếu bản mới khớp", .comment)])] }
        return out
    }

    /// Tô màu một tham số.
    nonisolated static func tokens(_ arg: String) -> [CodeToken] {
        let q = quote(arg)
        if arg.hasPrefix("-") && arg.count > 1 { return [.init(q, .option)] }
        if arg.hasPrefix("http") || arg == "LINK" { return [.init(q, .link)] }
        if Double(arg) != nil { return [.init(q, .number)] }
        let base: CodeToken.Kind = q.hasPrefix("'") ? .string : .value
        var out: [CodeToken] = [], from = q.startIndex
        for m in q.matches(of: /%\([^)]*\)s|\{[^}]*\}/) {        // %(id)s của yt-dlp, {id} của gallery-dl
            if from < m.range.lowerBound { out.append(.init(String(q[from..<m.range.lowerBound]), base)) }
            out.append(.init(String(m.output), .placeholder)); from = m.range.upperBound
        }
        if from < q.endIndex { out.append(.init(String(q[from...]), base)) }
        return out
    }
}

struct CodeToken {
    enum Kind { case program, option, string, value, number, placeholder, link, comment, dim }
    let text: String, kind: Kind
    init(_ text: String, _ kind: Kind) { self.text = text; self.kind = kind }

    var color: Color {
        switch kind {
        case .program: Self.pair(0xB3245A, 0xFF7AA8)
        case .option: Self.pair(0x1F5FBF, 0x7CC4FF)
        case .string: Self.pair(0x2E7D32, 0xA5DC86)
        case .value: Self.pair(0x3C3C43, 0xD8DEE9)
        case .number: Self.pair(0xB35C00, 0xFFB26B)
        case .placeholder: Self.pair(0x7A3FC0, 0xCFA6FF)
        case .link: Self.pair(0x00767A, 0x6FE0D8)
        case .comment: Self.pair(0x6B7280, 0x8E99A8)
        case .dim: Self.pair(0x9CA3AF, 0x6B7280)
        }
    }
    private static func pair(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
}

struct CodeLine {
    let tokens: [CodeToken], indent: Bool
    init(_ tokens: [CodeToken], indent: Bool = false) { self.tokens = tokens; self.indent = indent }
    var plain: String { (indent ? "  " : "") + tokens.map(\.text).joined() }
    var styled: AttributedString {
        tokens.reduce(into: AttributedString(tokens.isEmpty ? " " : "")) { t, k in
            var a = AttributedString(k.text)
            a.foregroundColor = k.color
            if k.kind == .program { a.inlinePresentationIntent = .stronglyEmphasized }
            if k.kind == .comment { a.inlinePresentationIntent = .emphasized }
            t += a
        }
    }
}

/// Lớp trang trí dưới hàng đợi. Neo ở đáy để các việc mới thêm phủ từ trên xuống.
struct CodeBackdrop: View {
    @ObservedObject var preview: CommandPreview
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(preview.lines.enumerated()), id: \.offset) { n, line in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("\(n + 1)").foregroundStyle(.tertiary).frame(width: 20, alignment: .trailing)
                    Text(line.styled).padding(.leading, line.indent ? 16 : 0).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .opacity(0.6)
        .padding(.horizontal, 14).padding(.bottom, 16)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .bottomLeading)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Lệnh sẽ chạy").accessibilityValue(preview.lines.map(\.plain).joined(separator: "\n"))
    }
}
