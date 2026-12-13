#!/bin/sh
# shellcheck shell=dash

REPO="https://api.github.com/repos/akor4eg/podkop/releases/latest"
DOWNLOAD_DIR="/tmp/podkop"
COUNT=3

# Cached flag to switch between ipk or apk package managers
PKG_IS_APK=0
command -v apk >/dev/null 2>&1 && PKG_IS_APK=1

rm -rf "$DOWNLOAD_DIR"
mkdir -p "$DOWNLOAD_DIR"

msg() {
    printf "\033[32;1m%s\033[0m\n" "$1"
}

pkg_is_installed () {
    local pkg_name="$1"

    if [ "$PKG_IS_APK" -eq 1 ]; then
        # grep -q should work without change based on example from documentation
        # apk list --installed --providers dnsmasq
        # <dnsmasq> dnsmasq-full-2.90-r3 x86_64 {feeds/base/package/network/services/dnsmasq} (GPL-2.0) [installed]
        apk list --installed | grep -q "$pkg_name"
    else
        opkg list-installed | grep -q "$pkg_name"
    fi
}

pkg_remove() {
    local pkg_name="$1"

    if [ "$PKG_IS_APK" -eq 1 ]; then
        # TODO: check --force-depends flag
        # Nothing here: https://openwrt.org/docs/guide-user/additional-software/opkg-to-apk-cheatsheet
        apk del "$pkg_name"
    else
        opkg remove --force-depends "$pkg_name"
    fi
}

pkg_list_update() {
    if [ "$PKG_IS_APK" -eq 1 ]; then
        apk update
    else
        opkg update
    fi
}

pkg_install() {
    local pkg_file="$1"

    if [ "$PKG_IS_APK" -eq 1 ]; then
        # Can't install without flag based on info from documentation
        # If you're installing a non-standard (self-built) package, use the --allow-untrusted option:
        apk add --allow-untrusted "$pkg_file"
    else
        opkg install "$pkg_file"
    fi
}

update_config() {
    printf "\033[48;5;196m\033[1m╔══════════════════════════════════════════════════════════════════════╗\033[0m\n"
    printf "\033[48;5;196m\033[1m║ ! Обнаружена старая версия podkop.                                   ║\033[0m\n"
    printf "\033[48;5;196m\033[1m║ Если продолжите обновление, вам потребуется настроить Podkop заново. ║\033[0m\n"
    printf "\033[48;5;196m\033[1m║ Старая конфигурация будет сохранена в /etc/config/podkop-070         ║\033[0m\n"
    printf "\033[48;5;196m\033[1m║ Подробности: https://github.com/akor4eg/podkop                       ║\033[0m\n"
    printf "\033[48;5;196m\033[1m║ Точно хотите продолжить?                                             ║\033[0m\n"
    printf "\033[48;5;196m\033[1m╚══════════════════════════════════════════════════════════════════════╝\033[0m\n"

    echo ""

    printf "\033[48;5;196m\033[1m╔══════════════════════════════════════════════════════════════════════╗\033[0m\n"
    printf "\033[48;5;196m\033[1m║ ! Detected old podkop version.                                       ║\033[0m\n"
    printf "\033[48;5;196m\033[1m║ If you continue the update, you will need to RECONFIGURE podkop.     ║\033[0m\n"
    printf "\033[48;5;196m\033[1m║ Your old configuration will be saved to /etc/config/podkop-070       ║\033[0m\n"
    printf "\033[48;5;196m\033[1m║ Details: https://github.com/akor4eg/podkop                           ║\033[0m\n"
    printf "\033[48;5;196m\033[1m║ Are you sure you want to continue?                                   ║\033[0m\n"
    printf "\033[48;5;196m\033[1m╚══════════════════════════════════════════════════════════════════════╝\033[0m\n"

    msg "Continue? (yes/no)"

    while true; do
            read -r -p '' CONFIG_UPDATE
            case $CONFIG_UPDATE in

            yes|y|Y)
                mv /etc/config/podkop /etc/config/podkop-070
                wget -O /etc/config/podkop https://raw.githubusercontent.com/akor4eg/podkop/refs/heads/main/podkop/files/etc/config/podkop
                msg "Podkop config has been reset to default. Your old config saved in /etc/config/podkop-070"
                break
                ;;
            *)
                msg "Exit"
                exit 1
                ;;
        esac
    done
}

