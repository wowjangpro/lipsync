#!/bin/zsh
# 승인을 기다리는 중에 들린 말의 목소리 점검을 소리로 돌린다. 쓰는 법: approve-voices.sh <Lipsync 실행 파일> [전체 출력을 남길 파일]
# 소리 파일은 저장소에 두지 않는다. approve-voices.txt 의 문장을 say 와 afconvert 로 저장소 밖 임시 폴더에 지어 쓰고, 끝나면(실패해도) 지운다.
# 사용자의 목소리 설정을 덮어쓰지 않게 LIPSYNC_GUIDES 도 그 임시 폴더 안의 빈 폴더로 준다. 스피커, 마이크, 화면은 쓰지 않는다.
# 종료 값: 0 점검이 돌아 모두 맞음. 1 점검이 돌아 틀린 것이 있음(또는 자료가 잘못됨, 앱이 점검 전에 다른 까닭으로 끝남).
#   3 이 맥이 준비되지 않아 점검을 돌리지 못함: say·afconvert 가 없거나, 필요한 목소리 이름이 이 맥에 없거나, 목소리 구분 모델을 준비하지 못함.
#   목소리 구분 모델은 이 맥에 없으면 앱이 먼저 내려받는다(처음 돌 때 네트워크를 씀). 받지 못하면 3 이다.
#   직접 돌릴 때는 3 도 멈춤이다. 묶음 스크립트(build-app.sh)는 3 만 건너뛰기로 받고 경고를 남긴다.
# INT, TERM, HUP 을 받으면 도는 점검을 끄고 임시 폴더를 지운 뒤 128+신호 번호로 끝난다.
set -euo pipefail
app=${1:?"Lipsync 실행 파일을 첫 인자로 준다"}
keep=${2:-}
data="${0:A:h}/approve-voices.txt"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/lipsync-approve.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
began=$SECONDS

# 몸통은 뒤에서 도는 하위 셸이다. 셸 오류로 몸통이 끊겨도 아래에서 임시 폴더를 지운다(셸 오류로 끝나면 EXIT 가로채기가 돌지 않는다).
# 기다리는 동안 신호가 오면 몸통과 그 자식(앱, say)을 끄고 지운 뒤 끝낸다.
code=0
body=0
stop() {
  (( body )) && { kill $(pgrep -P $body) $body 2>/dev/null || true; wait $body 2>/dev/null || true; }
  rm -rf "$tmp"
  print "멈춤: 신호를 받아 점검을 끔"
  exit $1
}
trap 'stop 130' INT
trap 'stop 143' TERM
trap 'stop 129' HUP
(
for tool in say afconvert afinfo; do
  command -v $tool > /dev/null || { print "준비 안 됨: 이 맥에 $tool 이(가) 없어 소리를 지을 수 없음"; exit 3; }
done
# 이 맥의 목소리 이름 목록. say 는 없는 이름을 받으면 기본 목소리로 짓거나 빈 소리를 지으므로, 짓기 전에 이름이 정확히 있는지 본다.
installed=("${(@f)$(say -v '?' | sed -E 's/[[:space:]]{2,}[a-z]{2,3}_[A-Za-z]+[[:space:]]+#.*$//')}")
typeset -A made
base=()
cases=()
while IFS= read -r line; do
  [[ -z "$line" || "$line" == \#* ]] && continue
  f=("${(@s:|:)line}")
  case $f[1] in
    소리)
      name=${f[2]:-} voice=${f[3]:-} rate=${f[4]:-} text=${f[5]:-}
      [[ -n "$name" && -n "$voice" && -n "$text" ]] || { print "멈춤: approve-voices.txt 의 소리 줄에 빈 칸이 있음: $line"; exit 1; }
      if (( ! ${installed[(Ie)$voice]} )); then
        print "준비 안 됨: 목소리 '$voice' 가 이 맥에 없음(짓지 못한 소리 $name). 시스템 설정의 손쉬운 사용 > 읽어주기에서 그 목소리를 내려받는다"
        exit 3
      fi
      if [[ -n "$rate" ]]; then say -v "$voice" -r "$rate" -o "$tmp/$name.aiff" "$text"; else say -v "$voice" -o "$tmp/$name.aiff" "$text"; fi
      afconvert -f WAVE -d LEI16@16000 -c 1 "$tmp/$name.aiff" "$tmp/$name.wav"
      rm "$tmp/$name.aiff"
      # 목소리 이름은 위에서 확인했다. 그래도 소리가 거의 비었으면 자료나 say 의 이상이라 틀린 것으로 본다.
      seconds=$(afinfo "$tmp/$name.wav" | awk '/estimated duration/{print $3}')
      if (( seconds < 0.3 )); then
        print "멈춤: 거의 빈 소리 $name (${seconds}초). 목소리 이름 '$voice'. 자료의 문장이나 say 를 확인한다"
        exit 1
      fi
      made[$name]=1 ;;
    기준) base+=("$tmp/$f[2].wav") ;;
    판)
      paths=()
      for p in "${(@s:+:)f[3]}"; do
        [[ -n "${made[$p]:-}" ]] || { print "멈춤: 판 '$f[3]' 의 '$p' 소리가 approve-voices.txt 에 없음"; exit 1; }
        paths+=("$tmp/$p.wav")
      done
      cases+=("$f[2]:${(j:+:)paths}") ;;
  esac
done < "$data"
(( ${#base} == 3 )) || { print "멈춤: 기준 소리가 셋이 아님"; exit 1; }

mkdir "$tmp/guides"
checked=0
LIPSYNC_GUIDES="$tmp/guides" "$app" --approve-check $base $cases > "$tmp/out.txt" 2>&1 || checked=$?
if [[ -n "$keep" ]]; then cp "$tmp/out.txt" "$keep"; fi
grep -E '^(실패|점검 )' "$tmp/out.txt" || true
print "소리 ${#made}개를 짓고 판 ${#cases}개를 넣음, $(( SECONDS - began ))초"
grep -q '^점검 ' "$tmp/out.txt" && exit $checked
# 점검까지 가지 못했다. 목소리 구분 모델을 준비하지 못한 것이면 이 맥이 준비되지 않은 것이고, 그 밖의 까닭이면 틀린 것으로 본다.
if grep -q '^목소리 구분 모델 준비 안 됨' "$tmp/out.txt"; then
  print "준비 안 됨: 목소리 구분 모델을 준비하지 못함(이 맥에 없으면 내려받는데, 받지 못함)"
  exit 3
fi
print "멈춤: 점검까지 가지 못함(종료 값 $checked). 마지막 출력:"
tail -5 "$tmp/out.txt"
exit $(( checked ? checked : 1 ))
) &
body=$!
wait $body || code=$?
body=0
rm -rf "$tmp"
exit $code
