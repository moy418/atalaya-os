"""Entry point for the packaged Atalaya Viewer (PyInstaller) and for running from source."""
import sys

from atalaya_viewer.__main__ import main

if __name__ == "__main__":
    sys.exit(main())
