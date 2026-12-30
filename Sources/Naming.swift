import SwiftUI

/// Cách đặt tên file tải về. Người dùng ghép các ô {kênh}, {tiêu đề}, {ngày}, {id};
/// ở đây dịch sang mẫu của yt-dlp và gallery-dl. Việc bỏ dấu nằm trong Resources/ten-*.conf và ten-*.json.
struct NameStyle: Equatable {
    enum Preset: String, CaseIterable, Identifiable {
        case channelID, title, channelTitle, dateTitle, custom
        var id: String { rawValue }
        var label: String {
            switch self {
            case .channelID: "Kênh, ID (ngắn nhất)"
            case .title: "Tiêu đề"
            case .channelTitle: "Kênh, tiêu đề"
            case .dateTitle: "Ngày đăng, tiêu đề"
            case .custom: "Tự đặt…"
            }
        }
        var template: String {
            switch self {
            case .channelID: "{kênh}_{id}"
            case .title: "{tiêu đề} [{id}]"
            case .channelTitle: "{kênh} - {tiêu đề} [{id}]"
            case .dateTitle, .custom: "{ngày} {tiêu đề} [{id}]"
            }
        }
    }
    enum Letters: String, CaseIterable, Identifiable {
        case keep = "giu-dau", plain = "bo-dau", underscore = "gach-duoi"
        var id: String { rawValue }
        var label: String {
            switch self {
            case .keep: "Giữ dấu: Đà Nẵng"
            case .plain: "Bỏ dấu: Da Nang"
            case .underscore: "Bỏ dấu, nối bằng _: Da_Nang"
            }
        }
    }
    enum Field: String, CaseIterable { case channel = "kênh", title = "tiêu đề", date = "ngày", id = "id" }
    enum Part { case text(String), field(Field) }

    var preset = Preset.channelID
    var custom = ""
    var letters = Letters.underscore
    var titleLength = 80

