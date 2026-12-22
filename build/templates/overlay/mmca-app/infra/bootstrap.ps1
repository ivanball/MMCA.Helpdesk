<#
.SYNOPSIS
The one-time steps of the deploy recipe that need rights the deployment pipeline never holds.

.DESCRIPTION
The workflow signs in as a deploy principal that is Contributor on one resource group and nothing
more: it cannot create identities, grant roles or run T-SQL. This script is what a PERSON runs, signed
in to the Azure CLI (az login) with those rights, in two phases. infra/DEPLOYMENT.md has the order.

  -Phase Identity   Before the first workflow run. Registers the resource providers, creates the
                    resource group, the managed identity the apps run as, the SQL administrator
                    (an Entra group you become a member of, or you yourself: -SqlAdmin), and the
                    deploy principal GitHub signs in as (a second managed identity with a federated
                    credential for the production environment, Contributor on the resource group).
                    Prints the repository variables to set. Apart from the group, nothing here
                    writes to the directory, so Owner on the subscription or the resource group is
                    enough.

  -Phase Database   After the infrastructure-only workflow run created the resources. Grants the
                    roles on them (by role name) and creates the managed identity as a user of every
                    database. The SQL server is closed to the public network, so this opens it for
                    your own address only, runs the T-SQL, and always closes it again.

Both phases are safe to rerun: each step checks for its own result first. Rerun the database phase
after adding a module or anything else that gets a database of its own, once the infrastructure-only
run has created its database.

