$ErrorActionPreference = 'Stop'

$env:CALDOVA_SKIP_GITHUB = ''
$env:AZURE_ENV_NAME = 'caldova-test'
$env:AZURE_SUBSCRIPTION_ID = 'subscription'
$env:AZURE_TENANT_ID = 'tenant'
$env:AZURE_RESOURCE_GROUP = 'rg-caldova-test'
$env:AZURE_WEB_APP_NAME = 'test-web'
$env:AZURE_GITHUB_CLIENT_ID = 'client'
$env:SERVICE_WEB_ENDPOINT_URL = 'https://example.test'
$env:AZURE_SRE_AGENT_URL = 'https://sre.example.test'
$env:AZURE_GITHUB_REPOSITORY = ''

function git {
    if (($args -join ' ') -ne 'remote get-url origin') { throw "Unexpected git arguments: $args" }
    $global:LASTEXITCODE = 0
    'https://github.com/example/test-fork.git'
}

function gh {
    $global:LASTEXITCODE = 0
    if ($args[0] -eq 'repo' -and $args[1] -eq 'view') {
        if ($args.Count -ne 5 -or $args[4] -isnot [string] -or
            $args[4] -cne 'nameWithOwner,isFork,viewerPermission,defaultBranchRef') {
            throw 'The gh repo view JSON fields must be passed as one argument.'
        }
        return '{"nameWithOwner":"example/test-fork","isFork":true,"viewerPermission":"ADMIN","defaultBranchRef":{"name":"main"}}'
    }
    if ($args[0] -eq 'variable' -and $args[1] -eq 'list') {
        if ($args.Count -ne 6 -or $args[5] -isnot [string] -or $args[5] -cne 'name,value') {
            throw 'The gh variable list JSON fields must be passed as one argument.'
        }
        return '[]'
    }
    if ($args[0] -eq 'api' -and $args[1] -eq 'repos/example/test-fork/actions/oidc/customization/sub') {
        return $global:oidc | ConvertTo-Json -Compress
    }
    if ($args[0] -eq 'api' -and $args[1] -eq 'repos/example/test-fork/actions/permissions') {
        return '{"enabled":false}'
    }
    if ($args[0] -eq 'api' -and $args[1] -eq '--method' -and $args[2] -eq 'PUT' -and
        $args[3] -eq 'repos/example/test-fork/actions/permissions' -and
        $args[4] -eq '-F' -and $args[5] -eq 'enabled=true') {
        $global:actionsEnabled = $true
        return
    }
    if ($args[0] -eq 'api' -and $args[1] -eq '--method' -and $args[2] -eq 'PUT' -and
        $args[3] -eq 'repos/example/test-fork/actions/workflows/deploy.yml/enable') {
        $global:workflowEnabled = $true
        return
    }
    if ($args[0] -eq 'variable' -and $args[1] -eq 'set' -and $args[2] -eq 'CALDOVA_DEPLOYMENT') {
        $global:deployment = $args[6] | ConvertFrom-Json
        return
    }
    throw "Unexpected gh arguments: $args"
}

function azd {
    if ($args.Count -ne 6 -or $args[0] -ne 'env' -or $args[1] -ne 'set' -or
        $args[2] -notin @('AZURE_GITHUB_REPOSITORY', 'AZURE_GITHUB_SUBJECT') -or
        $args[4] -ne '-e' -or $args[5] -ne 'caldova-test') {
        throw "Unexpected azd arguments: $args"
    }
    $global:LASTEXITCODE = 0
    $global:savedValues[$args[2]] = $args[3]
}

$hook = Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts\configure-fork.ps1'
foreach ($prefix in @('repo:example/test-fork', 'repo:example@1/test-fork@2')) {
    $global:oidc = @{ use_default = $true; sub_claim_prefix = $prefix }
    $global:savedValues = @{}
    & $hook -Phase Prepare
    if ($global:savedValues.AZURE_GITHUB_REPOSITORY -cne 'example/test-fork' -or
        $global:savedValues.AZURE_GITHUB_SUBJECT -cne "${prefix}:ref:refs/heads/main") {
        throw 'The fork or its branch-restricted OIDC subject was not saved correctly.'
    }
}

foreach ($oidc in @(
    @{ use_default = $false; sub_claim_prefix = 'repo:example/test-fork' },
    @{ use_default = $true; sub_claim_prefix = '' }
)) {
    $global:oidc = $oidc
    $global:savedValues = @{}
    $rejected = $false
    try { & $hook -Phase Prepare } catch {
        if ($_.Exception.Message -notlike '*default GitHub OIDC subject*') { throw }
        $rejected = $true
    }
    if (-not $rejected -or $global:savedValues.Count -ne 0) {
        throw 'An unsupported OIDC configuration was not rejected before saving.'
    }
}

$env:AZURE_GITHUB_REPOSITORY = 'example/test-fork'
& $hook -Phase Connect
if (-not $global:actionsEnabled -or -not $global:workflowEnabled -or $global:deployment.resourceGroup -ne 'rg-caldova-test' -or
    $global:deployment.appUrl -ne 'https://example.test') {
    throw 'The fork deployment was not configured correctly.'
}

Write-Host 'Fork setup tests passed.'
