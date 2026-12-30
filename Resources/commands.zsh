# Lệnh tải và chuyển đổi của VnE Downloader, dựa trên bộ alias zsh có sẵn.
# App nạp file này, không đọc ~/.zshrc của máy đang chạy.
# App đặt sẵn:
#   LAM_RESOURCES  thư mục chứa file này
#   LAM_BROWSER    trình duyệt lấy đăng nhập (rỗng = không dùng)
#   LAM_APP        tệp chạy của app, dùng để đưa file vào Thùng rác
#   LAM_SUFFIX     hậu tố tên file khi tải theo đoạn (rỗng = tải cả video)
#   LAM_NAME       mẫu tên file cho yt-dlp, chưa có hậu tố và đuôi file
#   LAM_GDL_NAME   mẫu tên file cho gallery-dl, chưa có đuôi file
#   LAM_LETTERS    giu-dau | bo-dau | gach-duoi: chọn ten-*.conf và ten-*.json

typeset -ga _media_speed_args _media_generic_args _media_cookie_args
_media_speed_args=(-N 32)
_media_generic_args=(
  --extractor-args 'generic:impersonate=chrome120'
  --output-na-placeholder ''
)
_media_cookie_args=()
[[ -n "${LAM_BROWSER:-}" ]] && _media_cookie_args=(--cookies-from-browser "$LAM_BROWSER")
: "${LAM_SUFFIX:=}"
: "${LAM_LETTERS:=gach-duoi}"
: "${LAM_NAME:=%(uploader,channel,webpage_url_domain).40U_%(id).40s}"
typeset -ga _media_name_args
_media_name_args=(
  --config-locations "$LAM_RESOURCES/ten-$LAM_LETTERS.conf"
  -o "${LAM_NAME}${LAM_SUFFIX}.%(ext)s"
)

# yt — General video: YouTube, TikTok, X, etc.
_lam_yt() {
  command yt-dlp \
    "${_media_generic_args[@]}" \
    -S 'res,ext' \
    "${_media_name_args[@]}" \
    "${_media_speed_args[@]}" \
    "$@"
}

# ytmp3 — Audio only, MP3 at best VBR quality.
_lam_ytmp3() {
  command yt-dlp \
    "${_media_cookie_args[@]}" \
    "${_media_generic_args[@]}" \
    -x --audio-format mp3 --audio-quality 0 \
    "${_media_name_args[@]}" \
    "${_media_speed_args[@]}" \
    "$@"
}

# yt264 — Best available H.264 video, M4A audio, MP4 output.
_lam_yt264() {
  command yt-dlp \
    -f 'bv*[vcodec^=avc1]+ba[ext=m4a]/b[ext=mp4][vcodec^=avc1]' \
    --merge-output-format mp4 \
    "${_media_name_args[@]}" \
    "${_media_speed_args[@]}" \
    "$@"
}

