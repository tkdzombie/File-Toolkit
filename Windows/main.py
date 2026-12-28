import sys
from pathlib import Path

from ui import Toolkit, create_app
from quickwheel import auto_tool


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
