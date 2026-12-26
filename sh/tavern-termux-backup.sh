#!/usr/bin/env bash
set -euo pipefail

# ============================================================
#  SillyTavern / Termux 数据备份恢复工具（菜单驱动，无需参数）
# ============================================================

usage() {
    cat <<'EOF'
用法：tavern-termux-backup.sh [-h]

不带参数直接运行，进入交互面板：
  第一层：选择 恢复模式 / 备份模式
  第二层：选择 酒馆数据 / Termux 数据

  -h, --help   显示帮助
EOF
}

# ---------- 环境判定 ----------
is_termux_environment_marker() {
    [[ -n "${TERMUX_VERSION:-}" ]] && return 0
    [[ "${PREFIX:-}" == */data/data/com.termux/files/usr ]] && return 0
    [[ -d /data/data/com.termux/files/home || -d /data/data/com.termux/files/usr ]] && return 0
    command -v termux-setup-storage >/dev/null 2>&1 && return 0
    command -v termux-download >/dev/null 2>&1 && return 0
    return 1
}

is_android_mobile_environment() {
    [[ -d /sdcard || -d /storage/emulated/0 ]] && return 0
    [[ "$(uname -o 2>/dev/null || true)" == "Android" ]] && return 0
    return 1
}

has_linux_distribution_release() {
    [[ -f /etc/os-release ]] && return 0
    [[ -f /etc/debian_version || -f /etc/redhat-release || -f /etc/centos-release || -f /etc/fedora-release || -f /etc/alpine-release ]] && return 0
    return 1
}

has_distribution_package_manager() {
    command -v apt-get >/dev/null 2>&1 || command -v apt >/dev/null 2>&1 || command -v dnf >/dev/null 2>&1 || command -v yum >/dev/null 2>&1
}

termux_prefix_path() {
    local p="${PREFIX:-/data/data/com.termux/files/usr}"
    printf '%s\n' "${p%/}"
}

termux_home_path() {
    local prefix files_root
    prefix="$(termux_prefix_path)"
    files_root="${prefix%/usr}"
    [[ "$files_root" == "$prefix" ]] && files_root="$(dirname "$prefix")"
    printf '%s/home\n' "$files_root"
}

describe_runtime_environment() {
    local th
    th="$(termux_home_path)"
    if [[ "${HOME:-}" == "$th" || "${HOME:-}" == "$th/"* ]]; then
        printf 'Termux 主环境'; return 0
    fi
    if is_termux_environment_marker && { has_linux_distribution_release || has_distribution_package_manager; }; then
        printf 'Termux proot'; return 0
    fi
    printf 'Linux'
}

install_package_for_command() {
    local pkg="$1" cmd="${2:-$1}"
    command -v "$cmd" >/dev/null 2>&1 && return 0
    log "未检测到 $cmd，正在自动安装：pkg install -y $pkg"
    if command -v pkg >/dev/null 2>&1; then
        pkg install -y "$pkg" >/dev/null || true
    elif command -v apt-get >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt-get update >/dev/null || true
        DEBIAN_FRONTEND=noninteractive apt-get install -y "$pkg" >/dev/null || true
    elif command -v apt >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt update >/dev/null || true
        DEBIAN_FRONTEND=noninteractive apt install -y "$pkg" >/dev/null || true
    fi
    command -v "$cmd" >/dev/null 2>&1
}

ensure_tar_available() {
    if ! install_package_for_command tar tar; then
        error "缺少 tar 命令，且自动安装失败。Termux 主环境可执行：pkg install tar。"
        exit 1
    fi
}

# ---------- 颜色 / banner ----------
COLOR_RESET=''; COLOR_BOLD=''; COLOR_DIM=''; COLOR_RED=''; COLOR_GREEN=''
COLOR_YELLOW=''; COLOR_BLUE=''; COLOR_MAGENTA=''; COLOR_CYAN=''; COLOR_WHITE=''; COLOR_REVERSE=''

