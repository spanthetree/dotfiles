<#
Prints, as PEM, the certificates above an HTTPS host's own (default github.com) that Windows trusts it through: any
intermediates, then the root. On a network with TLS inspection (work laptops), they are the company's or its proxy's,
which Windows has and WSL doesn't, so git, curl and apt fail in WSL. install.ps1 and linux/install.sh use this to
offer copying them into WSL. Fails if the chain doesn't end at a root in Windows' trusted root stores.
#>
param([string]$HostName = 'github.com')
$ErrorActionPreference = 'Stop'
$X509 = [Security.Cryptography.X509Certificates.X509Certificate2]

$stores = 'Cert:\LocalMachine\Root', 'Cert:\CurrentUser\Root', 'Cert:\LocalMachine\AuthRoot',
          'Cert:\LocalMachine\CA', 'Cert:\CurrentUser\CA'
function Find-Issuer($Cert) {   # the certificate that issued $Cert, from Windows' stores (roots and intermediates)
  foreach ($s in $stores) {
    Get-ChildItem $s -ErrorAction SilentlyContinue |
      Where-Object { $_.Subject -eq $Cert.Issuer -and $_.Thumbprint -ne $Cert.Thumbprint } | Select-Object -First 1
  }
}
function Test-TrustedRoot($Cert) {
  $Cert.Subject -eq $Cert.Issuer -and
    @('Cert:\LocalMachine\Root', 'Cert:\CurrentUser\Root', 'Cert:\LocalMachine\AuthRoot' |
      Where-Object { Test-Path (Join-Path $_ $Cert.Thumbprint) }).Count -gt 0
}

$tcp = [Net.Sockets.TcpClient]::new($HostName, 443)
try {
  # The chain as checked during the handshake: it includes the intermediates the server sent, which a chain built
  # afterwards from the server's certificate alone doesn't have. The handshake accepts anything; the chain is checked below.
  $seen = @{ certs = @() }
  $ssl = [Net.Security.SslStream]::new($tcp.GetStream(), $false, {
    param($sender, $cert, $chain, $errors)
    $seen.certs = @($chain.ChainElements | ForEach-Object { $X509::new($_.Certificate) })
    if (-not $seen.certs) { $seen.certs = @($X509::new($cert)) }
    $true
  })
  $ssl.AuthenticateAsClient($HostName)
} finally {
  $tcp.Dispose()
}

# Complete the chain from Windows' stores where the handshake's ended early (an intermediate neither sent nor cached)
$certs = [Collections.Generic.List[object]]::new()
$seen.certs | ForEach-Object { $certs.Add($_) }
while ($certs[$certs.Count - 1].Subject -ne $certs[$certs.Count - 1].Issuer -and $certs.Count -lt 10) {
  $issuer = @(Find-Issuer $certs[$certs.Count - 1])
  if (-not $issuer) { break }
  $certs.Add($X509::new($issuer[0]))
}
if (-not (Test-TrustedRoot $certs[$certs.Count - 1])) {
  throw "Windows doesn't trust ${HostName}'s certificate either: its chain ends at '$($certs[$certs.Count - 1].Subject)', issued by '$($certs[$certs.Count - 1].Issuer)'"
}
if ($certs.Count -lt 2) { throw "${HostName}'s own certificate is a trusted root: nothing to copy" }

for ($i = 1; $i -lt $certs.Count; $i++) {   # skip the host's own certificate
  '-----BEGIN CERTIFICATE-----'
  [Convert]::ToBase64String($certs[$i].RawData) -split '(.{64})' | Where-Object { $_ }
  '-----END CERTIFICATE-----'
}
