# shellcheck shell=bash
#
# MSoA — hardware profile.
#
# Translation picks its defaults from the machine it runs on: how many cores to
# sign with, which disk-image compression to ask for, how much space is needed,
# and which architecture to thin universal binaries down to.
#
# Every probe is overridable so the suite can run off-Mac:
#   MSOA_HW_MODEL MSOA_HW_CHIP MSOA_HW_CORES MSOA_HW_RAM_BYTES MSOA_HW_GPU
#   MSOA_HW_METAL MSOA_HW_AVX2 MSOA_HW_DISK_FREE_KB MSOA_JOBS

HW_MODEL=""
HW_CHIP=""
HW_CORES=1
HW_RAM_BYTES=0
HW_RAM_GB=0
HW_GPU=""
HW_METAL=""
HW_AVX2=""
HW_DISK_FREE_KB=0
HW_LOADED=0

msoa_hw_chip_name() {
  local brand
  if msoa_have sysctl; then
    brand=$(sysctl -n machdep.cpu.brand_string 2>/dev/null)
    if [ -n "$brand" ]; then
      printf '%s\n' "$brand"
      return 0
    fi
  fi
  if [ "$(msoa_host_arch)" = "arm64" ] && msoa_have system_profiler; then
    system_profiler SPHardwareDataType 2>/dev/null |
      awk -F': ' '/Chip:/{print $2; exit}'
  fi
}

msoa_hw_load() {
  [ "$HW_LOADED" = "1" ] && return 0
  local info

  if [ -n "${MSOA_HW_MODEL:-}" ]; then
    HW_MODEL="$MSOA_HW_MODEL"
  elif msoa_have sysctl; then
    HW_MODEL=$(sysctl -n hw.model 2>/dev/null)
  fi

  if [ -n "${MSOA_HW_CHIP:-}" ]; then
    HW_CHIP="$MSOA_HW_CHIP"
  else
    HW_CHIP=$(msoa_hw_chip_name 2>/dev/null)
  fi

  if [ -n "${MSOA_HW_CORES:-}" ]; then
    HW_CORES="$MSOA_HW_CORES"
  elif msoa_have sysctl; then
    HW_CORES=$(sysctl -n hw.ncpu 2>/dev/null)
  fi
  case "$HW_CORES" in '' | *[!0-9]*) HW_CORES=1 ;; esac
  [ "$HW_CORES" -ge 1 ] 2>/dev/null || HW_CORES=1

  if [ -n "${MSOA_HW_RAM_BYTES:-}" ]; then
    HW_RAM_BYTES="$MSOA_HW_RAM_BYTES"
  elif msoa_have sysctl; then
    HW_RAM_BYTES=$(sysctl -n hw.memsize 2>/dev/null)
  fi
  # Accept "8 GB", "8192 MB", "8589934592" or any leading number; coerce
  # floats to integer bytes so the arithmetic below never trips on syntax.
  HW_RAM_BYTES=$(printf '%s' "$HW_RAM_BYTES" | awk '
    { n=$1+0; u=$2
      if (u=="GB"||u=="GiB"||u=="G") print n*1073741824
      else if (u=="MB"||u=="MiB"||u=="M") print n*1048576
      else if (u=="KB"||u=="KiB"||u=="K") print n*1024
      else print int(n) }
  ')
  case "$HW_RAM_BYTES" in '' | *[!0-9]*) HW_RAM_BYTES=0 ;; esac
  HW_RAM_GB=$((HW_RAM_BYTES / 1073741824))

  if [ -n "${MSOA_HW_GPU:-}" ]; then
    HW_GPU="$MSOA_HW_GPU"
    HW_METAL="${MSOA_HW_METAL:-}"
  elif msoa_have system_profiler; then
    info=$(system_profiler SPDisplaysDataType 2>/dev/null)
    HW_GPU=$(printf '%s\n' "$info" | awk -F': ' '/Chipset Model:/{print $2; exit}')
    HW_METAL=$(printf '%s\n' "$info" | awk -F': ' '/Metal:/{print $2; exit}')
  fi

  if [ -n "${MSOA_HW_AVX2:-}" ]; then
    HW_AVX2="$MSOA_HW_AVX2"
  elif [ "$(msoa_host_arch)" = "x86_64" ] && msoa_have sysctl; then
    if sysctl -n machdep.cpu.leaf7_features 2>/dev/null | grep -q 'AVX2'; then
      HW_AVX2=1
    else
      HW_AVX2=0
    fi
  fi

  if [ -n "${MSOA_HW_DISK_FREE_KB:-}" ]; then
    HW_DISK_FREE_KB="$MSOA_HW_DISK_FREE_KB"
  else
    HW_DISK_FREE_KB=$(df -k "${TMPDIR:-/tmp}" 2>/dev/null | awk 'NR==2 {print $4}')
  fi
  HW_DISK_FREE_KB=$(printf '%s' "$HW_DISK_FREE_KB" | awk '
    { n=$1+0; u=$2
      if (u=="GB"||u=="GiB"||u=="G") print int(n*1048576)
      else if (u=="MB"||u=="MiB"||u=="M") print int(n*1024)
      else if (u=="KB"||u=="KiB"||u=="K") print int(n)
      else print int(n) }
  ')
  case "$HW_DISK_FREE_KB" in '' | *[!0-9]*) HW_DISK_FREE_KB=0 ;; esac

  HW_LOADED=1
  return 0
}

