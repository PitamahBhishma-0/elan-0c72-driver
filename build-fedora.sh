#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-2.1-or-later
set -euo pipefail

if (( EUID == 0 )); then
  printf 'Run the build as your regular user. Only the optional sensor trial needs sudo.\n' >&2
  exit 1
fi

if (( $# > 1 )) || [[ $# == 1 && $1 != --trial ]]; then
  printf 'Usage: %s [--trial]\n' "$0" >&2
  exit 2
fi

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
work_dir="$repo_dir/.elan-0c72-build"
build_dir="$work_dir/work"
container_dir="$work_dir/containers"
source_files=("$repo_dir/acer-elan-0c72.patch" "$repo_dir/trial.c" "$repo_dir/container-build.sh" "$repo_dir/Containerfile")
build_id=$(cat -- "${source_files[@]}" | sha256sum | cut -c 1-16)
trial="$build_dir/build-$build_id/meson/examples/elan-acr-trial"
library="$build_dir/build-$build_id/meson/libfprint/libfprint-2.so.2"

if [[ ! -x $trial || ! -f $library ]]; then
  mkdir -p -- "$build_dir" "$container_dir/storage" "$container_dir/run" "$container_dir/context"
  cp -- "${source_files[@]}" "$build_dir/"
  podman_cmd=(podman --root "$container_dir/storage" --runroot "$container_dir/run" --storage-driver vfs)
  tools_id=$(sha256sum "$repo_dir/Containerfile" | cut -c 1-12)
  build_image="localhost/elan0c72-build:$tools_id"
  if ! "${podman_cmd[@]}" image exists "$build_image"; then
    printf 'Preparing the Fedora build tools in a rootless container.\n'
    "${podman_cmd[@]}" build --pull=missing --file "$build_dir/Containerfile" --tag "$build_image" "$container_dir/context"
  fi
  terminal_flag=()
  if [[ -t 1 ]]; then terminal_flag=(--tty); fi
  printf 'Compiling the isolated ELAN driver and in-memory trial.\n'
  "${podman_cmd[@]}" run --rm --pull=never "${terminal_flag[@]}" --volume "$build_dir:/work:Z" \
    "$build_image" /usr/bin/bash /work/container-build.sh "$build_id"
fi

linked_library=$(ldd "$trial" | awk '$1 == "libfprint-2.so.2" && $2 == "=>" { print $3 }')
if [[ -z $linked_library || $(realpath -- "$linked_library") != $(realpath -- "$library") ]]; then
  printf 'The trial executable did not resolve the isolated libfprint.\n' >&2
  exit 1
fi

ln -sfn -- "work/build-$build_id/meson/libfprint/libfprint-2.so.2.0.0" "$work_dir/libfprint-2.so.2.0.0"
printf 'Isolated driver built: %s\n' "$work_dir/libfprint-2.so.2.0.0"
if [[ ${1:-} == --trial ]]; then
  exec sudo -- "$trial"
fi
