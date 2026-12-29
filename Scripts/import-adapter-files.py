#!/usr/bin/env python3
"""
import-adapter-files.py: copy the host-free files of a sibling library into an FxGrip adapter.

An adapter (FxGripOfxAdapter, FxGripAEAdapter) holds copies of the sibling's files that name no
host. Each copy keeps every byte and its path. The adapter's own code lies in its bridge/ folder,
which this script never touches.

Usage:
    Scripts/import-adapter-files.py import <adapter> <source>
    Scripts/import-adapter-files.py check <adapter> [--source <source>]
    Scripts/import-adapter-files.py status <adapter> <source>

<adapter> is the adapter's folder. <source> is a git checkout of the sibling, from which the pinned
commit is read, or a folder that holds an unpacked copy of that commit.

import   Write every listed file and record its digest. Stops before it writes anything when a copy
         here was edited, or when a file that is not a copy is in the way.
check    Fail when a copy differs from its digest, is missing, or lies in an imported folder without
         an entry. With --source, compare each copy with the source as well.
status   List the source's files that the adapter does not take.

<adapter>/import.json:
    source    The sibling's name.
    commit    The pinned commit.
    roots     The folders in which a unit is looked up, for example ["include/ofxgrip", "src"].
    units     Names without an extension. "core/Types" takes core/Types.hpp, .h, .cpp, .mm, .m, .c
              under each root.
    files     Single paths, and folders with a slash at the end.
    omit      Paths to leave out, and folders with a slash at the end.
    left      Optional. Reasons for what is not taken, by unit or path. `status` prints them.
    digests   Written by `import`: the SHA-256 digest of each copy.
"""

import argparse
import hashlib
import json
import pathlib
import subprocess
import sys

UNIT_SUFFIXES = (".hpp", ".h", ".cpp", ".mm", ".m", ".c")
FIRST_KEYS = ("source", "commit", "roots", "units", "files", "omit", "left")


class ImportProblem(Exception):
    """A problem the developer has to solve."""


def digest(data):
    return hashlib.sha256(data).hexdigest()


class Folder:
    """An unpacked copy of the pinned commit."""

    def __init__(self, path):
        self.path = path

    def tree(self):
        return {file.relative_to(self.path).as_posix() for file in self.path.rglob("*")
                if file.is_file() and ".git" not in file.relative_to(self.path).parts}

    def read(self, paths):
        return {path: (self.path / path).read_bytes() for path in paths}


class Checkout:
    """A git checkout. Only the pinned commit is read, never the working files."""

    def __init__(self, path, commit):
        self.path = path
        self.commit = commit

    def git(self, *arguments, given=None):
        result = subprocess.run(["git", "-C", str(self.path), *arguments], input=given, capture_output=True)
        if result.returncode != 0:
            message = result.stderr.decode(errors="replace").strip()
            raise ImportProblem(f"git {' '.join(arguments)}: {message}")
        return result.stdout

    def tree(self):
        return set(self.git("ls-tree", "-r", "-z", "--name-only", self.commit).decode().split("\0")) - {""}

    def read(self, paths):
        given = "".join(f"{self.commit}:{path}\n" for path in paths).encode()
        answer = self.git("cat-file", "--batch", given=given)
        contents, at = {}, 0
        for path in paths:
            end = answer.index(b"\n", at)
            header = answer[at:end].split(b" ")
            if len(header) != 3 or header[1] != b"blob":
                raise ImportProblem(f"{path} is not a file at {self.commit}")
            size = int(header[2])
            contents[path] = answer[end + 1:end + 1 + size]
            at = end + 2 + size
        return contents


def open_source(path, commit):
    path = pathlib.Path(path).resolve()
    if not path.is_dir():
        raise ImportProblem(f"{path} is not a folder")
    return Checkout(path, commit) if (path / ".git").exists() else Folder(path)