main() {
    check_system
    sing_box

    /usr/sbin/ntpd -q -p 194.190.168.1 -p 216.239.35.0 -p 216.239.35.4 -p 162.159.200.1 -p 162.159.200.123

    pkg_list_update || { echo "Packages list update failed"; exit 1; }

    if [ -f "/etc/init.d/podkop" ]; then
        msg "Podkop is already installed. Upgrading..."
    else
        msg "Installing podkop..."
    fi

    local rate_limited=0
    if command -v curl >/dev/null 2>&1; then
        check_response=$(curl -s "https://api.github.com/repos/akor4eg/podkop/releases/latest")

        if echo "$check_response" | grep -q 'API rate limit '; then
            msg "GitHub API rate limit reached, trying direct release download..."
            rate_limited=1
        fi
    fi

    local pkg_ext
    if [ "$PKG_IS_APK" -eq 1 ]; then
        pkg_ext=apk
    else
        pkg_ext=ipk
    fi

    if [ "$rate_limited" -eq 0 ]; then
        # Download assets through api.github.com, not browser_download_url: the 302 from
        # github.com carries a ~9KB Content-Security-Policy header and uclient-fetch
        # (/usr/bin/wget) stalls until timeout on header lines over its 4KB read buffer.
        # GitHub API returns pretty-printed multi-line JSON: join lines first, then split
        # by object, and allow whitespace after colons.
        wget -qO- "$REPO" | tr -d '\n' | tr '{' '\n' \
            | sed -n "s|.*\"url\":[[:space:]]*\"\([^\"]*/releases/assets/[0-9]*\)\".*\"name\":[[:space:]]*\"\([^\"]*\.$pkg_ext\)\".*|\1 \2|p" \
            | while read -r url filename; do
            filepath="$DOWNLOAD_DIR/$filename"

            attempt=0
            while [ $attempt -lt $COUNT ]; do
                msg "Download $filename (count $((attempt+1)))..."
                if wget -q --header="Accept: application/octet-stream" -O "$filepath" "$url"; then
                    if [ -s "$filepath" ]; then
                        msg "$filename successfully downloaded"
                        break
                    fi
                fi
                msg "Download error for $filename. Retrying..."
                rm -f "$filepath"
                attempt=$((attempt+1))
            done

            if [ $attempt -eq $COUNT ]; then
                msg "Failed to download $filename after $COUNT attempts"
            fi
        done
    fi

    # If no packages were downloaded (rate limit or API failure), try direct
    # release download via curl (handles the 302 redirect that stalls wget)
    if ! ls "$DOWNLOAD_DIR"/podkop-* >/dev/null 2>&1; then
        download_release_direct || msg "Direct release download failed"
    fi

    # Otherwise install from the main branch
    if ! ls "$DOWNLOAD_DIR"/podkop-* >/dev/null 2>&1; then
        msg "No release packages found for this fork. Installing from the main branch..."
        install_from_source
        return
    fi

    install_podkop_engine

    for pkg in podkop luci-app-podkop; do
        file=""
        for f in "$DOWNLOAD_DIR"/"$pkg"*; do
            if [ -f "$f" ]; then
                file=$(basename "$f")
                break
            fi
        done
        if [ -n "$file" ]; then
            msg "Installing $file..."
            pkg_install "$DOWNLOAD_DIR/$file"
            sleep 3
        fi
    done

    ru=""
    for f in "$DOWNLOAD_DIR"/luci-i18n-podkop-ru*; do
        if [ -f "$f" ]; then
            ru=$(basename "$f")
            break
        fi
    done
    if [ -n "$ru" ]; then
        if pkg_is_installed luci-i18n-podkop-ru; then
                msg "Upgrading Russian translation..."
                pkg_remove luci-i18n-podkop*
                pkg_install "$DOWNLOAD_DIR/$ru"
        else
            msg "Русский язык интерфейса ставим? y/n (Install the Russian interface language?)"
            while true; do
                read -r -p '' RUS
                case $RUS in
                y)
                    pkg_remove luci-i18n-podkop*
                    pkg_install "$DOWNLOAD_DIR/$ru"
                    break
                    ;;
                n)
                    break
                    ;;
                *)
                    echo "Введите y или n"
                    ;;
                esac
            done
        fi
    fi

    find "$DOWNLOAD_DIR" -type f -name '*podkop*' -exec rm {} \;

    # Start under podkop control (regenerates rulesets, nftables and dnsmasq config)
    if [ -f /etc/config/podkop ] && [ -x /etc/init.d/podkop ]; then
        /etc/init.d/podkop restart
    fi
}

