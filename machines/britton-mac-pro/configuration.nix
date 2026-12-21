{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  asahi = inputs.nixos-apple-silicon;
  rootPartuuid = "4e583a4c-4e39-43a7-ae98-0cc848ab3f84";
  espPartuuid = "bf543ab3-cba7-40a6-bde2-15ac314e94d4";
  backupWifiProfile = "/var/lib/mac-pro-backup-wifi/wpa_supplicant.conf";
  # The whole Apple NVMe namespace backing root, not the root partition.
  rootNvmeNamespace = "/dev/disk/by-path/platform-234bcc0000.nvme-nvme-1";
  rootNvmeReadAheadKiB = "4096";
  rootNvmeDevice = ''
    expected=$(readlink -e /dev/disk/by-partuuid/${rootPartuuid})
    source=$(readlink -e "$(findmnt -nro SOURCE --mountpoint /)")
    [[ "$source" == "$expected" ]] || { echo 'Unexpected root partition' >&2; exit 1; }
    disk=$(lsblk -dnro PKNAME -- "$source")
    [[ "$disk" =~ ^nvme[0-9]+n1$ ]] || { echo 'Unexpected root block device' >&2; exit 1; }
    block=/sys/class/block/$disk
    [[ $(readlink -e "$block/device/device/driver") == /sys/bus/platform/drivers/nvme-apple ]] || {
      echo 'Root device is not the internal Apple NVMe' >&2
      exit 1
    }
  '';
  rootNvmeReadAhead = rootNvmeDevice + ''
    queue="$block/queue/read_ahead_kb"
  '';
  storageHealth = pkgs.writeShellApplication {
    name = "mac-pro-storage-health";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.util-linux
    ];
    text = ''
      (( $# == 0 && EUID == 0 )) || { echo 'Run mac-pro-storage-health as root with no arguments.' >&2; exit 1; }
      [[ $(findmnt -nro FSTYPE --mountpoint /) == ext4 ]] || { echo 'Expected an ext4 root.' >&2; exit 1; }
    ''
    + rootNvmeDevice
    + ''
      controller=$(basename "$(readlink -e "$block/device")")
      [[ "$controller" =~ ^nvme[0-9]+$ && -c "/dev/$controller" ]] || {
        echo 'Unexpected Apple NVMe controller' >&2
        exit 1
      }
      errors=$(<"/sys/fs/ext4/''${source##*/}/errors_count")
      timeout --kill-after=2s 10s ${lib.getExe' pkgs.nvme-cli "nvme"} smart-log "/dev/$controller" --output-format=json |
        jq -e --arg controller "/dev/$controller" --arg partition "$source" --argjson errors "$errors" '
          select((.critical_warning | type) == "number") |
          {controller: $controller, root_partition: $partition, ext4_errors: $errors, smart: .}'
    '';
  };
  generationBench = pkgs.writeShellApplication {
    name = "mac-pro-bench";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.ffmpeg
      pkgs.gawk
      pkgs.jq
      pkgs.util-linux
    ];
    text = ''
      gate=0
      while (( $# )); do
        case $1 in
          --gate)
            (( $# >= 2 )) || { echo 'Usage: mac-pro-bench [--gate PERCENT]' >&2; exit 64; }
            gate=$2
            shift 2
            ;;
          *)
            echo 'Usage: mac-pro-bench [--gate PERCENT]' >&2
            exit 64
            ;;
        esac
      done
      (( EUID == 0 )) || { echo 'Run mac-pro-bench as root.' >&2; exit 1; }
      root=/var/lib/mac-pro-bench
      fixtures=$root/fixtures
      results=$root/results
      install -d -m 0755 "$fixtures" "$results"
      if [[ ! -s $fixtures/h264-main-1080p-300.mp4 ]]; then
        ffmpeg -hide_banner -loglevel error -f lavfi -i testsrc2=size=1920x1080:rate=30 \
          -frames:v 300 -c:v libx264 -profile:v main -pix_fmt yuv420p -y "$fixtures/h264-main-1080p-300.mp4"
      fi
      if [[ ! -s $fixtures/vp9-1080p-300.webm ]]; then
        ffmpeg -hide_banner -loglevel error -f lavfi -i testsrc2=size=1920x1080:rate=30 \
          -frames:v 300 -c:v libvpx-vp9 -b:v 3M -y "$fixtures/vp9-1080p-300.webm"
      fi
      if [[ ! -s $fixtures/ballast.bin ]]; then
        head -c 536870912 /dev/urandom > "$fixtures/ballast.bin"
      fi
      measure() {
        local start end rc
        start=$(date +%s%N)
        set +e
        "$@" >/dev/null 2>&1
        rc=$?
        set -e
        end=$(date +%s%N)
        printf '%s %s' $(( (end - start) / 1000000 )) "$rc"
        return 0
      }
      best() {
        local best_ms="" rc=0 out ms mrc
        for _ in 1 2 3; do
          out=$(measure "$@")
          read -r ms mrc <<<"$out"
          if (( mrc != 0 )); then
            rc=$mrc
          elif [[ -z $best_ms ]] || (( ms < best_ms )); then
            best_ms=$ms
          fi
        done
        [[ -n $best_ms ]] || best_ms=0
        printf '%s %s' "$best_ms" "$rc"
        return 0
      }
      read -r vp9_ms vp9_rc <<<"$(best ffmpeg -hide_banner -loglevel error -hwaccel vaapi \
        -hwaccel_device /dev/dri/renderD128 -i "$fixtures/vp9-1080p-300.webm" -f null -)"
      read -r h264_ms h264_rc <<<"$(best taskset -c '${builtins.elemAt performanceBanks 1}' \
        ffmpeg -hide_banner -loglevel error -threads 4 \
        -i "$fixtures/h264-main-1080p-300.mp4" -f null -)"
      read -r sha_ms sha_rc <<<"$(measure ${lib.getExe sha256Batch} "$fixtures/ballast.bin")"
      record=$results/$(date -u +%Y%m%dT%H%M%SZ).json
      jq -n --arg generation "$(readlink /nix/var/nix/profiles/system)" \
        --arg kernel "$(uname -r)" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        --argjson vp9_vaapi_ms "$vp9_ms" --argjson vp9_vaapi_rc "$vp9_rc" \
        --argjson h264_sw_ms "$h264_ms" --argjson h264_sw_rc "$h264_rc" \
        --argjson sha256_512mib_ms "$sha_ms" --argjson sha256_512mib_rc "$sha_rc" \
        '{generation: $generation, kernel: $kernel, at: $at,
          fixtures: {
            vp9: "vp9-1080p-300.webm",
            h264: "h264-main-1080p-300.mp4",
            ballast: "ballast.bin"
          },
          measurements: {
            vp9_vaapi: {ms: $vp9_vaapi_ms, rc: $vp9_vaapi_rc},
            h264_software: {ms: $h264_sw_ms, rc: $h264_sw_rc},
            sha256_512mib: {ms: $sha256_512mib_ms, rc: $sha256_512mib_rc}
          }}' | tee "$record"
      prev=""
      while IFS= read -r f; do
        [[ -f $f && $f != "$record" ]] || continue
        if [[ $(jq -r '.fixtures.vp9 // ""' "$f" 2>/dev/null) == "vp9-1080p-300.webm" ]]; then
          prev=$f
          break
        fi
      done < <(ls -t "$results"/*.json 2>/dev/null)
      if [[ -n $prev ]]; then
        jq -nr --slurpfile c "$record" --slurpfile p "$prev" '
          def pct(a; b): if b == 0 then 0 else ((a - b) * 100000 / b | round) / 1000 end;
          ["vp9_vaapi", "h264_software", "sha256_512mib"][] as $k |
          ($c[0].measurements[$k].ms) as $a | ($p[0].measurements[$k].ms) as $b |
          "\($k)\t\(pct($a; $b))\t\($a)\t\($b)"' > "$root/compare.tsv"
        while IFS=$'\t' read -r key delta cur prev_ms; do
          printf '%s: %s ms vs %s ms (%s%%)\n' "$key" "$cur" "$prev_ms" "$delta"
        done < "$root/compare.tsv"
        if (( gate > 0 )); then
          awk -F'\t' -v limit="$gate" '{ v = $2 < 0 ? -$2 : $2; if (v > limit) exit 1 }' "$root/compare.tsv" || {
            echo "mac-pro-bench: regression above ''${gate}% against $prev" >&2
            exit 1
          }
        fi
      fi
      [[ $vp9_rc == 0 && $h264_rc == 0 && $sha_rc == 0 ]]
    '';
  };
  operatorKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYzh3yIsSTOYXkJMFHBKzkakoDfonm3/RED5rqMqhIO britton@framework";
  reviewLogin = pkgs.writeShellApplication {
    name = "mlx-review-login";
    text = ''
      case "''${SSH_ORIGINAL_COMMAND:-}" in
        'mlx-review') set -- ;;
        'mlx-review --metrics') set -- --metrics ;;
        'mlx-review --no-cache') set -- --no-cache ;;
        'mlx-review --no-cache --metrics') set -- --no-cache --metrics ;;
        *) printf '%s\n' 'Only mlx-review with optional --no-cache and --metrics is allowed.' >&2; exit 126 ;;
      esac
      exec ${lib.getExe' pkgs.coreutils "timeout"} --kill-after=5s 20m ${lib.getExe pkgs.mlx-review} "$@"
    '';
  };
  installBoot = pkgs.writeShellApplication {
    name = "britton-mac-pro-install-boot";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.gnugrep
      pkgs.util-linux
    ];
    text = ''
      rootPartuuid=${rootPartuuid}
      espPartuuid=${espPartuuid}
      ${builtins.readFile ./install-boot.sh}
    '';
  };
  # The four Avalanche clusters on J180d; recheck numbering on kernel updates.
  performanceBanks = [
    "4-11"
    "16-23"
  ];
  ffmpegAsahi = lib.getExe' (pkgs.ffmpeg.override { withPlacebo = true; }) "ffmpeg";
  openclRun = pkgs.writeShellApplication {
    name = "mac-pro-opencl-run";
    text = ''
      if (( $# == 0 )); then
        echo 'Usage: mac-pro-opencl-run COMMAND [ARG...]' >&2
        exit 64
      fi
      unset OCL_ICD_FILENAMES
      export OCL_ICD_VENDORS=${pkgs.mesa.opencl}/etc/OpenCL/vendors
      export RUSTICL_ENABLE=asahi
      exec -- "$@"
    '';
  };
  avdRun = pkgs.writeShellApplication {
    name = "mac-pro-avd-run";
    runtimeInputs = [
      pkgs.systemd
      pkgs.util-linux
    ];
    text = ''
      ffmpegAsahi=${ffmpegAsahi}
      avdBankCpus=(${lib.escapeShellArgs performanceBanks})
      ${builtins.readFile ./avd-run.sh}
    '';
  };
  burstRun = pkgs.writeShellApplication {
    name = "mac-pro-burst-run";
    text = ''
      if (( $# == 0 )); then
        echo 'Usage: mac-pro-burst-run COMMAND [ARG...]' >&2
        exit 64
      fi
      exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- "$@"
    '';
  };
  openblasRun = pkgs.writeShellApplication {
    name = "mac-pro-openblas-run";
    text = ''
      usage() {
        echo 'Usage: mac-pro-openblas-run [--bank 0|1] COMMAND [ARG...]' >&2
        exit 64
      }
      if (( $# == 0 )); then usage; fi
      # r[impl onix.britton-mac-pro.openblas-banks]
      if [[ $1 == --bank ]]; then
        if (( $# < 3 )); then usage; fi
        # Split macproperformance.slice into its two eight-core groups.
        case $2 in
          0) cpus=${builtins.elemAt performanceBanks 0} ;;
          1) cpus=${builtins.elemAt performanceBanks 1} ;;
          *) usage ;;
        esac
        shift 2
        export OMP_NUM_THREADS=8
        exec ${lib.getExe' pkgs.util-linux "taskset"} --cpu-list -- "$cpus" "$@"
      fi
      export OMP_NUM_THREADS=16
      exec -- "$@"
    '';
  };
  zstdStream =
    let
      pzstd = lib.getExe' pkgs.zstd "pzstd";
    in
    pkgs.writeShellApplication {
      name = "mac-pro-zstd";
      text = ''
        usage() {
          echo 'Usage: mac-pro-zstd [--bank 0|1] {pack|restore} < input > output' >&2
          exit 64
        }
        case "''${1:-}" in
          --bank)
            (( $# == 3 )) || usage
            case $2 in
              0) cpus=${builtins.elemAt performanceBanks 0} ;;
              1) cpus=${builtins.elemAt performanceBanks 1} ;;
              *) usage ;;
            esac
            shift 2
            ;;
          *)
            (( $# == 1 )) || usage
            cpus=${builtins.elemAt performanceBanks 0}
            ;;
        esac
        case $1 in
          pack) exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- ${lib.getExe' pkgs.util-linux "taskset"} -c "$cpus" ${pzstd} -p 8 -3 -c ;;
          restore) exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- ${lib.getExe' pkgs.util-linux "taskset"} -c "$cpus" ${pzstd} -p 4 -d -c ;;
        esac
        usage
      '';
    };
  lz4Threaded = pkgs.lz4.overrideAttrs (old: {
    # The locked CMake recipe omits the CLI thread setup from programs/Makefile.
    postPatch = (old.postPatch or "") + ''
      substituteInPlace build/cmake/CMakeLists.txt \
        --replace-fail 'set_target_properties(lz4cli PROPERTIES OUTPUT_NAME lz4)' \
          'find_package(Threads REQUIRED)
      target_compile_definitions(lz4cli PRIVATE LZ4IO_MULTITHREAD=1)
      target_link_libraries(lz4cli PRIVATE Threads::Threads)
      set_target_properties(lz4cli PROPERTIES OUTPUT_NAME lz4)'
    '';
  });
  lz4Stream = pkgs.writeShellApplication {
    name = "mac-pro-lz4";
    text = ''
      if (( $# == 1 )); then
        case $1 in
          pack) exec ${lib.getExe lz4Threaded} -q -1 -T2 -B7 -BI -c - ;;
          restore) exec ${lib.getExe pkgs.lz4} -q -d -c - ;;
        esac
      fi
      echo 'Usage: mac-pro-lz4 {pack|restore} < input > output' >&2
      exit 64
    '';
  };
  jpegThumbnail = pkgs.writeShellApplication {
    name = "mac-pro-jpeg-thumbnail";
    text = ''
      if (( $# != 1 )); then
        echo 'Usage: mac-pro-jpeg-thumbnail INPUT.jpg > preview.jpg' >&2
        exit 64
      fi
      if [[ ! -f $1 ]]; then
        printf 'mac-pro-jpeg-thumbnail: not a regular file: %q\n' "$1" >&2
        exit 66
      fi
      exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
        ${lib.getExe' pkgs.ffmpeg "ffmpeg"} -hide_banner -nostdin -xerror -loglevel error \
        -f image2pipe -c:v mjpeg -threads 4 -lowres 2 -i pipe:0 -filter_threads 4 \
        -vf "scale=w='min(iw,1024)':h='min(ih,1024)':force_original_aspect_ratio=decrease:flags=lanczos" \
        -frames:v 1 -map_metadata -1 -c:v mjpeg -q:v 3 -pix_fmt yuvj420p -threads:v 4 \
        -f image2pipe pipe:1 < "$1"
    '';
  };
  jpegXLPair = pkgs.writeShellApplication {
    name = "mac-pro-jpeg-xl-pair";
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-jpeg-xl-pair IN0.jpg OUT0.jxl IN1.jpg OUT1.jxl' >&2
        exit 64
      }
      (( $# == 4 )) || usage
      in0=$1 out0=$2 in1=$3 out1=$4
      [[ $out0 != "$out1" ]] || usage
      for input in "$in0" "$in1"; do
        if [[ ! -f $input ]] || ! LC_ALL=C IFS= read -r -d "" -n 3 magic < "$input" || [[ $magic != $'\xff\xd8\xff' ]]; then
          printf 'mac-pro-jpeg-xl-pair: expected a regular JPEG file: %q\n' "$input" >&2
          exit 66
        fi
      done
      for output in "$out0" "$out1"; do
        if [[ -e $output || -L $output ]]; then
          printf 'mac-pro-jpeg-xl-pair: expected a new output path: %q\n' "$output" >&2
          exit 66
        fi
      done
      encode() {
        local bank=$1 input=$2 output=$3
        ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
          ${lib.getExe' pkgs.util-linux "taskset"} -c "$bank" \
          ${lib.getExe' (lib.getBin pkgs.libjxl) "cjxl"} \
          --lossless_jpeg=1 --effort=4 --num_threads=8 - - < "$input" > "$output"
      }
      pids=()
      # shellcheck disable=SC2329
      cancel() {
        local pid
        for pid in "''${pids[@]}"; do
          kill "$pid" 2>/dev/null || true
        done
      }
      trap cancel EXIT
      encode ${builtins.elemAt performanceBanks 0} "$in0" "$out0" &
      p0=$!
      pids+=("$p0")
      encode ${builtins.elemAt performanceBanks 1} "$in1" "$out1" &
      p1=$!
      pids+=("$p1")
      status=0
      wait "$p0" || status=$?
      if (( status != 0 )) && kill -0 "$p1" 2>/dev/null; then
        kill "$p1" 2>/dev/null || true
      fi
      wait "$p1" || status=$?
      trap - EXIT
      exit "$status"
    '';
  };
  jpegXL = pkgs.writeShellApplication {
    name = "mac-pro-jpeg-xl";
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-jpeg-xl pack [BANK|wide] INPUT.jpg > archive.jxl' \
          '       mac-pro-jpeg-xl restore < archive.jxl > original.jpg' >&2
        exit 64
      }
      case "''${1:-}" in
        pack)
          (( $# == 2 || $# == 3 )) || usage
          threads=8
          sel=wide
          if (( $# == 3 )); then
            sel=$2
            input=$3
          else
            input=$2
          fi
          case $sel in
            0) cpus=${builtins.elemAt performanceBanks 0} ;;
            1) cpus=${builtins.elemAt performanceBanks 1} ;;
            wide)
              cpus=${lib.concatStringsSep "," performanceBanks}
              threads=16
              ;;
            *) usage ;;
          esac
          if [[ ! -f $input ]] || ! LC_ALL=C IFS= read -r -d "" -n 3 magic < "$input" || [[ $magic != $'\xff\xd8\xff' ]]; then
            printf 'mac-pro-jpeg-xl: expected a regular JPEG file: %q\n' "$input" >&2
            exit 66
          fi
          exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
            ${lib.getExe' pkgs.util-linux "taskset"} --cpu-list -- "$cpus" \
            ${lib.getExe' (lib.getBin pkgs.libjxl) "cjxl"} --lossless_jpeg=1 --effort=4 --num_threads "$threads" - - < "$input"
          ;;
        restore)
          (( $# == 1 )) || usage
          exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
            ${lib.getExe' (lib.getBin pkgs.libjxl) "djxl"} --num_threads=16 --output_format=jpeg --reconstruct_jpeg - -
          ;;
        *) usage ;;
      esac
    '';
  };
  sha256Batch = pkgs.writeShellApplication {
    name = "mac-pro-sha256sum";
    runtimeInputs = [
      pkgs.coreutils-full
      pkgs.findutils
    ];
    text = ''
      usage() {
        echo 'Usage: mac-pro-sha256sum [--jobs 1..32] [--] FILE...' >&2
        exit 64
      }
      jobs=32
      while (( $# )); do
        case $1 in
          --jobs)
            (( $# >= 2 )) || usage
            case $2 in
              [1-9]|[12][0-9]|3[0-2]) jobs=$2 ;;
              *) usage ;;
            esac
            shift 2
            ;;
          --)
            shift
            break
            ;;
          *) break ;;
        esac
      done
      if (( $# == 0 )); then usage; fi
      for path; do
        if [[ $path == - || ! -f $path ]]; then
          printf 'mac-pro-sha256sum: expected a regular file: %q\n' "$path" >&2
          exit 66
        fi
      done
      export LC_ALL=C
      ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -p $$
      scratch=$(mktemp -d)
      trap 'rm -rf -- "$scratch"' EXIT
      emit() {
        local index=0 path
        for path; do
          printf '%08d\0%s\0' "$index" "$path"
          index=$((index + 1))
        done
      }
      # Keep worker output separate and publish only after every checksum succeeds.
      emit "$@" | xargs -0 -r -n 2 -x -P "$jobs" -- "$BASH" -c \
        "exec sha256sum -- \"\$3\" > \"\$1/\$2\"" _ "$scratch"
      printf '%s\0' "$scratch"/* | xargs -0 -r -- cat --
    '';
  };
  parallelFind = pkgs.writeShellApplication {
    name = "mac-pro-parallel-find";
    runtimeInputs = [
      pkgs.coreutils-full
      pkgs.gawk
    ];
    text = ''
      gnuFind=${lib.getExe' pkgs.findutils "find"}
      ${builtins.readFile ./parallel-find.sh}
    '';
  };
  manifestSort = pkgs.writeShellApplication {
    name = "mac-pro-manifest-sort";
    text = ''
      export LC_ALL=C
      cpus=${lib.concatStringsSep "," performanceBanks}
      parallel=4
      if [[ ''${1:-} == --bank ]]; then
        (( $# >= 2 )) || { printf '%s\n' 'Usage: mac-pro-manifest-sort [--bank 0|wide] [sort arguments]' >&2; exit 64; }
        case $2 in
          0)
            cpus=${builtins.head performanceBanks}
            parallel=2
            ;;
          wide) ;;
          *) printf '%s\n' 'Usage: mac-pro-manifest-sort [--bank 0|wide] [sort arguments]' >&2; exit 64 ;;
        esac
        shift 2
      fi
      exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
        ${lib.getExe' pkgs.util-linux "taskset"} -c "$cpus" \
        ${lib.getExe' pkgs.coreutils-full "sort"} -z --parallel="$parallel" --buffer-size=128M -- "$@"
    '';
  };
  bulkGrep = pkgs.writeShellApplication {
    name = "mac-pro-bulk-grep";
    runtimeInputs = [ pkgs.coreutils-full ];
    text = ''
      export LC_ALL=C
      bank=wide
      if [[ ''${1:-} == --bank ]]; then
        (( $# >= 2 )) || { printf '%s\n' 'Usage: mac-pro-bulk-grep [--bank 0|1|wide] LITERAL FILE...' >&2; exit 64; }
        case $2 in
          0|1|wide) bank=$2 ;;
          *) printf '%s\n' 'Usage: mac-pro-bulk-grep [--bank 0|1|wide] LITERAL FILE...' >&2; exit 64 ;;
        esac
        shift 2
      fi
      if (( $# < 2 )) || [[ -z $1 || $1 == *$'\n'* ]]; then
        printf '%s\n' 'Usage: mac-pro-bulk-grep [--bank 0|1|wide] LITERAL FILE...' >&2
        exit 64
      fi
      case $bank in
        0) cpus=${builtins.elemAt performanceBanks 0}; threads=3 ;;
        1) cpus=${builtins.elemAt performanceBanks 1}; threads=3 ;;
        wide) cpus=${lib.concatStringsSep "," performanceBanks}; threads=16 ;;
      esac
      literal=$1
      shift
      for file; do
        if [[ $file == - || ! -f $file || ! -r $file ]]; then
          printf 'mac-pro-bulk-grep: expected a readable regular file: %q\n' "$file" >&2
          exit 66
        fi
      done

      matches=$(mktemp)
      trap 'rm -f -- "$matches"' EXIT
      if ${lib.getExe' pkgs.util-linux "taskset"} -c "$cpus" \
        ${lib.getExe pkgs.ripgrep} --no-config --color never --encoding none \
        --threads "$threads" --mmap -F -a -l --null -e "$literal" -- "$@" > "$matches"; then
        cat -- "$matches"
      else
        exit "$?"
      fi
    '';
  };
  jsonBatch = pkgs.writeShellApplication {
    name = "mac-pro-json-batch";
    runtimeInputs = [
      pkgs.coreutils-full
      pkgs.jq
    ];
    text = ''
      export LC_ALL=C
      usage() {
        printf '%s\n' 'Usage: mac-pro-json-batch [--bank 0|1|wide] [--lanes 1..16] PROGRAM.jq FILE...' >&2
        exit 64
      }
      bank=wide
      lanes=
      while (( $# )); do
        case $1 in
          --bank)
            (( $# >= 2 )) || usage
            case $2 in
              0|1|wide) bank=$2 ;;
              *) usage ;;
            esac
            shift 2
            ;;
          --lanes)
            (( $# >= 2 )) || usage
            case $2 in
              [1-9]|1[0-6]) lanes=$2 ;;
              *) usage ;;
            esac
            shift 2
            ;;
          --)
            shift
            break
            ;;
          -*) usage ;;
          *) break ;;
        esac
      done
      (( $# >= 2 )) || usage
      [[ -z $1 || $1 == -* ]] && usage
      program=$1
      shift
      case $bank in
        0) cpus=${builtins.elemAt performanceBanks 0}; max_lanes=8; default_lanes=8 ;;
        1) cpus=${builtins.elemAt performanceBanks 1}; max_lanes=8; default_lanes=8 ;;
        wide) cpus=${lib.concatStringsSep "," performanceBanks}; max_lanes=16; default_lanes=16 ;;
      esac
      if [[ -z $lanes ]]; then
        lanes=$default_lanes
      elif (( lanes > max_lanes )); then
        usage
      fi
      if [[ ! -f $program || ! -r $program ]]; then
        printf 'mac-pro-json-batch: expected a readable jq program: %q\n' "$program" >&2
        exit 66
      fi
      for file; do
        if [[ $file == - || ! -f $file || ! -r $file ]]; then
          printf 'mac-pro-json-batch: expected a readable regular file: %q\n' "$file" >&2
          exit 66
        fi
      done

      ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -p $$
      work=$(mktemp -d)
      trap 'rm -rf -- "$work"' EXIT
      printf '%s\0' "$@" > "$work/files"
      split -n l/"$lanes" -t '\0' -- "$work/files" "$work/list-"
      pids=()
      parts=()
      for list in "$work"/list-*; do
        mapfile -d ''' -t batch < "$list"
        part=$work/out-''${list##*/}
        ${lib.getExe' pkgs.util-linux "taskset"} -c "$cpus" \
          jq -c -f "$program" -- "''${batch[@]}" > "$part" &
        pids+=("$!")
        parts+=("$part")
      done
      status=0
      for pid in "''${pids[@]}"; do wait "$pid" || status=2; done
      (( status == 0 )) || exit "$status"
      cat -- "''${parts[@]}"
    '';
  };
  x265Pair = pkgs.writeShellApplication {
    name = "mac-pro-x265-pair";
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-x265-pair [--main10] IN0.mkv OUT0.mkv IN1.mkv OUT1.mkv' >&2
        exit 64
      }
      main10=0
      while (( $# )); do
        case $1 in
          --main10)
            main10=1
            shift
            ;;
          --)
            shift
            break
            ;;
          -*) usage ;;
          *) break ;;
        esac
      done
      (( $# == 4 )) || usage
      in0=$1 out0=$2 in1=$3 out1=$4
      [[ $out0 != "$out1" ]] || usage
      pixfmt=yuv420p
      (( main10 == 1 )) && pixfmt=yuv420p10le
      for input in "$in0" "$in1"; do
        if [[ ! -f $input || ! -r $input ]]; then
          printf 'mac-pro-x265-pair: expected a readable input file: %q\n' "$input" >&2
          exit 66
        fi
      done
      for output in "$out0" "$out1"; do
        if [[ -e $output || -L $output ]]; then
          printf 'mac-pro-x265-pair: expected a new output path: %q\n' "$output" >&2
          exit 66
        fi
      done
      encode() {
        local bank=$1 input=$2 output=$3
        local threads=(-threads:v 8)
        ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
          ${lib.getExe' pkgs.util-linux "taskset"} -c "$bank" \
          ${lib.getExe pkgs.ffmpeg} -hide_banner -nostdin -xerror -loglevel error \
          -i "$input" -map 0:v:0 -an -c:v libx265 -preset fast -crf 24 \
          "''${threads[@]}" -pix_fmt "$pixfmt" -f matroska -n "$output"
      }
      pids=()
      # shellcheck disable=SC2329
      cancel() {
        local pid
        for pid in "''${pids[@]}"; do
          kill "$pid" 2>/dev/null || true
        done
      }
      trap cancel EXIT
      encode ${builtins.elemAt performanceBanks 0} "$in0" "$out0" &
      p0=$!
      pids+=("$p0")
      encode ${builtins.elemAt performanceBanks 1} "$in1" "$out1" &
      p1=$!
      pids+=("$p1")
      status=0
      wait "$p0" || status=$?
      if (( status != 0 )) && kill -0 "$p1" 2>/dev/null; then
        kill "$p1" 2>/dev/null || true
      fi
      wait "$p1" || status=$?
      trap - EXIT
      exit "$status"
    '';
  };
  x264Pair = pkgs.writeShellApplication {
    name = "mac-pro-x264-pair";
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-x264-pair IN0.mkv OUT0.mkv IN1.mkv OUT1.mkv' >&2
        exit 64
      }
      (( $# == 4 )) || usage
      in0=$1 out0=$2 in1=$3 out1=$4
      [[ $out0 != "$out1" ]] || usage
      for input in "$in0" "$in1"; do
        if [[ ! -f $input || ! -r $input ]]; then
          printf 'mac-pro-x264-pair: expected a readable input file: %q\n' "$input" >&2
          exit 66
        fi
      done
      for output in "$out0" "$out1"; do
        if [[ -e $output || -L $output ]]; then
          printf 'mac-pro-x264-pair: expected a new output path: %q\n' "$output" >&2
          exit 66
        fi
      done
      encode() {
        local bank=$1 input=$2 output=$3
        ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
          ${lib.getExe' pkgs.util-linux "taskset"} -c "$bank" \
          ${lib.getExe pkgs.ffmpeg} -hide_banner -nostdin -xerror -loglevel error \
          -i "$input" -map 0:v:0 -an -c:v libx264 -preset veryfast -crf 23 \
          -pix_fmt yuv420p -f matroska -n "$output"
      }
      pids=()
      # shellcheck disable=SC2329
      cancel() {
        local pid
        for pid in "''${pids[@]}"; do
          kill "$pid" 2>/dev/null || true
        done
      }
      trap cancel EXIT
      encode ${builtins.elemAt performanceBanks 0} "$in0" "$out0" &
      p0=$!
      pids+=("$p0")
      encode ${builtins.elemAt performanceBanks 1} "$in1" "$out1" &
      p1=$!
      pids+=("$p1")
      status=0
      wait "$p0" || status=$?
      if (( status != 0 )) && kill -0 "$p1" 2>/dev/null; then
        kill "$p1" 2>/dev/null || true
      fi
      wait "$p1" || status=$?
      trap - EXIT
      exit "$status"
    '';
  };
  x264Bank = pkgs.writeShellApplication {
    name = "mac-pro-x264";
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-x264 [--bank 0|1|wide] INPUT.mkv OUTPUT.mkv' >&2
        exit 64
      }
      case "''${1:-}" in
        --bank)
          (( $# == 4 )) || usage
          case $2 in
            0) cpus=${builtins.elemAt performanceBanks 0} ;;
            1) cpus=${builtins.elemAt performanceBanks 1} ;;
            wide) cpus=${lib.concatStringsSep "," performanceBanks} ;;
            *) usage ;;
          esac
          input=$3 output=$4
          ;;
        *)
          (( $# == 2 )) || usage
          cpus=${lib.concatStringsSep "," performanceBanks}
          input=$1 output=$2
          ;;
      esac
      if [[ ! -f $input || ! -r $input ]]; then
        printf 'mac-pro-x264: expected a readable input file: %q\n' "$input" >&2
        exit 66
      fi
      if [[ -e $output || -L $output ]]; then
        printf 'mac-pro-x264: expected a new output path: %q\n' "$output" >&2
        exit 66
      fi
      exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
        ${lib.getExe' pkgs.util-linux "taskset"} -c "$cpus" \
        ${lib.getExe pkgs.ffmpeg} -hide_banner -nostdin -xerror -loglevel error \
        -i "$input" -map 0:v:0 -an -c:v libx264 -preset veryfast -crf 23 \
        -pix_fmt yuv420p -f matroska -n "$output"
    '';
  };
  av1Pair = pkgs.writeShellApplication {
    name = "mac-pro-av1-pair";
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-av1-pair [--main10] IN0.mkv OUT0.mkv IN1.mkv OUT1.mkv' >&2
        exit 64
      }
      main10=0
      while (( $# )); do
        case $1 in
          --main10)
            main10=1
            shift
            ;;
          --)
            shift
            break
            ;;
          -*) usage ;;
          *) break ;;
        esac
      done
      (( $# == 4 )) || usage
      in0=$1 out0=$2 in1=$3 out1=$4
      [[ $out0 != "$out1" ]] || usage
      pixfmt=yuv420p
      (( main10 == 1 )) && pixfmt=yuv420p10le
      for input in "$in0" "$in1"; do
        if [[ ! -f $input || ! -r $input ]]; then
          printf 'mac-pro-av1-pair: expected a readable input file: %q\n' "$input" >&2
          exit 66
        fi
      done
      for output in "$out0" "$out1"; do
        if [[ -e $output || -L $output ]]; then
          printf 'mac-pro-av1-pair: expected a new output path: %q\n' "$output" >&2
          exit 66
        fi
      done
      encode() {
        local bank=$1 input=$2 output=$3
        ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
          ${lib.getExe' pkgs.util-linux "taskset"} -c "$bank" \
          ${lib.getExe pkgs.ffmpeg} -hide_banner -nostdin -xerror -loglevel error \
          -i "$input" -map 0:v:0 -an -c:v libsvtav1 -preset 6 -crf 30 \
          -pix_fmt "$pixfmt" -svtav1-params lp=4:pin=1 -f matroska -n "$output"
      }
      pids=()
      # shellcheck disable=SC2329
      cancel() {
        local pid
        for pid in "''${pids[@]}"; do
          kill "$pid" 2>/dev/null || true
        done
      }
      trap cancel EXIT
      encode ${builtins.elemAt performanceBanks 0} "$in0" "$out0" &
      p0=$!
      pids+=("$p0")
      encode ${builtins.elemAt performanceBanks 1} "$in1" "$out1" &
      p1=$!
      pids+=("$p1")
      status=0
      wait "$p0" || status=$?
      if (( status != 0 )) && kill -0 "$p1" 2>/dev/null; then
        kill "$p1" 2>/dev/null || true
      fi
      wait "$p1" || status=$?
      trap - EXIT
      exit "$status"
    '';
  };
  x265Bank = pkgs.writeShellApplication {
    name = "mac-pro-x265";
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-x265 [--bank 0|1] [--main10] INPUT.mkv OUTPUT.mkv' >&2
        exit 64
      }
      cpus=${builtins.elemAt performanceBanks 0}
      main10=0
      while (( $# )); do
        case $1 in
          --bank)
            (( $# >= 2 )) || usage
            case $2 in
              0) cpus=${builtins.elemAt performanceBanks 0} ;;
              1) cpus=${builtins.elemAt performanceBanks 1} ;;
              *) usage ;;
            esac
            shift 2
            ;;
          --main10)
            main10=1
            shift
            ;;
          --)
            shift
            break
            ;;
          -*) usage ;;
          *) break ;;
        esac
      done
      (( $# == 2 )) || usage
      input=$1 output=$2
      pixfmt=yuv420p
      (( main10 == 1 )) && pixfmt=yuv420p10le
      if [[ ! -f $input || ! -r $input ]]; then
        printf 'mac-pro-x265: expected a readable input file: %q\n' "$input" >&2
        exit 66
      fi
      if [[ -e $output || -L $output ]]; then
        printf 'mac-pro-x265: expected a new output path: %q\n' "$output" >&2
        exit 66
      fi
      # Eight frame threads win at every height once the clamp holds the bank at
      # full frequency; the old four-frame pool only helped at low clocks.
      threads=(-threads:v 8)
      exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
        ${lib.getExe' pkgs.util-linux "taskset"} -c "$cpus" \
        ${lib.getExe pkgs.ffmpeg} -hide_banner -nostdin -xerror -loglevel error \
        -i "$input" -map 0:v:0 -an -c:v libx265 -preset fast -crf 24 \
        "''${threads[@]}" -pix_fmt "$pixfmt" -f matroska -n "$output"
    '';
  };
  av1Bank = pkgs.writeShellApplication {
    name = "mac-pro-av1";
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-av1 [--bank 0|1|wide] [--main10] INPUT.mkv OUTPUT.mkv' >&2
        exit 64
      }
      cpus=${lib.concatStringsSep "," performanceBanks}
      main10=0
      wide=1
      while (( $# )); do
        case $1 in
          --bank)
            (( $# >= 2 )) || usage
            case $2 in
              0) cpus=${builtins.elemAt performanceBanks 0}; wide=0 ;;
              1) cpus=${builtins.elemAt performanceBanks 1}; wide=0 ;;
              wide)
                cpus=${lib.concatStringsSep "," performanceBanks}
                wide=1
                ;;
              *) usage ;;
            esac
            shift 2
            ;;
          --main10)
            main10=1
            shift
            ;;
          --)
            shift
            break
            ;;
          -*) usage ;;
          *) break ;;
        esac
      done
      (( $# == 2 )) || usage
      input=$1 output=$2
      pixfmt=yuv420p
      (( main10 == 1 )) && pixfmt=yuv420p10le
      if (( wide == 1 )); then
        svt=(-svtav1-params lp=8:pin=1)
      else
        svt=(-svtav1-params lp=4:pin=1)
      fi
      if [[ ! -f $input || ! -r $input ]]; then
        printf 'mac-pro-av1: expected a readable input file: %q\n' "$input" >&2
        exit 66
      fi
      if [[ -e $output || -L $output ]]; then
        printf 'mac-pro-av1: expected a new output path: %q\n' "$output" >&2
        exit 66
      fi
      exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
        ${lib.getExe' pkgs.util-linux "taskset"} -c "$cpus" \
        ${ffmpegAsahi} -hide_banner -nostdin -xerror -loglevel error \
        -i "$input" -map 0:v:0 -an -c:v libsvtav1 -preset 6 -crf 30 \
        -pix_fmt "$pixfmt" "''${svt[@]}" -f matroska -n "$output"
    '';
  };
  avifPair = pkgs.writeShellApplication {
    name = "mac-pro-avif-pair";
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-avif-pair [--depth 8|10] IN0.png OUT0.png IN1.png OUT1.png' >&2
        exit 64
      }
      depth=8
      while (( $# )); do
        case $1 in
          --depth)
            (( $# >= 2 )) || usage
            case $2 in
              8|10) depth=$2 ;;
              *) usage ;;
            esac
            shift 2
            ;;
          --)
            shift
            break
            ;;
          -*) usage ;;
          *) break ;;
        esac
      done
      (( $# == 4 )) || usage
      in0=$1 out0=$2 in1=$3 out1=$4
      [[ $out0 != "$out1" ]] || usage
      for input in "$in0" "$in1"; do
        if [[ ! -f $input || ! -r $input ]]; then
          printf 'mac-pro-avif-pair: expected a readable input file: %q\n' "$input" >&2
          exit 66
        fi
      done
      for output in "$out0" "$out1"; do
        if [[ -e $output || -L $output ]]; then
          printf 'mac-pro-avif-pair: expected a new output path: %q\n' "$output" >&2
          exit 66
        fi
      done
      encode() {
        local bank=$1 input=$2 output=$3
        ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
          ${lib.getExe' pkgs.util-linux "taskset"} -c "$bank" \
          ${lib.getExe' (lib.getBin pkgs.libavif) "avifenc"} \
          -j 8 -c aom --lossless -y 444 -d "$depth" -r full --cicp 1/13/0 --speed 8 \
          --tilerowslog2 2 --tilecolslog2 1 -a row-mt=1 --no-overwrite \
          -- "$input" "$output"
      }
      pids=()
      # shellcheck disable=SC2329
      cancel() {
        local pid
        for pid in "''${pids[@]}"; do
          kill "$pid" 2>/dev/null || true
        done
      }
      trap cancel EXIT
      encode ${builtins.elemAt performanceBanks 0} "$in0" "$out0" &
      p0=$!
      pids+=("$p0")
      encode ${builtins.elemAt performanceBanks 1} "$in1" "$out1" &
      p1=$!
      pids+=("$p1")
      status=0
      wait "$p0" || status=$?
      if (( status != 0 )) && kill -0 "$p1" 2>/dev/null; then
        kill "$p1" 2>/dev/null || true
      fi
      wait "$p1" || status=$?
      trap - EXIT
      exit "$status"
    '';
  };
  avifBank = pkgs.writeShellApplication {
    name = "mac-pro-avif";
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-avif [--bank 0|1|wide] [--depth 8|10] INPUT.png OUTPUT.png' >&2
        exit 64
      }
      cpus=${lib.concatStringsSep "," performanceBanks}
      jobs=16
      depth=8
      while (( $# )); do
        case $1 in
          --bank)
            (( $# >= 2 )) || usage
            case $2 in
              0) cpus=${builtins.elemAt performanceBanks 0}; jobs=8 ;;
              1) cpus=${builtins.elemAt performanceBanks 1}; jobs=8 ;;
              wide)
                cpus=${lib.concatStringsSep "," performanceBanks}
                jobs=16
                ;;
              *) usage ;;
            esac
            shift 2
            ;;
          --depth)
            (( $# >= 2 )) || usage
            case $2 in
              8|10) depth=$2 ;;
              *) usage ;;
            esac
            shift 2
            ;;
          --)
            shift
            break
            ;;
          -*) usage ;;
          *) break ;;
        esac
      done
      (( $# == 2 )) || usage
      input=$1 output=$2
      if [[ ! -f $input || ! -r $input ]]; then
        printf 'mac-pro-avif: expected a readable input file: %q\n' "$input" >&2
        exit 66
      fi
      if [[ -e $output || -L $output ]]; then
        printf 'mac-pro-avif: expected a new output path: %q\n' "$output" >&2
        exit 66
      fi
      exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
        ${lib.getExe' pkgs.util-linux "taskset"} -c "$cpus" \
        ${lib.getExe' (lib.getBin pkgs.libavif) "avifenc"} \
        -j "$jobs" -c aom --lossless -y 444 -d "$depth" -r full --cicp 1/13/0 --speed 8 \
        --tilerowslog2 2 --tilecolslog2 1 -a row-mt=1 --no-overwrite \
        -- "$input" "$output"
    '';
  };
  par2Bank = pkgs.writeShellApplication {
    name = "mac-pro-par2";
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-par2 [--bank 0|1] ARGS...' >&2
        exit 64
      }
      case "''${1:-}" in
        --bank)
          (( $# >= 3 )) || usage
          case $2 in
            0) cpus=${builtins.elemAt performanceBanks 0} ;;
            1) cpus=${builtins.elemAt performanceBanks 1} ;;
            *) usage ;;
          esac
          shift 2
          ;;
        *)
          (( $# >= 1 )) || usage
          cpus=${builtins.elemAt performanceBanks 0}
          ;;
      esac
      # par2 auto-detects 24 threads here even inside a bank; four finish first
      # at the default 5% redundancy.
      threads=()
      mode=
      redundancy=
      override=0
      for arg in "$@"; do
        case $arg in
          create|c|par2create)
            if [[ -z $mode ]]; then mode=$arg; fi
            ;;
          -t*|-T*|-c*)
            override=1
            ;;
          -r*)
            value=''${arg#-r}
            if [[ $value =~ ^[0-9]+$ ]]; then redundancy=$value; else override=1; fi
            ;;
        esac
      done
      if [[ -n $mode && $override == 0 ]]; then
        if (( ''${redundancy:-5} <= 10 )); then
          threads=(-t4)
        fi
      fi
      op=$1
      shift
      exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
        ${lib.getExe' pkgs.util-linux "taskset"} -c "$cpus" \
        ${lib.getExe' pkgs.par2cmdline-turbo "par2"} "$op" "''${threads[@]}" "$@"
    '';
  };
  backgroundRun = pkgs.writeShellApplication {
    name = "mac-pro-background";
    text = ''
      if (( $# == 0 )); then
        printf '%s\n' 'Usage: mac-pro-background COMMAND [ARG...]' >&2
        exit 64
      fi
      # Efficiency cluster: CPUs 0-3 and 12-15.
      exec ${lib.getExe' pkgs.coreutils-full "nice"} -n 10 \
        ${lib.getExe' pkgs.util-linux "taskset"} -c "0-3,12-15" \
        ${lib.getExe' pkgs.util-linux "uclampset"} -m 0 -- "$@"
    '';
  };
  squashfsRestore = pkgs.writeShellApplication {
    name = "mac-pro-squashfs-restore";
    text = ''
      usage() {
        echo 'Usage: mac-pro-squashfs-restore [--jobs 1..16] IMAGE NEW_DIRECTORY' >&2
        exit 64
      }
      jobs=16
      while (( $# )); do
        case $1 in
          --jobs)
            (( $# >= 2 )) || usage
            case $2 in
              [1-9]|1[0-6]) jobs=$2 ;;
              *) usage ;;
            esac
            shift 2
            ;;
          --)
            shift
            break
            ;;
          *) break ;;
        esac
      done
      (( $# == 2 )) || usage
      [[ -z $1 || -z $2 ]] && usage
      image=$1 dest=$2
      [[ $image == /* ]] || image=./$image
      [[ $dest == /* ]] || dest=./$dest
      if [[ ! -f $image || -e $dest || -L $dest ]]; then
        echo 'mac-pro-squashfs-restore: expected a regular image and a new destination' >&2
        exit 66
      fi
      exec ${lib.getExe' pkgs.util-linux "taskset"} -c ${lib.concatStringsSep "," performanceBanks} \
        ${lib.getExe' pkgs.squashfsTools "unsquashfs"} \
        -processors "$jobs" -mem 64M -no-progress -quiet -strict-errors -d "$dest" "$image"
    '';
  };
  nvmeRead = pkgs.writeShellApplication {
    name = "mac-pro-nvme-read";
    runtimeInputs = [ pkgs.coreutils-full ];
    text = ''
      if (( $# != 1 )); then
        echo 'Usage: mac-pro-nvme-read FILE > stream' >&2
        exit 64
      fi
      reject() {
        printf 'mac-pro-nvme-read: expected a regular file on the root filesystem: %q\n' "$1" >&2
        exit 66
      }
      [[ -f $1 ]] || reject "$1"
      sourceDevice=$(stat -Lc %d -- "$1")
      rootDevice=$(stat -c %d -- /)
      [[ $sourceDevice == "$rootDevice" ]] || reject "$1"
      exec dd if="$1" iflag=direct bs=64M status=none
    '';
  };
  nvmeWrite = pkgs.writeShellApplication {
    name = "mac-pro-nvme-write";
    runtimeInputs = [
      pkgs.coreutils-full
      pkgs.util-linux
    ];
    text = builtins.readFile ./nvme-write.sh;
  };
  sshAes = pkgs.writeShellApplication {
    name = "mac-pro-ssh-aes";
    text = ''
      exec ${lib.getExe' pkgs.openssh "ssh"} -o Ciphers=aes256-gcm@openssh.com "$@"
    '';
  };
  pigzFast = pkgs.pigz.override {
    zlib = pkgs.zlib-ng.override { withZlibCompat = true; };
  };
  zipArtifact = pkgs.writeShellApplication {
    name = "mac-pro-zip-artifact";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-zip-artifact FILE > artifact.zip' >&2
        exit 64
      }
      (( $# == 1 )) || usage
      if [[ ! -f $1 || ! -r $1 ]]; then
        printf 'mac-pro-zip-artifact: expected a readable regular file: %q\n' "$1" >&2
        exit 66
      fi
      exec ${lib.getExe' pigzFast "pigz"} -K -6 -p 16 -c -- "$1"
    '';
  };
  vipsTiles = pkgs.writeShellApplication {
    name = "mac-pro-tiff-png-tiles";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      usage() {
        printf '%s\n' 'Usage: mac-pro-tiff-png-tiles INPUT.tif OUTPUT' >&2
        exit 64
      }
      (( $# == 2 )) || usage
      input=$1 output=$2
      if [[ ! -f $input || ! -r $input ]]; then
        printf 'mac-pro-tiff-png-tiles: expected a readable input file: %q\n' "$input" >&2
        exit 66
      fi
      if [[ -e $output || -e $output.dzi || -e "''${output}_files" ]]; then
        printf 'mac-pro-tiff-png-tiles: expected a new output path: %q\n' "$output" >&2
        exit 66
      fi
      vips=${lib.getExe' pkgs.vips "vips"}
      loader=${pkgs.stdenv.cc.bintools.dynamicLinker}
      zlib=${lib.getLib (pkgs.zlib-ng.override { withZlibCompat = true; })}/lib/libz.so.1
      ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -p $$
      exec "$loader" --preload "$zlib" "$vips" \
        --vips-concurrency=16 --vips-cache-max=0 \
        dzsave --layout=dz --tile-size=512 --overlap=0 --depth=one \
        --skip-blanks=-1 --keep=none \
        '--suffix=.png[compression=2,filter=none,bitdepth=16,keep=none]' \
        -- "$input" "$output"
    '';
  };
  pdfPng =
    let
      zlib = pkgs.zlib-ng.override { withZlibCompat = true; };
    in
    pkgs.writeShellApplication {
      name = "mac-pro-pdf-png";
      runtimeInputs = [ pkgs.coreutils ];
      text = ''
        mutool=${lib.getExe' pkgs.mupdf "mutool"}
        pnmtopng=${lib.getExe' pkgs.netpbm "pnmtopng"}
        loader=${pkgs.stdenv.cc.bintools.dynamicLinker}
        zlib=${lib.getLib zlib}/lib/libz.so.1
        uclamp=${lib.getExe' pkgs.util-linux "uclampset"}
        ${builtins.readFile ./pdf-png.sh}
      '';
    };
  parallelGunzip = pkgs.writeShellApplication {
    name = "mac-pro-gunzip-parallel";
    text = ''
      usage() {
        echo 'Usage: mac-pro-gunzip-parallel [--jobs 1..8] FILE.gz > decoded' >&2
        exit 64
      }
      jobs=8
      while (( $# )); do
        case $1 in
          --jobs)
            (( $# >= 2 )) || usage
            case $2 in
              [1-8]) jobs=$2 ;;
              *) usage ;;
            esac
            shift 2
            ;;
          --)
            shift
            break
            ;;
          *) break ;;
        esac
      done
      (( $# == 1 )) || usage
      if [[ ! -f $1 ]]; then
        echo 'mac-pro-gunzip-parallel: expected a regular file' >&2
        exit 66
      fi
      case $1 in
        -*) set -- "./$1" ;;
      esac
      exec ${lib.getExe' pkgs.util-linux "uclampset"} -m 1024 -- \
        ${lib.getExe pkgs.rapidgzip} -d -c --verify -P "$jobs" -- "$1"
    '';
  };
  # r[impl onix.britton-mac-pro.aarch64-builder]
  # Authorize only the per-machine nix-builder-ssh keys of non-worker clients.
  builderClientMachines = [
    "britton-desktop"
    "aspen3"
    "bonsai"
    "britton-fw"
  ];
  builderClientKeys = map (
    machine:
    "restrict ${lib.trim (builtins.readFile (../../vars/per-machine + "/${machine}/nix-builder-ssh/id_ed25519.pub/value"))}"
  ) builderClientMachines;
  # r[impl onix.britton-mac-pro.harmonia-substituter]
  fleetSigningKeys = lib.flatten (
    map (
      machine:
      let
        keyPath = ../../vars/per-machine + "/${machine}/nix-signing-key/key.pub/value";
      in
      lib.optional (builtins.pathExists keyPath) (lib.trim (builtins.readFile keyPath))
    ) (lib.attrNames (builtins.readDir ../../vars/per-machine))
  );
in
{
  imports = [
    asahi.nixosModules.default
    ../../inventory/tags/common/shared-nix.nix
    inputs.multiverse.nixosModules.default
    ../../modules/rex/shared.nix
    ../../modules/kiln-fleet/iroh-discovery.nix
    ../../modules/mantle-fleet/default.nix
    ../../modules/aspen-fabric/default.nix
    ./mlx-serve.nix
    ./aurora-borealis.nix
  ];

  onix.kilnFleet.irohDiscovery.enable = true;
  multiverse.lock = ../../multiverse.lock;

  # r[impl onix.britton-mac-pro.clan-update]
  nixpkgs.hostPlatform = "aarch64-linux";
  hardware = {
    asahi = {
      enable = true;
      # r[impl onix.britton-mac-pro.avd]
      avd.vaapi-support = true;
      pkgs = lib.mkForce (
        import asahi.inputs.nixpkgs {
          system = "aarch64-linux";
          overlays = [ asahi.overlays.default ];
        }
      );
    };

    bluetooth = {
      enable = true;
      powerOnBoot = false;
    };

    graphics = {
      # r[impl onix.britton-mac-pro.hardware-gpu]
      enable = true;

      # Drop this backport when the pinned Mesa includes !46959.
      # r[impl onix.britton-mac-pro.avd-vulkan-import]
      package = pkgs.mesa.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          (pkgs.fetchurl {
            url = "https://gitlab.freedesktop.org/mesa/mesa/-/commit/c7904864d41c66254cb25a0612c5b6ba4537619b.patch";
            hash = "sha256-+QV62pYPgjR8WI9JWAv71B7ZBmpdpYPJa3+MFJs2ANI=";
          })
        ];
      });
    };

    # r[impl onix.britton-mac-pro.peripheral-firmware]
    firmware = [
      pkgs.wireless-regdb
      # Keep the management blob and the two RTL8156 revisions declared by r8152.
      # r[impl onix.britton-mac-pro.rtl8156-firmware]
      (pkgs.runCommand "britton-mac-pro-r8152-firmware" { } ''
        cd ${pkgs.linux-firmware}/lib/firmware/rtl_nic
        install -Dm644 -t "$out/lib/firmware/rtl_nic" \
          rtl8153b-2.fw rtl8156a-2.fw rtl8156b-2.fw
      '')
    ];
  };

  # r[impl onix.britton-mac-pro.media-decode]
  environment.systemPackages = [
    (lib.getBin pkgs.ffmpeg)
    pkgs.libva-utils
    # r[impl onix.britton-mac-pro.avd-preview]
    (pkgs.linkFarm "mac-pro-ffmpeg-asahi" {
      "bin/ffmpeg-asahi" = ffmpegAsahi;
    })
    # r[impl onix.britton-mac-pro.opencl-gaussian]
    openclRun
    # r[impl onix.britton-mac-pro.avd-allocation]
    avdRun
    # r[impl onix.britton-mac-pro.storage-health]
    storageHealth
    # r[impl onix.britton-mac-pro.generation-bench]
    generationBench
    # r[impl onix.britton-mac-pro.cpu-pmu]
    (lib.getBin pkgs.perf)
    # r[impl onix.britton-mac-pro.burst-boost]
    burstRun
    # r[impl onix.britton-mac-pro.parallel-hashing]
    pkgs.b3sum
    # r[impl onix.britton-mac-pro.parallel-gzip]
    pkgs.pigz
    # r[impl onix.britton-mac-pro.arm-gzip]
    (pkgs.linkFarm "mac-pro-pigz-fast" {
      "bin/mac-pro-pigz-fast" = lib.getExe' pigzFast "pigz";
    })
    # r[impl onix.britton-mac-pro.fast-gzip-restore]
    (pkgs.linkFarm "mac-pro-fast-gzip-restore" {
      "bin/libdeflate-gunzip" = lib.getExe' pkgs.libdeflate "libdeflate-gunzip";
    })
    # r[impl onix.britton-mac-pro.parallel-gzip-restore]
    parallelGunzip
    # r[impl onix.britton-mac-pro.parallel-bzip2]
    (lib.getBin pkgs.lbzip2)
    # r[impl onix.britton-mac-pro.parallel-linker]
    (pkgs.linkFarm "mac-pro-parallel-linker" {
      "bin/mold" = lib.getExe' pkgs.mold "mold";
      "bin/ld.mold" = lib.getExe' pkgs.mold "ld.mold";
    })
    # r[impl onix.britton-mac-pro.indexed-xz]
    pkgs.pixz
    # r[impl onix.britton-mac-pro.openblas-budget]
    openblasRun
    # r[impl onix.britton-mac-pro.zstd-streams]
    zstdStream
    # r[impl onix.britton-mac-pro.lz4-streams]
    lz4Stream
    # r[impl onix.britton-mac-pro.bounded-squashfs]
    (lib.getBin pkgs.squashfsTools)
    # r[impl onix.britton-mac-pro.par2-turbo]
    (lib.getBin pkgs.par2cmdline-turbo)
    # r[impl onix.britton-mac-pro.jpeg-thumbnails]
    jpegThumbnail
    # r[impl onix.britton-mac-pro.jpeg-xl]
    jpegXL
    jpegXLPair
    # r[impl onix.britton-mac-pro.parallel-flac]
    (lib.getBin pkgs.flac)
    # r[impl onix.britton-mac-pro.sha256-batch]
    sha256Batch
    # r[impl onix.britton-mac-pro.nvme-direct-stream]
    nvmeRead
    # r[impl onix.britton-mac-pro.nvme-write]
    nvmeWrite
    # r[impl onix.britton-mac-pro.ssh-aes]
    sshAes
  ];

  # r[impl onix.britton-mac-pro.avd-hdr-preview]
  environment.etc."ffmpeg-asahi/pq-to-bt709.filter".source = ./pq-to-bt709.filter;
  # r[impl onix.britton-mac-pro.vulkan-deband]
  environment.etc."ffmpeg-asahi/sdr-deband.filter".source = ./sdr-deband.filter;
  # r[impl onix.britton-mac-pro.vulkan-upscale]
  environment.etc."ffmpeg-asahi/upscale-2160p.filter".source = ./upscale-2160p.filter;
  # r[impl onix.britton-mac-pro.vulkan-grade]
  environment.etc."ffmpeg-asahi/vulkan-grade.filter".source = ./vulkan-grade.filter;
  # r[impl onix.britton-mac-pro.av1-tiled-preview]
  environment.etc."ffmpeg-asahi/av1-tiled-preview.params".source = ./av1-tiled-preview.params;
  # r[impl onix.britton-mac-pro.av1-keyframes]
  environment.etc."ffmpeg-asahi/av1-keyframes.opts".source = ./av1-keyframes.opts;
  # r[impl onix.britton-mac-pro.hevc-banks]
  environment.etc."ffmpeg-asahi/hevc-pair.params".source = ./hevc-pair.params;
  # r[impl onix.britton-mac-pro.opencl-gaussian]
  environment.etc."ffmpeg-asahi/opencl-gaussian.filter".source = ./opencl-gaussian.filter;
  # r[impl onix.britton-mac-pro.native-mask-open]
  environment.etc."ffmpeg-asahi/gray-mask-open.filter".source = ./gray-mask-open.filter;
  # r[impl onix.britton-mac-pro.native-mask-outline]
  environment.etc."ffmpeg-asahi/gray-mask-outline.filter".source = ./gray-mask-outline.filter;
  # r[impl onix.britton-mac-pro.clblast]
  environment.etc."mac-pro-clblast".source = pkgs.clblast;
  # r[impl onix.britton-mac-pro.clfft]
  environment.etc."mac-pro-clfft".source = pkgs.clfft;
  # r[impl onix.britton-mac-pro.parallel-png]
  environment.etc."mac-pro-oxipng".source = lib.getBin pkgs.oxipng;
  # r[impl onix.britton-mac-pro.lossless-jpeg-rotate]
  environment.etc."mac-pro-jpegtran".source = lib.getExe' (lib.getBin pkgs.libjpeg_turbo) "jpegtran";
  # r[impl onix.britton-mac-pro.parallel-webp]
  environment.etc."mac-pro-cwebp".source = lib.getExe' (lib.getBin pkgs.libwebp) "cwebp";
  # r[impl onix.britton-mac-pro.native-webp-decode]
  environment.etc."mac-pro-dwebp".source = lib.getExe' (lib.getBin pkgs.libwebp) "dwebp";
  # r[impl onix.britton-mac-pro.neon-base64]
  environment.etc."mac-pro-fastbase64".source = lib.getExe' pkgs.simdutf "fastbase64";
  # r[impl onix.britton-mac-pro.parallel-brotli]
  environment.etc."mac-pro-brotli".source = lib.getExe' (lib.getBin pkgs.brotli) "brotli";
  # r[impl onix.britton-mac-pro.tiled-avif]
  environment.etc."mac-pro-avifenc".source = lib.getExe' (lib.getBin pkgs.libavif) "avifenc";
  environment.etc."mac-pro-avif-lossless.opts".source = ./avif-lossless.opts;
  # r[impl onix.britton-mac-pro.avif-png]
  environment.etc."mac-pro-avifdec".source = lib.getExe' (lib.getBin pkgs.libavif) "avifdec";
  environment.etc."mac-pro-avif-png.opts".source = ./avif-png.opts;
  # r[impl onix.britton-mac-pro.zstd-tiff]
  environment.etc."mac-pro-tiffcp".source = lib.getExe' (lib.getBin pkgs.libtiff) "tiffcp";
  environment.etc."mac-pro-tiff-zstd.opts".source = ./tiff-zstd.opts;
  # r[impl onix.britton-mac-pro.llama-cpu-banks]
  environment.etc."mac-pro-llama-completion".source =
    lib.getExe' (lib.getBin pkgs.llama-cpp) "llama-completion";
  environment.etc."mac-pro-llama-cpu-pair.opts".source = ./llama-cpu-pair.opts;
  # r[impl onix.britton-mac-pro.whisper-cpu-banks]
  environment.etc."mac-pro-whisper-cli".source =
    lib.getExe' (lib.getBin pkgs.whisper-cpp) "whisper-cli";
  environment.etc."mac-pro-whisper-pair.opts".source = ./whisper-pair.opts;
  # r[impl onix.britton-mac-pro.parallel-parquet]
  environment.etc."mac-pro-duckdb".source = lib.getBin pkgs.duckdb;
  environment.etc."mac-pro-duckdb-parquet.sql".source = ./parquet-scan.sql;
  # r[impl onix.britton-mac-pro.parallel-ndjson]
  environment.etc."mac-pro-duckdb-ndjson.sql".source = ./ndjson-scan.sql;
  # r[impl onix.britton-mac-pro.csv-parquet]
  environment.etc."mac-pro-duckdb-csv-parquet.sql".source = ./csv-parquet.sql;
  # r[impl onix.britton-mac-pro.qcow2-zstd]
  environment.etc."mac-pro-qemu-img".source = lib.getExe' pkgs.qemu-utils "qemu-img";
  environment.etc."mac-pro-qcow2-zstd.opts".source = ./qcow2-zstd.opts;
  # r[impl onix.britton-mac-pro.qcow2-direct-restore]
  environment.etc."mac-pro-qcow2-direct-restore.opts".source = ./qcow2-direct-restore.opts;
  # r[impl onix.britton-mac-pro.parallel-zip-artifact]
  environment.etc."mac-pro-zip-artifact.opts".source = ./zip-artifact.opts;
  # r[impl onix.britton-mac-pro.zip-artifact-fast]
  environment.etc."mac-pro-zip-artifact".source = lib.getExe zipArtifact;
  # r[impl onix.britton-mac-pro.zip-restore]
  environment.etc."mac-pro-ripunzip".source = lib.getExe pkgs.ripunzip;
  # r[impl onix.britton-mac-pro.gzip-indexed-ranges]
  environment.etc."mac-pro-rapidgzip".source = lib.getExe pkgs.rapidgzip;
  environment.etc."mac-pro-gzip-index.opts".source = ./gzip-index.opts;
  environment.etc."mac-pro-gzip-ranges.opts".source = ./gzip-ranges.opts;
  # r[impl onix.britton-mac-pro.bgzf-streams]
  environment.etc."mac-pro-bgzip".source = lib.getExe' pkgs.htslib "bgzip";
  environment.etc."mac-pro-bgzf-pack.opts".source = ./bgzf-pack.opts;
  # r[impl onix.britton-mac-pro.pdf-png]
  environment.etc."mac-pro-pdf-png".source = lib.getExe pdfPng;
  # r[impl onix.britton-mac-pro.zstd-delta]
  environment.etc."mac-pro-zstd-delta-pack.opts".source = ./zstd-delta-pack.opts;
  environment.etc."mac-pro-zstd-delta-restore.opts".source = ./zstd-delta-restore.opts;
  # r[impl onix.britton-mac-pro.tiff-tile-crop]
  # The libvips multicall driver dispatches by executable basename.
  environment.etc."mac-pro-tiff-crop/vips".source = lib.getExe' pkgs.vips "vips";
  environment.etc."mac-pro-tiff-crop.opts".source = ./tiff-crop.opts;
  # r[impl onix.britton-mac-pro.tiff-png-tiles]
  environment.etc."mac-pro-tiff-png-tiles.opts".source = ./tiff-png-tiles.opts;
  # r[impl onix.britton-mac-pro.tiff-png-tiles-zlibng]
  environment.etc."mac-pro-tiff-png-tiles".source = lib.getExe vipsTiles;
  # r[impl onix.britton-mac-pro.parallel-find]
  environment.etc."mac-pro-parallel-find".source = lib.getExe parallelFind;
  # r[impl onix.britton-mac-pro.squashfs-restore]
  environment.etc."mac-pro-squashfs-restore".source = lib.getExe squashfsRestore;
  # r[impl onix.britton-mac-pro.bwdif]
  environment.etc."mac-pro-bwdif.opts".source = ./bwdif.opts;
  # r[impl onix.britton-mac-pro.downscale]
  environment.etc."mac-pro-downscale.opts".source = ./downscale.opts;
  # r[impl onix.britton-mac-pro.atadenoise]
  environment.etc."mac-pro-atadenoise.opts".source = ./atadenoise.opts;
  # r[impl onix.britton-mac-pro.hqdn3d]
  environment.etc."mac-pro-hqdn3d.opts".source = ./hqdn3d.opts;
  # r[impl onix.britton-mac-pro.gblur]
  environment.etc."mac-pro-gblur.opts".source = ./gblur.opts;
  # r[impl onix.britton-mac-pro.par2-bank]
  environment.etc."mac-pro-par2".source = lib.getExe par2Bank;
  # r[impl onix.britton-mac-pro.x264]
  environment.etc."mac-pro-x264".source = lib.getExe x264Bank;
  environment.etc."mac-pro-x264-pair".source = lib.getExe x264Pair;
  # r[impl onix.britton-mac-pro.x265]
  environment.etc."mac-pro-x265".source = lib.getExe x265Bank;
  environment.etc."mac-pro-x265-pair".source = lib.getExe x265Pair;
  # r[impl onix.britton-mac-pro.av1]
  environment.etc."mac-pro-av1".source = lib.getExe av1Bank;
  environment.etc."mac-pro-av1-pair".source = lib.getExe av1Pair;
  # r[impl onix.britton-mac-pro.avif]
  environment.etc."mac-pro-avif".source = lib.getExe avifBank;
  environment.etc."mac-pro-avif-pair".source = lib.getExe avifPair;
  # r[impl onix.britton-mac-pro.sharpen]
  environment.etc."mac-pro-sharpen.opts".source = ./sharpen.opts;
  # r[impl onix.britton-mac-pro.background]
  environment.etc."mac-pro-background".source = lib.getExe backgroundRun;
  # r[impl onix.britton-mac-pro.magicyuv]
  environment.etc."mac-pro-magicyuv.opts".source = ./magicyuv.opts;
  # r[impl onix.britton-mac-pro.manifest-sort]
  environment.etc."mac-pro-manifest-sort".source = lib.getExe manifestSort;
  # r[impl onix.britton-mac-pro.bulk-grep]
  environment.etc."mac-pro-bulk-grep".source = lib.getExe bulkGrep;
  # r[impl onix.britton-mac-pro.json-batch]
  environment.etc."mac-pro-json-batch".source = lib.getExe jsonBatch;

  # Age out old libplacebo entries; Mesa separately limits its own cache size.
  systemd.tmpfiles.rules = [
    "e /var/cache/private/mac-pro-avd-shaders0 - - - 7d -"
    "e /var/cache/private/mac-pro-avd-shaders1 - - - 7d -"
  ];

  # r[impl onix.britton-mac-pro.avd-parallel]
  systemd.slices =
    let
      decoderSlice = engine: {
        description = "Mac Pro Apple Video Decoder ${engine}";
        sliceConfig = {
          DevicePolicy = "closed";
          DeviceAllow = [
            "/dev/dri/by-path/platform-406400000.gpu-render rw"
            "/dev/v4l/by-path/platform-${engine}.avd-video-index0 rw"
            "/dev/media/by-path/platform-${engine}.avd-media-controller rw"
          ];
        };
      };
    in
    {
      macproavd0 = decoderSlice "287080000";
      macproavd1 = decoderSlice "2287080000";

      # r[impl onix.britton-mac-pro.efficiency-slice]
      macprobackground = {
        description = "Mac Pro efficiency-core background work";
        # The two Blizzard clusters on J180d; recheck numbering on kernel updates.
        sliceConfig.AllowedCPUs = "0-3 12-15";
      };

      # r[impl onix.britton-mac-pro.performance-slice]
      macproperformance = {
        description = "Mac Pro performance-core work";
        sliceConfig.AllowedCPUs = lib.concatStringsSep " " performanceBanks;
      };

      # r[impl onix.britton-mac-pro.hevc-banks]
      macprohevc0 = {
        description = "Mac Pro HEVC Avalanche bank 0";
        sliceConfig.AllowedCPUs = builtins.elemAt performanceBanks 0;
      };
      macprohevc1 = {
        description = "Mac Pro HEVC Avalanche bank 1";
        sliceConfig.AllowedCPUs = builtins.elemAt performanceBanks 1;
      };

      # r[impl onix.britton-mac-pro.nvme-bulk-slice]
      macprobulkio = {
        description = "Mac Pro bulk reads on the internal NVMe";
        sliceConfig.IOReadBandwidthMax = "${rootNvmeNamespace} 6000000000";
      };

      # r[impl onix.britton-mac-pro.adaptive-nvme-latency]
      macprostorage-latency = {
        description = "Mac Pro foreground NVMe latency";
        sliceConfig.IODeviceLatencyTargetSec = "${rootNvmeNamespace} 750us";
      };

      macprostorage-bulk = {
        description = "Mac Pro adaptive bulk NVMe I/O";
        sliceConfig.IODeviceLatencyTargetSec = "${rootNvmeNamespace} 25ms";
      };
    };

  boot = {
    initrd.availableKernelModules = [ "nvme-apple" ];
    kernelPatches = [
      # r[impl onix.britton-mac-pro.aqc113-filters]
      # linux-asahi 7.3.7 carries the AQC113 filter-allocation fix upstream;
      # the local patch was dropped when the asahi pin moved.
      # r[impl onix.britton-mac-pro.dart-invalidation]
      {
        name = "j180d-dart-invalidate-all-selected-streams";
        patch = ./patches/dart-invalidate-all-selected-streams.patch;
      }
      # r[impl onix.britton-mac-pro.bluetooth-board]
      {
        name = "j180d-broadcom-pci-ids";
        patch = ./patches/j180d-broadcom-pci-ids.patch;
      }
      # r[impl onix.britton-mac-pro.smc-sensors]
      {
        name = "j180d-smc-fan-sensors";
        patch = ./patches/j180d-smc-fan-sensors.patch;
      }
    ];
    loader = {
      systemd-boot.enable = false;
      grub.enable = false;
      external = {
        enable = true;
        installHook = lib.getExe installBoot;
      };
    };
  };

  # r[impl onix.britton-mac-pro.hardware-swap]
  zramSwap = {
    enable = true;
    algorithm = "lz4";
    memoryMax = 32 * 1024 * 1024 * 1024;
  };

  fileSystems = {
    "/" = {
      device = "/dev/disk/by-partuuid/${rootPartuuid}";
      fsType = "ext4";
    };
    "/boot" = {
      device = "/dev/disk/by-partuuid/${espPartuuid}";
      fsType = "vfat";
      options = [ "umask=0077" ];
    };
    # r[impl onix.britton-mac-pro.ram-build-scratch]
    "/run/mac-pro-ram-builds" = {
      device = "tmpfs";
      fsType = "tmpfs";
      options = [
        "nofail"
        "nosuid"
        "nodev"
        "size=24G"
        "nr_inodes=524288"
        "mode=0711"
        "huge=never"
      ];
    };
    # r[impl onix.britton-mac-pro.mmap-scratch]
    "/run/mac-pro-mmap-scratch" = {
      device = "tmpfs";
      fsType = "tmpfs";
      options = [
        "noauto"
        "nosuid"
        "nodev"
        "noexec"
        "size=8G"
        "nr_inodes=4096"
        "mode=0711"
        "huge=within_size"
      ];
    };
  };

  # r[impl onix.britton-mac-pro.nvme-read-ahead]
  # r[impl onix.britton-mac-pro.nvme-queue]
  systemd.services.mac-pro-nvme-read-ahead = {
    description = "Apply the qualified read-ahead and queue policy to the internal Apple NVMe";
    wantedBy = [ "multi-user.target" ];
    after = [ "local-fs.target" ];
    path = [
      pkgs.coreutils
      pkgs.util-linux
      pkgs.gnugrep
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = rootNvmeReadAhead + ''
      printf '%s\n' '${rootNvmeReadAheadKiB}' > "$queue"
      [[ $(<"$queue") == ${rootNvmeReadAheadKiB} ]]
      printf 'none\n' > "$block/queue/scheduler"
      grep -q '\[none\]' "$block/queue/scheduler"
      printf '0\n' > "$block/queue/wbt_lat_usec"
      [[ $(<"$block/queue/wbt_lat_usec") == 0 ]]
    '';
    preStop = rootNvmeReadAhead + ''
      if [[ $(<"$queue") == ${rootNvmeReadAheadKiB} ]]; then
        printf '128\n' > "$queue"
        [[ $(<"$queue") == 128 ]]
      fi
      printf 'mq-deadline\n' > "$block/queue/scheduler"
      printf '2000\n' > "$block/queue/wbt_lat_usec"
    '';
  };

  # r[impl onix.britton-mac-pro.generation-bench]
  systemd.services.mac-pro-bench-switch = {
    description = "Benchmark the Mac Pro after a generation switch";
    serviceConfig = {
      Type = "oneshot";
      ExecStartPre = "${lib.getExe' pkgs.coreutils "sleep"} 60";
      ExecStart = "${lib.getExe generationBench} --gate 20";
    };
  };
  systemd.paths.mac-pro-bench-switch = {
    wantedBy = [ "multi-user.target" ];
    pathConfig.PathChanged = [
      "/nix/var/nix/profiles"
      "/nix/var/nix/profiles/system"
    ];
  };

  # r[impl onix.britton-mac-pro.bbr]
  boot.kernelModules = [ "tcp_bbr" ];
  boot.kernel.sysctl."net.ipv4.tcp_congestion_control" = "bbr";

  networking = {
    hostName = "britton-mac-pro";
    useDHCP = true;
  };

  # r[impl onix.britton-mac-pro.backup-wifi]
  # Networkd already gives WLAN a higher route metric than Ethernet.
  networking.supplicant.wld0 = {
    configFile.path = backupWifiProfile;
    driver = "nl80211";
  };
  systemd.services.supplicant-wld0.unitConfig.ConditionPathExists = backupWifiProfile;

  # r[impl onix.britton-mac-pro.tailnet]
  # Enroll this peer once with the operator's account, not a shared fleet key.
  services.tailscale.enable = true;

  # r[impl onix.britton-mac-pro.access]
  services.openssh = {
    enable = true;
    hostKeys = [
      {
        path = "/etc/ssh/ssh_host_ed25519_key";
        type = "ed25519";
      }
    ];
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
    # r[impl onix.britton-mac-pro.review-login]
    # r[impl onix.britton-mac-pro.aarch64-builder]
    extraConfig = ''
      Match User mlx-review
        AuthenticationMethods publickey
        ForceCommand ${lib.getExe reviewLogin}
        DisableForwarding yes
        PermitTTY no
        PermitUserRC no
      Match User nix-builder
        AuthenticationMethods publickey
        ForceCommand ${lib.getExe' pkgs.nixVersions.latest "nix-daemon"} --stdio
        DisableForwarding yes
        PermitTTY no
        PermitUserRC no
      Match all
    '';
  };
  # Maintenance sessions do not need a logind seat or user manager.
  systemd.services.sshd.environment.XDG_SESSION_CLASS = "none";
  users.groups = {
    mantle-fleet = { };
    mlx-review = { };
    nix-builder = { };
  };
  users.users = {
    root.openssh.authorizedKeys.keys = [ "restrict ${operatorKey}" ];
    mantle-fleet = {
      isSystemUser = true;
      uid = 989;
      group = "mantle-fleet";
      home = "/var/lib/kiln-mantle";
    };
    mlx-review = {
      isSystemUser = true;
      group = "mlx-review";
      extraGroups = [ "render" ];
      shell = lib.getExe reviewLogin;
      openssh.authorizedKeys.keys = [ "restrict ${operatorKey}" ];
    };
    # r[impl onix.britton-mac-pro.aarch64-builder]
    nix-builder = {
      isSystemUser = true;
      group = "nix-builder";
      shell = pkgs.bashInteractive;
      openssh.authorizedKeys.keys = builderClientKeys;
    };
  };
  onix.mantleFleet = {
    user = "mantle-fleet";
    allowedPeerUids = [
      0
      989
    ];
    casHttp.irohBindAddress = "192.168.1.52";
  };
  clan.core.deployment.requireExplicitUpdate = true;
  # Match the existing install rather than generating a new Clan state version.
  clan.core.settings.state-version.enable = lib.mkForce false;
  # Match the fleet's WASM-enabled Nix fork so this host can evaluate the
  # flake (Clan inventory, Nickel) without offloading to the controller.
  nix.package = pkgs.nixVersions.latest;
  nix.settings = {
    experimental-features = lib.mkForce [
      "nix-command"
      "flakes"
      "wasm-builtin"
    ];
    # r[impl onix.britton-mac-pro.aarch64-builder]
    trusted-users = [ "nix-builder" ];
    # r[impl onix.britton-mac-pro.harmonia-substituter]
    extra-substituters = [ "http://100.100.103.95:5000" ];
    trusted-public-keys = fleetSigningKeys;
    # r[impl onix.britton-mac-pro.hardware-builds]
    # Six jobs can use up to 24 workers when they honor NIX_BUILD_CORES.
    max-jobs = 6;
    # r[impl onix.britton-mac-pro.native-build-fanout]
    cores = 4;
  };

  # r[impl onix.britton-mac-pro.nix-build-weight]
  # Leave idle CPU capacity available to builds, but prefer competing services.
  systemd.services.nix-daemon.serviceConfig.CPUWeight = 50;

  system.stateVersion = "26.11";
}
