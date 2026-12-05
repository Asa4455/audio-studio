#!/bin/bash
# Runs inside the emulator. Fails the job when install, launch or the accessibility check fails.
set -u
fail=0
curl -fsSL -o part0 https://github.com/Asa4455/audio-studio/raw/main/ci/18-apk.part.0 || { echo "PART 0 DOWNLOAD FAILED"; exit 1; }
curl -fsSL -o part1 https://github.com/Asa4455/audio-studio/raw/main/ci/19-apk.part.1 || { echo "PART 1 DOWNLOAD FAILED"; exit 1; }
curl -fsSL -o part2 https://github.com/Asa4455/audio-studio/raw/main/ci/20-apk.part.2 || { echo "PART 2 DOWNLOAD FAILED"; exit 1; }
curl -fsSL -o part3 https://github.com/Asa4455/audio-studio/raw/main/ci/21-apk.part.3 || { echo "PART 3 DOWNLOAD FAILED"; exit 1; }
cat part0 part1 part2 part3 > app.apk
ls -l app.apk
adb install -r app.apk > install.txt 2>&1; cat install.txt
grep -q Success install.txt || { echo "INSTALL FAILED"; fail=1; }
adb shell monkey -p com.ahmed.studio -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1
sleep 15
adb exec-out screencap -p > shot-$API.png
adb logcat -d -s AndroidRuntime:E > crash.txt; cat crash.txt
grep -q "FATAL" crash.txt && { echo "CRASH"; fail=1; }
adb shell dumpsys activity activities | grep -i "ResumedActivity" | head -4 | tee resumed.txt
adb shell dumpsys window | grep -E "mCurrentFocus|mFocusedApp" | head -3 | tee -a resumed.txt
grep -q "com.ahmed.studio" resumed.txt || { echo "APP NOT IN FOREGROUND"; fail=1; }
adb shell wm density > density.txt 2>&1
adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1; adb pull /sdcard/ui.xml ui.xml > /dev/null 2>&1
python3 - <<'PY' > a11y.txt
import re,sys
x=open('ui.xml',encoding='utf8').read() if __import__('os').path.exists('ui.xml') else ''
# Runs inside the emulator. Fails the job when install, launch or the accessibility check fails.
set -u
fail=0
curl -fsSL -o part0 https://github.com/Asa4455/audio-studio/raw/main/ci/18-apk.part.0 || { echo "PART 0 DOWNLOAD FAILED"; exit 1; }
curl -fsSL -o part1 https://github.com/Asa4455/audio-studio/raw/main/ci/19-apk.part.1 || { echo "PART 1 DOWNLOAD FAILED"; exit 1; }
curl -fsSL -o part2 https://github.com/Asa4455/audio-studio/raw/main/ci/20-apk.part.2 || { echo "PART 2 DOWNLOAD FAILED"; exit 1; }
curl -fsSL -o part3 https://github.com/Asa4455/audio-studio/raw/main/ci/21-apk.part.3 || { echo "PART 3 DOWNLOAD FAILED"; exit 1; }
cat part0 part1 part2 part3 > app.apk
ls -l app.apk
adb install -r app.apk > install.txt 2>&1; cat install.txt
grep -q Success install.txt || { echo "INSTALL FAILED"; fail=1; }
adb shell monkey -p com.ahmed.studio -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1
sleep 15
adb exec-out screencap -p > shot-$API.png
adb logcat -d -s AndroidRuntime:E > crash.txt; cat crash.txt
grep -q "FATAL" crash.txt && { echo "CRASH"; fail=1; }
adb shell dumpsys activity activities | grep -i "ResumedActivity" | head -4 | tee resumed.txt
adb shell dumpsys window | grep -E "mCurrentFocus|mFocusedApp" | head -3 | tee -a resumed.txt
grep -q "com.ahmed.studio" resumed.txt || { echo "APP NOT IN FOREGROUND"; fail=1; }
adb shell wm density > density.txt 2>&1
adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1; adb pull /sdcard/ui.xml ui.xml > /dev/null 2>&1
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
  adb shell uiautomator dump /sdcard/u.xml > /dev/null 2>&1; adb pull /sdcard/u.xml u-$act.xml > /dev/null 2>&1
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
  adb shell uiautomator dump /sdcard/u.xml > /dev/null 2>&1; adb pull /sdcard/u.xml u-$1.xml > /dev/null 2>&1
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
for fx in denoise reverb; do
  adb logcat -c
  adb shell am start -W -n com.ahmed.studio/.EffectActivity --es fx $fx > /dev/null 2>&1; sleep 3
  adb shell dumpsys activity activities | grep -i "ResumedActivity" | grep -q EffectActivity || { echo "Effect-$fx: NOT SHOWN" | tee -a screens.txt; fail=1; continue; }
  shotui Effect-$fx
  for sw in 1 2 3 4 5 6 7 8; do adb shell uiautomator dump /sdcard/u.xml > /dev/null 2>&1; adb pull /sdcard/u.xml p.xml > /dev/null 2>&1; grep -q 'text="Preview"' p.xml && break; SZ=$(adb shell wm size | grep -o '[0-9]*x[0-9]*' | tail -1); W=${SZ%x*}; H=${SZ#*x}; adb shell input swipe $((W/2)) $((H*7/10)) $((W/2)) $((H*3/10)) 300; sleep 1; done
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
# adb logcat -c
adb shell am start -W -n com.ahmed.studio/.BatchActivity > /dev/null 2>&1; sleep 5
adb shell dumpsys activity activities | grep -i "ResumedActivity" | grep -q BatchActivity && shotui Batch || { echo "Batch: NOT SHOWN" | tee -a screens.txt; fail=1; adb logcat -d | grep -iE "AndroidRuntime|Exception" | tail -15; }
adb logcat -d -s AndroidRuntime:E | grep -q FATAL && { echo "Batch: CRASH" | tee -a screens.txt; fail=1; } || echo "Batch: no crash" | tee -a screens.txt
# Video screen: make a 3 s test clip (picture + tone), open it, then open the video screen.
if ffmpeg -loglevel error -y -f lavfi -i testsrc=size=320x240:rate=15:duration=3 -f lavfi -i sine=frequency=300:duration=3 -c:v mpeg4 -c:a aac -shortest t.mp4; then
  adb push t.mp4 /data/local/tmp/t.mp4 > /dev/null 2>&1
  adb shell "cp /data/local/tmp/t.mp4 /data/data/com.ahmed.studio/files/t.mp4; chown \$(stat -c %u /data/data/com.ahmed.studio) /data/data/com.ahmed.studio/files/t.mp4; chmod 666 /data/data/com.ahmed.studio/files/t.mp4; restorecon -R /data/data/com.ahmed.studio/files"
  adb logcat -c
  adb shell am force-stop com.ahmed.studio
  adb shell am start -a android.intent.action.VIEW -d file:///data/data/com.ahmed.studio/files/t.mp4 -t video/mp4 -n com.ahmed.studio/.MainActivity > /dev/null 2>&1
  sleep 20
  adb shell am start -W -n com.ahmed.studio/.VideoActivity > /dev/null 2>&1; sleep 5
  adb shell dumpsys activity activities | grep -i "ResumedActivity" | grep -q VideoActivity && shotui Video || { echo "Video(loaded clip): NOT SHOWN" | tee -a screens.txt; fail=1; adb logcat -d | grep -iE "AndroidRuntime|Exception" | tail -15; }
  adb logcat -d -s AndroidRuntime:E | grep -q FATAL && { echo "Video: CRASH" | tee -a screens.txt; fail=1; } || echo "Video: no crash" | tee -a screens.txt
else echo "Video: ffmpeg unavailable, skipped" | tee -a screens.txt; fi
exit $fail
