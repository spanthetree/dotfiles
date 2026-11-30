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
  if (-not $chain.Build([Security.Cryptography.X509Certificates.X509Certificate2]$ssl.RemoteCertificate)) {
    throw "Windows doesn't trust $HostName's certificate either"
  }
  $root = $chain.ChainElements[$chain.ChainElements.Count - 1].Certificate
  '-----BEGIN CERTIFICATE-----'
  [Convert]::ToBase64String($root.RawData) -split '(.{64})' | Where-Object { $_ }
  '-----END CERTIFICATE-----'
} finally {
  $tcp.Dispose()
}