init_colors() {
    [[ "${NO_COLOR:-}" == '1' ]] && return 0
    if [[ -t 1 || -t 2 || -n "${FORCE_COLOR:-}" ]]; then
        COLOR_RESET=$'\033[0m'; COLOR_BOLD=$'\033[1m'; COLOR_DIM=$'\033[2m'
        COLOR_RED=$'\033[31m'; COLOR_GREEN=$'\033[32m'; COLOR_YELLOW=$'\033[33m'
        COLOR_BLUE=$'\033[34m'; COLOR_MAGENTA=$'\033[35m'; COLOR_CYAN=$'\033[36m'
        COLOR_WHITE=$'\033[97m'; COLOR_REVERSE=$'\033[7m'
    fi
}

color_text() { local c="$1"; shift; printf '%s%s%s' "$c" "$*" "$COLOR_RESET"; }
color_rgb_text() {
    local r="$1" g="$2" b="$3"; shift 3
    [[ -z "$COLOR_RESET" ]] && { printf '%s' "$*"; return 0; }
    printf '\033[38;2;%s;%s;%sm%s%s' "$r" "$g" "$b" "$*" "$COLOR_RESET"
}
print_gradient_tokens_inline() {
    local total="$1"; shift
    local cursor=0 seg=0 sc=3 prog=0 sp=0 r g b spec token tw tm sr sg sbr er eg eb
    local stops=('255 115 213' '175 104 255' '83 173 255' '74 233 225')
    for spec in "$@"; do
        token="${spec%|*}"; tw="${spec##*|}"
        [[ "$tw" =~ ^[0-9]+$ && "$tw" -gt 0 ]] || tw=1
        if (( total > 1 )); then
            tm=$((cursor * 2 + tw - 1)); prog=$((tm * sc * 1000 / ((total - 1) * 2)))
            seg=$((prog / 1000)); sp=$((prog - seg * 1000))
            if (( seg >= sc )); then seg=$((sc - 1)); sp=1000; fi
        fi
        read -r sr sg sbr <<< "${stops[$seg]}"
        read -r er eg eb <<< "${stops[$((seg + 1))]}"
        r=$((sr + (er - sr) * sp / 1000)); g=$((sg + (eg - sg) * sp / 1000)); b=$((sbr + (eb - sbr) * sp / 1000))
        color_rgb_text "$r" "$g" "$b" "$token"
        cursor=$((cursor + tw))
    done
}
print_gradient_tokens() { print_gradient_tokens_inline "$@"; printf '\n'; }

log() { printf '%s\n' "$*"; }
warn() { printf '%s\n' "$(color_text "$COLOR_YELLOW" "$*")" >&2; }
error() { printf '%s\n' "$(color_text "$COLOR_RED" "$*")" >&2; }
success() { printf '%s\n' "$(color_text "$COLOR_GREEN" "$*")"; }

print_banner() {
    local w=61
    printf '\n'
    print_gradient_tokens "$w" '  /\_/\|7'
    print_gradient_tokens "$w" ' (｡•ᴗ•｡)  |12' \
        '数|2' '据|2' '备|2' '份|2' '恢|2' '复|2' '中|2' '枢|2'
    print_gradient_tokens "$w" '  /づ♡    |10' \
        '备|2' '份|2' '与|2' '恢|2' '复|2' '，|2' '一|2' '站|2' '式|2' '搞|2' '定|2' '喵|2'
    printf '\n'
}

STEP=0; TOTAL_STEPS=5
step() { STEP=$((STEP + 1)); printf '\r[%3d%%] %s' "$((STEP * 100 / TOTAL_STEPS))" "$*"; }
reset_steps() { STEP=0; TOTAL_STEPS="$1"; }

# ---------- 输入 ----------
tty_prompt_available() {
    [[ -c /dev/tty ]] || return 1
    (: < /dev/tty) >/dev/null 2>&1 || return 1
    (: > /dev/tty) >/dev/null 2>&1 || return 1
    return 0
}
read_line() {
    local prompt="$1" ans=''
    if tty_prompt_available; then
        printf '%s' "$prompt" > /dev/tty || true; IFS= read -r ans < /dev/tty || return 1; printf '%s\n' "$ans"; return 0
    fi
    if [[ ! -t 0 ]]; then
        printf '%s' "$prompt" >&2; IFS= read -r ans || return 1; printf '%s\n' "$ans"; return 0
    fi
    printf '%s' "$prompt" >&2; IFS= read -r ans || return 1; printf '%s\n' "$ans"; return 0
}

