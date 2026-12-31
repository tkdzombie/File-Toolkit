if __name__ == "__main__":
    # PyInstaller must route a Word worker before importing Qt or starting the UI.
    import multiprocessing

    multiprocessing.freeze_support()

import sys
from pathlib import Path

from quickwheel import auto_tool
from ui import Toolkit, create_app


def main():
    app = create_app()
    if sys.argv[1:] == ["--self-test"]:
        from checks import run

        return run(app)
    window = Toolkit()
    files = [Path(f).absolute() for f in sys.argv[1:]]
    if files:
        window.start(files, auto_tool(files))
    window.show()
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
