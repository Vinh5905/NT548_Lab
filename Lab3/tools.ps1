#Requires -Version 7.2
$ErrorActionPreference = 'Stop'
$versions = Import-PowerShellDataFile "$PSScriptRoot/cluster/versions.psd1"
$bin = Join-Path $PSScriptRoot '../.local/lab3-tools'
New-Item -ItemType Directory -Force $bin | Out-Null
function Get-VerifiedTool($url, $checksumUrl, $name) {
    $file = Join-Path $bin $name
    Invoke-WebRequest $url -OutFile "$file.part"
    $sha = ((Invoke-RestMethod $checksumUrl).Trim() -split '\s+')[0]
    if ($sha -notmatch '^[a-f0-9]{64}$' -or (Get-FileHash "$file.part").Hash -ne $sha) {
        throw "Invalid checksum: $name"
    }
    Move-Item -LiteralPath "$file.part" -Destination $file -Force
}
$kind = "https://github.com/kubernetes-sigs/kind/releases/download/$($versions.Kind)/kind-windows-amd64"
Get-VerifiedTool $kind "$kind.sha256sum" 'kind.exe'
$helm = "https://get.helm.sh/helm-$($versions.Helm)-windows-amd64.zip"
Get-VerifiedTool $helm "$helm.sha256sum" 'helm.zip'
Expand-Archive "$bin/helm.zip" -DestinationPath $bin -Force
Copy-Item "$bin/windows-amd64/helm.exe" $bin -Force
$kubectl = 'https://dl.k8s.io/release/v1.32.2/bin/windows/amd64/kubectl.exe'
Get-VerifiedTool $kubectl "$kubectl.sha256" 'kubectl.exe'
& "$bin/kind.exe" version
& "$bin/helm.exe" version --short
& "$bin/kubectl.exe" version --client
