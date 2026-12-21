#!/usr/bin/env python3
"""The independent fork uses manual updates; never install upstream OTA assets."""
import sys

if __name__ == "__main__":
    print("Automatic updates are disabled in the GodOfSun fork.")
    print("Back up your data and install a full package manually from:")
    print("https://github.com/GodOfSun/scrappy/releases")
    sys.exit(1)
