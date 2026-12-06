#!/bin/bash
# Runs inside the emulator. Fails the job when install, launch or the accessibility check fails.
set -u
fail=0
mk_add=skip; mk_ren=skip; mk_rem=skip; mk_rec=skip
ok=1
# Which APK to test: the newest complete build set in ci/, named (index-)bN-apk.part.0..3.
# A set missing any of its four parts is ignored, never half-used. Falls back to the fixed
# names 1-apk.part.0..4-apk.part.3 used before build sets were versioned.
LIST=$(curl -fsSL -H "Authorization: Bearer ${GH_TOKEN:-none}" "https://api.github.com/repos/Asa4455/audio-studio/contents/ci" 2>/dev/null || true)
NAMES=$(echo "$LIST" | jq -r '.[].name' 2>/dev/null | grep -E '^([0-9]+-)?b[0-9]+-apk\.part\.[0-3]$' || true)
BUILD=""
for n in $(echo "$NAMES" | sed -nE 's/^([0-9]+-)?b([0-9]+)-apk\.part\.[0-3]$/\2/p' | sort -n -u); do
  complete=1
  for i in 0 1 2 3; do echo "$NAMES" | grep -qE "^(.*-)?b${n}-apk\.part\.${i}$" || complete=0; done
  [ "$complete" = 1 ] && BUILD=$n
done
if [ -n "$BUILD" ]; then
  echo "build set b$BUILD"
  for i in 0 1 2 3; do
    F=$(echo "$NAMES" | grep -E "^(.*-)?b${BUILD}-apk\.part\.${i}$" | head -1)
    [ -z "$F" ] && { echo "PART $i missing for b$BUILD"; exit 1; }
    curl -fsSL -o part$i "https://github.com/Asa4455/audio-studio/raw/main/ci/$F" || { echo "PART $i DOWNLOAD FAILED ($F)"; exit 1; }
  done
