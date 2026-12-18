#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-2.1-or-later
set -euo pipefail

readonly library_dir=/usr/local/lib64/elan-0c72
readonly installed_library="$library_dir/libfprint-2.so.2"
readonly dropin_dir=/etc/systemd/system/fprintd.service.d
readonly dropin="$dropin_dir/60-elan-0c72.conf"
readonly service=fprintd.service
readonly bus_name=net.reactivated.Fprint

fail() {
  printf 'ELAN setup: %s\n' "$*" >&2
  exit 1
}

make_dropin() {
  printf '# Managed by the local ELAN 04f3:0c72 setup\n[Service]\nEnvironment="LD_LIBRARY_PATH=%s"\n' "$library_dir"
}

verify_owned_paths() {
  if [[ -e $dropin || -L $dropin ]]; then
    [[ -f $dropin && ! -L $dropin ]] && cmp -s -- "$dropin" <(make_dropin) ||
      fail "A different configuration file exists at $dropin."
  fi
  if [[ -e $installed_library || -L $installed_library ]]; then
    [[ -f $installed_library && ! -L $installed_library ]] ||
      fail "Unexpected file at $installed_library."
  fi
}

verify_supported_host() {
  local platform path
  platform=$(. /etc/os-release; printf '%s %s' "$ID" "$VERSION_ID")
  [[ $platform == 'fedora 44' && $(uname -m) == x86_64 ]] ||
    fail 'This installer targets Fedora 44 x86-64.'

  for path in /sys/bus/usb/devices/*; do
    if [[ -r $path/idVendor && -r $path/idProduct && -r $path/bcdDevice ]] &&
       [[ $(<"$path/idVendor") == 04f3 && $(<"$path/idProduct") == 0c72 &&
          $(<"$path/bcdDevice") == 0161 ]]; then
      return
    fi
  done
  fail 'The ELAN 04f3:0c72 revision 0161 reader was not found.'
}

verify_service() {
  local reply device_path name pid
  local object_pattern='^o "(/net/reactivated/Fprint/Device/[0-9]+)"$'

  reply=$(busctl --system --timeout=12 call "$bus_name" /net/reactivated/Fprint/Manager \
    "$bus_name.Manager" GetDefaultDevice) || return 1
  [[ $reply =~ $object_pattern ]] || return 1
  device_path=${BASH_REMATCH[1]}
  name=$(busctl --system --timeout=8 get-property "$bus_name" "$device_path" \
    "$bus_name.Device" name) || return 1
  [[ $name == 's "ElanTech press-type fingerprint sensor"' ]] || return 1
  pid=$(systemctl show --property=MainPID --value "$service") || return 1
  [[ $pid =~ ^[1-9][0-9]*$ ]] && grep -Fq -- " $installed_library" "/proc/$pid/maps"
}

restore_service_state() {
  systemctl daemon-reload || return 1
  if [[ $was_active == yes ]]; then
    systemctl restart "$service"
  else
    systemctl stop "$service"
  fi
}

rollback_install() {
  local status=$1
  if (( status == 0 )); then return; fi
  set +e
  if [[ -n $temporary_dropin ]]; then rm -f -- "$temporary_dropin"; fi
  if [[ $created_dropin == yes ]]; then rm -f -- "$dropin"; fi
  if [[ $created_library == yes ]]; then rm -f -- "$installed_library"; fi
  rmdir -- "$dropin_dir" "$library_dir" 2>/dev/null || true
  if [[ $created_dropin == yes ]]; then
    if restore_service_state; then
      printf 'Restored the previous fprintd service state.\n' >&2
    else
      printf 'The new override was removed. Run sudo systemctl daemon-reload to reload the previous configuration.\n' >&2
    fi
  fi
}

enable_driver() {
  local source_library links service_environment
  verify_supported_host
  source_library=$(realpath -e -- "$1") || fail 'The built libfprint library does not exist.'
  [[ -f $source_library && -r $source_library ]] || fail 'The built libfprint library is not readable.'

  if [[ -f $installed_library ]]; then
    cmp -s -- "$source_library" "$installed_library" ||
      fail 'A different ELAN build is already installed. Disable it before installing this one.'
    if [[ -f $dropin ]]; then
      verify_service || fail 'The existing setup did not detect the reader. Use disable to restore the stock service.'
      printf 'Fedora fprintd already detects the built-in ELAN reader.\n'
      return
    fi
  fi

  if [[ ! -e $dropin ]]; then
    service_environment=$(systemctl show --property=Environment --value "$service")
    [[ $service_environment != *LD_LIBRARY_PATH=* ]] ||
      fail 'fprintd already has a library-path override. Review that override before continuing.'
  fi

  trap 'rollback_install "$?"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  if [[ ! -e $installed_library ]]; then
    created_library=yes
    install -D -m 0644 -- "$source_library" "$installed_library"
  fi
  if command -v restorecon >/dev/null; then restorecon -- "$library_dir" "$installed_library"; fi

  links=$(LD_LIBRARY_PATH="$library_dir" ldd -r /usr/libexec/fprintd 2>&1) || fail "$links"
  [[ $links == *"libfprint-2.so.2 => $installed_library "* &&
     $links != *'undefined symbol'* && $links != *'not found'* ]] ||
    fail "The private library did not pass the linkage check. $links"

  if [[ ! -e $dropin ]]; then
    install -d -m 0755 -- "$dropin_dir"
    temporary_dropin=$(mktemp -- "$dropin_dir/.elan-0c72.XXXXXXXX")
    make_dropin > "$temporary_dropin"
    chmod 0644 -- "$temporary_dropin"
    mv -T -- "$temporary_dropin" "$dropin"
    created_dropin=yes
    temporary_dropin=''
    if command -v restorecon >/dev/null; then restorecon -- "$dropin"; fi
  fi

  systemctl daemon-reload
  systemctl restart "$service"
  if ! verify_service; then
    journalctl -u "$service" -n 12 --no-pager >&2 || true
    fail 'fprintd could not detect the reader using the private driver.'
  fi
  trap - EXIT INT TERM
  printf 'Fedora fprintd detects the built-in ELAN reader.\n'
}

disable_driver() {
  if [[ ! -e $dropin ]]; then
    printf 'The ELAN service override is absent.\n'
    return
  fi
  rm -f -- "$dropin" "$installed_library"
  rmdir -- "$dropin_dir" "$library_dir" 2>/dev/null || true
  restore_service_state
  printf 'The stock fprintd configuration is restored.\n'
}

case "${1:-}" in
  enable) [[ $# == 2 ]] || fail 'Usage: sudo bash fedora-fingerprint.sh enable /path/to/libfprint-2.so.2.0.0' ;;
  disable) [[ $# == 1 ]] || fail 'Usage: sudo bash fedora-fingerprint.sh disable' ;;
  *) fail 'Usage: sudo bash fedora-fingerprint.sh enable LIBRARY | disable' ;;
esac
(( EUID == 0 )) || fail 'Run this command with sudo.'

exec 9> /run/lock/elan-0c72-fprintd.lock
flock -n 9 || fail 'Another ELAN setup operation is running.'
verify_owned_paths
was_active=no
if systemctl is-active --quiet "$service"; then was_active=yes; fi
created_dropin=no
created_library=no
temporary_dropin=''

case $1 in
  enable) enable_driver "$2" ;;
  disable) disable_driver ;;
esac
