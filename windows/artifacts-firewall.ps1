# Lets other machines reach the artifacts server in WSL (linux/artifacts, port 8765). With mirrored networking,
# WSL's inbound traffic goes through the Hyper-V firewall, which blocks it by default. Private networks only.
# Needs an elevated shell: linux/install.sh runs it with -Verb RunAs. -Remove takes the rule out (--uninstall).
param([switch]$Remove)
$ErrorActionPreference = 'Stop'
$name = 'dotfiles-artifacts'
Remove-NetFirewallHyperVRule -Name $name -ErrorAction SilentlyContinue
if (-not $Remove) {
  New-NetFirewallHyperVRule -Name $name -DisplayName 'dotfiles: artifacts server in WSL (port 8765)' -Direction Inbound `
    -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' -Protocol TCP -LocalPorts 8765 -Action Allow -Profiles Private | Out-Null
}
