#!/bin/sh
# path_provider_linux 2.2.1 opens libgio-2.0.so (an unversioned name).
# Resolve it to Fedora's own versioned GIO, not a second bundled copy,
# so getApplicationId() shares GTK's GApplication and preserves the XDG ID.
native_path=/usr/libexec/venera-compat
# The existing Dart JNI library links libjvm.so. Fedora's RPM dependency
# resolver installs the native Java provider, but its JVM library lives in
# the active JRE's private server directory, outside ld.so's default paths.
# Resolve the system alternative (not PATH or a bundled JRE), and affect
# this application process only.
if [ -f /usr/libexec/venera/lib/libdartjni.so ] && [ -x /usr/bin/java ]; then
    java_executable=$(readlink -f /usr/bin/java)
    jvm_dir="${java_executable%/bin/java}/lib/server"
    if [ -f "$jvm_dir/libjvm.so" ]; then
        native_path="$native_path:$jvm_dir"
    fi
fi
export LD_LIBRARY_PATH="$native_path${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec /usr/libexec/venera/venera "$@"
