#!/usr/bin/env python3
"""Package an existing Flutter release bundle using native Fedora rpmbuild."""

import argparse
import hashlib
from dataclasses import dataclass
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tempfile


# Fedora's official multi-architecture image index (44, amd64 and arm64).
FEDORA_IMAGE = "registry.fedoraproject.org/fedora@sha256:b9f0e85b6a0a26f115299c7ec0449552699a759b12d06ae35caf170c0ebdcb31"
ARCHITECTURES = {"x64": ("x86_64", 62), "arm64": ("aarch64", 183)}
VERSION_PATTERN = re.compile(
    r"^version:[ \t]*(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)"
    r"(?:-([0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*))?\+([1-9]\d*)[ \t]*\r?$",
    re.MULTILINE,
)


@dataclass(frozen=True)
class Version:
    app: str
    rpm: str
    release: str

    def filename(self, arch):
        return f"VeneraX-{self.app}-{arch}.rpm"


def parse_version(pubspec):
    matches = list(VERSION_PATTERN.finditer(pubspec))
    if len(matches) != 1:
        raise ValueError("Expected one SemVer version with a positive build number")
    major, minor, patch, pre, build = matches[0].groups()
    base = f"{major}.{minor}.{patch}"
    return Version(
        f"{base}-{pre}" if pre else base,
        f"{base}~{pre.replace('-', '.')}" if pre else base,
        build,
    )


def check_bundle(bundle, machine):
    required = (
        "venera", "data/icudtl.dat", "lib/libapp.so",
        "lib/libflutter_linux_gtk.so", "lib/libonnxruntime.so.1",
        "lib/libvenera_ocr.so",
    )
    for name in required:
        path = bundle / name
        if not path.is_file() or path.stat().st_size == 0:
            raise FileNotFoundError(f"Missing bundle file: {path}")
    if not (bundle / "data/flutter_assets").is_dir():
        raise FileNotFoundError("Missing Flutter assets")
    # These libraries must come from the target's native packages, not an
    # AppImage's transitive system-library copy.
    forbidden = re.compile(r"^lib(?:gtk-3|webkit2gtk-4\.1|gio-2\.0|glib-2\.0|gobject-2\.0|ayatana-appindicator3)\.so(?:\..*)?$")
    for path in (bundle / "lib").rglob("*"):
        if forbidden.fullmatch(path.name):
            raise ValueError(f"Unexpected bundled system library: {path}")
    # Make sure the bundle is self-contained, and that every native binary
    # really belongs to the requested architecture.
    for path in bundle.rglob("*"):
        if path.is_symlink():
            target = path.readlink()
            if target.is_absolute() or not path.resolve(strict=True).is_relative_to(bundle.resolve()):
                raise ValueError(f"Bundle contains an external symlink: {path}")
        elif path.is_file():
            with path.open("rb") as file:
                header = file.read(20)
            elf = header[:4] == b"\x7fELF"
            if path.relative_to(bundle).as_posix() in required and path.name != "icudtl.dat" and not elf:
                raise ValueError(f"Expected native ELF: {path}")
            if elf:
                if len(header) < 20 or header[4:6] != bytes((2, 1)) or int.from_bytes(header[18:20], "little") != machine:
                    raise ValueError(f"Wrong ELF architecture: {path}")


def payload_manifest(root):
    if not root.is_dir():
        raise FileNotFoundError(root)
    manifest = {}
    for path in root.rglob("*"):
        name = path.relative_to(root).as_posix()
        if path.is_symlink():
            manifest[name] = ("link", str(path.readlink()))
        elif path.is_file():
            with path.open("rb") as file:
                manifest[name] = ("file", hashlib.file_digest(file, "sha256").hexdigest())
        elif path.is_dir():
            manifest[name] = ("directory",)
        else:
            raise ValueError(f"Unexpected bundle entry: {path}")
    return manifest


