"""Enable ``python -m focus_blocker`` and the launchd daemon entry point."""

from .cli import main

if __name__ == "__main__":
    main()
