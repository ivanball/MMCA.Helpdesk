<#
.SYNOPSIS
Integration canary: generate the template with its integration tier, add a second module, and run
the integration tests of the two-module app against a real SQL Server.

.DESCRIPTION
smoke.ps1 BUILDS the integration tier of a generated app and never runs it: that run needs a server,
and the smoke run has to stay fast and Docker-free. The seed's own integration job does run, but on
the seed, which has one module. So nothing else proves the shape most real applications have within
a day of scaffolding: a generated app with TWO modules, each with a database of its own, booted by
the integration fixture against a real server.

Two modules is where the single-module run cannot reach:

  1. The fixture gives every data source its own database (UseDatabasePerDataSource), so the second
     module's source is created, pointed at and migrated beside the first one's.
  2. The API host boots with two migrations assemblies and applies both at startup. A module whose
     first migration is missing or does not apply fails the boot, and every test with it.
  3. The settings build/add-module.ps1 wrote (one data source per module, the outbox pin) are read by
     a real host rather than parsed by an assertion.

The app is generated WITH sign-in (--sign-in), so the tier that runs is the signed one: the Identity
module's database migrated beside the two business modules', the sign-in round trip, an unsigned
call refused and a signed one served. smoke.ps1 compiles the unsigned tier (Contoso.Support) and
never runs either.

It is also generated WITHOUT tenancy (--no-tenancy), the shape no other run boots: every module's
rows shared by everyone, a first administrator with no tenant, an email unique on its own. Like
every shape option that drops the shipped migrations, so the first migrations of the first module
and of the Identity module are created here, with the command the generated README gives, before
the build; the tree is swept for every trace of tenancy before any migration exists, because the
framework's own tables carry a tenant column in any app's migrations.

It also takes live messages (--notifications), so the option's tenant-free text is compiled and
tested here (smoke.ps1 only generates that shape), and the run on SQL Server boots an API host that
serves the notification hub.

What it does NOT prove: a second fixture class. add-module.ps1 adds no integration test for the
module it wires, so the run holds the one fixture the scaffold ships.

It is deliberately not a fourth case inside smoke.ps1, for the reason canary-postgresql.ps1 gives.

.PARAMETER WorkPath
Scratch directory for the generated solution. Defaults to a temp folder. Keep it short: the
generated tree nests deeply and a long path pushes the obj paths past MAX_PATH.

.PARAMETER SqlBase
A SQL Server connection string WITHOUT a database (server, credentials, TrustServerCertificate),
the value the generated fixture reads from its environment variable and appends a throwaway
database name to. When present the integration tests RUN against it; when absent everything up to
and including the Release build of the integration tier still runs and the test step is skipped,
so the script is runnable on a workstation with no server.
#>
[CmdletBinding()]
param(
    [string] $WorkPath,
    [string] $SqlBase
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$artifacts = Join-Path $repoRoot 'artifacts'

# Deliberately shares no substring with the seed's own names, exactly as smoke.ps1's cases do.
$appName = 'Contoso.Yard'
$moduleName = 'Loads'
$aggregateName = 'Load'
$secondModule = 'Hauls'
$secondAggregate = 'Haul'

if (-not $WorkPath) {
    $WorkPath = Join-Path ([IO.Path]::GetTempPath()) 'mmca-it'
}
if (Test-Path $WorkPath) { Remove-Item -Recurse -Force $WorkPath }
New-Item -ItemType Directory -Path $WorkPath -Force | Out-Null
$WorkPath = (Get-Item $WorkPath).FullName

function Invoke-Step {
    param([string] $Name, [scriptblock] $Body)

    Write-Host ""
    Write-Host "=== Integration canary: $Name ===" -ForegroundColor Cyan
    & $Body
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) {
        throw "$Name failed with exit code $LASTEXITCODE"
    }
}

