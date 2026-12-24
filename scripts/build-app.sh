#!/bin/zsh
# Lipsync.app 을 dist/ 에 만든다.
set -euo pipefail
root="${0:A:h:h}"
"$root/scripts/make-signing-cert.sh"
# 승인 대답 판정을 합치는 규칙, 두뇌가 끝나는 길, 멈춘 사실과 들린 말의 덧붙임, 그것을 각 역할에 잇는 두뇌의 이음이 틀어진 채로는 묶음을 만들지 않는다. 모델도 화면도 쓰지 않는 점검이다.
(cd "$root/brain" && npm ci --silent && npm run --silent check && npm run --silent judge-check && npm run --silent exit-check && npm run --silent stop-check && npm run --silent wire-check)
# 승인을 기다리는 중의 말을 다루는 규칙(목소리 갈래, 물음 번호, 섞인 덩어리)이 틀어진 채로는 묶음을 만들지 않는다. 소리 파일 없이 값만 넣는 점검이라 마이크도 화면도 쓰지 않는다.
(cd "$root/app" && swift build -c release && ./.build/release/Lipsync --approve-check | grep -E '^(실패|점검 )')
# 켜는 법 말풍선이 뜨고 사라지는 조건과 자리 셈이 틀어진 채로도 묶음을 만들지 않는다. 메모리 값만 쓰는 점검이라 화면도 사용자 설정도 건드리지 않는다.
(cd "$root/app" && ./.build/release/Lipsync --hint-check | grep -E '^(실패|점검 )')
# 처음 설정이 Node.js 가 없는 맥에서 설치 단계를 보이는지도 본다. 화면도 네트워크도 쓰지 않는 점검이다.
(cd "$root/app" && ./.build/release/Lipsync --setup-check | grep -E '^(실패|점검 )')
# 승인 창이 설명 없이 뜨거나, 설명이 길어 단추가 창 밖으로 잘리는 채로도 묶음을 만들지 않는다. 창을 화면에 내놓지 않는 점검이다.
(cd "$root/app" && ./.build/release/Lipsync --ask-check | grep -E '^(실패|점검 )')
# 모르는 옵션이나 값이 빠진 옵션으로 앱이 떠 버리지 않게 가리는 셈도 본다. 앱을 띄우지 않는 점검이다.
(cd "$root/app" && ./.build/release/Lipsync --launch-check | grep -E '^(실패|점검 )')
# 넣을 글의 내용 검사(셸 부르기, 파일 지우기, 무조건 막기)와 전문 승인의 판정이 틀어진 채로도 묶음을 만들지 않는다. 글만 넣어 보는 점검이라 아무것도 실행하지 않는다.
(cd "$root/app" && ./.build/release/Lipsync --script-check | grep -E '^(실패|점검 )')
# 비서에게 한 말로 가려지지 않은 말이 알약에 나오는 채로도 묶음을 만들지 않는다. 창을 화면에 내놓지 않는 점검이다.
(cd "$root/app" && ./.build/release/Lipsync --heard-check | grep -E '^(실패|점검 )')
# 같은 점검을 소리로도 돌린다(섞인 덩어리, 짧은 꼬리, 주인의 두 마디 대답). 소리는 저장소 밖 임시 폴더에 지어 쓰고 지운다. 목소리 구분 모델은 없으면 먼저 내려받는다(처음 묶을 때 네트워크를 씀).
# 점검이 돌아서 틀리면 멈춘다. 이 맥에 한국어 목소리가 없거나 목소리 구분 모델을 준비하지 못하면(종료 값 3) 소리 점검만 건너뛰고 묶음은 만든다. 건너뛴 사실은 경고로 찍고 맨 끝줄에도 남긴다.
skipped=""
voices=0
"$root/scripts/approve-voices.sh" "$root/app/.build/release/Lipsync" || voices=$?
if (( voices == 3 )); then
  skipped="경고: 이 맥이 준비되지 않아(한국어 목소리나 목소리 구분 모델이 없음) 승인 대기 중 목소리 점검(소리)을 건너뛰고 묶음을 만들었다. 준비된 맥에서 scripts/approve-voices.sh 를 돌려 확인한다."
  print "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  print "$skipped"
  print "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