# Resolve Instagram cookies; prefer the conventional config directory.
_media_ig_cookie() {
  local candidate
  for candidate in \
    "$HOME/.config/gallery-dl/instagram-cookies.txt" \
    "$HOME/ig_cookies.txt"; do
    if [[ -f "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

# gdl — Ảnh / bộ sưu tập: gallery-dl trước; không ra file nào thì thử yt-dlp.
# Tham số đầu là link, phần còn lại nối vào gallery-dl.
# LAM_PHOTOS_ONLY=1: bỏ qua video, và không thử yt-dlp.
_lam_gdl() {
  local url="$1" cookie list rc got=0
  local -a cookie_args=() login=() only=()
  shift

  case "$url" in
    *instagram.com/*)
      login=("${_media_cookie_args[@]}")
      if [[ "${LAM_LOGIN_ALL:-}" != 1 ]] && cookie="$(_media_ig_cookie)"; then cookie_args=(--cookies "$cookie")
      else cookie_args=("${login[@]}"); fi ;;
    *facebook.com/*|*fb.watch/*)
      login=("${_media_cookie_args[@]}"); cookie_args=("${login[@]}") ;;
    *) [[ "${LAM_LOGIN_ALL:-}" == 1 ]] && { login=("${_media_cookie_args[@]}"); cookie_args=("${login[@]}") } ;;
  esac
  [[ "${LAM_PHOTOS_ONLY:-}" == 1 ]] &&
    only=(--filter 'extension not in ("mp4", "webm", "mov", "m4v", "mkv", "avi", "flv", "ts", "m3u8", "mpd", "mp3", "m4a")')

  list="$(mktemp "${TMPDIR:-/tmp}/gdl.XXXXXXXX")" || return 1
  command gallery-dl \
    --config-ignore --config "$LAM_RESOURCES/gallery-dl.json" \
    --config "$LAM_RESOURCES/ten-$LAM_LETTERS.json" \
    "${cookie_args[@]}" "${only[@]}" \
    -d "$PWD" -o 'directory=[]' \
    --filename "${LAM_GDL_NAME}.{extension}" \
    "$@" "$url" | tee "$list"
  rc=${pipestatus[1]}
  [[ -s "$list" ]] && got=1
  command rm -f -- "$list"
  (( got )) && return $rc

  if [[ "${LAM_PHOTOS_ONLY:-}" == 1 ]]; then
    (( rc )) || print -r -- 'ERROR: Link này không có ảnh nào. Bỏ chọn “Chỉ lấy ảnh” để lấy cả video.'
    return $(( rc ? rc : 1 ))
  fi
  print -r -- '[gallery-dl] Không ra file nào, thử yt-dlp'
  _lam_yt "${login[@]}" --no-playlist "$url"
}

# Shared encoder settings (used by ff264 and ff264_batch).
typeset -ga _ff264_encode_args
_ff264_encode_args=(
  -c:v libx264
  -preset ultrafast
  -crf 18
  -pix_fmt yuv420p
  -c:a aac
  -b:a 192k
)

# Internal: read an FFprobe field. An empty selector means all streams.
_ff264_probe() {
  local file="$1" selector="$2" field="$3"
  local -a select_args=()
  [[ -n "$selector" ]] && select_args=(-select_streams "$selector")

  command ffprobe -v error \
    "${select_args[@]}" \
    -show_entries "$field" \
    -of default=nw=1:nk=1 \
    "$file"
}

# Internal: audio must be AAC, or absent.
_ff264_aac_only() {
  [[ -z "$1" ]] && return 0
  [[ -z "$(printf '%s\n' "$1" | grep -v '^aac$')" ]]
}

# Internal: write to a temporary directory, verify output, then publish.
# Subshell isolates the cleanup trap from the interactive Terminal.
_ff264_write() (
  local in="$1" out="$2"
  shift 2
  local tmpdir tmp vc pf ac

  if [[ -e "$out" || -L "$out" ]]; then
    printf 'Skip (output exists): %s\n' "$out" >&2
    return 1
  fi

  tmpdir="$(mktemp -d "${out}.tmp.XXXXXXXX")" || return 1
  tmp="$tmpdir/output.mp4"
  trap 'rm -rf -- "$tmpdir"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  command ffmpeg -hide_banner -nostdin -n -xerror \
    -i "$in" \
    -map 0:V:0 -map '0:a?' \
    "$@" \
    -movflags +faststart \
    "$tmp" || return 1

  [[ -s "$tmp" ]] || return 1
  vc="$(_ff264_probe "$tmp" V:0 stream=codec_name)" || return 1
  pf="$(_ff264_probe "$tmp" V:0 stream=pix_fmt)" || return 1
  ac="$(_ff264_probe "$tmp" a stream=codec_name)" || return 1

  [[ "$vc" == h264 && "$pf" == yuv420p ]] || return 1
  _ff264_aac_only "$ac" || return 1

  # Never overwrite an existing destination (including a broken symlink).
  [[ ! -e "$out" && ! -L "$out" ]] || return 1
  command mv -n -- "$tmp" "$out" || return 1
  [[ ! -e "$tmp" && -f "$out" && ! -L "$out" && -s "$out" ]]
)

# Internal: verify duration and stream types before deleting an original.
# If a subtitle, timecode, extra video track, etc. would be lost, keep source.
_ff264_can_delete() {
  local in="$1" out="$2"
  local src_streams dst_streams src_duration dst_duration

  src_streams="$(_ff264_probe "$in" '' stream=codec_type)" || return 1
  dst_streams="$(_ff264_probe "$out" '' stream=codec_type)" || return 1

  [[ "$(printf '%s\n' "$src_streams" | LC_ALL=C sort)" == \
     "$(printf '%s\n' "$dst_streams" | LC_ALL=C sort)" ]] || return 1

  src_duration="$(_ff264_probe "$in" '' format=duration)" || return 1
  dst_duration="$(_ff264_probe "$out" '' format=duration)" || return 1

  # Allow small differences due to container/frame rounding, not missing clips.
  LC_ALL=C awk -v a="$src_duration" -v b="$dst_duration" 'BEGIN {
    if (a !~ /^[0-9]+(\.[0-9]+)?$/ || b !~ /^[0-9]+(\.[0-9]+)?$/) exit 1
    if (a <= 0 || b <= 0) exit 1
    d = a - b; if (d < 0) d = -d
    exit !(d <= 0.5)
  }'
}

# ff264 — Encode a single video. Always keep the original.
# Usage: ff264 <file> [additional ffmpeg options]
ff264() {
  if (( $# == 0 )); then
    printf 'Usage: ff264 <file> [ffmpeg options]\n' >&2
    return 1
  fi

  local in="${1:a}"
  shift
  local out="${in:r}_encoded.mp4"

  [[ -f "$in" ]] || { printf 'File not found: %s\n' "$in" >&2; return 1; }
  _ff264_write "$in" "$out" "${_ff264_encode_args[@]}" "$@"
}

# Đưa file vào Thùng rác thay vì xoá hẳn.
_media_trash() { "$LAM_APP" --trash "$1"; }

# Premiere đọc chắc chắn: MP4/MOV chứa H.264 8-bit 4:2:0 hoặc HEVC, tiếng AAC/MP3 hoặc không có tiếng.
# AV1, VP9, WebM, MKV, Opus: chưa được Adobe xác nhận nên coi như không đọc được.
# In ra: ready | remux | audio | encode
_premiere_plan() {
  local f="$1" vc pf ac bad_audio=0 container=0
  vc="$(_ff264_probe "$f" V:0 stream=codec_name)" && [[ -n "$vc" ]] || return 1
  pf="$(_ff264_probe "$f" V:0 stream=pix_fmt)" || return 1
  ac="$(_ff264_probe "$f" a stream=codec_name)" || return 1
  [[ -n "$ac" && -n "$(printf '%s\n' "$ac" | grep -vE '^(aac|mp3)$')" ]] && bad_audio=1
  [[ "${f:e:l}" == (mp4|mov|m4v) ]] && container=1

  if [[ "$vc" == hevc && $container == 1 && $bad_audio == 0 ]]; then print ready
  elif [[ "$vc" == h264 && "$pf" == (yuv420p|yuvj420p) ]]; then
    if (( container && ! bad_audio )); then print ready
    elif [[ "$pf" == yuv420p ]] && _ff264_aac_only "$ac"; then print remux
    elif [[ "$pf" == yuv420p ]]; then print audio
    else print encode; fi
  else print encode; fi
}

# ytpr — Bản nét nhất; nếu Premiere không đọc được thì chuyển H.264 và bỏ bản tải tạm.
# Chỉ bỏ file do chính lần chạy này tạo ra; bản đã có từ trước luôn được giữ.
# Cùng độ phân giải thì ưu tiên H.264 (khỏi mã hoá lại) và SDR (HDR chuyển sang 8-bit sẽ bạc màu).
_lam_ytpr() {
  local list f out plan rc=0 start fresh
  local -a files=() args=()
  list="$(mktemp "${TMPDIR:-/tmp}/ytpr.XXXXXXXX")" || return 1
  start="$(date +%s)"
  _lam_yt -S 'res,fps,hdr:SDR,vcodec:h264,ext' "$@" --print-to-file after_move:filepath "$list" || rc=$?
  files=("${(@fu)$(<"$list")}")
  command rm -f -- "$list"

  for f in "${files[@]}"; do
    [[ -f "$f" ]] || continue
    if ! plan="$(_premiere_plan "$f")"; then
      printf 'FAILED (probe): %s\n' "$f"; rc=1; continue
    fi
    if [[ "$plan" == ready ]]; then
      printf 'READY: %s\n' "$f"; continue
    fi
    out="${f:r}_encoded.mp4"
    fresh=0
    (( $(command stat -f %B "$f" 2>/dev/null || print 0) >= start - 2 )) && fresh=1

    # Đã chuyển từ lần trước và bản đó còn khớp: dùng lại, không báo lỗi.
    if [[ -f "$out" && ! -L "$out" ]] && [[ "$(_premiere_plan "$out" 2>/dev/null)" == ready ]] && _ff264_can_delete "$f" "$out"; then
      printf -- '-> %s\n' "$out"
      if (( fresh )); then command rm -- "$f"; else printf 'KEPT (already there): %s\n' "$f"; fi
      continue
    fi

    printf '[%s] %s\n' "$plan" "$f"
    case "$plan" in
      remux) args=(-c copy) ;;
      audio) args=(-c:v copy -c:a aac -b:a 192k) ;;
      encode) args=("${_ff264_encode_args[@]}") ;;
    esac
    if ! _ff264_write "$f" "$out" "${args[@]}"; then
      printf 'FAILED (convert), download kept: %s\n' "$f"; rc=1; continue
    fi
    printf -- '-> %s\n' "$out"
    if (( ! fresh )); then printf 'KEPT (already there): %s\n' "$f"
    elif _ff264_can_delete "$f" "$out"; then command rm -- "$f"
    else printf 'KEPT (duration/stream check did not pass): %s\n' "$f"; fi
  done
  return $rc
}

# ff264_trash — Như ff264, rồi đưa bản gốc vào Thùng rác nếu bản mới khớp thời lượng và số luồng.
ff264_trash() {
  local in="${1:a}" stamp
  local out="${in:r}_encoded.mp4"
  stamp="$(command stat -f '%d:%i:%z:%m:%c' "$in" 2>/dev/null)"
  ff264 "$in" || return 1
  if ! _ff264_can_delete "$in" "$out"; then
    printf 'KEPT (duration/stream check did not pass): %s\n' "$in"
  elif [[ -z "$stamp" || "$stamp" != "$(command stat -f '%d:%i:%z:%m:%c' "$in" 2>/dev/null)" ]]; then
    printf 'KEPT (source changed): %s\n' "$in"
  elif _media_trash "$in"; then
    printf 'DELETED: %s\n' "$in"
  else
    printf 'KEPT (could not move to Trash): %s\n' "$in"
  fi
}

# ff264_batch — Convert incompatible videos; delete originals after validation.
#   -r          Include subdirectories
#   -n          Dry run; no files are modified
#   -v          VP9 sources only
#   -k          Keep originals
#   [folder]    Default: current directory
#   -- ...      Extra encoder options; automatically keep originals
ff264_batch() {
  local recurse=0 dry=0 onlyvp9=0 keep=0
  local root='.'
  local -a fargs=() files=() find_args=()
  local in out base vc pf ac fmt mode source_stamp current_stamp
  local planned=0 converted=0 deleted=0 preserved=0 skipped=0 failed=0

  while (( $# > 0 )); do
    case "$1" in
      -r) recurse=1; shift ;;
      -n) dry=1; shift ;;
      -v) onlyvp9=1; shift ;;
      -k) keep=1; shift ;;
      -h|--help)
        printf 'Usage: ff264_batch [-r] [-n] [-v] [-k] [folder] [-- ffmpeg options]\n'
        return 0 ;;
      --) shift; fargs=("$@"); break ;;
      -*) printf 'Unknown option: %s\n' "$1" >&2; return 1 ;;
      *) root="$1"; shift ;;
    esac
  done

  [[ -d "$root" ]] || { printf 'Folder not found: %s\n' "$root" >&2; return 1; }
  root="${root:a}"

  if (( ${#fargs[@]} > 0 )); then
    keep=1
    printf 'Custom FFmpeg options: originals will be kept.\n'
  fi

  # Snapshot input files; never enter orphaned encoder temporary directories.
  (( recurse == 0 )) && find_args=(-maxdepth 1)
  while IFS= read -r -d '' in; do
    files+=("$in")
  done < <(find "$root" "${find_args[@]}" \
    -type d -name '*_encoded.mp4.tmp.*' -prune -o -type f -print0)

  for in in "${files[@]}"; do
    base="${in:t:l}"

    case "$base" in
      *_encoded.mp4) (( skipped += 1 )); continue ;;
      *.mp4|*.m4v|*.mov|*.mkv|*.webm|*.avi|*.flv|*.wmv|*.asf|*.mpg|*.mpeg|*.m2v|*.mts|*.m2ts|*.ts|*.3gp|*.3g2|*.vob|*.ogv|*.rm|*.rmvb|*.mxf|*.f4v|*.divx|*.h264|*.hevc) ;;
      *) continue ;;
    esac

    out="${in:r}_encoded.mp4"
    if [[ -e "$out" || -L "$out" ]]; then
      printf 'SKIP (output exists): %s\n' "$out"
      (( skipped += 1 )); continue
    fi

    if ! vc="$(_ff264_probe "$in" V:0 stream=codec_name)" || [[ -z "$vc" ]]; then
      printf 'SKIP (no readable video): %s\n' "$in"
      (( skipped += 1 )); continue
    fi

    if (( onlyvp9 )) && [[ "$vc" != vp9 ]]; then
      (( skipped += 1 )); continue
    fi

    if ! pf="$(_ff264_probe "$in" V:0 stream=pix_fmt)" ||
       ! ac="$(_ff264_probe "$in" a stream=codec_name)" ||
       ! fmt="$(_ff264_probe "$in" '' format=format_name)"; then
      printf 'FAILED (probe): %s\n' "$in"
      (( failed += 1 )); continue
    fi

    # Avoid unnecessary re-encoding: copy video/audio if already compliant.
    mode=encode
    if [[ "$vc" == h264 && "$pf" == yuv420p ]] && _ff264_aac_only "$ac"; then
      if [[ "${in:e:l}" == mp4 && ",$fmt," == *,mp4,* ]]; then
        printf 'OK (already compliant): %s\n' "$in"
        (( skipped += 1 )); continue
      fi
      mode=remux
    elif [[ "$vc" == h264 && "$pf" == yuv420p ]]; then
      mode=audio
    fi

    (( planned += 1 ))
    printf '\n[%s] %s\n  -> %s\n' "$mode" "$in" "$out"

    if (( dry )); then
      if (( keep )); then
        printf 'DRY RUN: convert and keep original.\n'
      else
        printf 'DRY RUN: convert; delete original only if validated.\n'
      fi
      continue
    fi

    # Capture source identity and modification state before conversion.
    source_stamp="$(command stat -f '%d:%i:%z:%m:%c' "$in" 2>/dev/null)" || source_stamp=''

    local rc=0
    case "$mode" in
      remux) _ff264_write "$in" "$out" -c copy || rc=$? ;;
      audio) _ff264_write "$in" "$out" -c:v copy -c:a aac -b:a 192k "${fargs[@]}" || rc=$? ;;
      encode) ff264 "$in" "${fargs[@]}" || rc=$? ;;
    esac

    if (( rc != 0 )) || [[ ! -s "$out" ]]; then
      printf 'FAILED — original preserved: %s\n' "$in"
      (( failed += 1 )); continue
    fi

    (( converted += 1 ))
    if (( keep )); then
      printf 'KEPT: %s\n' "$in"
      (( preserved += 1 ))
    elif ! _ff264_can_delete "$in" "$out"; then
      printf 'KEPT (duration/stream check did not pass): %s\n' "$in"
      (( preserved += 1 ))
    elif [[ -z "$source_stamp" ]] || ! current_stamp="$(command stat -f '%d:%i:%z:%m:%c' "$in" 2>/dev/null)" || [[ "$source_stamp" != "$current_stamp" ]]; then
      printf 'KEPT (source changed or could not be checked): %s\n' "$in"
      (( preserved += 1 ))
    elif _media_trash "$in"; then
      printf 'DELETED: %s\n' "$in"
      (( deleted += 1 ))
    else
      printf 'FAILED (could not delete): %s\n' "$in"
      (( preserved += 1, failed += 1 ))
    fi
  done

  printf '\n========== FF264 BATCH SUMMARY ==========\n'
  printf 'Planned:            %d\n' "$planned"
  printf 'Converted:          %d\n' "$converted"
  printf 'Originals deleted:  %d\n' "$deleted"
  printf 'Originals kept:     %d\n' "$preserved"
  printf 'Skipped:            %d\n' "$skipped"
  printf 'Failed:             %d\n' "$failed"
  printf '=========================================\n'
  (( failed == 0 ))
}
