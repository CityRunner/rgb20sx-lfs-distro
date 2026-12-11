#!/bin/bash
# test-audio-default.sh BIN: rgb-audio-default against a fake wpctl shaped like
# the device's (two sinks both called "Built-in Audio": 44 HDMI, 45 the
# speaker). Run by build-desktop.sh. HDMI mode must pick 44; panel mode must
# clear the chosen default so WirePlumber's priorities decide.
set -u
BIN=$1
d=$(mktemp -d); log=$d/log
export XDG_RUNTIME_DIR=$d HOME=$d
cat > "$d/wpctl" <<'EOT'
#!/bin/sh
case $1 in
status) cat <<'S'
Audio
 ├─ Devices:
 │      32. Built-in Audio                      [alsa]
 │      36. Built-in Audio                      [alsa]
 │
 ├─ Sinks:
 │  *   44. Built-in Audio Stereo               [vol: 1.00]
 │      45. Built-in Audio Headphones           [vol: 0.40]
 │
 ├─ Sources:
 │  *   46. Built-in Audio Microphone           [vol: 1.00]
S
;;
inspect) case $2 in
    44) echo ' * node.name = "alsa_output.platform-hdmi-sound.stereo-fallback"' ;;
    45) echo ' * node.name = "alsa_output.platform-sound.HiFi__Headphones__sink"' ;;
    esac ;;
*) echo "$*" >> "$WPCTL_LOG" ;;
esac
EOT
chmod +x "$d/wpctl"
export WPCTL_LOG=$log PATH="$d:$PATH"
fail=0
"$BIN/rgb-audio-default" hdmi; r=$(cat "$log" 2>/dev/null); : > "$log"
[ "$r" = "set-default 44" ] || { echo "hdmi: got '$r', want 'set-default 44'"; fail=1; }
"$BIN/rgb-audio-default" internal; r=$(cat "$log" 2>/dev/null)
[ "$r" = "clear-default 0" ] || { echo "internal: got '$r', want 'clear-default 0'"; fail=1; }
rm -rf "$d"
[ $fail = 0 ] && echo "rgb-audio-default: 2 checks, 0 failed"
exit $fail
