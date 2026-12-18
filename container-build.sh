#!/usr/bin/env bash
set -euo pipefail

commit=157f5d68a5a9abe610a0841165fcd814ba4c3b3d
work_dir="/work/build-$1"
source_dir="$work_dir/source"
meson_dir="$work_dir/meson"

mkdir -p -- "$source_dir"
if [[ ! -d $source_dir/.git ]]; then
  git -C "$source_dir" init -q
fi
if ! git -C "$source_dir" cat-file -e "$commit^{commit}" 2>/dev/null; then
  git -C "$source_dir" fetch --depth=1 https://github.com/filip-rs/libfprint.git "$commit"
fi
if [[ $(git -C "$source_dir" rev-parse --verify HEAD 2>/dev/null || true) != "$commit" ]]; then
  git -C "$source_dir" checkout --detach "$commit"
fi

if ! git -C "$source_dir" apply --reverse --check /work/acer-elan-0c72.patch 2>/dev/null; then
  git -C "$source_dir" apply --check --whitespace=error-all /work/acer-elan-0c72.patch
  git -C "$source_dir" apply /work/acer-elan-0c72.patch
fi

cp -- /work/trial.c "$source_dir/examples/elan-acr-trial.c"
if ! grep -Fq "executable('elan-acr-trial'" "$source_dir/examples/meson.build"; then
  cat >> "$source_dir/examples/meson.build" <<'MESON'

executable('elan-acr-trial', 'elan-acr-trial.c',
           dependencies: [libfprint_dep, glib_dep, gio_dep])
MESON
fi

if [[ ! -f $meson_dir/build.ninja ]]; then
  meson setup "$meson_dir" "$source_dir" \
    -Ddrivers=elanpress -Dintrospection=false -Ddoc=false \
    -Dudev_rules=disabled -Dudev_hwdb=disabled -Dinstalled-tests=false
fi
meson compile -C "$meson_dir" elan-acr-trial
