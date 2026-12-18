FROM quay.io/fedora/fedora:44

RUN dnf -y --setopt=install_weak_deps=False install \
    gcc gcc-c++ git-core glib2-devel libgusb-devel meson ninja-build pkgconf-pkg-config \
    && dnf clean all
