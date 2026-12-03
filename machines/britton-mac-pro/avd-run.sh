# shellcheck shell=bash
# Sourced as the body of a Nix writeShellApplication.
if (( EUID != 0 )); then
  printf '%s\n' 'mac-pro-avd-run: a privileged operator is required' >&2
  exit 77
fi
usage() {
  printf '%s\n' \
    'Usage: mac-pro-avd-run <ffmpeg-asahi arguments ending in pipe:1>' \
    '       mac-pro-avd-run --h264-preview <input and filter arguments> > preview.mp4' \
    '       mac-pro-avd-run --av1-preview <input and filter arguments> > preview.mkv' >&2
  exit 64
}
if (( $# == 0 )); then usage; fi

# r[impl onix.britton-mac-pro.h264-preview-budget]
if [[ $1 == --h264-preview ]]; then
  shift
  if (( $# == 0 )); then usage; fi
  set -- "$@" -map 0:v:0 -an -c:v libx264 -preset veryfast -crf 23 -threads:v 12 \
    -movflags +frag_keyframe+empty_moov+default_base_moof -f mp4 pipe:1
elif [[ $1 == --av1-preview ]]; then
  # r[impl onix.britton-mac-pro.av1-preview]
  shift
  if (( $# == 0 )); then usage; fi
  set -- "$@" -map 0:v:0 -an -c:v libsvtav1 -preset 6 -crf 37 -svtav1-params lp=4 \
    -pix_fmt yuv420p -f matroska pipe:1
fi

umask 077
for engine in 0 1; do
  unit="mac-pro-avd-slot$engine.service"
  exec {lock}>>"/run/lock/mac-pro-avd-slot$engine.lock"
  if flock --exclusive --nonblock --conflict-exit-code 75 "$lock"; then
    # The unit name still protects the engine if its waiting caller exits.
    state=$(systemctl show --property=LoadState --value "$unit")
    if [[ $state == not-found ]]; then
      systemd-run --wait --pipe --quiet --collect --expand-environment=no \
        --unit="$unit" --slice="macproavd$engine.slice" --service-type=exec \
        -p DynamicUser=yes -p 'SupplementaryGroups=video render' \
        -p NoNewPrivileges=yes -p PrivateNetwork=yes -p ProtectSystem=strict -p ProtectHome=yes \
        -E VK_DRIVER_FILES=/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json \
        -- "$ffmpegAsahi" -nostdin -xerror -n \
        -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 -hwaccel_output_format vaapi "$@"
      exit 0
    fi
  else
    status=$?
    (( status == 75 )) || exit "$status"
  fi
  exec {lock}>&-
done

printf '%s\n' 'mac-pro-avd-run: both decoder slots are busy' >&2
exit 75