pkg_install_repo() {
    if [ "$PKG_IS_APK" -eq 1 ]; then
        apk add "$@"
    else
        opkg install "$@"
    fi
}

# Downloads release assets without calling api.github.com (avoids the 60 req/h
# unauthenticated API rate limit). Requires curl for the 302 redirect.
download_release_direct() {
    command -v curl >/dev/null 2>&1 || return 1

    local latest_url tag ver base f
    latest_url=$(curl -fsSL -o /dev/null -w '%{url_effective}' "https://github.com/akor4eg/podkop/releases/latest") || return 1
    tag="${latest_url##*/}"
    ver="${tag#v}"
    case "$ver" in '' | *[!0-9.]*) return 1 ;; esac

    if [ "$PKG_IS_APK" -eq 1 ]; then
        set -- "podkop-${ver}-r1.apk" "luci-app-podkop-${ver}-r1.apk" "luci-i18n-podkop-ru-${ver}.apk"
    else
        set -- "podkop-v${ver}-r1-all.ipk" "luci-app-podkop-v${ver}-r1-all.ipk" "luci-i18n-podkop-ru-${ver}.ipk"
    fi

    base="https://github.com/akor4eg/podkop/releases/download/${tag}"
    msg "Downloading release $tag directly..."
    for f in "$@"; do
        if curl -fsSL --retry 3 -o "$DOWNLOAD_DIR/$f" "$base/$f" && [ -s "$DOWNLOAD_DIR/$f" ]; then
            msg "$f successfully downloaded"
        else
            msg "Failed to download $f"
            rm -f "$DOWNLOAD_DIR/$f"
            return 1
        fi
    done
    return 0
}

install_podkop_engine() {
    if pkg_is_installed "^podkop-engine"; then
        msg "podkop-engine is already installed"
        [ -f /etc/rc.d/S99sing-box ] && /etc/init.d/sing-box disable
        return 0
    fi

    local arch pkg_ext engine_dir engine_url
    arch=$(sed -n "s/^DISTRIB_ARCH='\([^']*\)'.*/\1/p" /etc/openwrt_release)
    if [ "$PKG_IS_APK" -eq 1 ]; then
        pkg_ext=apk
    else
        pkg_ext=ipk
    fi

    if [ -z "$arch" ]; then
        msg "Cannot detect architecture, will use repository sing-box"
        return 0
    fi

    msg "Downloading podkop-engine for $arch..."
    engine_dir="$DOWNLOAD_DIR/engine"
    mkdir -p "$engine_dir"

    engine_url=$(wget -qO- "https://api.github.com/repos/podkop-net/podkop-engine/releases/latest" \
        | tr -d '\n' | tr '{' '\n' \
        | sed -n "s|.*\"url\":[[:space:]]*\"\([^\"]*/releases/assets/[0-9]*\)\".*\"name\":[[:space:]]*\"\(podkop-engine_[^\"]*_openwrt_${arch}\.$pkg_ext\)\".*|\1|p" \
        | head -n 1)

    if [ -z "$engine_url" ]; then
        msg "podkop-engine has no $pkg_ext build for $arch, will use repository sing-box"
        rm -rf "$engine_dir"
        return 0
    fi

    if ! wget -q --header="Accept: application/octet-stream" -O "$engine_dir/engine.$pkg_ext" "$engine_url" ||
        [ ! -s "$engine_dir/engine.$pkg_ext" ]; then
        msg "Failed to download podkop-engine, will use repository sing-box"
        rm -rf "$engine_dir"
        return 0
    fi

    if command -v sing-box >/dev/null 2>&1; then
        msg "Replacing sing-box with podkop-engine..."
        [ -x /etc/init.d/podkop ] && /etc/init.d/podkop stop
        [ -x /etc/init.d/sing-box ] && /etc/init.d/sing-box stop
        pkg_remove sing-box
    fi

    if pkg_install "$engine_dir/engine.$pkg_ext"; then
        msg "podkop-engine installed successfully"
        # The engine package starts and enables sing-box on its own, before podkop
        # has created the rulesets in /tmp. podkop manages sing-box itself.
        /etc/init.d/sing-box stop
        /etc/init.d/sing-box disable
    else
        msg "Failed to install podkop-engine, will use repository sing-box"
    fi
    rm -rf "$engine_dir"
}

