import os
from pathlib import Path
import re
import tempfile
import unittest

from build import (ARCHITECTURES, FEDORA_IMAGE, Version, check_bundle,
                   container_command, parse_version, payload_manifest,
                   private_dependency_filter)


def elf(machine):
    return b"\x7fELF\x02\x01" + bytes(12) + machine.to_bytes(2, "little")


class VersionTests(unittest.TestCase):
    def test_stable_and_beta(self):
        self.assertEqual(parse_version("version: 3.0.8+274\n"), Version("3.0.8", "3.0.8", "274"))
        beta = parse_version("name: venera\nversion: 3.0.8-beta.10+275\n")
        self.assertEqual(beta, Version("3.0.8-beta.10", "3.0.8~beta.10", "275"))
        self.assertEqual(beta.filename("x86_64"), "VeneraX-3.0.8-beta.10-x86_64.rpm")
        self.assertEqual(beta.filename("aarch64"), "VeneraX-3.0.8-beta.10-aarch64.rpm")

    def test_reject_invalid_or_duplicate_versions(self):
        for invalid in ("version: 3.0+274", "version: 3.0.8+0", "version: 3.0.8",
                        "version: 3.0.8~beta.1+274", "version: 3.0.8+274;bad",
                        "version: 3.0.8+274\nversion: 3.0.8+275"):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                parse_version(invalid)


class BundleTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.bundle = Path(self.temp.name) / "bundle"
        (self.bundle / "data/flutter_assets").mkdir(parents=True)
        (self.bundle / "lib").mkdir()
        (self.bundle / "data/icudtl.dat").write_bytes(b"ICU")
        self.names = ("venera", "lib/libapp.so", "lib/libflutter_linux_gtk.so",
                      "lib/libonnxruntime.so.1", "lib/libvenera_ocr.so")
        for file in self.names:
            (self.bundle / file).write_bytes(elf(62))

    def test_elf_machine_and_required_content(self):
        check_bundle(self.bundle, 62)
        with self.assertRaisesRegex(ValueError, "Wrong ELF architecture"):
            check_bundle(self.bundle, 183)
        (self.bundle / "lib/libonnxruntime.so.1").unlink()
        with self.assertRaises(FileNotFoundError):
            check_bundle(self.bundle, 62)

    def test_native_system_libraries_are_not_rebundled(self):
        (self.bundle / "lib/libwebkit2gtk-4.1.so.0").write_bytes(elf(62))
        with self.assertRaisesRegex(ValueError, "bundled system library"):
            check_bundle(self.bundle, 62)

    def test_corrupt_native_file(self):
        (self.bundle / "lib/libapp.so").write_bytes(b"not ELF")
        with self.assertRaisesRegex(ValueError, "Expected native ELF"):
            check_bundle(self.bundle, 62)

    def test_payload_manifest_changes(self):
        original = payload_manifest(self.bundle)
        (self.bundle / "data/icudtl.dat").write_bytes(b"different content")
        self.assertNotEqual(original, payload_manifest(self.bundle))

    @unittest.skipIf(os.name == "nt", "Windows symlink privilege is not assumed")
    def test_internal_and_external_symlinks(self):
        (self.bundle / "lib/alias.so").symlink_to("libapp.so")
        check_bundle(self.bundle, 62)
        (self.bundle / "lib/outside.so").symlink_to("/etc/passwd")
        with self.assertRaisesRegex(ValueError, "external symlink"):
            check_bundle(self.bundle, 62)


class PackagingTests(unittest.TestCase):
    def test_exact_private_library_filter_preserves_system_needs(self):
        pattern = private_dependency_filter(
            "libapp.so()(64bit)\nlibonnxruntime.so.1()(64bit)\n"
            "libonnxruntime.so.1(VERS_1)(64bit)\nother = 1\n"
        )
        self.assertNotIn(chr(92), pattern)
        regex = re.compile(pattern)
        self.assertIsNotNone(regex.fullmatch("libapp.so()(64bit)"))
        self.assertIsNotNone(regex.fullmatch("libonnxruntime.so.1(VERS_1)(64bit)"))
        self.assertIsNone(regex.fullmatch("libgtk-3.so.0()(64bit)"))
        self.assertIsNone(regex.fullmatch("libonnxruntime.so.2()(64bit)"))
        self.assertIsNone(regex.fullmatch("libapp.so(SYSTEM)(64bit)"))
        with self.assertRaises(ValueError):
            private_dependency_filter("other = 1")

    def test_docker_command_mounts_only_explicit_paths(self):
        repo = Path("/repo")
        command = container_command(repo, repo / "bundle", repo / "output",
                                    "aarch64", Version("3.0.8-beta.1", "3.0.8~beta.1", "274"))
        self.assertEqual(command[:3], ["docker", "run", "--rm"])
        self.assertIn(FEDORA_IMAGE, command)
        self.assertNotIn("--privileged", command)
        self.assertNotIn("--env", command)
        self.assertNotIn("source=/repo,", " ".join(command))
        self.assertIn("source=" + str(repo / "bundle") + ",target=/input/bundle,readonly", " ".join(command))
        self.assertEqual(command[-4:], ["aarch64", "3.0.8-beta.1", "3.0.8~beta.1", "274"])
        self.assertEqual(ARCHITECTURES, {"x64": ("x86_64", 62), "arm64": ("aarch64", 183)})

    def test_spec_keeps_private_bundle_and_native_system_dependencies(self):
        spec = (Path(__file__).parent / "venera.spec").read_text()
        self.assertIn("Name:           venera", spec)
        self.assertIn('%{_libexecdir}/venera', spec)
        self.assertIn("venera-launcher.sh", spec)
        self.assertIn("venera-compat/libgio-2.0.so", spec)
        self.assertIn("%{_libdir}/libgio-2.0.so.0", spec)
        self.assertNotIn("Requires:       glib2-devel", spec)
        self.assertIn("desktop-file-validate", spec)
        for dependency in ("gtk3", "webkit2gtk4.1", "libayatana-appindicator-gtk3", "glib-networking", "glib2%{?_isa}"):
            self.assertIn(f"Requires:       {dependency}", spec)
        self.assertNotRegex(spec, r"(?m)^%(?:pre|post)(?:un|trans)?\b")
        self.assertNotIn("/home/", spec)
        launcher = (Path(__file__).parent / "venera-launcher.sh").read_text()
        self.assertIn("/usr/libexec/venera-compat", launcher)
        self.assertIn("readlink -f /usr/bin/java", launcher)
        self.assertIn('"${java_executable%/bin/java}/lib/server"', launcher)
        self.assertIn('if [ -f "$jvm_dir/libjvm.so" ]', launcher)
        self.assertIn('exec /usr/libexec/venera/venera "$@"', launcher)
        self.assertNotIn("/usr/lib64/libgio-2.0.so", launcher)


if __name__ == "__main__":
    unittest.main()