# ---- tenancy off: the same contract smoke.ps1 checks, on the shape that runs ---------------------
# The names of tenancy, the word tenant among them, matched case-insensitively in every generated file
# and path; Tenancy with a capital T (a settings section or a C# identifier) case-sensitively.
$tenancyNames = @(
    'ITenantEntity', 'TenantId', 'AddMultiTenancy', 'BrowserHostTenants', 'AddTenantFromBrowserHost',
    'X-Tenant-Id', 'tenant_id', 'acme', 'globex', 'dedicatedTenants', 'generatedAddressTenant',
    'customDomainTenants', 'firstAdministratorTenant', 'FirstAdministrator__Tenant', 'tenant'
)
# The Entra directory the deploy recipe signs in to, which Azure spells tenant: these exact spellings,
# in the six recipe files only, are taken out of a line before it is read (as in smoke.ps1).
$deployRecipeFiles = @(
    'infra/foundation.bicep', 'infra/main.bicep', 'infra/main.bicepparam', 'infra/bootstrap.ps1',
    'infra/DEPLOYMENT.md', '.github/workflows/deploy.yml'
)
$azureDirectorySpellings = @(
    'tenant-id: ${{ vars.AZURE_TENANT_ID }}'
    'tenantId: subscription().tenantId'
    '$($account.tenantId)'
    'AZURE_TENANT_ID'
)

# The first line of each file that names tenancy, and every path that does, under the given roots.
function Find-TenancyResidue {
    param([string] $AppRoot, [string[]] $Roots)

    $named = '(?i)' + (($tenancyNames | ForEach-Object { [regex]::Escape($_) }) -join '|')
    $recipe = @($deployRecipeFiles | ForEach-Object { [IO.Path]::GetFullPath((Join-Path $AppRoot $_)) })
    foreach ($root in $Roots) {
        if (-not (Test-Path $root)) { "no $root to read, so the sweep would pass having read nothing"; continue }
        $items = @(Get-ChildItem -Path $root -Recurse -Force | Where-Object { $_.FullName -notmatch '[\\/](bin|obj)([\\/]|$)' })
        if ($items.Count -lt 10) { "only $($items.Count) item(s) under $root, so the sweep would pass having read almost nothing" }
        foreach ($item in $items) {
            $relative = $item.FullName.Substring($AppRoot.Length)
            if ($relative -match '(?i)tenan') { "path $relative names tenancy" }
            if ($item.PSIsContainer) { continue }

            $isRecipe = $recipe -contains [IO.Path]::GetFullPath($item.FullName)
            $lines = [IO.File]::ReadAllLines($item.FullName)
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $line = $lines[$i]
                if ($isRecipe) { foreach ($spelling in $azureDirectorySpellings) { $line = $line.Replace($spelling, '') } }
                $hit = [regex]::Match($line, $named)
                if (-not $hit.Success) { $hit = [regex]::Match($line, 'Tenancy') }
                if ($hit.Success) {
                    "$relative line $($i + 1) names $($hit.Value): $($lines[$i].Trim())"
                    break
                }
            }
        }
    }
}

# The `dotnet ef migrations add` commands the generated README gives, one line each.
function Get-ReadmeMigrationCommands {
    param([string] $AppRoot)

    $readme = Join-Path $AppRoot 'README.md'
    if (-not (Test-Path $readme)) { return @() }
    $joined = (Get-Content $readme -Raw) -replace '\\\r?\n\s*', ' '
    @([regex]::Matches($joined, '(?m)^[ \t]*dotnet ef migrations add [^\r\n]+') | ForEach-Object { $_.Value.Trim() })
}

