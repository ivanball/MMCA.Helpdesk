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

Invoke-Step "Generate $appName (integration tier, sign-in)" {
    Push-Location $WorkPath
    try {
        dotnet new mmca-app -n $appName --module $moduleName --aggregate $aggregateName --integration-tests --sign-in --no-restore
    } finally {
        Pop-Location
    }
}

$appRoot = Join-Path $WorkPath $appName
$integrationSlnx = Join-Path $appRoot "$appName.Integration.slnx"
if (-not (Test-Path $integrationSlnx)) { throw "Generated no $appName.Integration.slnx under $appRoot" }

# dotnet-ef is a global tool, not part of the SDK. Without it add-module.ps1 prints the migration
# command instead of running it, and the second module would reach the server with no schema: the
# very thing this run exists to exercise. So its absence stops the run rather than thinning it.
dotnet ef --version 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "The dotnet-ef tool is not installed. This run needs it for the second module's first migration: dotnet tool install --global dotnet-ef"
}
$global:LASTEXITCODE = 0

Invoke-Step "Add module $secondModule via build/add-module.ps1" {
    Push-Location $appRoot
    try {
        pwsh -NoProfile -File (Join-Path $appRoot 'build/add-module.ps1') -Name $secondModule -Aggregate $secondAggregate
        if ($LASTEXITCODE -ne 0) { throw "build/add-module.ps1 failed with exit code $LASTEXITCODE" }
    } finally {
        Pop-Location
    }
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
# to migrate (its first migration ships with the scaffold, it is not created here), and the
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
}

Invoke-Step "Build $appName integration tier (two modules)" {
    dotnet build $integrationSlnx -c Release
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
