import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "bundle_macos_dylibs.py"
SPEC = importlib.util.spec_from_file_location("bundle_macos_dylibs", SCRIPT)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class BundleTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="tsime package ")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.app = self.root / "TSInputMethod.app"
        self.adapter = self.app / "Contents/MacOS/TSInputMethod"
        self.daemon = self.adapter.with_name("tsimed")
        self.adapter.parent.mkdir(parents=True)
        self.keg = self.root / "Cellar/example/1.0"
        self.libdir = self.keg / "lib"
        self.libdir.mkdir(parents=True)
        (self.keg / "LICENSE").write_text("test license")
        self.foo = self.libdir / "libfoo.dylib"
        self.bar = self.libdir / "libbar.dylib"
        self.frameworks = self.app / "Contents/Frameworks"

    def fake_tools(self, binaries):
        def fake_otool(args, **_):
            path = args[-1]
            if path.parent == self.frameworks and path not in binaries:
                path = self.libdir / path.name
            return path.name + ":\n" + "\n".join(
                f"Load command {i}\n  cmd {command}\n  "
                f"{'path' if command == 'LC_RPATH' else 'name'} {name} (offset 24)"
                for i, (command, name) in enumerate(binaries[path])
            )

        def fake_install_name_tool(args, **_):
            target = args[-1]
            original = target if target in binaries else self.libdir / target.name
            commands = list(binaries[original])
            flags = iter(args[1:-1])
            for op in flags:
                value = next(flags)
                if op == "-change":
                    replacement = next(flags)
                    commands = [(cmd, replacement if cmd in MODULE.LOAD_COMMANDS and
                                 name == value else name) for cmd, name in commands]
                elif op == "-id":
                    commands = [(cmd, value if cmd == "LC_ID_DYLIB" else name)
                                for cmd, name in commands]
                elif op == "-delete_rpath":
                    commands.remove(("LC_RPATH", value))
                elif op == "-add_rpath":
                    commands.append(("LC_RPATH", value))
                else:
                    self.fail(f"unexpected flag {op}")
            binaries[target] = commands

        self.enter_patcher(patch.object(MODULE.subprocess, "check_output", fake_otool))
        self.enter_patcher(patch.object(MODULE.subprocess, "run", fake_install_name_tool))

    def enter_patcher(self, patcher):
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_relocates_transitive_loads_and_copies_license(self):
        for file in (self.foo, self.bar):
            file.touch()
        binaries = {
            self.adapter: [("LC_LOAD_DYLIB", "@rpath/libfoo.dylib"),
                           ("LC_RPATH", str(self.libdir))],
            self.daemon: [("LC_LOAD_DYLIB", "/usr/lib/libSystem.B.dylib")],
            self.foo: [("LC_ID_DYLIB", str(self.foo)),
                       ("LC_REEXPORT_DYLIB", "@rpath/libbar.dylib")],
            self.bar: [("LC_ID_DYLIB", str(self.bar)),
                       ("LC_LOAD_WEAK_DYLIB", "/usr/lib/libSystem.B.dylib")],
        }
        self.fake_tools(binaries)
        MODULE.bundle(self.app)
        self.assertEqual(binaries[self.adapter], [
            ("LC_LOAD_DYLIB", "@rpath/libfoo.dylib"),
            ("LC_RPATH", MODULE.BUNDLE_RPATH),
        ])
        self.assertEqual(binaries[self.frameworks / self.foo.name], [
            ("LC_ID_DYLIB", "@rpath/libfoo.dylib"),
            ("LC_REEXPORT_DYLIB", "@rpath/libbar.dylib"),
        ])
        self.assertTrue((self.frameworks / self.bar.name).is_file())
        self.assertEqual((self.app / "Contents/Resources/ThirdPartyLicenses/"
                                      "example/1.0/LICENSE").read_text(), "test license")

    def test_resolves_bare_loader_path_rpath(self):
        for file in (self.foo, self.bar):
            file.touch()
        binaries = {
            self.adapter: [("LC_LOAD_DYLIB", str(self.foo))],
            self.daemon: [("LC_LOAD_DYLIB", "/usr/lib/libSystem.B.dylib")],
            self.foo: [("LC_ID_DYLIB", str(self.foo)),
                       ("LC_LOAD_DYLIB", "@rpath/libbar.dylib"),
                       ("LC_RPATH", "@loader_path")],
            self.bar: [("LC_ID_DYLIB", str(self.bar)),
                       ("LC_LOAD_DYLIB", "/usr/lib/libSystem.B.dylib")],
        }
        self.fake_tools(binaries)
        MODULE.bundle(self.app)
        self.assertTrue((self.frameworks / self.foo.name).is_file())
        self.assertTrue((self.frameworks / self.bar.name).is_file())
        self.assertEqual(binaries[self.frameworks / self.foo.name], [
            ("LC_ID_DYLIB", "@rpath/libfoo.dylib"),
            ("LC_LOAD_DYLIB", "@rpath/libbar.dylib"),
        ])

    def test_unresolved_dylib_stops_packaging(self):
        self.fake_tools({self.adapter: [("LC_LOAD_DYLIB", str(self.foo))]})
        with self.assertRaisesRegex(ValueError, "cannot resolve"):
            MODULE.bundle(self.app)
        self.assertFalse(self.frameworks.exists())

    @unittest.skipUnless(sys.platform == "darwin", "needs the macOS SDK and dyld")
    def test_runs_relocated_macho_without_original_libraries(self):
        def build(name, code, *flags):
            path = self.root / name
            path.write_text(code)
            subprocess.run(["xcrun", "clang", "-Wl,-headerpad_max_install_names",
                            path, *flags], check=True)

        build("bar.c", "int bar(void) { return 42; }", "-dynamiclib",
              "-install_name", str(self.bar), "-o", self.bar)
        build("foo.c", "int bar(void); int foo(void) { return bar(); }",
              "-dynamiclib", "-install_name", str(self.foo), self.bar, "-o", self.foo)
        build("main.c", "int foo(void); int main(void) { return foo() != 42; }",
              self.foo, "-o", self.adapter)
        build("daemon.c", "int main(void) { return 0; }", "-o", self.daemon)
        subprocess.run([sys.executable, SCRIPT, self.app], check=True)
        self.foo.unlink()
        self.bar.unlink()
        for binary in (*self.frameworks.glob("*.dylib"), self.adapter):
            subprocess.run(["codesign", "--force", "--sign", "-", binary], check=True)
        subprocess.run([self.adapter], check=True)


if __name__ == "__main__":
    unittest.main()
