#Requires -Version 7.2
param(
    [Parameter(Mandatory,Position=0)]
    [ValidateSet('deploy','notify','status','check','normal','error','slow','down','restore','metrics','demo','remove')]
    [string]$Action,
    [ValidateRange(1,7200)][int]$Seconds = 180
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$bin = Join-Path $PSScriptRoot '../.local/lab3-tools'
$versions = Import-PowerShellDataFile "$PSScriptRoot/cluster/versions.psd1"
$oldConfig = $env:KUBECONFIG
$cfg = Join-Path $bin 'lab3.yaml'
$env:KUBECONFIG = $cfg

function Invoke-Tool($Tool) {
    & $Tool @args
    if ($LASTEXITCODE) { throw "$Tool exited with $LASTEXITCODE" }
}
function Invoke-Kube { Invoke-Tool "$bin/kubectl.exe" --context kind-lab3 @args }
function Invoke-Chart { Invoke-Tool "$bin/helm.exe" --kube-context kind-lab3 @args }
function Invoke-Kind { Invoke-Tool "$bin/kind.exe" @args }
function Save-LabSecret($Name, $Fields) {
    $data = @{}
    foreach ($key in $Fields.Keys) {
        $data[$key] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Fields[$key]))
    }
    $obj = @{apiVersion='v1';kind='Secret';metadata=@{name=$Name;namespace='monitoring'};data=$data}
    $obj | ConvertTo-Json -Depth 5 -Compress | & "$bin/kubectl.exe" --context kind-lab3 apply --server-side -f -
    if ($LASTEXITCODE) { throw "Failed to save $Name" }
}
function Set-Notifications {
    $from = Read-Host 'Gmail sender'
    $to = Read-Host 'Recipient email'
    foreach ($address in @($from,$to)) {
        if ($address -notmatch '^[a-z0-9._+%-]+@[a-z0-9.-]+\.[a-z]{2,}$') { throw 'Invalid email' }
    }
    $url = Read-Host 'Slack Incoming Webhook' -MaskInput
    if ($url -notmatch '^https://hooks\.slack\.com/services/[a-z0-9_/-]+$') { throw 'Invalid Slack webhook' }
    $smtp = (Read-Host 'Gmail App Password' -MaskInput) -replace '\s',''
    if (!$smtp) { throw 'Empty app password' }
    $yaml = (Get-Content monitoring/alertmanager.yaml -Raw).Replace('__FROM__',$from).Replace('__TO__',$to)
    Save-LabSecret lab3-notify @{webhook=$url;smtp=$smtp}
    Save-LabSecret lab3-alertmanager-config @{'alertmanager.yaml'=$yaml}
}
function Restore-Orders {
    Invoke-Kube -n lab3-app scale deployment/order-service --replicas=1
    Invoke-Kube -n lab3-app rollout status deployment/order-service --timeout=120s
}
function Show-Lab {
    Invoke-Chart list -A
    Invoke-Kube get nodes
    Invoke-Kube -n kube-system get daemonset cilium
    Invoke-Kube -n kube-system get svc cilium-ingress
    Invoke-Kube -n cert-manager get pods
    Invoke-Kube get 'ingressclass,clusterissuer'
    Invoke-Kube -n monitoring get 'ingress,certificate,pods,svc'
    Invoke-Kube -n lab3-app get 'deploy,pods,svc'
    Invoke-Kube -n monitoring get servicemonitor lab3-services
    Invoke-Kube -n monitoring get prometheusrule lab3-alerts
    Invoke-Kube -n monitoring get configmap -l grafana_dashboard=1
}
function Test-Lab {
    foreach ($name in 'grafana','prometheus','alertmanager') {
        $domain = "$name.lab3.test"
        $path = if ($name -eq 'grafana') {'api/health'} else {'-/ready'}
        Invoke-Tool curl.exe --noproxy '*' -kfsS --max-time 10 --resolve "${domain}:8443:127.0.0.1" "https://${domain}:8443/$path" -o NUL -w "$domain HTTP %{http_code}\n"
    }
    $api = 'https://prometheus.lab3.test:8443/api/v1'
    $opts = @('--noproxy','*','-kfsS','--max-time','15','--resolve','prometheus.lab3.test:8443:127.0.0.1')
    $targets = (Invoke-Tool curl.exe @opts "$api/targets" | ConvertFrom-Json).data.activeTargets
    $app = @($targets | Where-Object {$_.labels.namespace -eq 'lab3-app'})
    $app | Select-Object @{n='service';e={$_.labels.service}},health,scrapeUrl,lastError | Format-Table
    $rules = (Invoke-Tool curl.exe @opts "$api/rules" | ConvertFrom-Json).data.groups
    $alerts = @($rules | Where-Object name -eq lab3 | ForEach-Object {$_.rules})
    $alerts | Format-Table name,state,health
    $up = @($app | Where-Object health -eq 'up' | ForEach-Object {$_.labels.service} | Sort-Object -Unique)
    if (($up -join ',') -ne 'api-gateway,order-service,user-service' -or $alerts.Count -ne 3 -or ($alerts | Where-Object health -ne 'ok')) {
        throw 'Expected three healthy targets and rules. Retry after 60s or inspect Prometheus.'
    }
}
Push-Location $PSScriptRoot
try {
    if (!(Test-Path "$bin/kind.exe") -or !(Test-Path "$bin/kubectl.exe")) { throw 'Run ./tools.ps1 first' }
    if ($Action -eq 'deploy') {
        if ((Invoke-Tool docker info --format '{{.OSType}}') -ne 'linux') { throw 'Start Docker Desktop Linux containers' }
        if (@(Invoke-Kind get clusters) -notcontains 'lab3') {
            Invoke-Kind create cluster --name lab3 --config cluster/kind.yaml --kubeconfig $cfg
        } elseif (!(Test-Path $cfg)) { throw 'Existing lab3 cluster without local kubeconfig. Verify ownership before reuse.' }
        Invoke-Chart upgrade --install cilium cilium --repo https://helm.cilium.io --version $versions.Cilium -n kube-system -f cluster/cilium.yaml --wait --timeout 10m
        Invoke-Kube wait --for=condition=Ready node --all --timeout=180s
        Invoke-Chart upgrade --install cert-manager cert-manager --repo https://charts.jetstack.io --version $versions.CertManager -n cert-manager --create-namespace --set crds.enabled=true --wait --timeout 10m
        if (!(Invoke-Kube get ns monitoring --ignore-not-found -o name)) { Invoke-Kube create ns monitoring }
        if (!(Invoke-Kube -n monitoring get secret lab3-grafana-admin --ignore-not-found -o name)) {
            $password = Read-Host 'Choose Grafana admin password' -MaskInput
            if ($password.Length -lt 10) { throw 'Use at least 10 characters' }
            Save-LabSecret lab3-grafana-admin @{'admin-user'='admin';'admin-password'=$password}
        }
        if (!(Invoke-Kube -n monitoring get secret lab3-alertmanager-config --ignore-not-found -o name)) { Set-Notifications }
        Invoke-Chart upgrade --install monitoring kube-prometheus-stack --repo https://prometheus-community.github.io/helm-charts --version $versions.Monitoring -n monitoring -f cluster/values.yaml --wait --timeout 15m
        Invoke-Kube apply -f cluster/https.yaml
        Invoke-Tool docker build -f app/Dockerfile --tag lab3-app:local ..
        Invoke-Kind load docker-image lab3-app:local --name lab3
        Invoke-Kube apply -f cluster/app.yaml
        Invoke-Kube -n lab3-app rollout restart deployment
        Invoke-Kube -n lab3-app rollout status deployment --timeout=180s
        Invoke-Kube apply -f monitoring/monitor.yaml
        Invoke-Kube apply -k monitoring/dashboards
        Invoke-Kube -n monitoring wait --for=condition=Ready certificate/lab3-tls --timeout=180s
        Invoke-Kube -n monitoring rollout status statefulset/prometheus-lab3-prometheus --timeout=300s
        Invoke-Kube -n monitoring rollout status statefulset/alertmanager-lab3-alertmanager --timeout=300s
        Show-Lab
        Write-Host 'Run ./lab.ps1 demo, then ./lab.ps1 normal in a second terminal. Check after 60s.'
    } elseif (!(Test-Path $cfg)) { throw 'Run ./lab.ps1 deploy first' }
    else {
        switch ($Action) {
            'notify' { Set-Notifications }
            'status' { Show-Lab }
            'check' { Test-Lab }
            'restore' { Restore-Orders }
            'down' {
                try {
                    Invoke-Kube -n lab3-app scale deployment/order-service --replicas=0
                    Start-Sleep -Seconds $Seconds
                } finally { Restore-Orders }
            }
            'remove' {
                if ((Read-Host 'Delete lab3 cluster and all its data? Type lab3') -ceq 'lab3') {
                    Invoke-Kind delete cluster --name lab3 --kubeconfig $cfg
                }
            }
            default { Invoke-Kube -n lab3-app exec deploy/api-gateway '--' python -u traffic.py $Action $Seconds }
        }
    }
} finally {
    Pop-Location
    $env:KUBECONFIG = $oldConfig
}
