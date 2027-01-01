# RPM spec for Aorta (prebuilt Linux executable bundled with libwgpu_native.so).
#
# Built by linux/rpm/build-rpm.sh, which stages the install root and passes:
#   --define "aorta_version <package.blood version>"
#   --define "aorta_rpm_arch x86_64|aarch64"
#   --define "dist %{nil}"
# The fallback version below is only used if the spec is run without
# aorta_version; keep it in sync with package.blood.

%global debug_package %{nil}
%global __os_install_post %{nil}
%global _build_id_links none
%global _binary_payload w2.xzdio
%{!?aorta_rpm_arch:%global aorta_rpm_arch %{_arch}}
%{!?aorta_version:%global aorta_version 0.1.7}

Name:           aorta
Version:        %{aorta_version}
Release:        1%{?dist}
Summary:        Native code editor written in Blood
Group:          Development/Tools
License:        MIT OR Apache-2.0
URL:            https://github.com/aarushvan/Aorta
Source0:        aorta-%{version}-%{aorta_rpm_arch}-root.tar.gz
BuildArch:      %{aorta_rpm_arch}

# The pinned wgpu-native library is bundled in /usr/lib/aorta. Runtime
# libraries come from the distribution; declaring them explicitly instead of
# using automatic ELF soname dependencies keeps the same RPM installable on
# Fedora, openSUSE, and other RPM distributions (same split as the .deb).
AutoReqProv:    no
Requires:       glibc
Requires:       libgcc
Recommends:     libwayland-client
Recommends:     libxkbcommon
Recommends:     libxcb
Recommends:     harfbuzz
Recommends:     fontconfig
Recommends:     freetype
Recommends:     dbus-libs
Recommends:     vulkan-loader
Recommends:     mesa-vulkan-drivers
Recommends:     dejavu-sans-fonts

%description
Aorta is a native code editor written in Blood. Open individual files or
project folders and work with multiple files in tabs and split editors.
Find and replace text across a project, browse files in the explorer, and
run commands in the integrated terminal.

%prep
# Nothing to prepare: Source0 is the pre-staged install root built by
# linux/rpm/build-rpm.sh from the prebuilt Blood executable.

%build
# Nothing to compile: Aorta is built with Blood before packaging.

%install
rm -rf %{buildroot}
mkdir -p %{buildroot}
tar -xzf %{SOURCE0} -C %{buildroot} --no-same-owner

%files
%dir /usr/lib/aorta
%dir /usr/lib/aorta/licenses
/usr/lib/aorta/aorta
/usr/lib/aorta/libwgpu_native.so
/usr/lib/aorta/codicon.ttf
/usr/lib/aorta/seti.ttf
%license /usr/lib/aorta/licenses/CODE-OSS-NOTICES.md
%license /usr/lib/aorta/licenses/LICENSE-APACHE
%license /usr/lib/aorta/licenses/LICENSE-MIT
%license /usr/lib/aorta/licenses/THIRD-PARTY-NOTICES.md
%license /usr/lib/aorta/licenses/codicons-LICENSE-CODE.txt
%license /usr/lib/aorta/licenses/codicons-LICENSE.txt
%license /usr/lib/aorta/licenses/seti-ThirdPartyNotices.txt
/usr/bin/aorta
/usr/share/applications/io.github.aarushvan.Aorta.desktop
/usr/share/metainfo/io.github.aarushvan.Aorta.metainfo.xml
/usr/share/doc/aorta/copyright
/usr/share/icons/hicolor/scalable/apps/aorta.svg
/usr/share/icons/hicolor/16x16/apps/aorta.png
/usr/share/icons/hicolor/32x32/apps/aorta.png
/usr/share/icons/hicolor/48x48/apps/aorta.png
/usr/share/icons/hicolor/64x64/apps/aorta.png
/usr/share/icons/hicolor/128x128/apps/aorta.png
/usr/share/icons/hicolor/256x256/apps/aorta.png
/usr/share/icons/hicolor/512x512/apps/aorta.png
/usr/share/icons/hicolor/1024x1024/apps/aorta.png
