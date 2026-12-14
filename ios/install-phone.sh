#!/bin/bash
# 编译、签名、装到连着的 iPhone。用法：bash install-phone.sh
# 前提：Xcode 首次组件已装好；Xcode → Settings → Accounts 登了 Apple ID；iPhone 连线、点了信任、开了开发者模式。
set -euo pipefail
cd "$(dirname "$0")" || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# 1. 团队 ID：从 Xcode 登录的账号里取第一个（免费个人团队也行）
TEAM="${TEAM:-9396742LSM}"
: "${TEAM:=$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null | grep -Eo 'teamID = [A-Z0-9]+' | head -1 | awk '{print $3}' || true)}"
if [ -z "$TEAM" ]; then
  TEAM="$(security find-identity -v -p codesigning | grep -Eo '\(([A-Z0-9]{10})\)' | head -1 | tr -d '()' || true)"
fi
[ -n "$TEAM" ] || { echo "没找到签名团队：先在 Xcode → Settings → Accounts 登 Apple ID"; exit 2; }
echo "团队 $TEAM"

# 2. 手机
UDID="${UDID:-$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && /connected|available/ {for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F-]{25,}$/) {print $i; exit}}')}"
[ -n "$UDID" ] || { echo "没找到 iPhone：连上线、手机上点信任、开开发者模式"; xcrun devicectl list devices; exit 3; }
echo "手机 $UDID"

# 3. 编译签名
command -v xcodegen >/dev/null && xcodegen generate >/dev/null
xcodebuild -project WorldClockPhone.xcodeproj -scheme WorldClock \
  -destination "id=$UDID" -derivedDataPath build \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic build > build.log 2>&1 \
  || { grep -E "error:" build.log | head -20; echo "编译失败，全量日志 $(pwd)/build.log"; exit 4; }

APP="build/Build/Products/Debug-iphoneos/WorldClock.app"
xcrun devicectl device install app --device "$UDID" "$APP"
xcrun devicectl device process launch --device "$UDID" com.jinhao.worldclock.phone || \
  echo "装好了但没能自动打开：手机 设置 → 通用 → VPN与设备管理 → 信任你的开发者证书，再点开 World Clock"
echo "OK：长按主屏 → 编辑 → 添加小组件 → 搜 World Clock → 选中号"
