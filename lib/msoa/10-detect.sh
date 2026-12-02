# shellcheck shell=bash
#
# MSoA — host detection.
#
# MSOA_OS_VERSION, MSOA_OS_BUILD and MSOA_ARCH exist so the CLI can be driven
# from tests on a non-macOS host.

msoa_os_version() {
  if [ -n "${MSOA_OS_VERSION:-}" ]; then
    printf '%s\n' "$MSOA_OS_VERSION"
    return 0
  fi
  sw_vers -productVersion 2>/dev/null
}

msoa_os_build() {
  if [ -n "${MSOA_OS_BUILD:-}" ]; then
    printf '%s\n' "$MSOA_OS_BUILD"
    return 0
  fi
  sw_vers -buildVersion 2>/dev/null
}

msoa_os_name() {
  local n
  n=$(sw_vers -productName 2>/dev/null)
  printf '%s\n' "${n:-macOS}"
}

msoa_host_arch() {
  if [ -n "${MSOA_ARCH:-}" ]; then
    printf '%s\n' "$MSOA_ARCH"
    return 0
  fi
  uname -m
}

msoa_codename() {
  local v="${1:-}" major minor
  major="${v%%.*}"
  case "$major" in
    26) printf 'Tahoe\n' ;;
    25) printf 'Tahoe\n' ;;
    15) printf 'Sequoia\n' ;;
    14) printf 'Sonoma\n' ;;
    13) printf 'Ventura\n' ;;
    12) printf 'Monterey\n' ;;
    11) printf 'Big Sur\n' ;;
    10)
      minor="${v#10.}"
      minor="${minor%%.*}"
      case "$minor" in
        15) printf 'Catalina\n' ;;
        14) printf 'Mojave\n' ;;
        13) printf 'High Sierra\n' ;;
        12) printf 'Sierra\n' ;;
        11) printf 'El Capitan\n' ;;
        10) printf 'Yosemite\n' ;;
        9) printf 'Mavericks\n' ;;
        8) printf 'Mountain Lion\n' ;;
        7) printf 'Lion\n' ;;
        6) printf 'Snow Leopard\n' ;;
        *) printf 'macOS %s\n' "$v" ;;
      esac
      ;;
    *) printf 'macOS %s\n' "$v" ;;
  esac
}

msoa_describe_host() {
  local v
  v=$(msoa_os_version)
  printf 'macOS %s %s (%s)' "$v" "$(msoa_codename "$v")" "$(msoa_host_arch)"
}

msoa_rosetta_available() {
  if [ "$(msoa_host_arch)" != "arm64" ]; then
    return 1
  fi
  if [ -x /usr/bin/arch ]; then
    /usr/bin/arch -x86_64 /usr/bin/true >/dev/null 2>&1
    return $?
  fi
  return 1
}

msoa_sip_status() {
  local out
  if ! msoa_have csrutil; then
    printf 'unknown\n'
    return 0
  fi
  out=$(csrutil status 2>/dev/null)
  case "$out" in
    *enabled*) printf 'enabled\n' ;;
    *disabled*) printf 'disabled\n' ;;
    *) printf 'unknown\n' ;;
  esac
}

msoa_developer_tools() {
  xcode-select -p 2>/dev/null
}