install_from_source() {
    local archive="$DOWNLOAD_DIR/source.tar.gz"
    local src_dir="$DOWNLOAD_DIR/src"
    local had_config=0

    msg "Installing dependencies from repositories..."
    pkg_install_repo curl jq coreutils-base64 bind-dig || { msg "Failed to install dependencies"; exit 1; }
    pkg_install_repo kmod-nft-tproxy >/dev/null 2>&1 || true
    install_podkop_engine
    if ! command -v sing-box >/dev/null 2>&1; then
        pkg_install_repo sing-box || { msg "Failed to install sing-box"; exit 1; }
    fi

    msg "Downloading main branch source..."
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 3 -o "$archive" "https://codeload.github.com/akor4eg/podkop/tar.gz/refs/heads/main"
    else
        wget -q -O "$archive" "https://codeload.github.com/akor4eg/podkop/tar.gz/refs/heads/main"
    fi
    if [ ! -s "$archive" ]; then
        msg "Failed to download source archive"
        exit 1
    fi

    mkdir -p "$src_dir"
    tar -xzf "$archive" -C "$src_dir" || { msg "Failed to extract source"; exit 1; }

    # BusyBox tar has no --strip-components: locate the top-level directory
    local pkg_root="" d
    if [ -d "$src_dir/podkop/files" ]; then
        pkg_root="$src_dir"
    else
        for d in "$src_dir"/*; do
            if [ -d "$d/podkop/files" ]; then
                pkg_root="$d"
                break
            fi
        done
    fi
    if [ -z "$pkg_root" ]; then
        msg "Unexpected source archive layout"
        exit 1
    fi

    if [ -f /etc/config/podkop ]; then
        had_config=1
        [ -x /etc/init.d/podkop ] && /etc/init.d/podkop stop
        # Back up after stop so shutdown_correctly=1 is preserved and dnsmasq
        # gets reconfigured on the next start
        cp /etc/config/podkop "$DOWNLOAD_DIR/podkop.config.keep"
    fi

    cp -a "$pkg_root/podkop/files/." / || { msg "Failed to copy podkop files"; exit 1; }
    if [ "$had_config" -eq 1 ]; then
        cp "$DOWNLOAD_DIR/podkop.config.keep" /etc/config/podkop
    fi

    chmod +x /usr/bin/podkop /etc/init.d/podkop
    sed -i 's/__COMPILED_VERSION_VARIABLE__/0.8.0-main/g' /usr/lib/podkop/constants.sh

    if [ -d "$pkg_root/luci-app-podkop/htdocs" ]; then
        cp -a "$pkg_root/luci-app-podkop/htdocs/." /www/
        cp -a "$pkg_root/luci-app-podkop/root/." /
        sh /etc/uci-defaults/50_luci-podkop && rm -f /etc/uci-defaults/50_luci-podkop
        rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null
    fi

    rm -rf "$DOWNLOAD_DIR"
    msg "Installed podkop from the main branch (release packages include compiled Russian translations)."
    msg "Configure it in LuCI or /etc/config/podkop, then run: /etc/init.d/podkop start"

    if [ "$had_config" -eq 1 ]; then
        /etc/init.d/podkop start
    fi
}

check_system() {
    # Get router model
    MODEL=$(cat /tmp/sysinfo/model)
    msg "Router model: $MODEL"

    # Check OpenWrt version
    openwrt_version=$(cat /etc/openwrt_release | grep DISTRIB_RELEASE | cut -d"'" -f2 | cut -d'.' -f1)
    if [ "$openwrt_version" = "23" ]; then
        msg "OpenWrt 23.05 не поддерживается начиная с podkop 0.5.0"
        msg "Для OpenWrt 23.05 используйте podkop версии 0.4.11 или устанавливайте зависимости и podkop вручную"
        msg "Подробности: https://podkop.net/docs/install/#%d1%83%d1%81%d1%82%d0%b0%d0%bd%d0%be%d0%b2%d0%ba%d0%b0-%d0%bd%d0%b0-2305"
        exit 1
    fi

    # Check available space
    AVAILABLE_SPACE=$(df /overlay | awk 'NR==2 {print $4}')
    REQUIRED_SPACE=15360 # 15MB in KB

    if [ "$AVAILABLE_SPACE" -lt "$REQUIRED_SPACE" ]; then
        msg "Error: Insufficient space in flash"
        msg "Available: $((AVAILABLE_SPACE/1024))MB"
        msg "Required: $((REQUIRED_SPACE/1024))MB"
        exit 1
    fi

    if ! nslookup google.com >/dev/null 2>&1; then
        msg "DNS is not working."
        exit 1
    fi

    # Check version
    if command -v podkop > /dev/null 2>&1; then
        local version
        version=$(/usr/bin/podkop show_version 2> /dev/null)
        if [ -n "$version" ]; then
            version=$(echo "$version" | sed 's/^v//')
            local major
            local minor
            local patch
            major=$(echo "$version" | cut -d. -f1)
            minor=$(echo "$version" | cut -d. -f2)
            patch=$(echo "$version" | cut -d. -f3)

            # Compare version: must be >= 0.7.0
            # Group && in braces: shell && and || have equal precedence (left-to-right)
            if [ "$major" -gt 0 ] ||
                { [ "$major" -eq 0 ] && [ "$minor" -gt 7 ]; } ||
                { [ "$major" -eq 0 ] && [ "$minor" -eq 7 ] && [ "$patch" -ge 0 ]; }; then
                msg "Podkop version >= 0.7.0"
                break
            else
                msg "Podkop version < 0.7.0"
                update_config
            fi
        else
            msg "Unknown podkop version"
            update_config
        fi
    fi

    if pkg_is_installed https-dns-proxy; then
        msg "Conflicting package detected: https-dns-proxy. Remove?"

        while true; do
                read -r -p '' DNSPROXY
                case $DNSPROXY in

                yes|y|Y)
                    pkg_remove luci-app-https-dns-proxy
                    pkg_remove https-dns-proxy
                    pkg_remove luci-i18n-https-dns-proxy*
                    break
                    ;;
                *)
                    msg "Exit"
                    exit 1
                    ;;
        esac
    done
    fi
}

sing_box() {
    if ! pkg_is_installed "^sing-box"; then
        return
    fi

    sing_box_version=$(sing-box version | head -n 1 | awk '{print $3}')
    required_version="1.12.4"

    if [ "$(printf '%s\n%s\n' "$sing_box_version" "$required_version" | sort -V | head -n 1)" != "$required_version" ]; then
        msg "sing-box version $sing_box_version is older than the required version $required_version."
        msg "Removing old version..."
        service podkop stop
        pkg_remove sing-box
    fi
}

main