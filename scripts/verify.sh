#!/usr/bin/env bash
# Check containers, web UIs and real test encodes. Run as root.
set -uo pipefail
fail=0
saved() { sed -n "s/^$1=//p" /opt/media-server/.env; }
ENCODER=$(saved ENCODER)
MEDIA_LANG=$(saved MEDIA_LANG)
RENDER_NODE=$(saved RENDER_NODE)
check() {
  local name=$1; shift
  if out=$("$@" 2>&1); then echo "PASS  $name"; else echo "FAIL  $name"; echo "$out" | tail -15; fail=1; fi
}

# Encode a short clip using the FFmpeg settings ARM will actually use (from arm.yaml).
arm_encode() {
  docker exec -i -e MEDIA_LANG="$MEDIA_LANG" arm-rippers /sbin/setuser arm python3 - <<'PY'
import os, shlex, subprocess, tempfile, yaml
c = yaml.safe_load(open("/etc/arm/config/arm.yaml"))
assert c["USE_FFMPEG"] is True, "USE_FFMPEG is not true"
ff = c["FFMPEG_CLI"]
keep = os.environ["MEDIA_LANG"]
drop = "ger" if keep == "fre" else "fre"
def streams(path):
    out = subprocess.check_output(["ffprobe", "-v", "error", "-show_entries",
                                   "stream=codec_type:stream_tags=language", "-of", "csv=p=0", path], text=True)
    return [line.strip(",") for line in out.split()]

# Discs with and without subtitles must both work.
for subs in (False, True):
    with tempfile.TemporaryDirectory() as d:
        src, out, srt = (os.path.join(d, n) for n in ("in.mkv", "out.mkv", "s.srt"))
        with open(srt, "w") as f:
            f.write("1\n00:00:00,000 --> 00:00:02,000\ntest\n")
        inputs = ["-f", "lavfi", "-i", "testsrc=size=720x480:rate=30000/1001", "-f", "lavfi", "-i", "sine"]
        maps = ["-map", "0", "-map", "1", "-map", "1",
                "-metadata:s:a:0", f"language={keep}", "-metadata:s:a:1", f"language={drop}"]
        if subs:
            inputs += ["-i", srt, "-i", srt]
            maps += ["-map", "2", "-map", "3", "-disposition:s:0", "default",
                     "-metadata:s:s:0", f"language={keep}", "-metadata:s:s:1", f"language={drop}"]
        subprocess.run([ff, "-loglevel", "error", *inputs, "-t", "3", *maps,
                        "-c:v", "mpeg2video", "-c:a", "ac3", "-c:s", "srt", src], check=True)
        subprocess.run([ff, "-loglevel", "error", *shlex.split(c["FFMPEG_PRE_FILE_ARGS"] or ""), "-i", src,
                        *shlex.split(c["FFMPEG_POST_FILE_ARGS"]), out], check=True)
        want = ["video", f"audio,{keep}"] + ([f"subtitle,{keep}"] if subs else [])
        assert streams(out) == want, f"expected {want}, got {streams(out)}"
        shown = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "s", "-show_entries",
                                         "stream_disposition=default", "-of", "csv=p=0", out], text=True)
        assert "1" not in shown, "a subtitle track is on by default"
PY
}

check "ARM container running"      bash -c '[[ $(docker inspect -f "{{.State.Running}}" arm-rippers) == true ]]'
check "Jellyfin container running" bash -c '[[ $(docker inspect -f "{{.State.Running}}" jellyfin) == true ]]'
check "ARM web UI on 8080"         curl -fsS -o /dev/null -m 10 http://localhost:8080/
check "Jellyfin on 8096"           curl -fsS -o /dev/null -m 10 http://localhost:8096/health
check "ARM H.265 encode ($ENCODER)"  arm_encode
if [[ $ENCODER == vaapi ]]; then
  check "Jellyfin hardware encode" docker exec jellyfin /usr/lib/jellyfin-ffmpeg/ffmpeg -loglevel error \
    -vaapi_device "$RENDER_NODE" -f lavfi -i testsrc=size=1280x720:rate=30 -t 3 -vf format=nv12,hwupload -c:v hevc_vaapi -f null -
fi
exit $fail