class Adapter:
    def __init__(self, folder):
        self.folder = pathlib.Path(folder).resolve()
        self.config_path = self.folder / "import.json"
        if not self.config_path.exists():
            raise ImportProblem(f"{self.config_path} does not exist")
        self.config = json.loads(self.config_path.read_text(encoding="utf-8"))
        for key in ("source", "commit"):
            if not self.config.get(key):
                raise ImportProblem(f"{self.config_path} has no \"{key}\"")

    def names(self, key):
        return self.config.get(key, [])

    @property
    def digests(self):
        return self.config.get("digests", {})

    @staticmethod
    def covers(name, path):
        return path.startswith(name) if name.endswith("/") else path == name

    def omitted(self, path):
        return any(self.covers(name, path) for name in self.names("omit"))

    def listed(self, tree):
        """The paths that import.json names."""
        found = set()
        for unit in self.names("units"):
            paths = {f"{root}/{unit}{suffix}" for root in self.names("roots") for suffix in UNIT_SUFFIXES} & tree
            if not paths:
                raise ImportProblem(f"the unit {unit} is not in {self.config['source']} at {self.config['commit']}")
            found |= paths
        for name in self.names("files"):
            paths = {path for path in tree if self.covers(name, path)}
            if not paths:
                raise ImportProblem(f"{name} is not in {self.config['source']} at {self.config['commit']}")
            found |= paths
        for name in self.names("omit"):
            if not any(self.covers(name, path) for path in tree):
                raise ImportProblem(f"{name} is omitted, and is not in {self.config['source']} at {self.config['commit']}")
        found = {path for path in found if not self.omitted(path)}
        for path in found:
            parts = pathlib.PurePosixPath(path).parts
            if parts[0] in ("bridge", "import.json") or ".." in parts or path.startswith("/"):
                raise ImportProblem(f"{path} would leave the place of the copies")
        return sorted(found)

    def altered(self):
        """The copies whose bytes are not the recorded ones, with the reason."""
        out = []
        for path, expected in self.digests.items():
            file = self.folder / path
            if not file.exists():
                out.append((path, "is missing"))
            elif digest(file.read_bytes()) != expected:
                out.append((path, "is edited"))
        return out

    def strangers(self):
        """Files beside the copies that are not copies."""
        tops = {pathlib.PurePosixPath(path).parts[0] for path in self.digests}
        out = []
        for top in sorted(tops):
            for file in (self.folder / top).rglob("*"):
                path = file.relative_to(self.folder).as_posix()
                if file.is_file() and file.name != ".DS_Store" and path not in self.digests:
                    out.append(path)
        return sorted(out)

    def write_config(self, digests):
        ordered = {key: self.config[key] for key in FIRST_KEYS if key in self.config}
        ordered.update({key: value for key, value in self.config.items() if key not in ordered and key != "digests"})
        ordered["digests"] = dict(sorted(digests.items()))
        self.config = ordered
        self.config_path.write_text(json.dumps(ordered, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    def run_import(self, source):
        edited = [path for path, why in self.altered() if why == "is edited"]
        if edited:
            raise ImportProblem("these copies were edited, and the import would lose the edits:\n  " + "\n  ".join(edited))
        source = open_source(source, self.config["commit"])
        contents = source.read(self.listed(source.tree()))
        for path, data in contents.items():
            file = self.folder / path
            if path not in self.digests and file.exists() and file.read_bytes() != data:
                raise ImportProblem(f"{path} exists and is not a copy")
        for path, data in contents.items():
            file = self.folder / path
            if not file.exists() or file.read_bytes() != data:
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(data)
        left = sorted(path for path in set(self.digests) - set(contents) if (self.folder / path).exists())
        self.write_config({path: digest(data) for path, data in contents.items()})
        print(f"{len(contents)} files from {self.config['source']} {self.config['commit']}")
        for path in left:
            print(f"no longer imported, and left in place: {path}")
        return 0

    def run_check(self, source):
        problems = [f"{path} {why}" for path, why in self.altered()]
        problems += [f"{path} is not a copy. The adapter's own files go into bridge/" for path in self.strangers()]
        if not self.digests:
            problems.append(f"{self.config_path} has no digests. Run `import` first")
        if source:
            source = open_source(source, self.config["commit"])
            listed = self.listed(source.tree())
            if set(listed) != set(self.digests):
                changed = sorted(set(listed) ^ set(self.digests))
                problems.append("import.json changed since the last import:\n  " + "\n  ".join(changed))
            for path, data in source.read(listed).items():
                file = self.folder / path
                if file.exists() and file.read_bytes() != data:
                    problems.append(f"{path} is not the file of {self.config['source']} {self.config['commit']}")
        for problem in problems:
            print(problem, file=sys.stderr)
        if problems:
            return 1
        print(f"{len(self.digests)} copies match" + ("" if source else " their digests"))
        return 0

    def run_status(self, source):
        source = open_source(source, self.config["commit"])
        tree = source.tree()
        listed = set(self.listed(tree))
        roots = tuple(root + "/" for root in self.names("roots"))
        reasons = self.config.get("left", {})
        rest = sorted(path for path in tree - listed if path.startswith(roots))
        print(f"{len(listed)} files taken, {len(rest)} files of {self.config['source']} {self.config['commit']} not taken")
        for path in rest:
            unit = path
            for root in roots:
                if path.startswith(root):
                    unit = path[len(root):].rsplit(".", 1)[0]
            reason = next((text for name, text in reasons.items() if name == unit or self.covers(name, path)
                           or (name.endswith("/") and unit.startswith(name))), None)
            print(f"  {path}" + (f": {reason}" if reason else ""))
        return 0


def main(arguments=None):
    parser = argparse.ArgumentParser(description="Copies the host-free files of a sibling library into an FxGrip adapter.")
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("import", "status"):
        command = commands.add_parser(name)
        command.add_argument("adapter", help="the adapter's folder")
        command.add_argument("source", help="a git checkout, or an unpacked copy of the pinned commit")
    command = commands.add_parser("check")
    command.add_argument("adapter", help="the adapter's folder")
    command.add_argument("--source", help="a git checkout, or an unpacked copy of the pinned commit")
    options = parser.parse_args(arguments)
    try:
        adapter = Adapter(options.adapter)
        if options.command == "import":
            return adapter.run_import(options.source)
        if options.command == "status":
            return adapter.run_status(options.source)
        return adapter.run_check(options.source)
    except (ImportProblem, OSError, json.JSONDecodeError) as problem:
        print(problem, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
