"""Include redistributable component license texts from the build environment."""

from importlib.metadata import distribution
from pathlib import Path
import shutil
import sys

base = Path(sys.argv[1]) / "Notices"
shutil.copytree(Path(__file__).parent / "Licenses", base, dirs_exist_ok=True)
shutil.copyfile(Path(sys.base_prefix) / "LICENSE.txt", base / "Python.txt")
for package in [
    d.metadata["Name"]
    for d in __import__("importlib.metadata").metadata.distributions()
    if d.metadata["Name"]
]:
    dist = distribution(package)
    folder = base / f"{package}-{dist.version}"
    folder.mkdir(exist_ok=True)
    for file in dist.files or []:
        if "licenses" in file.parts or any(
            token in file.name.lower()
            for token in ["license", "licence", "copying", "notice", "lgpl", "gpl-"]
        ):
            if file.suffix not in {".py", ".pyc", ".dll", ".pyd", ".h", ".lib", ".exe"}:
                source = Path(dist.locate_file(file))
                if source.is_file():
                    shutil.copyfile(
                        source, folder / (source.parent.name + "-" + source.name)
                    )
    count = len(list(folder.iterdir()))
    if package.lower() == "pypdfium2" and count < 5:
        raise ValueError("PDFium third-party notices were not found")
    if not count:
        folder.rmdir()
    else:
        print(package, count, "notices")
