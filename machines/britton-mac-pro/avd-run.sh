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
    '       mac-pro-avd-run --av1-preview <input and filter arguments> > preview.mkv' \
    '       Prefix H.264 or AV1 mode with --cpu-bank for eight performance cores per decoder.' \
    '       Use --shader-cache LIBPLACEBO_FILTER before the mode instead of passing -vf.' >&2
  exit 64
}
if (( $# == 0 )); then usage; fi

# r[impl onix.britton-mac-pro.avd-cpu-banks]
cpuBank=0
if [[ $1 == --cpu-bank ]]; then
  cpuBank=1
  shift
  if (( $# == 0 )); then usage; fi
fi

# r[impl onix.britton-mac-pro.avd-shader-cache]
shaderFilter=
if [[ $1 == --shader-cache ]]; then
  if (( $# < 3 )) || [[ $2 != libplacebo=?* || $2 == *shader_cache=* ]]; then usage; fi
  shaderFilter=${2#libplacebo=}
  shift 2
fi
# r[impl onix.britton-mac-pro.av1-cpu-banks]
if (( cpuBank )) && [[ $1 != --h264-preview && $1 != --av1-preview ]]; then usage; fi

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
if [[ -n $shaderFilter && ${!#} != pipe:1 ]]; then usage; fi

umask 077
for engine in 0 1; do
  unit="mac-pro-avd-slot$engine.service"
  exec {lock}>>"/run/lock/mac-pro-avd-slot$engine.lock"
  if flock --exclusive --nonblock --conflict-exit-code 75 "$lock"; then
    # The unit name still protects the engine if its waiting caller exits.
    state=$(systemctl show --property=LoadState --value "$unit")
    if [[ $state == not-found ]]; then
      serviceOptions=()
      if (( cpuBank )); then
        serviceOptions+=(-p "AllowedCPUs=${avdBankCpus[engine]}")
      fi
      if [[ -n $shaderFilter ]]; then
        cacheName="mac-pro-avd-shaders$engine"
        cacheDir="/var/cache/$cacheName"
        serviceOptions+=(-p "CacheDirectory=$cacheName" -p CacheDirectoryMode=0700
          -E "MESA_SHADER_CACHE_DIR=$cacheDir" -E MESA_SHADER_CACHE_MAX_SIZE=32M)
        set -- "${@:1:$#-1}" -vf "libplacebo=shader_cache=$cacheDir/libplacebo-:$shaderFilter" pipe:1
      fi
      systemd-run --wait --pipe --quiet --collect --expand-environment=no \
        --unit="$unit" --slice="macproavd$engine.slice" --service-type=exec \
        -p DynamicUser=yes -p 'SupplementaryGroups=video render' \
        -p NoNewPrivileges=yes -p PrivateNetwork=yes -p ProtectSystem=strict -p ProtectHome=yes \
        -E VK_DRIVER_FILES=/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json \
        "${serviceOptions[@]}" \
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