# ---------- 菜单 ----------
menu_mode() {
    local ans
    printf '\n' >&2
    printf '%s\n' "$(color_text "$COLOR_BOLD$COLOR_CYAN" '请选择模式：')" >&2
    printf '  %s 恢复模式\n' "$(color_text "$COLOR_GREEN" '1.')" >&2
    printf '  %s 备份模式\n' "$(color_text "$COLOR_GREEN" '2.')" >&2
    printf '  %s 退出\n' "$(color_text "$COLOR_DIM" '0.')" >&2
    while true; do
        ans="$(read_line '请输入 [0-2]：')" || return 1
        case "$ans" in
            1) echo 'restore'; return 0 ;;
            2) echo 'backup';  return 0 ;;
            0) echo 'exit';    return 0 ;;
            *) warn '无效输入，请重新输入。' ;;
        esac
    done
}

menu_project() {
    local mode="$1" ans
    printf '\n' >&2
    if [[ "$mode" == 'backup' ]]; then
        printf '%s\n' "$(color_text "$COLOR_BOLD$COLOR_CYAN" '备份模式 — 请选择项目：')" >&2
    else
        printf '%s\n' "$(color_text "$COLOR_BOLD$COLOR_CYAN" '恢复模式 — 请选择项目：')" >&2
    fi
    printf '  %s 酒馆数据（SillyTavern）\n' "$(color_text "$COLOR_GREEN" '1.')" >&2
    printf '  %s Termux 数据（home + usr）\n' "$(color_text "$COLOR_GREEN" '2.')" >&2
    printf '  %s 返回上一级\n' "$(color_text "$COLOR_DIM" '0.')" >&2
    while true; do
        ans="$(read_line '请输入 [0-2]：')" || return 1
        case "$ans" in
            1) echo 'tavern'; return 0 ;;
            2) echo 'termux'; return 0 ;;
            0) echo 'back';   return 0 ;;
            *) warn '无效输入，请重新输入。' ;;
        esac
    done
}

# ============================================================
#  酒馆数据 — 扫描 / 备份 / 恢复
# ============================================================
declare -a INSTALL_ROOT_CANDIDATES=()
declare -A KNOWN_INSTALL_ROOTS=()
declare -A ACTIVE_INSTALL_ROOT_IDENTITIES=()

canonical_path() { local t="$1"; (cd "$t" >/dev/null 2>&1 && pwd -P); }

is_sillytavern_root() {
    local d="$1"
    [[ -d "$d" ]] || return 1
    [[ -f "$d/package.json" ]] || return 1
    [[ -f "$d/start.sh" || -d "$d/public" || -d "$d/src" ]] || return 1
    [[ -f "$d/config.yaml" || -d "$d/config" || -d "$d/data" || -d "$d/plugins" || -d "$d/extensions" || -d "$d/public/scripts/extensions/third-party" ]]
}

install_root_identity_key() {
    local d="$1" id
    if id="$(stat -c '%d:%i' "$d" 2>/dev/null)"; then printf 'inode:%s\n' "$id"; else printf 'path:%s\n' "$d"; fi
}

register_install_root_candidate() {
    local c="$1" cc key
    is_sillytavern_root "$c" || return 0
    cc="$(canonical_path "$c")" || return 0
    key="$(install_root_identity_key "$cc")"
    [[ -n "${KNOWN_INSTALL_ROOTS[$key]:-}" ]] && return 0
    KNOWN_INSTALL_ROOTS["$key"]=1
    INSTALL_ROOT_CANDIDATES+=("$cc")
}

mark_active_install_root_candidate() {
    local c="$1" cc key
    is_sillytavern_root "$c" || return 0
    cc="$(canonical_path "$c")" || return 0
    key="$(install_root_identity_key "$cc")"
    ACTIVE_INSTALL_ROOT_IDENTITIES["$key"]=1
    register_install_root_candidate "$cc"
}