    var template: String {
        let t = custom.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespaces)
        return preset == .custom && !t.isEmpty ? t : preset.template
    }
    var parts: [Part] {
        var out: [Part] = [], t = template[...]
        while let m = t.firstMatch(of: /\{([^{}]*)\}/) {
            if let f = Field(rawValue: m.1.lowercased().trimmingCharacters(in: .whitespaces)) {
                out += [.text(clean(String(t[..<m.range.lowerBound]))), .field(f)]
            } else { out.append(.text(clean(String(t[..<m.range.upperBound])))) }
            t = t[m.range.upperBound...]
        }
        out.append(.text(clean(String(t))))
        // Tên bắt đầu bằng dấu chấm sẽ bị ẩn trong Finder.
        if case .text(let s)? = out.first { out[0] = .text(String(s.drop { $0 == "." || $0 == "-" || $0 == " " })) }
        return out
    }
    func uses(_ f: Field) -> Bool { parts.contains { if case .field(f) = $0 { true } else { false } } }
    /// Mục trong {} mà app không hiểu, thường là gõ sai.
    var unknown: String? {
        template.matches(of: /\{([^{}]*)\}/).first { Field(rawValue: $0.1.lowercased().trimmingCharacters(in: .whitespaces)) == nil }.map { String($0.output.0) }
    }

    /// Chữ người dùng tự gõ: bỏ ký tự không dùng được trong tên file, xử lý dấu như phần còn lại.
    private func clean(_ s: String) -> String {
        var t = s.replacing(/[\/\\:|]/, with: "-").replacing(/["*<>?\p{Cc}{}]/, with: "")
        if letters != .keep { t = Self.fold(t) }
        return letters == .underscore ? t.replacing(/\s/, with: "_") : t
    }
    static func fold(_ s: String) -> String {
        s.replacingOccurrences(of: "đ", with: "d").replacingOccurrences(of: "Đ", with: "D").folding(options: .diacriticInsensitive, locale: nil)
    }

    func ytDlp() -> String {
        parts.map {
            switch $0 {
            case .text(let s): s.replacingOccurrences(of: "%", with: "%%")
            case .field(.channel): "%(uploader,channel,webpage_url_domain).40U"
            case .field(.title): "%(title).\(titleLength)U"
            case .field(.date): "%(upload_date>%Y-%m-%d,epoch>%Y-%m-%d)s"
            case .field(.id): "%(id).40s"
            }
        }.joined()
    }

    func galleryDl(url: String) -> String {
        let x = Mode.host(url, in: ["x.com", "twitter.com"])
        let name = parts.map {
            switch $0 {
            case .text(let s): s
            case .field(.channel): x ? "{user[name]:[:40]}" : "{username|account|uploader|channel|author[name]|user[name]|owner[name]|category:[:40]}"
            case .field(.title): "{title|content|description|caption|filename:[:\(titleLength)]}"
            case .field(.date): "{date|_now:%Y-%m-%d}"
            case .field(.id): x ? "{tweet_id}" : "{media_id|id|post_id|tweet_id|shortcode|post_shortcode|filename}"
            }
        }.joined()
        // Một bài có nhiều ảnh: thêm số thứ tự để tên không trùng nhau.
        return preset == .channelID && !x ? name : name + "{num:?_//}"
    }

    /// Tên mẫu để xem trước trong app.
    var example: String {
        parts.map {
            switch $0 {
            case .text(let s): return s
            case .field(.date): return "2026-12-30"
            case .field(.id): return "dQw4w9WgXcQ"
            case .field(let f):
                var t = f == .channel ? "Báo VnExpress" : "Cháy lớn ở Đà Nẵng - hàng trăm người sơ tán trong đêm, giao thông qua khu vực trung tâm thành phố ùn tắc kéo dài nhiều giờ liền"
                if letters != .keep { t = Self.fold(t) }
                t = String(t.prefix(f == .channel ? 40 : titleLength))
                return letters == .underscore ? t.replacing(/[\s,]+/, with: "_").trimmingCharacters(in: ["_"]) : t
            }
        }.joined() + ".mp4"
    }
}

/// Dòng "Tên file" ngay trên nút Tải về; bấm để mở phần cài đặt.
struct NameRow: View {
    let style: NameStyle
    @Binding var preset: NameStyle.Preset
    @Binding var custom: String
    @Binding var letters: NameStyle.Letters
    @Binding var length: Int
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "character.cursor.ibeam").foregroundStyle(.secondary)
                Text(style.example).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text("Tên file…").foregroundStyle(Brand.accent)
            }
            .font(.callout).contentShape(.rect)
        }
        .buttonStyle(.plain).focusable(false).help("Ví dụ: \(style.example)")
        .accessibilityLabel("Cách đặt tên file. Ví dụ: \(style.example)")
        .popover(isPresented: $open, arrowEdge: .top) { editor }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Đặt tên theo", selection: $preset) { ForEach(NameStyle.Preset.allCases) { Text($0.label).tag($0) } }
            if preset == .custom {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Mẫu tên", text: $custom, prompt: Text(NameStyle.Preset.custom.template))
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Text("Thêm").foregroundStyle(.secondary)
                        ForEach(NameStyle.Field.allCases, id: \.self) { f in Button(f.rawValue) { custom += "{\(f.rawValue)}" } }
                    }.controlSize(.small)
                    if let bad = style.unknown { warning("Không hiểu \(bad). Chỉ dùng bốn mục ở trên.") }
                    else if !style.uses(.id) { warning("Không có {id}: hai video trùng tên thì video sau có thể bị bỏ qua.") }
                }
            }
            Picker("Dấu tiếng Việt", selection: $letters) { ForEach(NameStyle.Letters.allCases) { Text($0.label).tag($0) } }
            Picker("Tiêu đề dài tối đa", selection: $length) { ForEach([40, 60, 80, 120], id: \.self) { Text("\($0) ký tự").tag($0) } }
                .disabled(!style.uses(.title))
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("Ví dụ").font(.caption).foregroundStyle(.secondary)
                Text(style.example).font(.system(.callout, design: .monospaced)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(width: 380).tint(Brand.accent)
    }
    private func warning(_ s: String) -> some View {
        Text(s).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }
}