def private_dependency_filter(provides):
    # RPM uses regular expressions. Only exclude exact capabilities emitted
    # by actual app-private libraries; leave external ELF requirements intact.
    private = sorted({
        line.strip() for line in provides.splitlines()
        if re.fullmatch(r"lib[A-Za-z0-9_.+\-]+\.so(?:\.[A-Za-z0-9_.+\-]+)?(?:\([^\r\n()]*\))*", line.strip())
    })
    if not private:
        raise ValueError("No app-private library capabilities found")
    # RPM macro expansion can consume backslashes in command-line --define
    # values. Use POSIX ERE literal character classes rather than escape
    # sequences, so the exact match survives both macro and regex layers.
    def literal(name):
        return "".join(f"[{char}]" if char in ".+()" else char for char in name)

    return "^(" + "|".join(literal(name) for name in private) + ")$"


def container_command(repo, bundle, output, arch, version):
    mounts = [
        (repo / "linux/rpm", "/packaging", True),
        (bundle, "/input/bundle", True),
        (repo / "debian/gui", "/input/gui", True),
        (repo / "LICENSE", "/input/LICENSE", True),
        (output, "/output", False),
    ]
    command = ["docker", "run", "--rm"]
    for source, target, readonly in mounts:
        command.extend(["--mount", f"type=bind,source={source},target={target}" + (",readonly" if readonly else "")])
    command.extend([
        FEDORA_IMAGE, "bash", "-euc",
        "dnf -y install rpm-build python3 python3-rpm desktop-file-utils binutils file cpio "
        "&& python3 /packaging/build.py --container \"$@\"",
        "--", arch, version.app, version.rpm, version.release,
    ])
    return command


