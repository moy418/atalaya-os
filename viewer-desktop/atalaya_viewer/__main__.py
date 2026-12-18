"""Run the Atalaya desktop viewer: python -m atalaya_viewer"""
import sys

from . import __version__


def main() -> int:
    if "--version" in sys.argv:
        print(__version__)
        return 0
    from .app import App
    return App().run()


if __name__ == "__main__":
    sys.exit(main())
