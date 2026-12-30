import SwiftUI

/// Màu VnExpress, cùng giá trị với VnExpress GIF Maker.
enum Brand {
    /// #9F224E: mảng màu, nút chính (chữ trắng trên nền này).
    static let red = Color(red: 0x9F / 255, green: 0x22 / 255, blue: 0x4E / 255)
    /// Cho icon và nét mảnh: đỏ thương hiệu ở nền sáng, sắc sáng hơn (#E2427C) ở nền tối.
    static let accent = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0xE2 / 255, green: 0x42 / 255, blue: 0x7C / 255, alpha: 1)
            : NSColor(srgbRed: 0x9F / 255, green: 0x22 / 255, blue: 0x4E / 255, alpha: 1)
    })
}

/// Checkbox màu thương hiệu; checkbox mặc định theo màu hệ thống của từng máy.
struct BrandCheckbox: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: c.isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15)).foregroundStyle(c.isOn ? Brand.accent : .secondary)
                c.label
            }
            .opacity(enabled ? 1 : 0.45).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

/// Dải đỏ trên cùng: tên app và hai tab.
struct BrandHeader: View {
    @Binding var tab: Int
    private let tabs = ["Tải về", "Chuyển H.264"]
    var body: some View {
        HStack(spacing: 4) {
            Text("VnE Downloader").font(.headline).foregroundStyle(.white)
            Spacer()
            ForEach(tabs.indices, id: \.self) { i in
                Button { tab = i } label: {
                    Text(tabs[i]).fontWeight(.medium)
                        .foregroundStyle(tab == i ? Brand.red : .white)
                        .padding(.horizontal, 14).padding(.vertical, 4)
                        .background(tab == i ? Color.white : .white.opacity(0.14), in: .rect(cornerRadius: 7))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain).focusable(false).keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                .accessibilityAddTraits(tab == i ? .isSelected : [])
            }
        }
        .padding(.leading, 84).padding(.trailing, 14).frame(height: 40)
        .background(Brand.red)
    }
}