Needs the Azure CLI, and for the database phase the Go sqlcmd (winget install sqlcmd, or
https://aka.ms/go-sqlcmd), which signs in with your az login. The identity phase also needs the
GitHub CLI (gh), signed in, unless you pass -GitHubSubjectPrefix.

.PARAMETER Phase
Identity or Database.

.PARAMETER ResourceGroup
The resource group the app deploys into. The identity phase creates it when it does not exist.

.PARAMETER Location
The region, used only when the identity phase creates the resource group.

.PARAMETER GitHubRepository
owner/name of the repository whose workflow deploys (identity phase).

.PARAMETER GitHubSubjectPrefix
The start of the subject GitHub presents for this repository when it signs in (identity phase).
Leave it out and the script asks GitHub through the GitHub CLI (gh, signed in). A repository created
recently presents "repo:<owner>@<id>/<name>@<id>", an older one "repo:<owner>/<name>"; a credential
written for the wrong one is refused at sign-in with AADSTS700213.

.PARAMETER SqlAdmin
Who administers the SQL server (identity phase). Group, the default, creates an Entra group and
makes you a member: the right choice for a team, and it needs the right to create groups in the
directory. Me names you alone: for a directory where you cannot create a group (a guest account, or
a directory that reserves that to its administrators). Changing it later is one more identity phase and
one more deployment.

.PARAMETER OperatorIpAddress
Your own public IPv4 address, the only one the database phase lets reach the SQL server.

.EXAMPLE
pwsh infra/bootstrap.ps1 -Phase Identity -ResourceGroup myapp-rg -Location eastus2 -GitHubRepository me/myapp

.EXAMPLE
pwsh infra/bootstrap.ps1 -Phase Database -ResourceGroup myapp-rg -OperatorIpAddress 203.0.113.7
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Identity', 'Database')]
    [string] $Phase,

    [Parameter(Mandatory = $true)]
    [string] $ResourceGroup,

    [string] $Location,

    [ValidatePattern('^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$')]
    [string] $GitHubRepository,

    [string] $GitHubSubjectPrefix,

    [ValidateSet('Group', 'Me')]
    [string] $SqlAdmin = 'Group',

    [string] $OperatorIpAddress
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# Native exit codes are checked by Invoke-Az, which names the command that failed.
$PSNativeCommandUseErrorActionPreference = $false

function Invoke-Az {
    param([string[]] $Arguments)

    $output = & az @Arguments --only-show-errors
    if ($LASTEXITCODE -ne 0) { throw "az $($Arguments -join ' ') failed with exit code $LASTEXITCODE" }
    return $output
}

function Invoke-AzJson {
    param([string[]] $Arguments)

    $text = (Invoke-Az ($Arguments + @('-o', 'json'))) -join "`n"
    if (-not $text.Trim()) { return $null }
    return $text | ConvertFrom-Json
}

# A JSON body goes through a file: quoting JSON on a native command line differs per shell.
function Invoke-AzRestPut {
    param([string] $Url, [object] $Body)

    $file = New-TemporaryFile
    try {
        $Body | ConvertTo-Json -Depth 5 | Set-Content -Path $file -Encoding utf8NoBOM
        Invoke-Az @('rest', '--method', 'put', '--url', $Url, '--body', "@$file", '-o', 'none') | Out-Null
    } finally {
        Remove-Item $file -ErrorAction SilentlyContinue
    }
}

# Role grants by role NAME, resolved at the scope. Through the REST API rather than az role
# assignment, whose error reporting has varied between CLI releases. A principal created moments
# ago may not have replicated yet, so the write is retried for a while.
function Grant-Role {
    param([string] $PrincipalId, [string] $RoleName, [string] $Scope, [string] $What)

    # The query goes in --url-parameters, never in the URL: on Windows az is a .cmd file, and the
    # command shell cuts an argument at an ampersand.
    $definitions = Invoke-AzJson @('rest', '--method', 'get', '--url', "$Scope/providers/Microsoft.Authorization/roleDefinitions",
        '--url-parameters', "`$filter=roleName eq '$RoleName'", 'api-version=2022-04-01')
    $definition = @($definitions.value)[0]
    if (-not $definition) { throw "No role named '$RoleName' is visible at $Scope." }

    # The assignment's name is derived from what it grants, so writing it a second time is the same
    # write, not a conflict. The list of assignments lags behind a write, so it is read again
    # before every attempt: a rerun that follows closely still finds what the last run granted.
    $hash = [System.Security.Cryptography.MD5]::HashData([System.Text.Encoding]::UTF8.GetBytes("$Scope|$PrincipalId|$($definition.id)".ToLowerInvariant()))
    $body = @{ properties = @{ roleDefinitionId = $definition.id; principalId = $PrincipalId; principalType = 'ServicePrincipal' } }
    $url = "$Scope/providers/Microsoft.Authorization/roleAssignments/$([guid]::new($hash))?api-version=2022-04-01"
    for ($attempt = 1; ; $attempt++) {
        $assignments = Invoke-AzJson @('rest', '--method', 'get', '--url', "$Scope/providers/Microsoft.Authorization/roleAssignments",
            '--url-parameters', "`$filter=principalId eq '$PrincipalId'", 'api-version=2022-04-01')
        $held = @($assignments.value | Where-Object {
                $_.properties.roleDefinitionId -eq $definition.id -and $_.properties.scope -eq $Scope
            })
        if ($held) {
            Write-Host "  $(if ($attempt -eq 1) { 'already granted' } else { 'granted' }): $What"
            return
        }

        try {
            Invoke-AzRestPut -Url $url -Body $body
            Write-Host "  granted: $What"
            return
        } catch {
            # A principal created moments ago may not have replicated yet.
            if ($attempt -ge 8) { throw }
            Write-Host "  waiting before granting $RoleName again ($attempt)"
            Start-Sleep -Seconds 15
        }
    }
}

# ---- what this app is called --------------------------------------------------------------------
# Read from the parameter file beside this script, so the names below are the ones main.bicep uses.
$paramFile = Join-Path $PSScriptRoot 'main.bicepparam'
$appNameMatch = [regex]::Match((Get-Content $paramFile -Raw), "(?m)^param appName = '([A-Za-z0-9]+)'")
if (-not $appNameMatch.Success) { throw "No appName line in $paramFile." }
$prefix = $appNameMatch.Groups[1].Value.ToLowerInvariant()

# Keep these three in step with main.bicep (the identity) and DEPLOYMENT.md (all three).
$identityName = "$prefix-apps-identity"
$sqlAdminGroupName = "$prefix-sql-admins"
$deployIdentityName = "$prefix-github-deploy"

$account = Invoke-AzJson @('account', 'show')
Write-Host "Subscription $($account.name), resource group $ResourceGroup, app $prefix"

if ($Phase -eq 'Identity') {
    if (-not $GitHubRepository) { throw 'The identity phase needs -GitHubRepository owner/name.' }

    Write-Host "`n=== Resource providers ==="
    foreach ($namespace in @(
            'Microsoft.App', 'Microsoft.ContainerRegistry', 'Microsoft.OperationalInsights', 'Microsoft.Insights',
            'Microsoft.Network', 'Microsoft.Sql', 'Microsoft.KeyVault', 'Microsoft.Storage',
            'Microsoft.ManagedIdentity', 'Microsoft.Consumption')) {
        Invoke-Az @('provider', 'register', '--namespace', $namespace, '-o', 'none') | Out-Null
        Write-Host "  registered: $namespace"
    }
    # template:begin broker
    # The message broker's namespace.
    Invoke-Az @('provider', 'register', '--namespace', 'Microsoft.ServiceBus', '-o', 'none') | Out-Null
    Write-Host '  registered: Microsoft.ServiceBus'
    # template:end broker

    Write-Host "`n=== Resource group ==="
    if ((Invoke-Az @('group', 'exists', '-n', $ResourceGroup)) -eq 'true') {
        Write-Host "  already exists: $ResourceGroup"
    } else {
        if (-not $Location) { throw "Resource group $ResourceGroup does not exist; pass -Location to create it." }
        Invoke-Az @('group', 'create', '-n', $ResourceGroup, '-l', $Location, '-o', 'none') | Out-Null
        Write-Host "  created: $ResourceGroup in $Location"
    }
    $groupId = (Invoke-AzJson @('group', 'show', '-n', $ResourceGroup)).id

    Write-Host "`n=== The managed identity the apps run as ==="
    $identity = Invoke-AzJson @('identity', 'list', '-g', $ResourceGroup, '--query', "[?name=='$identityName'] | [0]")
    if ($identity) {
        Write-Host "  already exists: $identityName"
    } else {
        Invoke-Az @('identity', 'create', '-n', $identityName, '-g', $ResourceGroup, '-o', 'none') | Out-Null
        Write-Host "  created: $identityName"
    }

    if ($SqlAdmin -eq 'Me') {
        Write-Host "`n=== The SQL administrator: you ==="
        $me = Invoke-AzJson @('ad', 'signed-in-user', 'show')
        $sqlAdminName = $me.userPrincipalName
        $sqlAdminObjectId = $me.id
        $sqlAdminType = 'User'
        Write-Host "  $sqlAdminName"
    } else {
        Write-Host "`n=== The Entra group that administers SQL ==="
        $sqlAdminName = $sqlAdminGroupName
        $sqlAdminType = 'Group'
        $sqlAdminObjectId = Invoke-Az @('ad', 'group', 'list', '--display-name', $sqlAdminGroupName, '--query', '[0].id', '-o', 'tsv')
        if ($sqlAdminObjectId) {
            Write-Host "  already exists: $sqlAdminGroupName"
        } else {
            $sqlAdminObjectId = Invoke-Az @('ad', 'group', 'create', '--display-name', $sqlAdminGroupName, '--mail-nickname', $sqlAdminGroupName, '--query', 'id', '-o', 'tsv')
            Write-Host "  created: $sqlAdminGroupName"
        }

        $me = Invoke-Az @('ad', 'signed-in-user', 'show', '--query', 'id', '-o', 'tsv')
        if ((Invoke-Az @('ad', 'group', 'member', 'check', '--group', $sqlAdminObjectId, '--member-id', $me, '--query', 'value', '-o', 'tsv')) -eq 'true') {
            Write-Host '  you are already a member'
        } else {
            Invoke-Az @('ad', 'group', 'member', 'add', '--group', $sqlAdminObjectId, '--member-id', $me) | Out-Null
            Write-Host '  added you as a member'
        }
    }

    # A managed identity, not an app registration: it is a resource of the group, so creating it
    # needs no right in the directory, and deleting the resource group removes it.
    Write-Host "`n=== The deploy principal GitHub signs in as ==="
    $deployIdentity = Invoke-AzJson @('identity', 'list', '-g', $ResourceGroup, '--query', "[?name=='$deployIdentityName'] | [0]")
    if ($deployIdentity) {
        Write-Host "  already exists: $deployIdentityName"
    } else {
        $deployIdentity = Invoke-AzJson @('identity', 'create', '-n', $deployIdentityName, '-g', $ResourceGroup)
        Write-Host "  created: $deployIdentityName"
    }

    # Only a job that runs in the repository's production environment can sign in: the token's
    # subject names the environment, and every deploying job in deploy.yml declares it.
    # GitHub decides the form of the subject per repository (a recent repository carries the owner
    # and repository ids), so the prefix is read from GitHub, never built here.
    if (-not $GitHubSubjectPrefix) {
        $reported = $null
        if (Get-Command gh -ErrorAction SilentlyContinue) {
            $reported = & gh api "repos/$GitHubRepository/actions/oidc/customization/sub" --jq '.sub_claim_prefix' 2>$null
            if ($LASTEXITCODE -ne 0) { $reported = $null }
        }
        if (-not $reported) {
            throw "Could not read the sign-in subject of $GitHubRepository from GitHub. Sign in to the GitHub CLI (gh auth login) and rerun, or pass -GitHubSubjectPrefix with the sub_claim_prefix that 'gh api repos/$GitHubRepository/actions/oidc/customization/sub' reports."
        }
        $GitHubSubjectPrefix = "$reported".Trim()
    }
    $subject = "${GitHubSubjectPrefix}:environment:production"
    $credentials = @(Invoke-AzJson @('identity', 'federated-credential', 'list', '--identity-name', $deployIdentityName, '-g', $ResourceGroup))
    if (@($credentials | Where-Object { $_ -and $_.subject -eq $subject })) {
        Write-Host "  federated credential already exists: $subject"
    } else {
        Invoke-Az @('identity', 'federated-credential', 'create', '--name', 'github-production', '--identity-name', $deployIdentityName, '-g', $ResourceGroup,
            '--issuer', 'https://token.actions.githubusercontent.com', '--subject', $subject, '--audiences', 'api://AzureADTokenExchange', '-o', 'none') | Out-Null
        Write-Host "  federated credential created: $subject"
    }

    Grant-Role -PrincipalId $deployIdentity.principalId -RoleName 'Contributor' -Scope $groupId -What "deploy principal: Contributor on $ResourceGroup"

    Write-Host "`n=== Set these as variables of the repository's production environment ==="
    Write-Host "  AZURE_CLIENT_ID            $($deployIdentity.clientId)"
    Write-Host "  AZURE_TENANT_ID            $($account.tenantId)"
    Write-Host "  AZURE_SUBSCRIPTION_ID      $($account.id)"
    Write-Host "  AZURE_RESOURCE_GROUP       $ResourceGroup"
    Write-Host "  SQL_ADMIN_NAME             $sqlAdminName"
    Write-Host "  SQL_ADMIN_OBJECT_ID        $sqlAdminObjectId"
    Write-Host "  SQL_ADMIN_TYPE             $sqlAdminType"
    Write-Host "`nNext: run the Deploy workflow with deploy_apps off (infra/DEPLOYMENT.md, step 3)."
    return
}

# ---- Database phase -----------------------------------------------------------------------------
if (-not $OperatorIpAddress) { throw 'The database phase needs -OperatorIpAddress: your own public IPv4 address.' }
$parsedAddress = $null
if (-not [System.Net.IPAddress]::TryParse($OperatorIpAddress, [ref] $parsedAddress) -or
    $parsedAddress.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork -or
    $parsedAddress.Equals([System.Net.IPAddress]::Any)) {
    throw "-OperatorIpAddress '$OperatorIpAddress' is not one public IPv4 address."
}

# The legacy help: the Go sqlcmd lists the option there and not under --help.
$sqlcmdHelp = (& sqlcmd '-?' 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0 -or $sqlcmdHelp -notmatch 'authentication-method') {
    throw 'The database phase needs the Go sqlcmd (winget install sqlcmd, or https://aka.ms/go-sqlcmd) on PATH: the ODBC sqlcmd cannot sign in with your az login.'
}

$outputs = Invoke-AzJson @('deployment', 'group', 'show', '-g', $ResourceGroup, '-n', 'main', '--query', 'properties.outputs')
$foundation = Invoke-AzJson @('deployment', 'group', 'show', '-g', $ResourceGroup, '-n', 'foundation', '--query', 'properties.outputs')
if (-not $outputs -or -not $foundation) {
    throw "No completed 'main' and 'foundation' deployments in $ResourceGroup. Run the Deploy workflow with deploy_apps off first."
}

$sqlServer = $outputs.sqlServerName.value
$databases = @($outputs.databaseNames.value)
$identity = Invoke-AzJson @('identity', 'show', '-n', $identityName, '-g', $ResourceGroup)
$registryId = Invoke-Az @('acr', 'show', '-n', $foundation.acrName.value, '--query', 'id', '-o', 'tsv')
$vaultId = Invoke-Az @('keyvault', 'show', '-n', $outputs.keyVaultName.value, '--query', 'id', '-o', 'tsv')
$storageId = Invoke-Az @('storage', 'account', 'show', '-n', $outputs.storageAccountName.value, '-g', $ResourceGroup, '--query', 'id', '-o', 'tsv')
# template:begin broker
$serviceBusId = Invoke-Az @('servicebus', 'namespace', 'show', '-n', $outputs.serviceBusNamespaceName.value, '-g', $ResourceGroup, '--query', 'id', '-o', 'tsv')
# template:end broker

Write-Host "`n=== Role grants ==="
Grant-Role -PrincipalId $identity.principalId -RoleName 'AcrPull' -Scope $registryId -What 'apps: pull images'
Grant-Role -PrincipalId $identity.principalId -RoleName 'Key Vault Secrets User' -Scope $vaultId -What 'apps: read the runtime secrets'
Grant-Role -PrincipalId $identity.principalId -RoleName 'Storage Blob Data Contributor' -Scope $storageId -What 'apps: keep the key ring'
# template:begin broker
# Data Owner rather than Sender and Receiver: the API host creates its own topics and subscriptions
# at startup, which takes management rights. Granted here, before the first full run starts the app.
Grant-Role -PrincipalId $identity.principalId -RoleName 'Azure Service Bus Data Owner' -Scope $serviceBusId -What 'apps: publish and consume integration events'
# template:end broker
$deployPrincipalId = Invoke-Az @('identity', 'list', '-g', $ResourceGroup, '--query', "[?name=='$deployIdentityName'] | [0].principalId", '-o', 'tsv')
if (-not $deployPrincipalId) { throw "No managed identity named $deployIdentityName in $ResourceGroup. Run the identity phase first." }
Grant-Role -PrincipalId $deployPrincipalId -RoleName 'AcrPush' -Scope $registryId -What 'deploy principal: push images'

# The identity becomes a contained user of each database, named by its client id converted to a
# SID, so the server needs no directory lookup. db_ddladmin is there because the API host applies
# its own migrations at startup.
$sid = '0x' + ((([guid] $identity.clientId).ToByteArray() | ForEach-Object { $_.ToString('X2') }) -join '')
$userSql = @"
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'$identityName')
    CREATE USER [$identityName] WITH SID = $sid, TYPE = E;
