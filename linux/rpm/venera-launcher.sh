#!/bin/sh
# path_provider_linux 2.2.1 opens libgio-2.0.so (an unversioned name).
# Resolve it to Fedora's own versioned GIO, not a second bundled copy,
# so getApplicationId() shares GTK's GApplication and preserves the XDG ID.
export LD_LIBRARY_PATH="/usr/libexec/venera-compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec /usr/libexec/venera/venera "$@"
