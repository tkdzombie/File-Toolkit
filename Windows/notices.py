"""Include redistributable component license texts from the build environment."""
from importlib.metadata import distribution
from pathlib import Path
import shutil
import sys

base = Path(sys.argv[1]) / "Notices"
base.mkdir(exist_ok=True)
shutil.copyfile(Path(sys.base_prefix)/"LICENSE.txt", base/"Python.txt")
for package in ["pypdf", "pypdfium2", "Pillow", "PySide6-Essentials", "shiboken6", "PyInstaller"]:
    dist = distribution(package)
    folder = base / f"{package}-{dist.version}"
    folder.mkdir(exist_ok=True)
    for file in dist.files or []:
        if any(token in file.name.lower() for token in ["license", "licence", "copying", "notice", "lgpl", "gpl-"]):
            if file.suffix not in {".py", ".pyc", ".dll", ".pyd", ".h", ".lib", ".exe"}:
                source = Path(dist.locate_file(file))
                if source.is_file():
                    shutil.copyfile(source, folder / (source.parent.name+"-"+source.name))
    print(package, len(list(folder.iterdir())), "notices")