# N7: the first administrator needs no tenant, and an account's email is unique on its own.
function Get-FirstAdministratorTenancyProblems {
    param([string] $AppRoot, [string] $AppName)

    $problems = @()
    $configuration = Join-Path $AppRoot "Source/Modules/Identity/$AppName.Identity.Infrastructure/Persistence/EntityConfiguration/UserConfiguration.cs"
    if (-not (Test-Path $configuration)) {
        $problems += "no UserConfiguration.cs at $configuration to read the account's email index from"
    } else {
        $text = Get-Content $configuration -Raw
        if ($text -notmatch 'HasIndex\(\s*(\w+)\s*=>\s*\1\.Email\s*\)\s*\.IsUnique\(\s*\)') {
            $problems += 'UserConfiguration.cs does not make the email unique on its own (HasIndex(p => p.Email).IsUnique())'
        }
        if ($text -match 'HasIndex\(\s*\w+\s*=>\s*new\s*\{[^}]*\bEmail\b') {
            $problems += 'UserConfiguration.cs still indexes the email together with another column'
        }
    }
    foreach ($relative in @("Source/Hosting/$AppName.AppHost/Program.cs") + $deployRecipeFiles) {
        $full = Join-Path $AppRoot $relative
        if (-not (Test-Path $full)) { $problems += "no $relative"; continue }
        $hit = Select-String -Path $full -Pattern 'FirstAdministrator__Tenant|firstAdministratorTenant' -List
        if ($hit) { $problems += "$relative line $($hit.LineNumber) names $($hit.Matches[0].Value)" }
    }
    $settingsFiles = @(Get-ChildItem -Path (Join-Path $AppRoot 'Source/Hosts') -Recurse -File -Filter 'appsettings*.json' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' })
    if (-not $settingsFiles) { $problems += 'no appsettings*.json under Source/Hosts' }
    foreach ($settingsFile in $settingsFiles) {
        $settings = Get-Content $settingsFile.FullName -Raw | ConvertFrom-Json
        $section = if ($settings.PSObject.Properties['FirstAdministrator']) { $settings.FirstAdministrator } else { $null }
        if ($null -ne $section -and $section.PSObject.Properties['Tenant']) {
            $problems += "$($settingsFile.FullName.Substring($AppRoot.Length)) sets FirstAdministrator:Tenant"
        }
    }
    $problems
}

Invoke-Step 'Stage' { & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'stage.ps1') -Clean }

Invoke-Step 'Pack' {
    Get-ChildItem -Path $artifacts -Filter '*.nupkg' -ErrorAction SilentlyContinue | Remove-Item -Force
    dotnet pack (Join-Path $PSScriptRoot 'MMCA.Templates.csproj') -o $artifacts
}

Invoke-Step 'Install' {
    # Installing the same package repeatedly leaves duplicate entries (see smoke.ps1).
    while ((dotnet new uninstall 2>&1) -match 'MMCA\.Templates') {
        dotnet new uninstall MMCA.Templates | Out-Null
    }
    $nupkg = Get-ChildItem -Path $artifacts -Filter 'MMCA.Templates.*.nupkg' | Select-Object -First 1
    if (-not $nupkg) { throw "Pack produced no MMCA.Templates nupkg in $artifacts" }
    dotnet new install $nupkg.FullName
}

Invoke-Step "Generate $appName (integration tier, sign-in, no tenancy, live messages)" {
    Push-Location $WorkPath
    try {
        dotnet new mmca-app -n $appName --module $moduleName --aggregate $aggregateName --integration-tests --sign-in --no-tenancy --notifications --no-restore
    } finally {
        Pop-Location
    }
}

$appRoot = Join-Path $WorkPath $appName
$integrationSlnx = Join-Path $appRoot "$appName.Integration.slnx"
if (-not (Test-Path $integrationSlnx)) { throw "Generated no $appName.Integration.slnx under $appRoot" }

# The two modules whose first migration the scaffold leaves to the reader, and their projects.
$firstMigrationProjects = [ordered]@{}
foreach ($module in $moduleName, 'Identity') {
    $firstMigrationProjects[$module] = "Source/Hosting/$appName.Migrations.SqlServer.$module"
}

