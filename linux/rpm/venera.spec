# This upstream binary package wraps an already-built Flutter release bundle.
# Preserve its binaries, ELF RUNPATHs, and resources byte-for-byte.
%global debug_package %{nil}
%global __os_install_post %{nil}
# Emit the widely compatible v4 RPM format.
%global _rpmformat 4

Name:           venera
Version:        %{venera_version}
Release:        %{venera_release}
Summary:        VeneraX comic reader
License:        GPL-3.0-only
URL:            https://github.com/Kyosee/VeneraX
Requires:       gtk3
Requires:       webkit2gtk4.1
Requires:       libayatana-appindicator-gtk3
Requires:       glib-networking
Requires:       glib2%{?_isa}

%description
VeneraX desktop comic reader.

%install
mkdir -p "%{buildroot}%{_libexecdir}/venera" "%{buildroot}%{_bindir}"
cp -a /input/bundle/. "%{buildroot}%{_libexecdir}/venera/"
install -Dm755 /packaging/venera-launcher.sh "%{buildroot}%{_bindir}/venera"
# Private compatibility name for the existing path_provider FFI call.
# Never create a global libgio symlink or require the development package.
mkdir -p "%{buildroot}%{_libexecdir}/venera-compat"
ln -s "%{_libdir}/libgio-2.0.so.0" "%{buildroot}%{_libexecdir}/venera-compat/libgio-2.0.so"
install -Dm644 /input/gui/venera.png "%{buildroot}%{_datadir}/icons/hicolor/512x512/apps/venera.png"
install -Dm644 /input/LICENSE "%{buildroot}%{_licensedir}/venera/LICENSE"
mkdir -p "%{buildroot}%{_datadir}/applications"
desktop-file-install --set-key=Exec --set-value=venera --set-key=Categories --set-value='Utility;' \
    --dir="%{buildroot}%{_datadir}/applications" /input/gui/venera.desktop
desktop-file-validate "%{buildroot}%{_datadir}/applications/venera.desktop"

%files
%license %{_licensedir}/venera/LICENSE
%{_bindir}/venera
%{_libexecdir}/venera
%{_libexecdir}/venera-compat
%{_datadir}/applications/venera.desktop
%{_datadir}/icons/hicolor/512x512/apps/venera.png
