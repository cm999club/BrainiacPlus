# Macchina di build per i pacchetti Linux: Ubuntu 22.04 (glibc 2.35), così
# l'app chiede solo glibc 2.34 e gira da Ubuntu 22.04 / Debian 12 / Fedora 36
# in su. Il clang di jammy (14) non regge i plugin: clang 20 da apt.llvm.org.
FROM ubuntu:22.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      libgtk-3-dev libayatana-appindicator3-dev ninja-build cmake pkg-config \
      libsecret-1-dev libjsoncpp-dev libwebkit2gtk-4.1-dev libsoup-3.0-dev \
      libgcrypt20-dev libpulse-dev libstdc++-12-dev git curl unzip xz-utils \
      file ca-certificates gnupg zip dpkg-dev \
 && curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key | gpg --dearmor -o /usr/share/keyrings/llvm.gpg \
 && echo "deb [signed-by=/usr/share/keyrings/llvm.gpg] https://apt.llvm.org/jammy/ llvm-toolchain-jammy-20 main" > /etc/apt/sources.list.d/llvm.list \
 && apt-get update && apt-get install -y --no-install-recommends clang-20 lld-20 \
 && update-alternatives --install /usr/bin/clang clang /usr/bin/clang-20 100 \
 && update-alternatives --install /usr/bin/clang++ clang++ /usr/bin/clang++-20 100 \
 && update-alternatives --install /usr/bin/ld.lld ld.lld /usr/bin/ld.lld-20 100 \
 && rm -rf /var/lib/apt/lists/*