elif (( voices != 0 )); then
  exit $voices
fi
# 목소리 정확도 분석 도구의 셈 점검. 녹음도 모델도 쓰지 않는 부분만 돌린다(LIPSYNC_GUIDES 를 비워 앱과의 견줌은 건너뜀). 녹음 폴더 자리에는 빈 임시 폴더를 주고 지운다.
bench=$(mktemp -d "${TMPDIR:-/tmp}/lipsync-bench.XXXXXX")
env -u LIPSYNC_GUIDES "$root/app/.build/release/Lipsync" --voice-bench "$bench" --self-check | grep -E '^(셈 점검|  틀림)' || { rm -rf "$bench"; exit 1; }
rm -rf "$bench"

app="$root/dist/Lipsync.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/brain"
cp "$root/app/.build/release/Lipsync" "$app/Contents/MacOS/Lipsync"
cp "$root/app/Info.plist" "$app/Contents/Info.plist"
# 아이콘은 app/icon/lips.png 에서 scripts/make-icon.swift 로 만든 것이다. lips-bar.png 는 떠 있는 캐릭터가 쓰는 입술 그림이다.
cp "$root/app/icon/lips-bar.png" "$app/Contents/Resources/lips-bar.png"
# 처음 설정의 터미널이 돌리는 Node.js 설치 스크립트.
cp "$root/scripts/install-node.sh" "$app/Contents/Resources/install-node.sh"
cp "$root/app/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
# DMG 창의 바탕 그림. 디스크에 따로 두면 숨김 파일을 보이게 해 둔 맥에서 그 폴더가 창에 보인다. 앱 안에 넣어 두고 가리킨다.
swift "$root/scripts/make-dmg-background.swift" "$app/Contents/Resources/dmg-background.png"
# 이 앱과, 실행 파일에 함께 들어간 패키지들의 라이선스. 설정 > 일반에서 열어 볼 수 있다.
# Node 모듈의 라이선스는 brain/node_modules 의 각 폴더에 그대로 들어 있다.
licenses="$app/Contents/Resources/licenses"
mkdir -p "$licenses"
cp "$root/LICENSE" "$licenses/Lipsync.txt"
for pkg in "$root/app/.build/checkouts"/*(/); do
  for f in "$pkg"/(LICENSE|NOTICE)*(N.); do cp "$f" "$licenses/${pkg:t}-${f:t:r}.txt"; done
  # 하위 폴더에 든 것까지 모은다. 폴더 이름을 파일 이름에 붙여 겹치지 않게 한다.
  for f in "$pkg"/ThirdPartyLicenses/**/*(N.); do
    rel="${f#$pkg/ThirdPartyLicenses/}"
    cp "$f" "$licenses/${pkg:t}-ThirdParty-${${rel:r}//\//-}.txt"
  done
done
cp -R "$root/brain/src" "$root/brain/package.json" "$root/brain/package-lock.json" "$app/Contents/Resources/brain/"
(cd "$app/Contents/Resources/brain" && npm ci --omit=dev --silent)
# 패키지에서 가져온 파일 가운데 읽기 전용인 것이 있다. 그대로 두면 설치한 뒤 "인터넷에서 받음" 표시를 뗄 때 그 파일들에서 거부된다.
chmod -R u+w "$app"

chain="$root/.signing/voice-pilot.keychain-db"
security unlock-keychain -p "$(<"$root/.signing/password")" "$chain"
identity="$(security find-identity -p codesigning "$chain" | awk '/Voice Pilot Local/ {print $2; exit}')"
# codesign 은 검색 목록의 키체인만 본다. 서명하는 동안만 넣었다가 되돌린다.
before=("${(@f)$(security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/')}")
trap 'security list-keychains -d user -s "${before[@]}"' EXIT
security list-keychains -d user -s "${before[@]}" "$chain"
codesign --force --keychain "$chain" --sign "$identity" --identifier local.voicepilot "$app"
codesign --verify --strict "$app"
echo "완성: $app"
# 소리 점검을 건너뛰었으면 끝줄에 남긴다.
if [[ -n "$skipped" ]]; then print "$skipped"; fi
