from importlib.metadata import distribution
from pathlib import Path
from shutil import copyfile
import sys


PACKAGES = ("cryptography", "cffi", "pycparser", "PySide6-Essentials", "shiboken6", "qrcode", "colorama", "pyinstaller")


def copy_notices(destination: Path) -> None:
    for name in PACKAGES:
        package = distribution(name)
        for file in package.files or ():
            if not any(part.lower().endswith(".dist-info") for part in file.parts):
                continue
            if "licenses" not in file.parts and not file.name.upper().startswith(("LICENSE", "COPYING", "NOTICE")):
                continue
            source = Path(package.locate_file(file))
            if source.is_file():
                target = destination / name / Path(*file.parts[1:])
                target.parent.mkdir(parents=True, exist_ok=True)
                copyfile(source, target)
    python_license = Path(sys.base_prefix) / "LICENSE.txt"
    if python_license.is_file():
        copyfile(python_license, destination / "Python-LICENSE.txt")


if __name__ == "__main__":
    copy_notices(Path(sys.argv[1]))
