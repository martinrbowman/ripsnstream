#!/usr/bin/env bash
# Install Docker and deploy ARM + Jellyfin on Debian 13 (amd64). Run as root; safe to re-run.
#
# Every question can be answered in advance with an environment variable:
#   MEDIA_USER  MEDIA_DIR  MEDIA_LANG  HEADLESS (y/n)  ENCODER (vaapi/software)
set -euo pipefail

SRC="$(cd "$(dirname "$0")/.." && pwd)"
DEST=/opt/media-server
IMAGE=media-server/arm:2.25.0

die() { echo "$*" >&2; exit 1; }
saved() { sed -n "s/^$1=//p" "$DEST/.env" 2>/dev/null || true; }
# ask VARIABLE "Question" default: keeps a value already set, else asks, else takes the default.
ask() {
  local name=$1 question=$2 default=$3 reply=${!1:-}
  if [[ -z $reply && -t 0 ]]; then read -rp "$question [$default]: " reply; fi
  printf -v "$name" '%s' "${reply:-$default}"
}

[[ $EUID -eq 0 ]] || die "Run as root."
. /etc/os-release
[[ ${ID:-} == debian && ${VERSION_ID:-} == 13 ]] || die "Only Debian 13 is supported."
[[ $(dpkg --print-architecture) == amd64 ]] || die "Only amd64 (x86-64) is supported."
compgen -G '/dev/sr[0-9]*' >/dev/null || die "No optical drive found."

# --- Questions. Nothing is changed until they are all answered and checked. ---
default_user=$(saved MEDIA_USER)
default_user=${default_user:-${SUDO_USER:-$(stat -c %U "$SRC")}}
ask MEDIA_USER "User that will own the media" "$default_user"
PUID=$(id -u "$MEDIA_USER") || die "No such user: $MEDIA_USER"
PGID=$(id -g "$MEDIA_USER")
[[ $PUID -ne 0 ]] || die "Choose a normal user, not root (set MEDIA_USER)."

previous_dir=$(saved MEDIA_DIR)
ask MEDIA_DIR "Media directory" "${previous_dir:-/home/media}"
MEDIA_DIR=${MEDIA_DIR%/}
[[ $MEDIA_DIR =~ ^(/[A-Za-z0-9._-]+)+$ && ! $MEDIA_DIR/ =~ /\.\.?/ ]] ||
  die "Use an absolute path made of letters, digits, '.', '_' and '-'."
# The directory's owner gets changed, so refuse system locations.
case $MEDIA_DIR/ in
  /bin/*|/boot/*|/dev/*|/etc/*|/lib/*|/lib64/*|/proc/*|/root/*|/run/*|/sbin/*|/sys/*|/tmp/*|/usr/*)
    die "$MEDIA_DIR is a system location." ;;
esac
if [[ $MEDIA_DIR =~ ^/[^/]+$ ]] && ! mountpoint -q "$MEDIA_DIR"; then
  die "$MEDIA_DIR: a top-level directory is only accepted if a disk is mounted on it."
fi
# A disk listed in /etc/fstab at or above the path must be mounted.
while read -r mp; do
  if [[ $mp != / && $MEDIA_DIR/ == "$mp"/* ]] && ! mountpoint -q "$mp"; then
    die "$mp is in /etc/fstab but not mounted."
  fi
done < <(awk '$1 !~ /^#/ && $2 ~ /^\// {print $2}' /etc/fstab)
existing=$MEDIA_DIR
while [[ ! -e $existing ]]; do existing=$(dirname "$existing"); done
if [[ $(findmnt -no TARGET -T "$existing") == / && $previous_dir != "$MEDIA_DIR" ]]; then
  echo "WARNING: $MEDIA_DIR is on the system disk."
  [[ -t 0 ]] || die "Run interactively to confirm."
  read -rp "Continue? [y/N] " answer
  [[ $answer == [yY] ]] || die "Stopped."
fi
if [[ -n $previous_dir && $previous_dir != "$MEDIA_DIR" ]]; then
  echo "NOTE: media directory changes from $previous_dir to $MEDIA_DIR. Existing files are not moved."
fi

default_lang=$(saved MEDIA_LANG)
ask MEDIA_LANG "Audio and subtitle language to keep (3-letter ISO 639-2 code)" "${default_lang:-eng}"
[[ $MEDIA_LANG =~ ^[a-z]{3}$ ]] || die "Use a 3-letter code such as eng, fre, ger or spa."

default_headless=$(saved HEADLESS)
# Without a terminal or a saved answer, leave power and desktop settings alone.
[[ -n $default_headless ]] || { if [[ -t 0 ]]; then default_headless=y; else default_headless=n; fi; }
ask HEADLESS "Use as an unattended server (disable suspend and desktop disc auto-mount)? y/n" "$default_headless"
[[ $HEADLESS == [yn] ]] || die "Answer y or n."

TZ_NAME=$(timedatectl show -p Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null || echo Etc/UTC)

RENDER_NODE="" RENDER_GID=""
for sys in /sys/class/drm/renderD*; do
  if [[ -r $sys/device/vendor && $(cat "$sys/device/vendor") == 0x8086 ]]; then
    RENDER_NODE=/dev/dri/${sys##*/}
    break
  fi
done

# --- Install. ---
echo "== Docker"
apt-get update
apt-get install -y ca-certificates curl
if ! docker compose version >/dev/null 2>&1; then
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  cat > /etc/apt/sources.list.d/docker.sources <<REPO
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: ${VERSION_CODENAME}
Components: stable
Architectures: amd64
Signed-By: /etc/apt/keyrings/docker.asc
REPO
  apt-get update
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi

echo "== Docker waits for the media disk"
mkdir -p /etc/systemd/system/docker.service.d
printf '[Unit]\nRequiresMountsFor=%s\n' "$MEDIA_DIR" > /etc/systemd/system/docker.service.d/media-mount.conf
systemctl daemon-reload
systemctl enable --now docker

if [[ $HEADLESS == y ]]; then
  echo "== Unattended server settings"
  echo 'SUBSYSTEM=="block", KERNEL=="sr[0-9]*", ENV{UDISKS_IGNORE}="1"' > /etc/udev/rules.d/99-arm-no-automount.rules
  udevadm control --reload
  udevadm trigger --subsystem-match=block
  systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
fi

echo "== Directories"
install -d -o "$PUID" -g "$PGID" /srv/arm /srv/arm/home /srv/arm/home/media /srv/arm/home/music \
  /srv/arm/config /srv/jellyfin /srv/jellyfin/config /srv/jellyfin/cache
# Our own data directories follow the chosen user, also when it changes.
chown -R "$PUID:$PGID" /srv/arm /srv/jellyfin
install -d -o "$PUID" -g "$PGID" "$MEDIA_DIR" "$MEDIA_DIR"/{movies,tv,music,unidentified}

echo "== Compose files"
install -d "$DEST" "$DEST/docker/arm"
install -m 0644 "$SRC/compose.yaml" "$SRC/compose.gpu.yaml" "$DEST/"
install -m 0644 "$SRC/docker/arm/Dockerfile" "$SRC/docker/arm/abcde-musicbrainz-tool" "$DEST/docker/arm/"
compose_file=compose.yaml
if [[ -n $RENDER_NODE ]]; then
  compose_file=compose.yaml:compose.gpu.yaml
  RENDER_GID=$(stat -c %g "$RENDER_NODE")
fi
write_env() {
  cat > "$DEST/.env" <<ENV
COMPOSE_FILE=$compose_file
MEDIA_USER=$MEDIA_USER
PUID=$PUID
PGID=$PGID
TZ=$TZ_NAME
MEDIA_DIR=$MEDIA_DIR
MEDIA_LANG=$MEDIA_LANG
HEADLESS=$HEADLESS
RENDER_NODE=$RENDER_NODE
RENDER_GID=$RENDER_GID
ENCODER=${ENCODER:-}
ENV
}
compose() { (cd "$DEST" && docker compose "$@"); }

echo "== Images"
requested_encoder=${ENCODER:-}
write_env
compose pull jellyfin
compose build --pull arm

echo "== Encoder"
ENCODER=$requested_encoder
if [[ -z $ENCODER ]]; then
  ENCODER=software
  if [[ -n $RENDER_NODE ]] && docker run --rm --device "$RENDER_NODE" --entrypoint ffmpeg "$IMAGE" \
      -loglevel error -vaapi_device "$RENDER_NODE" -f lavfi -i testsrc=size=720x480 -t 1 \
      -vf format=nv12,hwupload,deinterlace_vaapi -c:v hevc_vaapi -f null -; then
    ENCODER=vaapi
  fi
fi
maps="-map 0:v:0 -map 0:a:m:language:$MEDIA_LANG -map 0:s:m:language:$MEDIA_LANG:?"
copy="-c:a copy -c:s copy -disposition:s 0"
case $ENCODER in
  vaapi)
    [[ -n $RENDER_NODE ]] || die "ENCODER=vaapi needs an Intel GPU."
    pre="-vaapi_device $RENDER_NODE"
    post="$maps -vf format=nv12,hwupload,deinterlace_vaapi=rate=frame:auto=1 -c:v hevc_vaapi -rc_mode CQP -qp 23 $copy"
    echo "Using Intel hardware encoding (VA-API)." ;;
  software)
    pre=""
    post="$maps -vf bwdif=mode=send_frame:deint=interlaced -c:v libx265 -preset medium -crf 21 -pix_fmt yuv420p $copy"
    echo "Using software encoding. Expect transcodes to take much longer." ;;
  *) die "ENCODER must be vaapi or software." ;;
esac
write_env

echo "== ARM configuration"
# Defaults come from the ARM image; only the keys below are managed by this script.
for pair in arm.yaml:arm.yaml abcde.conf:.abcde.conf; do
  file=/srv/arm/config/${pair%%:*}
  [[ -e $file ]] && continue
  docker run --rm --entrypoint cat "$IMAGE" "/opt/arm/setup/${pair##*:}" > "$file.new"
  if [[ $file == */abcde.conf ]]; then
    printf '\n# 320 kbps constant bit rate MP3\nOUTPUTTYPE=mp3\nLAMEOPTS="-b 320"\n' >> "$file.new"
  fi
  mv "$file.new" "$file"
  chown "$PUID:$PGID" "$file"
done
cfg=/srv/arm/config/arm.yaml
cp -p "$cfg" "$cfg.bak"
set_key() {
  K=$1 V=$2 awk 'index($0, ENVIRON["K"] ":") == 1 { print ENVIRON["K"] ": " ENVIRON["V"]; found = 1; next }
    { print }
    END { if (!found) print ENVIRON["K"] ": " ENVIRON["V"] }' "$cfg" > "$cfg.tmp"
  cat "$cfg.tmp" > "$cfg"   # keeps owner and mode
  rm "$cfg.tmp"
}
set_key MAX_CONCURRENT_TRANSCODES 1
set_key USE_FFMPEG true
set_key FFMPEG_CLI '"ffmpeg"'
set_key FFMPEG_PRE_FILE_ARGS "\"$pre\""
set_key FFMPEG_POST_FILE_ARGS "\"$post\""

echo "== Containers"
compose up -d
echo "== Waiting for containers to settle"
sleep 45
bash "$SRC/scripts/verify.sh"
