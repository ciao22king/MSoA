# Packaging

MSoA has no dependencies: bash 3.2 and the BSD userland on macOS, PowerShell on
Windows. Every package manager therefore only has to put the tree somewhere and
link one command, and that is what the two setup scripts do.

## setup.sh

    bash setup.sh --prefix DIR --no-model --no-path

It installs DIR/share/msoa and links DIR/bin/msoa. It never asks for sudo.
--no-model keeps a package install off the network. --uninstall removes exactly
what was installed.

## setup.ps1 and setup.bat

    powershell -ExecutionPolicy Bypass -File setup.ps1 -Silent -NoModel

Same shape on Windows, plus -Uninstall. setup.bat only finds a PowerShell.

## Homebrew

    brew install --HEAD ciao22king/msoa/msoa

The formula has a head stanza, so a tap works without a tag or a sha256.

## winget

See packaging/winget/README.md. Both routes wait for a tagged release, because
winget wants a fixed URL and its digest.
