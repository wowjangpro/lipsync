#!/bin/zsh -f
# 립싱크가 쓸 Node.js 를 앱의 자료 폴더에 설치한다. 처음 설정의 터미널이 돌린다(앱 묶음에 함께 들어간다).
# 관리자 권한을 쓰지 않고, 맥의 다른 Node.js 나 PATH 는 건드리지 않는다. 쓰는 법: install-node.sh <설치할 폴더>
set -euo pipefail
dest="$1"
# 지원 기간이 긴 판(LTS). 큰 판을 올릴 때는 두뇌 점검을 그 판으로 먼저 돌려 본다.
line="v26"
site="https://nodejs.org/dist/latest-$line.x"

[[ "$(uname -m)" == arm64 ]] || { print "Apple Silicon 맥에서만 쓸 수 있습니다."; exit 1 }
mkdir -p "$dest"
# 앱은 <폴더>/<판>/bin/node 를 찾는다. 받는 중인 것이 거기 걸리지 않게 한 겹 더 안에 둔다.
work="$(mktemp -d "$dest/.work.XXXXXX")"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
get() { curl --fail --location --proto '=https' --proto-redir '=https' --connect-timeout 20 --retry 2 "$@" }

print "1/3 최신 $line 을 찾는 중…"
get --silent --show-error "$site/SHASUMS256.txt" -o "$work/sums" || { print "nodejs.org 에 닿지 못했습니다. 인터넷 연결을 확인해 주세요."; exit 1 }
read -r sum file <<< "$(awk '$2 ~ /^node-v[0-9.]+-darwin-arm64\.tar\.gz$/ {print $1, $2; exit}' "$work/sums")"
[[ -n "${file:-}" ]] || { print "내려받을 파일을 찾지 못했습니다."; exit 1 }
name="${file%.tar.gz}"
version="${${name#node-}%-darwin-arm64}"

print "2/3 Node.js $version 을 내려받는 중…"
get --progress-bar "$site/$file" -o "$work/$file" || { print "내려받지 못했습니다. 인터넷 연결을 확인해 주세요."; exit 1 }

print "3/3 확인하고 설치하는 중…"
[[ "$(shasum -a 256 "$work/$file" | cut -d' ' -f1)" == "$sum" ]] || { print "내려받은 파일이 온전하지 않습니다. 설치하지 않았습니다."; exit 1 }
# 두뇌를 돌리는 데는 실행 파일 하나면 된다. npm 은 넣지 않는다.
mkdir -p "$work/out/$version"
tar -xzf "$work/$file" -C "$work/out/$version" --strip-components 1 "$name/bin/node" "$name/LICENSE"
node="$work/out/$version/bin/node"
# Node.js 재단이 서명한 것만 쓴다.
codesign --verify --strict -R '=anchor apple generic and certificate leaf[subject.OU] = "HX7739G8FX"' "$node" 2>/dev/null \
  || { print "Node.js 재단의 서명이 아닙니다. 설치하지 않았습니다."; exit 1 }
[[ "$("$node" --version)" == "$version" ]] || { print "내려받은 Node.js 가 돌지 않습니다. 설치하지 않았습니다."; exit 1 }
rm -rf "$dest/$version"
mv "$work/out/$version" "$dest/$version"
print "Node.js $version 을 설치했습니다."