# Before any migration exists: once dotnet ef has run, the framework's own tables (outbox, inbox and
# the rest) carry a tenant column in every app, which is provider output and not the scaffold's.
Invoke-Step "No tenancy in $appName, and no shipped migration" {
    $problems = @(Find-TenancyResidue -AppRoot $appRoot -Roots @($appRoot))
    if ($problems.Count -gt 15) { $problems = @($problems | Select-Object -First 15) + "... and more" }
    $problems += @(Get-FirstAdministratorTenancyProblems -AppRoot $appRoot -AppName $appName)
    $commands = @(Get-ReadmeMigrationCommands -AppRoot $appRoot)
    foreach ($module in $firstMigrationProjects.Keys) {
        $project = $firstMigrationProjects[$module]
        $shipped = @(Get-ChildItem -Path (Join-Path $appRoot "$project/Migrations") -File -Filter '*.cs' -ErrorAction SilentlyContinue)
        if ($shipped) { $problems += "$project ships $($shipped.Count) migration file(s) (e.g. $($shipped[0].Name)), which describe a schema with a tenant column" }
        if (-not @($commands | Where-Object { $_ -match ('--project\s+' + [regex]::Escape($project) + '(\s|$)') })) {
            $problems += "README.md gives no 'dotnet ef migrations add' command for $project"
        }
    }
    if ($problems) {
        throw "$appName was generated with --no-tenancy but:`n  $($problems -join "`n  ")"
    }
    Write-Host "  no tenancy in any file or path, a first administrator with no tenant, no shipped migration for $($firstMigrationProjects.Keys -join ' or ')"
}

# dotnet-ef is a global tool, not part of the SDK. Without it the first migrations below cannot be
# created and add-module.ps1 prints the second module's command instead of running it, so a module
# would reach the server with no schema: the very thing this run exists to exercise. So its absence
# stops the run rather than thinning it.
dotnet ef --version 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "The dotnet-ef tool is not installed. This run needs it for the first migrations of $moduleName, Identity and the second module: dotnet tool install --global dotnet-ef"
}
$global:LASTEXITCODE = 0

# What the README tells the reader to do before the first run, done the way it says. The app was
# generated with --no-restore and dotnet ef does not restore (NETSDK1004), so the solution is
# restored first, as a first build would have.
Invoke-Step "First migrations of $($firstMigrationProjects.Keys -join ' and '), with the README's command" {
    dotnet restore (Join-Path $appRoot "$appName.slnx")
    if ($LASTEXITCODE -ne 0) { throw "dotnet restore of $appName.slnx failed with exit code $LASTEXITCODE" }
    $commands = @(Get-ReadmeMigrationCommands -AppRoot $appRoot)
    foreach ($module in $firstMigrationProjects.Keys) {
        $project = $firstMigrationProjects[$module]
        $command = @($commands | Where-Object { $_ -match ('--project\s+' + [regex]::Escape($project) + '(\s|$)') }) | Select-Object -First 1
        if (-not $command) { throw "README.md gives no 'dotnet ef migrations add' command for $project." }
        $words = @($command -split '\s+' | Where-Object { $_ })
        if ($words[0] -ne 'dotnet') { throw "The README's command for $project does not start with dotnet: $command" }
        Write-Host "  $command"
        Push-Location $appRoot
        try {
            & dotnet @($words[1..($words.Count - 1)])
            if ($LASTEXITCODE -ne 0) { throw "The README's command for $project failed with exit code $LASTEXITCODE" }
        } finally {
            Pop-Location
        }
        $created = @(Get-ChildItem -Path (Join-Path $appRoot "$project/Migrations") -File -Filter '*.cs' -ErrorAction SilentlyContinue)
        if ($created.Count -eq 0) { throw "The README's command for $project created no migration." }
    }
}

Invoke-Step "Add module $secondModule via build/add-module.ps1" {
    Push-Location $appRoot
    try {
        pwsh -NoProfile -File (Join-Path $appRoot 'build/add-module.ps1') -Name $secondModule -Aggregate $secondAggregate
        if ($LASTEXITCODE -ne 0) { throw "build/add-module.ps1 failed with exit code $LASTEXITCODE" }
    } finally {
        Pop-Location
    }
}

# N5: add-module.ps1 is told nothing about tenancy, and the module it adds follows the solution.
# Its own two trees only: its migrations project now holds provider output (see above).
Invoke-Step "$secondModule follows the solution: no tenancy" {
    $problems = @(Find-TenancyResidue -AppRoot $appRoot -Roots @(
            (Join-Path $appRoot "Source/Modules/$secondModule"),
            (Join-Path $appRoot "Tests/Modules/$secondModule")))
    if ($problems) {
        throw "$secondModule, added to an app without tenancy, names it:`n  $(($problems | Select-Object -First 15) -join "`n  ")"
    }
    Write-Host "  $secondModule names no tenancy in its own trees"
}

