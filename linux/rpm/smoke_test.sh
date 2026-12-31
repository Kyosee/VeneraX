#!/usr/bin/env bash
set -euo pipefail

package="$(realpath "$1")"
fixture="$(realpath "$2")"
test_dir="$(cd "$(dirname "$0")/../appimage" && pwd)"
rpm_dir="$(cd "$(dirname "$0")" && pwd)"
results="$(realpath -m "$3")"
mkdir -p "$results"
# Import the exact same pinned Fedora image as packaging.
image="$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from build import FEDORA_IMAGE; print(FEDORA_IMAGE)' "$rpm_dir")"

docker run --rm \
  --mount "type=bind,source=$package,target=/artifacts/current.rpm,readonly" \
  --mount "type=bind,source=$fixture,target=/artifacts/previous.rpm,readonly" \
  --mount "type=bind,source=$test_dir,target=/tests,readonly" \
  --mount "type=bind,source=$results,target=/results" \
  "$image" bash -euc '
    # Runtime dependencies must be resolved by the RPM transaction itself.
    dnf -y install /artifacts/previous.rpm
    [[ "$(rpm -q --qf "%{RELEASE}" venera)" == 0 ]]
    dnf -y install shadow-utils util-linux
    useradd --create-home --uid "$1" smoke
    # A synthetic user marker must survive package update/uninstall.
    runuser -u smoke -- mkdir -p /home/smoke/.local/share/io.github.kyosee.venera
    runuser -u smoke -- touch /home/smoke/.local/share/io.github.kyosee.venera/rpm-data-marker
    dnf -y install /artifacts/current.rpm
    expected="$(rpm -qp --qf "%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}" /artifacts/current.rpm)"
    [[ "$(rpm -q --qf "%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}" venera)" == "$expected" ]]
    test -f /home/smoke/.local/share/io.github.kyosee.venera/rpm-data-marker
    test -x /usr/bin/venera
    test -L /usr/libexec/venera-compat/libgio-2.0.so
    gio="$(readlink -f /usr/libexec/venera-compat/libgio-2.0.so)"
    test -f "$gio"
    rpm -qf "$gio" | grep -E "^glib2-"
    if rpm -q glib2-devel; then echo "Unexpected devel package masks native runtime check"; exit 1; fi
    test -s /usr/share/applications/venera.desktop
    test -s /usr/share/icons/hicolor/512x512/apps/venera.png
    test -s /usr/libexec/venera/lib/libonnxruntime.so.1
    test -s /usr/libexec/venera/lib/libvenera_ocr.so
    rpm -V venera
    rpm -q venera > /results/installed.txt
    rpm -qpR /artifacts/current.rpm > /results/requires.txt
    # Match the private launcher compatibility/JVM search paths.
    # Verify that DNF resolved the JVM provider before test-only tools can
    # accidentally pull in a missing runtime dependency.
    native_path=/usr/libexec/venera-compat
    if [[ -f /usr/libexec/venera/lib/libdartjni.so ]]; then
      java_executable="$(readlink -f /usr/bin/java)"
      jvm_dir="${java_executable%/bin/java}/lib/server"
      test -f "$jvm_dir/libjvm.so"
      rpm -qf "$jvm_dir/libjvm.so"
      native_path="$native_path:$jvm_dir"
    fi
    {
      for binary in /usr/libexec/venera/venera /usr/libexec/venera/lib/*.so*; do
        [[ -f "$binary" && ! -L "$binary" ]] || continue
        printf "\n--- %s ---\n" "$binary"
        LD_LIBRARY_PATH="$native_path" ldd "$binary"
      done
    } | tee /results/ldd.txt
    if grep -F "not found" /results/ldd.txt; then exit 1; fi

    dnf -y install python3 xorg-x11-server-Xvfb xorg-x11-xauth xdotool openbox scrot \
      dbus-daemon mesa-dri-drivers mesa-libGL mesa-libEGL libxkbcommon alsa-lib \
      ca-certificates dejavu-sans-fonts procps-ng
    cat /etc/os-release > /results/os-release.txt
    uname -m >> /results/os-release.txt
    if rpm -q glib2-devel; then echo "Unexpected devel package masks GIO check"; exit 1; fi
    LD_LIBRARY_PATH=/usr/libexec/venera-compat python3 -c "import ctypes,sys; ctypes.CDLL(sys.argv[1])" libgio-2.0.so
    # OCR was exercised before packaging; verify the same installed libraries
    # also load using the target system loader.
    env -u LD_LIBRARY_PATH python3 -c "import ctypes,sys; [ctypes.CDLL(path) for path in sys.argv[1:]]; print(\"Native OCR and ONNX libraries loaded\")" \
      /usr/libexec/venera/lib/libonnxruntime.so.1 /usr/libexec/venera/lib/libvenera_ocr.so | tee /results/native-loader.txt
    if [[ -f /usr/libexec/venera/lib/libdartjni.so ]]; then
      LD_LIBRARY_PATH="$native_path" python3 -c "import ctypes,sys; ctypes.CDLL(sys.argv[1]); print(\"Dart JNI library loaded\")" \
        /usr/libexec/venera/lib/libdartjni.so | tee -a /results/native-loader.txt
    fi
    mkdir -p /run/dbus
    dbus-daemon --system --fork
    if ! runuser -u smoke -- xvfb-run -a -s "-screen 0 1280x900x24" \
      dbus-run-session -- python3 /tests/smoke_test.py /usr/bin/venera /results --installed; then
      # Diagnostics only: a second run cannot turn a genuine failing normal
      # launch into a passing test. No elevated container capabilities.
      if dnf -y install gdb; then
        mkdir -p /results/backtrace
        chown smoke /results/backtrace
        runuser -u smoke -- env VENERA_RPM_BACKTRACE=1 xvfb-run -a -s "-screen 0 1280x900x24" \
          dbus-run-session -- python3 /tests/smoke_test.py /usr/bin/venera /results/backtrace --installed || true
      fi
      exit 1
    fi

    dnf -y remove venera
    if rpm -q venera; then exit 1; fi
    test ! -e /usr/bin/venera
    test ! -e /usr/libexec/venera
    test ! -e /usr/libexec/venera-compat
    test ! -e /usr/share/applications/venera.desktop
    test -f /home/smoke/.local/share/io.github.kyosee.venera/rpm-data-marker
    echo "PASS: RPM install, update, actual GUI/WebView, uninstall, XDG marker preserved" | tee /results/transaction.txt
  ' -- "$(id -u)"
