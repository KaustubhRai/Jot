#!/bin/bash
# One command: build Jot, install it to /Applications, and launch it.
exec "$(dirname "$0")/build.sh" --install
