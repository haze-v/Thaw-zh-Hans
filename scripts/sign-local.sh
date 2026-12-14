#!/bin/bash
# 使用本机钥匙串中的固定证书签名；证书不可用时停止，不回退到临时签名。
set -euo pipefail
if [[ $# -ne 1 || ! -d "$1/Contents" ]]; then
    echo 'Usage: scripts/sign-local.sh /path/to/Thaw.app' >&2
    exit 2
fi
identity_file="$HOME/Library/Application Support/ThawSigning/identity.txt"
if [[ ! -f "$identity_file" ]]; then
    echo 'Missing local signing configuration. Configure the existing Thaw certificate first.' >&2
    exit 1
fi
identity=$(tr -d '[:space:]' < "$identity_file")
if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
    echo 'Invalid local certificate fingerprint.' >&2
    exit 1
fi
if ! security find-identity -v -p codesigning | grep -Fq "$identity"; then
    echo 'The configured signing certificate is unavailable or untrusted; refusing ad-hoc signing.' >&2
    exit 1
fi
# 模块和系统图标替身位于自定义目录，先签名这些嵌套应用，再封装主程序。
for directory in "$1/Contents/Library/Modules" "$1/Contents/Library/Extras"; do
    [[ -d "$directory" ]] || continue
    for nested_app in "$directory"/*.app; do
        [[ -d "$nested_app" ]] || continue
        # 本地汉化版的模块名称来自清单，单独设置其展示名称。
        module_name=""
        case "$(basename "$nested_app")" in
            Scripts.app) module_name="脚本" ;;
            Triggers.app) module_name="触发器" ;;
            Widgets.app) module_name="组件" ;;
        esac
        if [[ -n "$module_name" ]]; then
            /usr/libexec/PlistBuddy -c "Set :CFBundleName $module_name" "$nested_app/Contents/Info.plist"
        fi
        if [[ -d "$1/Contents/Resources/zh-Hans.lproj" ]]; then
            mkdir -p "$nested_app/Contents/Resources"
            ditto "$1/Contents/Resources/zh-Hans.lproj" "$nested_app/Contents/Resources/zh-Hans.lproj"
        fi
        codesign --force --deep --sign "$identity" --timestamp=none "$nested_app"
    done
done
codesign --force --deep --sign "$identity" --timestamp=none "$1"
codesign --verify --deep --strict "$1"
codesign -d -r- "$1"