Invoke-Step 'Two modules, two migrations assemblies' {
    foreach ($module in $moduleName, $secondModule) {
        $migrations = Join-Path $appRoot "Source/Hosting/$appName.Migrations.SqlServer.$module/Migrations"
        $files = @(Get-ChildItem -Path $migrations -File -Filter '*.cs' -ErrorAction SilentlyContinue)
        if ($files.Count -eq 0) {
            throw "No migration under $migrations. The host migrates its data sources at startup, so $module would reach the server with no tables."
        }
        Write-Host "  $module : $($files.Count) migration file(s)"
    }
}

# What makes the signed run meaningful, checked without a server: the Identity database has a schema
# to migrate (its first migration was created above, with the README's command), and the
# integration project holds the sign-in end-to-end tests, the module's own and the first business
# module's signed calls, so a run that passed with them missing would prove only the unsigned tier.
Invoke-Step 'Sign-in: the Identity migrations and the sign-in end-to-end tests' {
    $identityMigrations = Join-Path $appRoot "Source/Hosting/$appName.Migrations.SqlServer.Identity/Migrations"
    $files = @(Get-ChildItem -Path $identityMigrations -File -Filter '*.cs' -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) {
        throw "No migration under $identityMigrations. The host migrates the Identity database at startup, so every sign-in would reach a server with no accounts table."
    }
    Write-Host "  Identity : $($files.Count) migration file(s)"

    $integrationProject = Join-Path $appRoot "Tests/Integration/$appName.Integration.Tests"
    $signInTests = @(Get-ChildItem -Path $integrationProject -Recurse -File -Filter '*SignInEndToEndTests.cs' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' -and (Get-Content $_.FullName -Raw) -match '\[(Fact|Theory)\b' })
    $identityTests = @($signInTests | Where-Object { $_.Name -eq 'SignInEndToEndTests.cs' -and $_.Directory.Name -eq 'Identity' })
    if ($identityTests.Count -ne 1) {
        throw "No Identity/SignInEndToEndTests.cs with a test in it under $integrationProject. The signed tier would run without its sign-in round trip."
    }
    $moduleTests = @($signInTests | Where-Object { $_.Directory.Name -ne 'Identity' })
    if ($moduleTests.Count -eq 0) {
        throw "No sign-in end-to-end test of the first module under $integrationProject (a $moduleName folder file named *SignInEndToEndTests.cs). The signed tier would never call a business endpoint signed in."
    }
    Write-Host "  sign-in end-to-end tests: $(($signInTests | ForEach-Object { "$($_.Directory.Name)/$($_.Name)" }) -join ', ')"

    # The same presence assertion smoke.ps1 makes on every case with the tier: the round trip of the
    # first module's row (create, list, read, update, a stale update refused, delete), which every
    # shape of the tier holds, here in its signed-in, tenant-free text.
    $roundTrip = "$($aggregateName)RoundTripTests"
    $roundTripFile = Join-Path $integrationProject "$moduleName/$roundTrip.cs"
    $roundTripText = if (Test-Path $roundTripFile) { Get-Content $roundTripFile -Raw } else { '' }
    if ($roundTripText -notmatch "\bclass\s+$roundTrip\b" -or $roundTripText -notmatch '(?m)^[ \t]*\[(Fact|Theory)\b') {
        throw "No $moduleName/$roundTrip.cs with the class $roundTrip and a test method in it under $integrationProject. The tier would run without the round trip of the first module's row."
    }
    Write-Host "  round trip of the first module's row: $moduleName/$roundTrip.cs"
}

# Live messages (--notifications) on the shape smoke.ps1 only generates: no tenancy, so this run is the
# one that compiles and tests the option's tenant-free text. Present before the build: the worked
# example's handler for this app's aggregate (it handles <Aggregate>Changed and sends with
# SendToUserAsync), the API host's hub, the UI host's hub client and listener, and the hub address test.
Invoke-Step "Live messages: the worked example for $aggregateName and the wiring of both hosts" {
    $problems = @()
    $application = Join-Path $appRoot "Source/Modules/$moduleName/$appName.$moduleName.Application"
    $handlers = @(Get-ChildItem -Path $application -Recurse -File -Filter '*.cs' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' } |
        Where-Object {
            $text = Get-Content $_.FullName -Raw
            $text -match "SafeDomainEventHandler<\s*(\w+\.)*$($aggregateName)Changed\s*>" -and $text -match 'SendToUserAsync\('
        })
    if ($handlers.Count -ne 1) { $problems += "$($handlers.Count) handler(s) of $($aggregateName)Changed that send with SendToUserAsync under $application, expected 1" }
    $wiring = [ordered]@{
        "Source/Hosts/$appName.Web/Program.cs"                                     = @('\.AddPushNotifications\(', '\.MapNotificationHub\(')
        "Source/Hosts/UI/$appName.UI.Web/Program.cs"                               = @('\.AddNotificationUI\(')
        "Source/Hosts/UI/$appName.UI.Web/Components/Layout/MainLayout.razor"       = @('<NotificationListener\b')
        "Tests/Hosts/UI/$appName.UI.Web.Tests/Notifications/HubAddressTests.cs"    = @('\bclass\s+HubAddressTests\b')
    }
    foreach ($relative in $wiring.Keys) {
        $full = Join-Path $appRoot $relative
        $text = if (Test-Path $full) { Get-Content $full -Raw } else { $null }
        if ($null -eq $text) { $problems += "no $relative"; continue }
        foreach ($pattern in $wiring[$relative]) {
            if ($text -notmatch $pattern) { $problems += "$relative has no $pattern" }
        }
    }
    if ($problems) {
        throw "$appName was generated with --notifications but:`n  $($problems -join "`n  ")"
    }
    Write-Host "  $($handlers[0].Name) handles $($aggregateName)Changed; the hub, the hub client, the listener and HubAddressTests are in place"
}

Invoke-Step "Build $appName integration tier (two modules)" {
    dotnet build $integrationSlnx -c Release
}

# No smoke case has this shape (sign-in, no tenancy, two modules), so this is the only run that
# builds its main solution and runs its headless tests: the Identity module's domain and application
# tests, the architecture tests and the UI host tests, none of which the integration solution holds.
# Two steps, so a failed build is reported as the build and not as a test run with nothing to run.
$mainSlnx = Join-Path $appRoot "$appName.slnx"
Invoke-Step "Build $appName main solution (sign-in, no tenancy, two modules)" {
    dotnet build $mainSlnx -c Release
}

Invoke-Step "Test $appName headless tiers (no database needed)" {
    dotnet test --solution $mainSlnx -c Release --no-build --minimum-expected-tests 100
}

if (-not $SqlBase) {
    Write-Host ""
    Write-Host "Integration canary: no -SqlBase given, so the tests are not run." -ForegroundColor Yellow
    Write-Host "Pass -SqlBase to run them against a server. Everything else passed."
    return
}

# The variable the fixture reads is renamed with the app, so it is read from the generated fixture
# rather than spelled here: a rename that half applies then fails this step by name.
$fixture = Get-ChildItem -Path (Join-Path $appRoot 'Tests/Integration') -Recurse -File -Filter '*IntegrationTestFixture.cs' | Select-Object -First 1
if (-not $fixture) { throw "No *IntegrationTestFixture.cs under Tests/Integration of $appName." }
$fixtureText = Get-Content $fixture.FullName -Raw
if ($fixtureText -notmatch 'SqlBaseEnvironmentVariable\s*=>\s*"([A-Z0-9_]+)"') {
    throw "$($fixture.Name) names no SqlBaseEnvironmentVariable, so there is nowhere to hand the server to."
}
$sqlBaseVariable = $Matches[1]
if ($fixtureText -notmatch 'UseDatabasePerDataSource\s*=>\s*true') {
    throw "$($fixture.Name) does not turn UseDatabasePerDataSource on, so the two modules would share one throwaway database instead of each having its own, which is not the application a deployment runs."
}

Invoke-Step "Test $appName integration tier against a real server ($sqlBaseVariable)" {
    $previous = [Environment]::GetEnvironmentVariable($sqlBaseVariable)
    [Environment]::SetEnvironmentVariable($sqlBaseVariable, $SqlBase)
    try {
        dotnet test --solution $integrationSlnx -c Release --no-build --minimum-expected-tests 1
    } finally {
        [Environment]::SetEnvironmentVariable($sqlBaseVariable, $previous)
    }
}

Write-Host ""
Write-Host "Integration canary passed: generated, second module added, built, tested against a real server." -ForegroundColor Green