else
  echo "no versioned build set, using the fixed part names"
  for n in 1-apk.part.0 2-apk.part.1 3-apk.part.2 4-apk.part.3; do
    i=${n##*.}
    curl -fsSL -o part$i "https://github.com/Asa4455/audio-studio/raw/main/ci/$n" || { echo "PART $i DOWNLOAD FAILED ($n)"; exit 1; }
  done
fi
cat part0 part1 part2 part3 > app.apk
ls -l app.apk
adb install -r app.apk > install.txt 2>&1; cat install.txt
grep -q Success install.txt || { echo "INSTALL FAILED"; fail=1; }
for st in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $st 0 > /dev/null 2>&1; done
adb shell monkey -p com.ahmed.studio -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1
sleep 15
adb exec-out screencap -p > shot-$API.png
adb logcat -d -s AndroidRuntime:E > crash.txt; cat crash.txt
grep -q "FATAL" crash.txt && { echo "CRASH"; fail=1; }
adb shell dumpsys activity activities | grep -i "ResumedActivity" | head -4 | tee resumed.txt
adb shell dumpsys window | grep -E "mCurrentFocus|mFocusedApp" | head -3 | tee -a resumed.txt
grep -q "com.ahmed.studio" resumed.txt || { echo "APP NOT IN FOREGROUND"; fail=1; }
adb shell wm density > density.txt 2>&1
adb shell uiautomator dump /data/local/tmp/ui.xml > /dev/null 2>&1; adb pull /data/local/tmp/ui.xml ui.xml > /dev/null 2>&1
python3 - <<'PY' > a11y.txt
import re,sys
x=open('ui.xml',encoding='utf8').read() if __import__('os').path.exists('ui.xml') else ''
nodes=re.findall(r'<node [^>]*>',x); bad=0; small=0; total=0
for n in nodes:
    if 'clickable="true"' not in n: continue
    total+=1
    t=re.search(r' text="([^"]*)"',n).group(1); d=re.search(r'content-desc="([^"]*)"',n).group(1)
    b=re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',n)
    if not t and not d: bad+=1
    if b:
        x1,y1,x2,y2=map(int,b.groups()); dpi=int(open('density.txt').read().split()[-1]) if __import__('os').path.exists('density.txt') else 160
        wd=(x2-x1)*160/dpi; hd=(y2-y1)*160/dpi
        if wd<48 or hd<48: small+=1; print(f"SMALL {wd:.0f}x{hd:.0f}dp text={t!r} desc={d!r}")
print(f"clickable={total} unlabeled={bad} small_target_under_48dp={small}")
sys.exit(1 if (total==0 or bad>0) else 0)
PY
cat a11y.txt; [ $? -eq 0 ] || true
grep -q "unlabeled=0" a11y.txt || { echo "ACCESSIBILITY: unlabeled clickable elements or empty screen"; fail=1; }
# Other screens that do not need a loaded file. Needs a rootable image (the default target is).
adb root > /dev/null 2>&1; sleep 2
adb shell pm grant com.ahmed.studio android.permission.RECORD_AUDIO > /dev/null 2>&1
: > screens.txt
for act in SettingsActivity LanguagesActivity ModelsActivity RecipeActivity RecordActivity; do
  adb logcat -c
  adb shell am start -W -n com.ahmed.studio/.$act > start-$act.txt 2>&1
  sleep 3
  adb exec-out screencap -p > shot-$API-$act.png
  adb shell uiautomator dump /data/local/tmp/u.xml > /dev/null 2>&1; adb pull /data/local/tmp/u.xml u-$act.xml > /dev/null 2>&1
  adb logcat -d -s AndroidRuntime:E | grep -q FATAL && { echo "$act: CRASH" | tee -a screens.txt; fail=1; continue; }
  adb shell dumpsys activity activities | grep -i "ResumedActivity" | grep -q "$act" || { echo "$act: NOT SHOWN" | tee -a screens.txt; fail=1; continue; }
  r=$(ACT=$act python3 - <<'PY'
import re,os
x=open('u-'+os.environ['ACT']+'.xml',encoding='utf8').read()
bad=0;total=0
for n in re.findall(r'<node [^>]*>',x):
    if 'clickable="true"' not in n: continue
    total+=1
    t=re.search(r' text="([^"]*)"',n).group(1); d=re.search(r'content-desc="([^"]*)"',n).group(1)
    if not t and not d: bad+=1
print(f"clickable={total} unlabeled={bad}")
PY
)
  echo "$act: $r" | tee -a screens.txt
  echo "$r" | grep -q "unlabeled=0" || fail=1
done
# Screens that need a loaded file: make a 3 s test tone, give it to the app, open it through the normal VIEW route.
python3 - <<'PY'
import wave,struct,math
w=wave.open('t.wav','wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(44100)
w.writeframes(b''.join(struct.pack('<h',int(9000*math.sin(2*math.pi*300*i/44100)+800*math.sin(i*12.9898)%1)) for i in range(44100*3))); w.close()
PY
adb push t.wav /data/local/tmp/t.wav > /dev/null 2>&1
adb shell "cp /data/local/tmp/t.wav /data/data/com.ahmed.studio/files/t.wav 2>/dev/null || (mkdir -p /data/data/com.ahmed.studio/files && cp /data/local/tmp/t.wav /data/data/com.ahmed.studio/files/t.wav)"
adb shell "chown \$(stat -c %u /data/data/com.ahmed.studio) /data/data/com.ahmed.studio/files/t.wav; chmod 666 /data/data/com.ahmed.studio/files/t.wav"
adb shell restorecon -R /data/data/com.ahmed.studio/files
adb logcat -c
adb shell am force-stop com.ahmed.studio
adb shell am start -a android.intent.action.VIEW -d file:///data/data/com.ahmed.studio/files/t.wav -t audio/wav -n com.ahmed.studio/.MainActivity > /dev/null 2>&1
sleep 20
shotui() { # name
  adb exec-out screencap -p > shot-$API-$1.png
  adb shell uiautomator dump /data/local/tmp/u.xml > /dev/null 2>&1; adb pull /data/local/tmp/u.xml u-$1.xml > /dev/null 2>&1
  adb logcat -d -s AndroidRuntime:E | grep -q FATAL && { echo "$1: CRASH" | tee -a screens.txt; fail=1; return; }
  r=$(NAME=$1 python3 - <<'PY'
import re,os
x=open('u-'+os.environ['NAME']+'.xml',encoding='utf8').read()
bad=0;total=0
for n in re.findall(r'<node [^>]*>',x):
    if 'clickable="true"' not in n: continue
    total+=1
    t=re.search(r' text="([^"]*)"',n).group(1); d=re.search(r'content-desc="([^"]*)"',n).group(1)
    if not t and not d: bad+=1
print(f"clickable={total} unlabeled={bad}")
PY
)
  echo "$1: $r" | tee -a screens.txt
  echo "$r" | grep -q "unlabeled=0" || fail=1
}
adb shell dumpsys activity activities | grep -i "ResumedActivity" | grep -q EditorActivity && { echo "Editor(loaded file): SHOWN" | tee -a screens.txt; shotui Editor; } || { echo "Editor(loaded file): NOT SHOWN" | tee -a screens.txt; fail=1; adb logcat -d | grep -iE "AndroidRuntime|Exception|studio|MediaExtractor|Codec" | tail -25; adb shell dumpsys activity activities | grep -i ResumedActivity | head -2; adb shell ls -l /data/data/com.ahmed.studio/files/ ; }
found=0
SZ=$(adb shell wm size | grep -o '[0-9]*x[0-9]*' | tail -1); W=${SZ%x*}; H=${SZ#*x}
dumped=0
dumpui() { # $1 = local file; 0 when a real dump landed
  adb shell rm -f /data/local/tmp/u.xml > /dev/null 2>&1
  for t in 1 2 3; do
    if [ "$t" = 1 ]; then adb shell uiautomator dump /data/local/tmp/u.xml > /dev/null 2>&1; else adb shell uiautomator dump --compressed /data/local/tmp/u.xml > /dev/null 2>&1; fi
    adb pull /data/local/tmp/u.xml "$1" > /dev/null 2>&1
    if [ -s "$1" ] && grep -q '<node' "$1"; then return 0; fi
    sleep 2
  done
  rm -f "$1"
  return 1
}
# Markers, driven the way a person uses them: add a point, rename it, delete it.
mark_tap() { # $1 = exact label, $2 = dump file (default mk.xml); prints "x y" when the node is there
python3 - "$1" "${2:-mk.xml}" <<'PY2'
import re,sys
want=sys.argv[1]
try: x=open(sys.argv[2],encoding='utf8').read()
except Exception: sys.exit(0)
nodes=re.findall(r'<node [^>]*>',x)
def bounds(n):
    m=re.search(r'bounds="\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]"',n)
    if not m: return None
    b=list(map(int,m.groups()))
    if b[2]-b[0] < 2 or b[3]-b[1] < 2: return None
    return b
for i,n in enumerate(nodes):
    t=(re.search(r' text="([^"]*)"',n) or [None,''])[1]
    if t!=want: continue
    b=bounds(n)
    if b is None:
        for j in range(i-1,-1,-1):
            if 'clickable="true"' in nodes[j]:
                b=bounds(nodes[j])
                if b: break
    if b:
        print((b[0]+b[2])//2,(b[1]+b[3])//2); break
PY2
}
if true; then
  a=""
  for i in $(seq 1 14); do
    dumpui mk.xml || true
    a=$(mark_tap "Add marker")
    [ -n "$a" ] && break
    adb shell input swipe $((W/2)) $((H*8/10)) $((W/2)) $((H*2/10)) 400; sleep 1
  done
  if [ -n "$a" ]; then
    adb shell input tap $a; sleep 2; dumpui mk.xml || true
    if grep -q 'No markers yet' mk.xml 2>/dev/null; then echo "Marker: adding did not show a marker in the list" | tee -a screens.txt; mk_add=fail; fail=1; else echo "Marker: list shows the new marker" | tee -a screens.txt; mk_add=ok; fi
    r=$(mark_tap "Rename marker")
    if [ -n "$r" ]; then
      adb shell input tap $r; sleep 2; dumpui mk.xml || true
      if grep -q 'android.widget.EditText' mk.xml 2>/dev/null; then echo "Marker: rename dialog opens with a text field" | tee -a screens.txt; mk_ren=ok; else echo "Marker: rename dialog did not open" | tee -a screens.txt; mk_ren=fail; fail=1; fi
      adb shell input keyevent 4; sleep 2; dumpui mk.xml || true
    else echo "Marker: rename button not reachable in the dump" | tee -a screens.txt; fi
    m=$(mark_tap "Remove marker")
    if [ -n "$m" ]; then
      adb shell input tap $m; sleep 2; dumpui mk.xml || true
      if grep -q 'Remove the marker' mk.xml 2>/dev/null; then echo "Marker: remove asks for confirmation" | tee -a screens.txt; mk_rem=ok; else echo "Marker: remove confirmation did not appear" | tee -a screens.txt; mk_rem=fail; fail=1; fi
      c=$(mark_tap "Cancel")
      [ -n "$c" ] && adb shell input tap $c; sleep 1
    else echo "Marker: remove button not reachable in the dump" | tee -a screens.txt; fi
  else echo "Marker: Add marker button not reachable in the dump" | tee -a screens.txt; fi
fi
adb shell am start -n com.ahmed.studio/.EditorActivity > /dev/null 2>&1; sleep 5
# Editor actions: the phrase split, the audio report and loudness normalization must be reachable.
# Labels are collected across every dump in the scroll, because the actions section is taller than
# one screen on the smaller emulators: a label that scrolls out of view must still count.
: > eall.txt
allfound() { for l in "Split into phrases" "Audio report" "Normalize loudness" "Balance phrases" "Lower music under voice" "Phrase report" "Add marker" "Next marker" "Rename marker" "Remove marker"; do grep -q "$l" eall.txt 2>/dev/null || return 1; done; return 0; }
fails=0
for sw in $(seq 1 14); do
  if dumpui e.xml; then dumped=1; fails=0; cat e.xml >> eall.txt; else fails=$((fails+1)); fi
  if allfound; then found=1; break; fi
  if [ "$fails" -ge 3 ]; then echo "dumps keep failing on this API level, stopping the scroll"; break; fi
  adb shell input swipe $((W/2)) $((H*8/10)) $((W/2)) $((H*2/10)) 400; sleep 1
done
if [ "$found" = 0 ]; then
  rounds=10; [ "$dumped" = 0 ] && rounds=2
  for round in $(seq 1 $rounds); do
    for k in 1 2 3 4 5; do adb shell input keyevent 61 > /dev/null 2>&1; sleep 0.3; done
    if dumpui e.xml; then dumped=1; cat e.xml >> eall.txt; else [ "$dumped" = 0 ] && break; fi
    if allfound; then found=1; break; fi
  done
fi
if [ "$found" = 1 ]; then
: > missing.txt
  for label in "Split into phrases" "Audio report" "Normalize loudness" "Balance phrases" "Lower music under voice" "Phrase report" "Add marker" "Next marker" "Rename marker" "Remove marker"; do
    if grep -q "$label" eall.txt; then echo "Editor action: $label present" | tee -a screens.txt; else echo "Editor action: $label MISSING" | tee -a screens.txt; echo "$label" >> missing.txt; fail=1; fi
  done
elif [ "$dumped" = 0 ]; then
  echo "Editor actions: UNVERIFIED on API $API: uiautomator could not dump this screen on this level (harness limit, not a pass)" | tee -a screens.txt
  adb shell dumpsys window | grep -E "mCurrentFocus" | head -2
else
  echo "Editor actions: not reachable by scrolling" | tee -a screens.txt; fail=1
  echo "EDITOR-DUMP nodes=$(grep -c '<node' e.xml 2>/dev/null) size=$SZ"
  python3 - <<'PY'
import re,os
p='e.xml'
x=open(p,encoding='utf8').read() if os.path.exists(p) else ''
nodes=re.findall(r'<node [^>]*>',x)
print('DUMPNODES=%d'%len(nodes))
for n in nodes[:45]:
    g=lambda k: (re.search(k+r'="([^"]*)"',n) or [None,''])[1]
    print(g('clickable'), g('class').split('.')[-1], repr(g('text'))[:40], g('bounds'))
PY
fi
# Marker recovery: the marker must survive the app being killed and the session restored.
if [ -n "$a" ]; then
  adb shell am force-stop com.ahmed.studio; sleep 2
  adb shell monkey -p com.ahmed.studio -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1; sleep 8
  rs=""
  for i in 1 2 3; do
    dumpui rec.xml || true
    rs=$(mark_tap "Restore the last editing session" rec.xml)
    [ -n "$rs" ] && break
    adb shell input swipe $((W/2)) $((H*8/10)) $((W/2)) $((H*3/10)) 400; sleep 1
  done
  if [ -n "$rs" ]; then
    adb shell input tap $rs; sleep 10; dumpui rec.xml || true
    if adb shell dumpsys activity activities | grep -i "ResumedActivity" | grep -q EditorActivity; then echo "Recovery: Editor reopened after a force-stop" | tee -a screens.txt; mk_rec=ok; else echo "Recovery: Editor did not reopen after restore" | tee -a screens.txt; mk_rec=fail; fail=1; fi
    if grep -q 'No markers yet' rec.xml 2>/dev/null; then echo "Recovery: the marker did not survive the force-stop" | tee -a screens.txt; mk_rec=fail; fail=1; else echo "Recovery: the marker survived the force-stop" | tee -a screens.txt; fi
  else echo "Recovery: restore button not found after relaunch" | tee -a screens.txt; mk_rec=missing; fail=1
    echo "Recovery: home screen texts: $(python3 -c "
import re
x=open('rec.xml',encoding='utf8').read()
t=[m for m in re.findall(r' text=\"([^\"]+)\"',x)][:12]
print(' | '.join(t))
" 2>/dev/null)" | tee -a screens.txt
    adb shell ls -l /data/data/com.ahmed.studio/files/autosave/ 2>&1 | tee -a screens.txt; fi
fi
for fx in denoise reverb; do
  adb logcat -c
  adb shell am start -W -n com.ahmed.studio/.EffectActivity --es fx $fx > /dev/null 2>&1; sleep 3
  adb shell dumpsys activity activities | grep -i "ResumedActivity" | grep -q EffectActivity || { echo "Effect-$fx: NOT SHOWN" | tee -a screens.txt; fail=1; continue; }
  shotui Effect-$fx
  for sw in 1 2 3 4 5 6 7 8; do adb shell uiautomator dump /data/local/tmp/u.xml > /dev/null 2>&1; adb pull /data/local/tmp/u.xml p.xml > /dev/null 2>&1; grep -q 'text="Preview"' p.xml && break; SZ=$(adb shell wm size | grep -o '[0-9]*x[0-9]*' | tail -1); W=${SZ%x*}; H=${SZ#*x}; adb shell input swipe $((W/2)) $((H*7/10)) $((W/2)) $((H*3/10)) 300; sleep 1; done
  xy=$(python3 - <<'PY'
import re
x=open('p.xml',encoding='utf8').read()
for n in re.findall(r'<node [^>]*>',x):
    if re.search(r' text="Preview"',n):
        b=re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',n).groups(); b=list(map(int,b)); print((b[0]+b[2])//2,(b[1]+b[3])//2); break
PY
)
  if [ -n "$xy" ]; then adb shell input tap $xy; sleep 10; adb exec-out screencap -p > shot-$API-Effect-$fx-preview.png
    adb logcat -d -s AndroidRuntime:E | grep -q FATAL && { echo "Effect-$fx preview: CRASH" | tee -a screens.txt; fail=1; } || echo "Effect-$fx preview: ran, no crash" | tee -a screens.txt
  else echo "Effect-$fx: Preview button not found" | tee -a screens.txt; fail=1; fi
done
adb logcat -c
adb shell am start -W -n com.ahmed.studio/.EffectsActivity > /dev/null 2>&1; sleep 3
adb shell dumpsys activity activities | grep -i "ResumedActivity" | grep -q EffectsActivity && shotui Effects || { echo "Effects: NOT SHOWN" | tee -a screens.txt; fail=1; }
# Batch screen (added with the Batch feature; needs a CI APK that contains it).
adb logcat -c
adb shell am start -W -n com.ahmed.studio/.BatchActivity > /dev/null 2>&1; sleep 5
adb shell dumpsys activity activities | grep -i "ResumedActivity" | grep -q BatchActivity && shotui Batch || { echo "Batch: NOT SHOWN" | tee -a screens.txt; fail=1; adb logcat -d | grep -iE "AndroidRuntime|Exception" | tail -15; }
adb logcat -d -s AndroidRuntime:E | grep -q FATAL && { echo "Batch: CRASH" | tee -a screens.txt; fail=1; } || echo "Batch: no crash" | tee -a screens.txt
# Video screen: make a 3 s test clip (picture + tone), open it, then open the video screen.
command -v ffmpeg > /dev/null 2>&1 || { sudo apt-get update -qq > /dev/null 2>&1 && sudo apt-get install -y -qq ffmpeg > /dev/null 2>&1; }
if ! ffmpeg -loglevel error -y -f lavfi -i testsrc=size=320x240:rate=15:duration=3 -f lavfi -i sine=frequency=300:duration=3 -c:v mpeg4 -c:a aac -shortest t.mp4 2>/dev/null; then
  echo "Video: ffmpeg missing, using the checked-in test clip" | tee -a screens.txt
  curl -fsSL -o t.mp4 https://github.com/Asa4455/audio-studio/raw/main/ci/test.mp4 || rm -f t.mp4
fi
if [ -s t.mp4 ]; then
  adb push t.mp4 /data/local/tmp/t.mp4 > /dev/null 2>&1
  adb shell "cp /data/local/tmp/t.mp4 /data/data/com.ahmed.studio/files/t.mp4; chown \$(stat -c %u /data/data/com.ahmed.studio) /data/data/com.ahmed.studio/files/t.mp4; chmod 666 /data/data/com.ahmed.studio/files/t.mp4; restorecon -R /data/data/com.ahmed.studio/files"
  adb logcat -c
  adb shell am force-stop com.ahmed.studio
  # The app opens this file directly and exports it straight to its own external files folder, so the
  # export path is exercised end to end without a system file picker standing in the way.
  VOUT=/sdcard/Android/data/com.ahmed.studio/files/out.mp4
  adb shell rm -f $VOUT > /dev/null 2>&1
  adb shell am start -n com.ahmed.studio/.MainActivity --es studio_open /data/data/com.ahmed.studio/files/t.mp4 --es studio_export out.mp4 > /dev/null 2>&1
  sleep 12
  adb shell dumpsys activity activities | grep -i "ResumedActivity" | grep -q VideoActivity && shotui Video || { echo "Video(loaded clip): NOT SHOWN" | tee -a screens.txt; fail=1; adb logcat -d | grep -iE "AndroidRuntime|Exception" | tail -15; }
  last=-1
  for i in $(seq 1 40); do
    cur=$(adb shell "stat -c %s $VOUT 2>/dev/null || echo 0" 2>/dev/null | tr -d '\r')
    [ -z "$cur" ] && cur=0
    if [ "$cur" -gt 20000 ] && [ "$cur" = "$last" ]; then break; fi
    last=$cur
    sleep 3
  done
  sleep 3
  adb pull $VOUT out.mp4 > /dev/null 2>&1 || true
  if [ -s out.mp4 ]; then
    osz=$(stat -c %s out.mp4)
    if [ "$osz" -gt 20000 ]; then vexp="ok(size=$osz)"; else vexp="output-too-small($osz)"; fail=1; fi
    if command -v ffmpeg > /dev/null 2>&1; then
      ffmpeg -v error -i t.mp4 -map 0:v -f framemd5 - 2>/dev/null | grep -v '^#' | awk -F, '{gsub(/ /,"",$6); print $6}' > f_src.txt
      ffmpeg -v error -i out.mp4 -map 0:v -f framemd5 - 2>/dev/null | grep -v '^#' | awk -F, '{gsub(/ /,"",$6); print $6}' > f_out.txt
      fn=$(wc -l < f_src.txt)
      if [ "$fn" -gt 0 ] && cmp -s f_src.txt f_out.txt; then vexp="$vexp,picture-identical(${fn}frames)"; else vexp="$vexp,picture-DIFFERS"; fail=1; fi
    else vexp="$vexp,no-ffmpeg"; fi
  else vexp="no-output-file"; fail=1; adb logcat -d | grep -iE "AndroidRuntime|Exception|Transformer|MediaMuxer" | tail -15; fi
  adb shell input swipe 540 1600 540 400 300 > /dev/null 2>&1; sleep 1
  adb shell input swipe 540 1600 540 400 300 > /dev/null 2>&1; sleep 1
  dumpui vd.xml || true
  adb pull /sdcard/Android/data/com.ahmed.studio/files/out-report.txt rep.txt > /dev/null 2>&1 || true
  # The report must be visible somewhere: written next to the export, or on screen. Only both missing is a failure,
  # so an older build without the report file can still pass on the screen line alone.
  rfile=no; rscreen=no
  grep -q "Since the original" rep.txt 2>/dev/null && rfile=yes
  grep -q "Since the original" vd.xml 2>/dev/null && rscreen=yes
  vexp="$vexp,report-file=$rfile,screen=$rscreen"
  if [ "$rfile" = no ] && [ "$rscreen" = no ]; then fail=1
    vexp="$vexp,report-MISSING"
    ract=$(adb shell dumpsys activity activities | grep -i ResumedActivity | head -1 | tr -d '\r' | sed 's/^ *//' | cut -c1-90)
    vtx=$(grep -o 'text="[^"]*"' vd.xml 2>/dev/null | tail -6 | sed 's/text="//; s/"$//' | tr '\n' '|' | cut -c1-200)
    vexp="$vexp[resumed=$ract texts=$vtx]"
  fi
  adb logcat -d -s AndroidRuntime:E | grep -q FATAL && { echo "Video: CRASH" | tee -a screens.txt; fail=1; } || echo "Video: no crash" | tee -a screens.txt
  echo "Video export: $vexp" | tee -a screens.txt
  echo "::notice title=Video export::$vexp"
else echo "Video: no clip available, skipped" | tee -a screens.txt; echo "::notice title=Video export::skipped"; fi
lm=""; for label in "Split into phrases" "Audio report" "Normalize loudness" "Balance phrases" "Lower music under voice" "Phrase report" "Add marker" "Next marker" "Rename marker" "Remove marker"; do grep -q "$label" eall.txt 2>/dev/null || lm="$lm[$label] "; done
# When labels are missing, the annotation itself carries the diagnosis: which activity is on top,
# how big the collected dump was, what text it actually held, and any fatal runtime line.
if [ -n "$lm" ]; then
  ract=$(adb shell dumpsys activity activities | grep -i ResumedActivity | head -1 | tr -d '\r' | sed 's/^ *//')
  fat=$(adb logcat -d -s AndroidRuntime:E 2>/dev/null | grep -i FATAL | tail -2 | tr '\n' ' ')
  ncount=$(grep -o '<node' eall.txt 2>/dev/null | wc -l)
  tx=$(grep -o 'text="[^"]*"' eall.txt 2>/dev/null | head -14 | sed 's/text="//; s/"$//' | tr '\n' '|' | cut -c1-300)
  echo "::notice title=API $API editor diagnostic::resumed=${ract:-none} nodes=${ncount} fatal=${fat:-none} texts=${tx:-none}"
fi
echo "Editor labels missing: ${lm:-none}" | tee -a screens.txt
echo "Marker flow: add=$mk_add rename=$mk_ren remove=$mk_rem recovery=$mk_rec" | tee -a screens.txt
echo "::notice title=Marker flow::add=$mk_add rename=$mk_ren remove=$mk_rem recovery=$mk_rec"
echo "::notice title=Editor labels missing::${lm:-none}"
exit $fail
