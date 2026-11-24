param([Parameter(Mandatory)][ValidateSet('Prepare', 'Connect')] [string] $Phase)

$ErrorActionPreference = 'Stop'

function Invoke-GitHub {
    $result = & gh @args
    if ($LASTEXITCODE -ne 0) {
        throw 'GitHub setup failed. Check gh auth status and your fork permissions, then rerun azd up.'
    }
    $result
}

if ($env:CALDOVA_SKIP_GITHUB -eq 'true') {
    if ($Phase -eq 'Prepare' -and $env:AZURE_GITHUB_REPOSITORY) {
        throw 'This Azure environment is already linked to a fork. Use a new azd environment for local-only deployment.'
    }
    Write-Host 'GitHub setup skipped (CALDOVA_SKIP_GITHUB=true).'
    return
}

$origin = git remote get-url origin
if ($LASTEXITCODE -ne 0 -or $origin -notmatch '^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)(?<repo>[\w.-]+/[\w.-]+?)(?:\.git)?/?$') {
    throw 'Clone your GitHub.com fork with the fork as the origin remote.'
}

$repo = Invoke-GitHub repo view $Matches.repo --json 'nameWithOwner,isFork,viewerPermission,defaultBranchRef' | ConvertFrom-Json
if (-not $repo.isFork -or $repo.viewerPermission -ne 'ADMIN' -or $repo.defaultBranchRef.name -cne 'main') {
    throw 'Use a fork you administer with main as its default branch.'
}

$name = $repo.nameWithOwner
if ($env:AZURE_GITHUB_REPOSITORY -and $env:AZURE_GITHUB_REPOSITORY -cne $name) {
    throw "This Azure environment was prepared for $env:AZURE_GITHUB_REPOSITORY, not $name. Select a new azd environment."
}

$variables = Invoke-GitHub variable list --repo $name --json 'name,value' | ConvertFrom-Json
$current = $variables | Where-Object name -eq 'CALDOVA_DEPLOYMENT'
if ($current) {
    $previous = $current.value | ConvertFrom-Json
    if ($previous.resourceGroup -ine "rg-$env:AZURE_ENV_NAME" -or
        $previous.subscriptionId -ine $env:AZURE_SUBSCRIPTION_ID) {
        throw "The fork $name already deploys to another Azure environment. Use that environment or a different fork."
    }
}

if ($Phase -eq 'Prepare') {
    $oidc = Invoke-GitHub api "repos/$name/actions/oidc/customization/sub" | ConvertFrom-Json
    if ($oidc.use_default -ne $true -or [string]::IsNullOrWhiteSpace($oidc.sub_claim_prefix)) {
        throw 'This fork must use the default GitHub OIDC subject. Check its Actions OIDC settings or use another fork.'
    }

    azd env set AZURE_GITHUB_REPOSITORY $name -e $env:AZURE_ENV_NAME
    if ($LASTEXITCODE -ne 0) { throw 'Could not save the fork to the azd environment.' }
    azd env set AZURE_GITHUB_SUBJECT "$($oidc.sub_claim_prefix):ref:refs/heads/main" -e $env:AZURE_ENV_NAME
    if ($LASTEXITCODE -ne 0) { throw 'Could not save the GitHub identity subject to the azd environment.' }
    return
}

if (-not $env:AZURE_GITHUB_CLIENT_ID -or -not $env:SERVICE_WEB_ENDPOINT_URL) {
    throw 'Missing Azure deployment outputs. Run azd up before linking GitHub Actions.'
}

$deployment = @{
    clientId = $env:AZURE_GITHUB_CLIENT_ID
    tenantId = $env:AZURE_TENANT_ID
    subscriptionId = $env:AZURE_SUBSCRIPTION_ID
    resourceGroup = $env:AZURE_RESOURCE_GROUP
    appName = $env:AZURE_WEB_APP_NAME
    appUrl = $env:SERVICE_WEB_ENDPOINT_URL
} | ConvertTo-Json -Compress

$permissions = Invoke-GitHub api "repos/$name/actions/permissions" | ConvertFrom-Json
if (-not $permissions.enabled) {
    Invoke-GitHub api --method PUT "repos/$name/actions/permissions" -F enabled=true
}
Invoke-GitHub api --method PUT "repos/$name/actions/workflows/deploy.yml/enable"
Invoke-GitHub variable set CALDOVA_DEPLOYMENT --repo $name --body $deployment
Write-Host "GitHub Actions is linked to $name. A push to main deploys the app."
Write-Host "Lab ready. Next, create your Azure SRE Agent at https://sre.azure.com (see README step 2)."