def package_in_container(arch, app, rpm_version, release):
    # All arguments also pass host-side validation; recheck before shell/RPM use.
    version = parse_version(f"version: {app}+{release}")
    if rpm_version != version.rpm or platform.machine() != arch:
        raise ValueError("RPM release or native architecture does not match")
    import rpm

    if not rpm.labelCompare(("0", "3.0.8~beta.1", "274"), ("0", "3.0.8", "275")) < 0:
        raise RuntimeError("RPM beta-to-stable ordering failed")
    if not rpm.labelCompare(("0", rpm_version, "0"), ("0", rpm_version, release)) < 0:
        raise RuntimeError("RPM test upgrade ordering failed")

    bundle = Path("/input/bundle")
    machine = next(number for name, number in ARCHITECTURES.values() if name == arch)
    check_bundle(bundle, machine)
    rpmconfig = subprocess.check_output(["rpm", "--eval", "%{_rpmconfigdir}"], text=True).strip()
    libraries = [
        str(path) for path in sorted((bundle / "lib").rglob("*"))
        if path.is_file() and not path.is_symlink() and ".so" in path.name
    ]
    provides = subprocess.check_output([str(Path(rpmconfig) / "rpmdeps"), "--provides", *libraries], text=True)
    excludes = private_dependency_filter(provides)
    expanded = subprocess.check_output([
        "rpm", "--define", f"__requires_exclude {excludes}",
        "--eval", "%{__requires_exclude}",
    ], text=True).strip()
    if expanded != excludes:
        raise RuntimeError("RPM dependency exclusion did not survive macro expansion")

    with tempfile.TemporaryDirectory(prefix="venera-rpmbuild-") as temp:
        top = Path(temp)
        for directory in ("BUILD", "BUILDROOT", "RPMS", "SOURCES", "SPECS", "SRPMS"):
            (top / directory).mkdir()

        def build(release_number, destination):
            subprocess.run([
                "rpmbuild", "-bb", "--target", arch,
                "--define", f"_topdir {top}",
                "--define", f"venera_version {rpm_version}",
                "--define", f"venera_release {release_number}",
                "--define", f"__requires_exclude {excludes}",
                "--define", "__provides_exclude_from ^/usr/libexec/(venera/lib|venera-compat)/.*$",
                "/packaging/venera.spec",
            ], check=True)
            package = top / "RPMS" / arch / f"venera-{rpm_version}-{release_number}.{arch}.rpm"
            if not package.is_file() or package.stat().st_size == 0:
                raise RuntimeError(f"RPM not generated: {package}")
            metadata = subprocess.check_output(
                ["rpm", "-qp", "--qf", "%{NAME} %{VERSION} %{RELEASE} %{ARCH}", str(package)], text=True,
            )
            if metadata != f"venera {rpm_version} {release_number} {arch}":
                raise RuntimeError(f"Unexpected package metadata: {metadata}")
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(package, destination)
            destination.chmod(0o644)
            return destination

        current = build(release, Path("/output") / version.filename(arch))
        for option in ("--provides", "--requires"):
            package_deps = subprocess.check_output(["rpm", "-qp", option, str(current)], text=True)
            leaked = [dep.strip() for dep in package_deps.splitlines() if re.fullmatch(excludes, dep.strip())]
            if leaked:
                raise RuntimeError(f"App-private capability leaked into RPM {option}: {', '.join(leaked)}")
        # Audit the real packaged payload before publishing any artifact.
        # RPM's dependency scanning must not mutate the Flutter assets/ELFs.
        with tempfile.TemporaryDirectory(prefix="venera-rpm-audit-") as audit:
            process = subprocess.Popen(["rpm2cpio", str(current)], stdout=subprocess.PIPE)
            try:
                subprocess.run(
                    ["cpio", "-idm", "--quiet", "--no-absolute-filenames"],
                    stdin=process.stdout, cwd=audit, check=True,
                )
            finally:
                process.stdout.close()
                if process.wait() != 0:
                    raise RuntimeError("Could not extract the built RPM")
            installed = Path(audit) / "usr/libexec/venera"
            if payload_manifest(bundle) != payload_manifest(installed):
                raise RuntimeError("RPM payload differs from the original Flutter bundle")
        # Same payload with deliberately older RPM metadata; ONLY to verify
        # the package-manager transaction, not a published app-version migration.
        build("0", Path("/output/venera-upgrade-fixture.rpm"))
        for option, filename in (
            ("-qpl", "rpm-files.txt"), ("-qpR", "rpm-requires.txt"),
            ("-qpi", "rpm-info.txt"), ("--provides", "rpm-provides.txt"),
        ):
            command = ["rpm", "-qp", option] if option == "--provides" else ["rpm", option]
            result = subprocess.check_output([*command, str(current)], text=True)
            (Path("/output") / filename).write_text(result, encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("arch", choices=ARCHITECTURES)
    args = parser.parse_args()
    arch, machine = ARCHITECTURES[args.arch]
    if platform.system() != "Linux" or platform.machine() != arch:
        parser.error(f"Build {args.arch} on a native {arch} Linux runner")
    repo = Path(__file__).resolve().parents[2]
    release = repo / f"build/linux/{args.arch}/release"
    bundle = release / "bundle"
    version = parse_version((repo / "pubspec.yaml").read_text(encoding="utf-8"))
    check_bundle(bundle, machine)
    output = release / "rpm"
    output.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="rpm-", dir=release) as work:
        work = Path(work)
        subprocess.run(container_command(repo, bundle, work, arch, version), check=True)
        expected = (
            version.filename(arch), "venera-upgrade-fixture.rpm",
            "rpm-files.txt", "rpm-requires.txt", "rpm-info.txt", "rpm-provides.txt",
        )
        for filename in expected:
            source = work / filename
            if not source.is_file() or source.stat().st_size == 0:
                raise RuntimeError(f"Missing output: {source}")
        for filename in expected:
            target = output / filename
            target.parent.mkdir(exist_ok=True)
            shutil.copy2(work / filename, target)
    print(output / version.filename(arch))


if __name__ == "__main__":
    import sys
    if sys.argv[1:2] == ["--container"]:
        package_in_container(*sys.argv[2:])
    else:
        main()