is_active_install_root() {
    local d="$1" key
    key="$(install_root_identity_key "$d")"
    [[ -n "${ACTIVE_INSTALL_ROOT_IDENTITIES[$key]:-}" ]]
}

resolve_install_root_from_path() {
    local p="$1"
    [[ -n "$p" ]] || return 1
    [[ -f "$p" ]] && p="$(dirname "$p")"
    while [[ -n "$p" && "$p" != "/" && "$p" != "." ]]; do
        if is_sillytavern_root "$p"; then canonical_path "$p"; return 0; fi
        p="$(dirname "$p")"
    done
    return 1
}

resolve_install_root_from_process_arg() {
    local arg="$1" cwd="$2" p="$arg"
    [[ -n "$p" ]] || return 1
    [[ "$p" == -* ]] && return 1
    [[ "$p" != /* && -n "$cwd" ]] && p="$cwd/$p"
    resolve_install_root_from_path "$p"
}

scan_running_install_roots() {
    local pd cmdline cwd resolved arg
    [[ -d /proc ]] || return 0
    for pd in /proc/[0-9]*; do
        [[ -d "$pd" ]] || continue
        cmdline="$(tr '\0' ' ' < "$pd/cmdline" 2>/dev/null)" || continue
        cwd="$(readlink "$pd/cwd" 2>/dev/null || true)"
        if resolved="$(resolve_install_root_from_path "$cwd")"; then mark_active_install_root_candidate "$resolved"; fi
        case "$cmdline" in *server.js*|*start.sh*|*SillyTavern*|*sillytavern*) ;; *) continue ;; esac
        while IFS= read -r -d '' arg; do
            case "$arg" in
                *server.js*|*start.sh*|*SillyTavern*|*sillytavern*)
                    if resolved="$(resolve_install_root_from_process_arg "$arg" "$cwd")"; then mark_active_install_root_candidate "$resolved"; fi ;;
            esac
        done < "$pd/cmdline" 2>/dev/null || true
    done
}

scan_sillytavern_roots_with_find() {
    local root="$1"
    [[ -d "$root" ]] || return 0
    local pj
    while IFS= read -r -d '' pj; do
        register_install_root_candidate "$(dirname "$pj")"
    done < <(find "$root" \( -path "$root/node_modules" -o -path "$root/.git" -o -path "$root/.cache" \) -prune \
        -o -maxdepth 5 -type f -name package.json -print0 2>/dev/null)
}

scan_proot_distro_install_roots() {
    local prefix proot_root rootfs home_dir
    prefix="$(termux_prefix_path)"; proot_root="$prefix/var/lib/proot-distro"
    [[ -d "$proot_root" ]] || return 0
    while IFS= read -r -d '' rootfs; do
        register_install_root_candidate "$rootfs/root/SillyTavern"
        register_install_root_candidate "$rootfs/root/sillytavern"
        while IFS= read -r -d '' home_dir; do
            register_install_root_candidate "$home_dir/SillyTavern"
            register_install_root_candidate "$home_dir/sillytavern"
        done < <(find "$rootfs/home" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null)
        scan_sillytavern_roots_with_find "$rootfs"
    done < <(find "$proot_root" -mindepth 1 -maxdepth 4 -type d -name rootfs -print0 2>/dev/null)
}

scan_install_roots() {
    INSTALL_ROOT_CANDIDATES=(); KNOWN_INSTALL_ROOTS=(); ACTIVE_INSTALL_ROOT_IDENTITIES=()
    local prefix files_root root extra
    prefix="$(termux_prefix_path)"; files_root="$(dirname "$prefix")"
    scan_running_install_roots
    register_install_root_candidate "$PWD"
    register_install_root_candidate "$PWD/SillyTavern"
    register_install_root_candidate "$PWD/sillytavern"
    register_install_root_candidate "$HOME/SillyTavern"
    register_install_root_candidate "$HOME/sillytavern"
    register_install_root_candidate "$HOME/root/SillyTavern"
    register_install_root_candidate "$HOME/root/sillytavern"
    for root in "$PWD" "$HOME" "$files_root" /home /opt; do scan_sillytavern_roots_with_find "$root"; done
    if [[ -n "${SILLYTAVERN_EXPORT_SCAN_ROOTS:-}" ]]; then
        while IFS= read -r extra; do [[ -n "$extra" ]] && scan_sillytavern_roots_with_find "$extra"; done \
            < <(printf '%s\n' "${SILLYTAVERN_EXPORT_SCAN_ROOTS//:/$'\n'}")
    fi
    scan_proot_distro_install_roots
}

count_files_by_extension() {
    local d="$1" ext="$2" rec="$3" depth=()
    [[ -d "$d" ]] || { printf '0\n'; return 0; }
    [[ "$rec" == '1' ]] || depth=(-maxdepth 1)
    find "$d" "${depth[@]}" -type f -iname "*.$ext" 2>/dev/null | wc -l | tr -d '[:space:]'
}

looks_like_user_content_root() {
    local d="$1" m
    local markers=("OpenAI Settings" "KoboldAI Settings" "NovelAI Settings" "TextGen Settings" \
        "context" "instruct" "QuickReplies" "sysprompt" "reasoning" "characters" "chats" "group chats" "worlds")
    for m in "${markers[@]}"; do [[ -e "$d/$m" ]] && return 0; done
    return 1
}
looks_like_nested_user_content_root() {
    local d="$1" n; n="$(basename "$d")"
    [[ "$n" == _* || "$n" == .* ]] && return 1
    [[ -f "$d/settings.json" ]] || return 1
    looks_like_user_content_root "$d"
}
resolve_user_content_roots() {
    local dr="$1" c; local -a nested=()
    [[ -d "$dr" ]] || return 0
    while IFS= read -r -d '' c; do looks_like_nested_user_content_root "$c" && nested+=("$c"); done \
        < <(find "$dr" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null)
    if ((${#nested[@]} > 0)); then printf '%s\0' "${nested[@]}"; return 0; fi
    looks_like_user_content_root "$dr" && printf '%s\0' "$dr"
}
count_tavern_content_stats() {
    local root="$1" ur inc cards=0 dialogues=0
    while IFS= read -r -d '' ur; do
        inc="$(count_files_by_extension "$ur/characters" png 0)"; cards=$((cards + inc))
        inc="$(count_files_by_extension "$ur/chats" jsonl 1)"; dialogues=$((dialogues + inc))
        inc="$(count_files_by_extension "$ur/group chats" jsonl 1)"; dialogues=$((dialogues + inc))
    done < <(resolve_user_content_roots "$root/data")
    printf '%s %s\n' "$cards" "$dialogues"
}

select_tavern_root() {
    scan_install_roots
    local n="${#INSTALL_ROOT_CANDIDATES[@]}"
    if (( n == 0 )); then error "未找到酒馆目录。"; return 1; fi
    if (( n == 1 )); then
        printf '%s\n' "$(color_text "$COLOR_GREEN" "只找到 1 个 SillyTavern，直接选中：${INSTALL_ROOT_CANDIDATES[0]}")" >&2
        printf '%s\n' "${INSTALL_ROOT_CANDIDATES[0]}"; return 0
    fi
    local i stats cards dl active ans
    printf '\n' >&2
    printf '%s\n' "$(color_text "$COLOR_BOLD$COLOR_CYAN" "喵呜，找到 $n 个 SillyTavern 实例，请选一个：")" >&2
    for ((i = 0; i < n; i++)); do
        stats="$(count_tavern_content_stats "${INSTALL_ROOT_CANDIDATES[$i]}")"
        cards="${stats%% *}"; dl="${stats##* }"
        active='未检测到运行'; is_active_install_root "${INSTALL_ROOT_CANDIDATES[$i]}" && active='运行中'
        printf '  [%d] %s\n' "$((i + 1))" "$(color_text "$COLOR_GREEN" "$active")" >&2
        printf '      🐱 角色卡：%s 张 | 📖 聊天历史：%s 条\n' "$cards" "$dl" >&2
        printf '      📍 路径：%s\n' "$(color_text "$COLOR_BLUE" "${INSTALL_ROOT_CANDIDATES[$i]}")" >&2
    done
    while true; do
        ans="$(read_line "请输入编号 [1-$n]（直接回车取消）：")" || return 1
        [[ -z "$ans" ]] && return 1
        if [[ "$ans" =~ ^[0-9]+$ ]] && (( ans >= 1 && ans <= n )); then
            printf '%s\n' "${INSTALL_ROOT_CANDIDATES[$((ans - 1))]}"; return 0
        fi
        warn '无效编号，请重新输入。'
    done
}

detect_output_dir() {
    local c
    if [[ -n "${SILLYDROID_OUTPUT_DIR:-}" ]] && mkdir -p "$SILLYDROID_OUTPUT_DIR" 2>/dev/null; then
        canonical_path "$SILLYDROID_OUTPUT_DIR"; return 0
    fi
    for c in /sdcard/Download /storage/emulated/0/Download /sdcard /storage/emulated/0 "${HOME:-}/storage/shared/Download"; do
        [[ -d "$c" && -w "$c" ]] || continue
        canonical_path "$c"; return 0
    done
    canonical_path "$PWD"
}

copy_or_create_empty_dir() {
    local src="$1" dst="$2"
    if [[ -d "$src" ]]; then mkdir -p "$dst"; cp -a "$src"/. "$dst"/; else mkdir -p "$dst"; fi
}

tavern_backup() {
    reset_steps 6
    ensure_tar_available
    local root; root="$(select_tavern_root)" || return 1
    local out; out="$(detect_output_dir)"
    local ts name archive
    ts="$(date +%Y%m%d-%H%M%S)"
    name="sillytavern-backup-${ts}"
    archive="$out/$name.tar.gz"

    local selected cards dl
    selected="$(count_tavern_content_stats "$root")"; cards="${selected%% *}"; dl="${selected##* }"
    log "安装目录：$(color_text "$COLOR_BLUE" "$root")"
    log "内容统计：角色卡 $(color_text "$COLOR_GREEN" "$cards")，聊天历史 $(color_text "$COLOR_GREEN" "$dl")"
    log "归档路径：$(color_text "$COLOR_BLUE" "$archive")"

    STEP=0
    local tmp; tmp="$(mktemp -d)"; trap 'rm -rf "${tmp:-}"' EXIT
    local p="$tmp/payload"; mkdir -p "$p/config" "$p/data" "$p/plugins" "$p/public/scripts/extensions"

    step "拷贝配置"
    [[ -d "$root/config" ]] && cp -a "$root/config/." "$p/config/"
    [[ -f "$root/config.yaml" ]] && cp -a "$root/config.yaml" "$p/config/config.yaml"
    step "拷贝数据"
    [[ -d "$root/data" ]] && cp -a "$root/data/." "$p/data/"
    step "拷贝插件"
    [[ -d "$root/plugins" ]] && cp -a "$root/plugins/." "$p/plugins/"
    step "拷贝扩展"
    if [[ -d "$root/public/scripts/extensions" ]]; then
        cp -a "$root/public/scripts/extensions/." "$p/public/scripts/extensions/"
    elif [[ -d "$root/extensions" ]]; then
        mkdir -p "$p/public/scripts/extensions/third-party"
        cp -a "$root/extensions/." "$p/public/scripts/extensions/third-party/"
    fi
    step "打包校验"
    (cd "$p" && tar -czf "$archive" config data plugins public) || { error '打包失败。'; return 1; }
    tar -tzf "$archive" >/dev/null 2>&1 || { error '归档校验失败。'; return 1; }
    trap - EXIT; rm -rf "$tmp"
    step "备份完成"
    printf '\n'; success "酒馆备份成功：$(color_text "$COLOR_GREEN" "$archive")"
}

tavern_restore() {
    reset_steps 7
    ensure_tar_available
    local out; out="$(detect_output_dir)"
    local archive ans
    printf '\n'
    log "默认归档目录：$(color_text "$COLOR_BLUE" "$out")"
    printf '%s\n' "$(color_text "$COLOR_CYAN" '请粘贴备份文件完整路径（.tar.gz）：')"
    ans="$(read_line '归档路径：')" || return 1
    [[ -z "$ans" ]] && { warn '已取消。'; return 1; }
    archive="$ans"
    [[ -f "$archive" ]] || { error "归档不存在：$archive"; return 1; }

    local root; root="$(select_tavern_root)" || return 1
    local tmp; tmp="$(mktemp -d)"; trap 'rm -rf "${tmp:-}"' EXIT

    STEP=0
    step "解压归档"
    tar -xzf "$archive" -C "$tmp" || { error '解压失败，归档可能损坏。'; return 1; }
    step "校验结构"
    local d
    for d in config data plugins public; do
        [[ -d "$tmp/$d" ]] || { error "归档缺少 $d/ 目录。"; return 1; }
    done
    step "确认目标"
    printf '\n'
    log "将恢复到：$(color_text "$COLOR_MAGENTA" "$root")"
    ans="$(read_line '覆盖同名文件，确认恢复？[y/N]：')" || ans=''
    [[ "$ans" == 'y' || "$ans" == 'Y' ]] || { warn '已取消。'; return 1; }
    step "写回配置"
    mkdir -p "$root/config"; cp -a "$tmp/config/." "$root/config/"
    [[ -f "$tmp/config/config.yaml" ]] && cp -a "$tmp/config/config.yaml" "$root/config.yaml"
    step "写回数据"
    mkdir -p "$root/data"; cp -a "$tmp/data/." "$root/data/"
    step "写回插件与扩展"
    mkdir -p "$root/plugins"; cp -a "$tmp/plugins/." "$root/plugins/"
    if [[ -d "$tmp/public/scripts/extensions" ]]; then
        mkdir -p "$root/public/scripts/extensions"; cp -a "$tmp/public/scripts/extensions/." "$root/public/scripts/extensions/"
    fi
    trap - EXIT; rm -rf "$tmp"
    step "恢复完成"
    printf '\n'; success "酒馆恢复成功，请重启 SillyTavern 生效。"
}

# ============================================================
#  Termux 数据 — 备份 / 恢复
# ============================================================
TERMUX_EXCLUDES=(
    'home/Xeran/project/SillyTavern'
    'home/.cache'
    'home/.npm'
    'usr/tmp/*'
    'home/.suroot/.tmp'
)

termux_backup() {
    reset_steps 4
    ensure_tar_available
    local prefix files_root
    prefix="$(termux_prefix_path)"; files_root="$(dirname "$prefix")"
    [[ -d "$files_root/home" && -d "$files_root/usr" ]] || { error "在 $files_root 下未找到 home/ 与 usr/。"; return 1; }

    local out; out="$(detect_output_dir)"
    local ts archive
    ts="$(date +%Y%m%d-%H%M%S)"
    archive="$out/termux-backup-${ts}.tar.gz"

    local -a args=(); local ex
    for ex in "${TERMUX_EXCLUDES[@]}"; do args+=("--exclude=$ex"); done

    log "源目录：$(color_text "$COLOR_BLUE" "$files_root") （home usr）"
    log "归档路径：$(color_text "$COLOR_BLUE" "$archive")"
    log "排除项：$(color_text "$COLOR_DIM" "${TERMUX_EXCLUDES[*]}")"

    STEP=0
    local tmp; tmp="$(mktemp "$(dirname "$archive")/.termux-bak.XXXXXX")" || { error '无法创建临时文件。'; return 1; }
    trap 'rm -f "${tmp:-}"' EXIT
    step "打包 home 与 usr"
    (cd "$files_root" && tar -zcf "$tmp" "${args[@]}" home usr) || { error '打包失败。'; return 1; }
    step "校验归档"
    tar -tzf "$tmp" >/dev/null 2>&1 || { error '归档校验失败。'; return 1; }
    step "发布归档"
    mv -f "$tmp" "$archive"; trap - EXIT
    step "备份完成"
    local size; size="$(du -h "$archive" | cut -f1)"
    printf '\n'; success "Termux 备份成功：$(color_text "$COLOR_GREEN" "$archive")（$size）"
}

termux_restore() {
    reset_steps 6
    ensure_tar_available
    local out; out="$(detect_output_dir)"
    local prefix files_root
    prefix="$(termux_prefix_path)"; files_root="$(dirname "$prefix")"
    [[ -d "$files_root" ]] || { error "Termux files 目录不存在：$files_root"; return 1; }

    local archive ans
    printf '\n'
    log "默认归档目录：$(color_text "$COLOR_BLUE" "$out")"
    printf '%s\n' "$(color_text "$COLOR_CYAN" '请粘贴备份文件完整路径（.tar.gz）：')"
    ans="$(read_line '归档路径：')" || return 1
    [[ -z "$ans" ]] && { warn '已取消。'; return 1; }
    archive="$ans"
    [[ -f "$archive" ]] || { error "归档不存在：$archive"; return 1; }

    local tmp; tmp="$(mktemp -d)"; trap 'rm -rf "${tmp:-}"' EXIT
    STEP=0
    step "解压归档"
    tar -xzf "$archive" -C "$tmp" || { error '解压失败，归档可能损坏。'; return 1; }
    step "校验结构"
    [[ -d "$tmp/home" && -d "$tmp/usr" ]] || { error '归档缺少 home/ 或 usr/ 目录。'; return 1; }
    step "确认目标"
    printf '\n'
    log "将覆盖到：$(color_text "$COLOR_MAGENTA" "$files_root") 下的 home 与 usr"
    warn "此操作会覆盖 Termux 现有文件，请先确认已另行备份！"
    ans="$(read_line '确认恢复？[y/N]：')" || ans=''
    [[ "$ans" == 'y' || "$ans" == 'Y' ]] || { warn '已取消。'; return 1; }
    step "写回 home"
    cp -a --remove-destination "$tmp/home/." "$files_root/home/"
    step "写回 usr"
    # 用 unlink-then-create 覆盖，避免向正在执行的二进制/动态库原地写导致 Text file busy 与段错误
    cp -aR --remove-destination "$tmp/usr/." "$files_root/usr/" || {
        error "写回 usr/ 时出错。当前 Termux 可能处于不稳定状态，请立即重启 Termux。"
        trap - EXIT; rm -rf "${tmp:-}"
        return 1
    }
    trap - EXIT; rm -rf "$tmp"
    step "恢复完成"
    printf '\n'
    warn "usr/ 已热覆盖，务必立刻重启 Termux 让新二进制与动态库生效。"
    success "Termux 恢复成功，请重启 Termux 生效。"
}

# ============================================================
#  主流程
# ============================================================
main() {
    init_colors
    while (($# > 0)); do
        case "$1" in
            -h|--help) usage; exit 0 ;;
            *) error "未知参数：$1"; usage >&2; exit 1 ;;
        esac
    done

    print_banner
    log "运行环境：$(color_text "$COLOR_MAGENTA" "$(describe_runtime_environment)")"

    while true; do
        local mode; mode="$(menu_mode)" || exit 1
        [[ "$mode" == 'exit' ]] && { log '已退出。'; exit 0; }

        local project; project="$(menu_project "$mode")" || exit 1
        [[ "$project" == 'back' ]] && continue

        if [[ "$mode" == 'backup' && "$project" == 'tavern' ]]; then
            tavern_backup
        elif [[ "$mode" == 'backup' && "$project" == 'termux' ]]; then
            termux_backup
        elif [[ "$mode" == 'restore' && "$project" == 'tavern' ]]; then
            tavern_restore
        elif [[ "$mode" == 'restore' && "$project" == 'termux' ]]; then
            termux_restore
        fi

        printf '\n'
        local again; again="$(read_line '返回主菜单？[y/N]：')" || again=''
        [[ "$again" == 'y' || "$again" == 'Y' ]] || { log '已退出。'; exit 0; }
    done
}

main "$@"
