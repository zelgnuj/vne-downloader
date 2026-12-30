# VnE Downloader

App tải video, âm thanh và ảnh cho người dựng video, xuất ra file kéo thẳng vào Premiere. Chạy trên macOS.

## Cài đặt

Yêu cầu: Mac chip Apple, macOS 14 trở lên. Không cần cài Homebrew, yt-dlp hay ffmpeg.

1. Tải **VnE-Downloader.dmg** ở [Releases](https://github.com/zelgnuj/vne-downloader/releases/latest), mở ra, kéo app vào **Applications**.
2. Lần đầu mở: bấm **Xong** ở thông báo của macOS, vào **Cài đặt hệ thống › Quyền riêng tư & Bảo mật**, bấm **Vẫn mở**.
3. App tự tải bộ công cụ, khoảng nửa phút, cần mạng.

Mỗi ngày một lần, kể cả khi để app mở liên tục, app tự nâng cấp yt-dlp, gallery-dl, ffmpeg và hỏi nếu có bản app mới.

## Cách dùng

Chọn thư mục, dán link (mỗi dòng một link), chọn kiểu tải, bấm **Tải về** (⌘↩).

| Kiểu | Dùng khi |
|---|---|
| **Nét nhất cho Premiere** | Lấy bản cao nhất, chỉ encode H.264 khi Premiere không đọc được |
| **H.264 nhanh (tới 1080p)** | Không muốn chờ encode |
| **Video gốc nét nhất** | Giữ nguyên file gốc, có thể là VP9/AV1 |
| **Chỉ âm thanh MP3** | Chỉ lấy tiếng |
| **Ảnh / bộ sưu tập** | Ảnh trên X, Instagram, album, trang cá nhân |

- **Chỉ tải một đoạn:** nhập mốc như `1:23` tới `2:10`.
- **Tên file…** (trên nút Tải về): đặt tên theo kênh, tiêu đề, ngày; giữ hoặc bỏ dấu tiếng Việt; giới hạn độ dài.
- **Tab Chuyển H.264** (⌘2): thả video hoặc thư mục vào để chuyển.
- **Bài riêng tư trên Facebook, Instagram:** cần đăng nhập trong trình duyệt và cho phép app đọc trình duyệt đó. Tải không được thì bấm **Cách xử lý…** ở mục bị lỗi. Nhóm kín thì tài khoản phải là thành viên.

Chỉ tải nội dung bạn có quyền sử dụng.

## Phát triển

```bash
./build.sh                        # dựng "VnE Downloader.app"
./build.sh --dist                 # thêm dist/VnE-Downloader.dmg và .zip
./release.sh 1.3 "Ghi chú"        # đổi số bản, commit, gắn tag, phát hành
Vendor/build-ffmpeg.sh /tmp/ff    # dựng lại ffmpeg, ffprobe
```

- `Sources/`: app SwiftUI. `Resources/commands.zsh`: các lệnh tải và chuyển đổi mà app chạy.
- `Resources/ten-*`: bảng xử lý dấu và ký tự trong tên file.

## Thành phần đi kèm

- [FFmpeg](https://ffmpeg.org) 9.1 (GPL v2 trở lên) với x264, LAME, dav1d. Địa chỉ mã nguồn, phiên bản và cách dựng nằm trong `Vendor/build-ffmpeg.sh`.
- [uv](https://github.com/astral-sh/uv) (MIT hoặc Apache 2.0).
- Tải về khi chạy: [yt-dlp](https://github.com/yt-dlp/yt-dlp), [gallery-dl](https://github.com/mikf/gallery-dl), [ffmpeg của Martin Riedl](https://ffmpeg.martin-riedl.de).