# Signing workers: one per core, capped at 8. codesign is mostly I/O bound, but
# past 8 workers the bundle signing serialises anyway.
msoa_hw_jobs() {
  local cores jobs
  cores="${HW_CORES:-}"
  if [ -z "$cores" ]; then
    cores="${MSOA_HW_CORES:-}"
  fi
  if [ -z "$cores" ] && msoa_have sysctl; then
    cores=$(sysctl -n hw.ncpu 2>/dev/null)
  fi
  case "$cores" in '' | *[!0-9]*) cores=1 ;; esac
  jobs="$cores"
  [ "$jobs" -gt 8 ] && jobs=8
  [ "$jobs" -lt 1 ] && jobs=1
  printf '%s\n' "${MSOAg_JOBS:-$jobs}"
}

msoa_hw_free_human() {
  local kb="${HW_DISK_FREE_KB:-0}"
  case "$kb" in '' | *[!0-9]*) kb=0 ;; esac
  awk -v kb="$kb" 'BEGIN { printf "%.1f GB", kb / 1048576 }'
}

# Warn when the machine does not have room for the copy plus the package.
msoa_hw_check_space() { # <path>
  local size_kb need_kb free_kb
  msoa_hw_load
  size_kb=$(du -sk "$1" 2>/dev/null | awk '{print $1}')
  case "$size_kb" in '' | *[!0-9]*) return 0 ;; esac
  free_kb="${HW_DISK_FREE_KB:-0}"
  case "$free_kb" in '' | *[!0-9]*) return 0 ;; esac
  need_kb=$((size_kb * 3))
  if [ "$free_kb" -lt "$need_kb" ]; then
    msoa_warn "low disk space: $(msoa_hw_free_human) free, about $((need_kb / 1024)) MB needed"
    return 1
  fi
  return 0
}

msoa_hw_summary() {
  msoa_hw_load
  msoa_field "machine" "${HW_MODEL:-unknown}"
  msoa_field "chip" "${HW_CHIP:-unknown}"
  msoa_field "cores" "$HW_CORES logical"
  msoa_field "memory" "$HW_RAM_GB GB"
  if [ -n "$HW_GPU" ]; then
    msoa_field "graphics" "$HW_GPU${HW_METAL:+ (Metal: $HW_METAL)}"
  fi
  msoa_field "disk free" "$(msoa_hw_free_human)"
}

msoa_hw_tuning() {
  msoa_hw_load
  msoa_field "parallel jobs" "$(msoa_hw_jobs) signing worker(s)"
  msoa_field "dmg compression" "ULFO (LZFSE), UDZO fallback"
  if msoa_have lipo; then
    msoa_field "thinning" "available: msoa translate --optimize"
  else
    msoa_field "thinning" "unavailable (lipo missing)"
  fi
  if [ "$(msoa_host_arch)" = "arm64" ]; then
    if msoa_rosetta_available; then
      msoa_field "rosetta 2" "available (x86_64 apps can run)"
    else
      msoa_field "rosetta 2" "missing: softwareupdate --install-rosetta"
    fi
  fi
}
