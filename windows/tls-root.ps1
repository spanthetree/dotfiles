<#
Prints, as PEM, the root certificate that Windows trusts for an HTTPS host (default github.com). On a network with
TLS inspection (work laptops), that is the company's own root, which Windows has and WSL doesn't, so git, curl and
apt fail in WSL. install.ps1 and linux/install.sh use this to offer copying it into WSL. Fails if Windows doesn't
trust the host's certificate either.
#>
param([string]$HostName = 'github.com')
$ErrorActionPreference = 'Stop'
$tcp = [Net.Sockets.TcpClient]::new($HostName, 443)
try {
  # Accept any certificate for the handshake; the chain is checked against Windows' trusted roots right after
  $ssl = [Net.Security.SslStream]::new($tcp.GetStream(), $false, { $true })
  $ssl.AuthenticateAsClient($HostName)
  $chain = [Security.Cryptography.X509Certificates.X509Chain]::new()
  $chain.ChainPolicy.RevocationMode = 'NoCheck'   # inspection proxies' roots often have no reachable revocation list
  $ok = $chain.Build([Security.Cryptography.X509Certificates.X509Certificate2]$ssl.RemoteCertificate)
  $root = $chain.ChainElements[$chain.ChainElements.Count - 1].Certificate
  # Build can fail on details an inspection proxy's certificates get wrong (usages, constraints...). What counts
  # here is whether the chain ends at a root Windows trusts: one in a trusted root store (group policy included).
  if (-not $ok) {
    $stores = 'Cert:\LocalMachine\Root', 'Cert:\CurrentUser\Root', 'Cert:\LocalMachine\AuthRoot'
    $inStore = $stores | Where-Object { Test-Path (Join-Path $_ $root.Thumbprint) }
    if ($root.Subject -ne $root.Issuer -or -not $inStore) {
      $why = ($chain.ChainStatus | ForEach-Object { $_.Status }) -join ', '
      throw "Windows doesn't trust ${HostName}'s certificate either: its chain ends at '$($root.Subject)' ($why)"
    }
  }
  '-----BEGIN CERTIFICATE-----'
  [Convert]::ToBase64String($root.RawData) -split '(.{64})' | Where-Object { $_ }
  '-----END CERTIFICATE-----'
} finally {
  $tcp.Dispose()
}