ALTER ROLE db_datareader ADD MEMBER [$identityName];
ALTER ROLE db_datawriter ADD MEMBER [$identityName];
ALTER ROLE db_ddladmin ADD MEMBER [$identityName];
"@

$fqdn = Invoke-Az @('sql', 'server', 'show', '-g', $ResourceGroup, '-n', $sqlServer, '--query', 'fullyQualifiedDomainName', '-o', 'tsv')
$ruleName = 'bootstrap-operator'
$failures = [System.Collections.Generic.List[string]]::new()

Write-Host "`n=== Database users on $sqlServer (open for $OperatorIpAddress only, closed again after) ==="
try {
    Invoke-Az @('sql', 'server', 'update', '-g', $ResourceGroup, '-n', $sqlServer, '--enable-public-network', 'true', '-o', 'none') | Out-Null
    Invoke-Az @('sql', 'server', 'firewall-rule', 'create', '-g', $ResourceGroup, '-s', $sqlServer, '-n', $ruleName,
        '--start-ip-address', $OperatorIpAddress, '--end-ip-address', $OperatorIpAddress, '-o', 'none') | Out-Null

    foreach ($database in $databases) {
        # A new firewall rule takes a little while to apply, so the first attempts may be refused.
        for ($attempt = 1; ; $attempt++) {
            & sqlcmd -S "tcp:$fqdn,1433" -d $database --authentication-method ActiveDirectoryAzCli -b -Q $userSql
            if ($LASTEXITCODE -eq 0) { break }
            if ($attempt -ge 6) { throw "sqlcmd failed on $database with exit code $LASTEXITCODE. Are you the SQL administrator the identity phase named, or a member of that group?" }
            Start-Sleep -Seconds 15
        }
        Write-Host "  $identityName is a user of $database"
    }
} finally {
    # Always, whatever happened above: nothing but the private endpoint may reach the server.
    try {
        $rules = Invoke-Az @('sql', 'server', 'firewall-rule', 'list', '-g', $ResourceGroup, '-s', $sqlServer, '--query', "[?name=='$ruleName'] | length(@)", '-o', 'tsv')
        if ([int] $rules -gt 0) {
            Invoke-Az @('sql', 'server', 'firewall-rule', 'delete', '-g', $ResourceGroup, '-s', $sqlServer, '-n', $ruleName) | Out-Null
        }
    } catch {
        $failures.Add("delete the firewall rule '$ruleName': $_")
    }
    try {
        Invoke-Az @('sql', 'server', 'update', '-g', $ResourceGroup, '-n', $sqlServer, '--enable-public-network', 'false', '-o', 'none') | Out-Null
    } catch {
        $failures.Add("disable public network access: $_")
    }
    if ($failures.Count) {
        Write-Host "COULD NOT CLOSE $sqlServer AGAIN. Do it now in the portal or with az:" -ForegroundColor Red
        foreach ($failure in $failures) { Write-Host "  $failure" -ForegroundColor Red }
    } else {
        Write-Host "  $sqlServer is closed to the public network again"
    }
}

if ($failures.Count) { exit 1 }
Write-Host "`nNext: run the Deploy workflow with deploy_apps on (infra/DEPLOYMENT.md, step 5)."
