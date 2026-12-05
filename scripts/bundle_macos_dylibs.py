import re
import shutil
import subprocess
import sys
from pathlib import Path

LOAD_COMMANDS = {
    "LC_LOAD_DYLIB", "LC_LOAD_WEAK_DYLIB", "LC_REEXPORT_DYLIB",
    "LC_LOAD_UPWARD_DYLIB", "LC_LAZY_LOAD_DYLIB",
}
BUNDLE_RPATH = "@executable_path/../Frameworks"


def load_commands(binary):
    output = subprocess.check_output(["otool", "-arch", "all", "-l", binary], text=True)
    result = {}
    command = None
    for line in output.splitlines():
        line = line.strip()
        if line.startswith("cmd "):
            command = line[4:]
        elif command in LOAD_COMMANDS | {"LC_ID_DYLIB", "LC_RPATH"}:
            match = re.fullmatch(r"(?:name|path) (.*) \(offset \d+\)", line)
            if match:
                result.setdefault(command, {})[match[1]] = None
    return result


def dependencies(commands):
    return dict.fromkeys(name for cmd, names in commands.items()
                         if cmd in LOAD_COMMANDS for name in names)


def is_system(path):
    return str(path).startswith(("/usr/lib/", "/System/Library/"))


def expand(path, loader, executable):
    for token, directory in (("@loader_path", loader.parent),
                             ("@executable_path", executable.parent)):
        if path == token:
            return directory
        if path.startswith(token + "/"):
            return directory / path[len(token) + 1:]
    return Path(path)


def resolve(dependency, loader, executable, runpaths):
    if dependency.startswith("@rpath/"):
        candidates = (path / dependency[len("@rpath/"):] for path in runpaths)
    else:
        candidates = (expand(dependency, loader, executable),)
    for candidate in candidates:
        if candidate.is_absolute() and (is_system(candidate) or candidate.is_file()):
            return candidate
    raise ValueError(f"{loader}: cannot resolve {dependency}")


def copy_notices(source, resources):
    for keg in source.parents:
        if keg.parent.parent.name == "Cellar":
            target = resources / keg.parent.name / keg.name
            if target.is_dir():
                return
            notices = sorted(path for path in keg.iterdir() if path.is_file()
                             and path.name.upper().startswith(("LICENSE", "COPYING", "NOTICE")))
            if not notices:
                raise ValueError(f"{keg}: no redistribution notices found")
            target.mkdir(parents=True)
            for notice in notices:
                shutil.copyfile(notice, target / notice.name)
            return
    raise ValueError(f"{source}: expected a dylib from a Homebrew keg")


def bundle(app):
    contents = app / "Contents"
    frameworks = contents / "Frameworks"
    resources = contents / "Resources" / "ThirdPartyLicenses"
    executables = [contents / "MacOS" / name for name in ("TSInputMethod", "tsimed")]
    bundled = {}
    plans = {}

    def visit(source, target, executable, inherited):
        if target in plans:
            return
        commands = load_commands(source)
        runpaths = tuple(expand(path, source, executable)
                         for path in commands.get("LC_RPATH", {})) + inherited
        changes = {}
        plans[target] = (commands, changes)
        for dependency in dependencies(commands):
            if is_system(dependency):
                continue
            path = resolve(dependency, source, executable, runpaths)
            if is_system(path):
                changes[dependency] = str(path)
                continue
            real = path.resolve(strict=True)
            name = real.name
            if not name.endswith(".dylib"):
                raise ValueError(f"{source}: cannot bundle non-dylib dependency {path}")
            if bundled.setdefault(name, real) != real:
                raise ValueError(f"{source}: conflicting dependencies named {name}")
            changes[dependency] = f"@rpath/{name}"
            visit(real, frameworks / name, executable, runpaths)

    for executable in executables:
        visit(executable, executable, executable, ())

    for name, source in bundled.items():
        copy_notices(source, resources)
        frameworks.mkdir(exist_ok=True)
        shutil.copyfile(source, frameworks / name)
        (frameworks / name).chmod(0o755)

    for target, (commands, changes) in plans.items():
        relative_path = BUNDLE_RPATH if target in executables and any(
            name.startswith("@rpath/") for name in changes.values()) else None
        flags = []
        for old, new in changes.items():
            if old != new:
                flags.extend(("-change", old, new))
        if target.parent == frameworks:
            flags.extend(("-id", f"@rpath/{target.name}"))
        old_paths = commands.get("LC_RPATH", {})
        for path in old_paths:
            if path != relative_path:
                flags.extend(("-delete_rpath", path))
        if relative_path and relative_path not in old_paths:
            flags.extend(("-add_rpath", relative_path))
        if flags:
            subprocess.run(["install_name_tool", *flags, target], check=True)

        actual = load_commands(target)
        expected_paths = {relative_path} if relative_path else set()
        if set(actual.get("LC_RPATH", {})) != expected_paths:
            raise ValueError(f"{target}: unexpected runtime search paths")
        if target.parent == frameworks and set(actual.get("LC_ID_DYLIB", {})) != {
            f"@rpath/{target.name}"
        }:
            raise ValueError(f"{target}: unexpected dylib install name")
        for dependency in dependencies(actual):
            if not (is_system(dependency) or dependency in {
                f"@rpath/{name}" for name in bundled
            }):
                raise ValueError(f"{target}: remaining external dependency {dependency}")

    print(f"Bundled and checked {len(bundled)} macOS runtime dylibs")


if __name__ == "__main__":
    try:
        bundle(Path(sys.argv[1]).resolve(strict=True))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"error: macOS runtime packaging failed: {error}")
