<#
.SYNOPSIS
End-to-end smoke test for the MMCA.Templates pack: stage, pack, install, generate, build, test.

.DESCRIPTION
This is the correctness gate for the template, and it is NOT redundant with the repo's own CI.

The seed builds in LOCAL-SOURCE mode (its committed local.props points at ../MMCA.Common/Source),
while a generated app builds in PACKAGE mode against a released version from nuget.org. Those are
different builds: a source-mode build can pass where package-mode Release fails on an analyzer. A
green MMCA.Helpdesk CI run therefore says nothing about whether the template's output compiles.

It also greps the generated tree for residual seed tokens. sourceName and the symbol replacements
run as separate passes, so a token that only ever appears inside another one (Ticket inside Tickets,
Helpdesk inside MMCA.Helpdesk) is exactly where a rename silently half-applies.

.PARAMETER WorkPath
Scratch directory for the generated solutions. Defaults to a temp folder.

.PARAMETER SkipTests
Build only. The generated tests need no database, so there is rarely a reason to pass this.

.PARAMETER SkipBicep
Do not compile the generated deploy recipe. The Bicep compiler comes with the Azure CLI
(`az bicep`), which a workstation may lack; without this switch a missing `az` stops the run
rather than passing with the recipe unread. CI never passes it.
#>
[CmdletBinding()]
param(
    [string] $WorkPath,
    [switch] $SkipTests,
    [switch] $SkipBicep
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$artifacts = Join-Path $repoRoot 'artifacts'

# Keep this SHORT. The generated tree nests deeply (Source/Modules/<Module>/<App>.<Module>.
# Application/obj/Release/net10.0/<App>.<Module>.Application.dll), and a long work path pushes the
# obj paths past MAX_PATH. The build then fails with MSB3030 "could not copy ... because it was not
# found", which reads like a template defect and is not one.
if (-not $WorkPath) {
    $WorkPath = Join-Path ([IO.Path]::GetTempPath()) 'mmca-tpl'
}
if ($WorkPath.Length -gt 60) {
    Write-Warning "WorkPath is $($WorkPath.Length) chars. Generated obj paths may exceed MAX_PATH and fail with MSB3030."
}
if (Test-Path $WorkPath) { Remove-Item -Recurse -Force $WorkPath }
New-Item -ItemType Directory -Path $WorkPath -Force | Out-Null

function Invoke-Step {
    param([string] $Name, [scriptblock] $Body)

    Write-Host ""
    Write-Host "=== $Name ===" -ForegroundColor Cyan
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
    # Installing the same package repeatedly leaves duplicate entries, and the next instantiation
    # dies on "Sequence contains more than one matching element". Clear it out first.
    while ((dotnet new uninstall 2>&1) -match 'MMCA\.Templates') {
        dotnet new uninstall MMCA.Templates | Out-Null
    }
    $nupkg = Get-ChildItem -Path $artifacts -Filter 'MMCA.Templates.*.nupkg' | Select-Object -First 1
    if (-not $nupkg) { throw "Pack produced no MMCA.Templates nupkg in $artifacts" }
    dotnet new install $nupkg.FullName
}

# Deliberately share no substring with the seed's own names: a rename that half-applies shows up as
# a leftover Helpdesk or Ticket, which the token sweep below then fails on.
#
# The three cases are three SHAPES, not three names, and each one is a full restore + Release build +
# test run, so a fourth has to earn its wall clock (roughly four to five minutes apiece) against
# widening the three that are here.
#
# Contoso.Support is the "catalog product" shape: every axis the template can take away taken away
# (no children, no lifecycle state, no owning user) plus the vocabulary rename that has no flag of
# its own to hide behind (--title). It is also the only case that goes on to add a second module and
# scaffold slices, because those only need proving once.
#
# Zeta.Warehouse stays fully default, which is what makes the absence sweeps below non-vacuous:
# every presence branch and every default token has to survive there. Running it beside Contoso is
# the only way a marker region that removes one line too many (or too few) fails here rather than in
# an adopter's first build.
#
# Nordic.Books is the SOLUTION shape rather than a module shape: --database sqlite --no-aspire, the
# small-app floor. It earns a third full run because those two axes reach places no module axis
# does: two package ids renamed by substring, a whole project excluded from the solution file, a
# migrations project renamed folder-and-namespace, two whole-file variants swapped in by
# sources.modifiers, and the framework's other spelling of the engine (SQLServerDbContext,
# SQLServerConnectionString) rewritten across the design-time factory. Nothing about that is proved
# by a shape flag. It keeps the module axes at their defaults on purpose, so a solution-axis
# regression cannot hide behind a missing module axis.
#
# The one exception is the child NAME, a rename rather than a removed axis: Nordic.Books passes a
# two-word --child to mmca-app, and the module it adds takes the same one. It is the only case where
# mmca-app itself (not mmca-module) renames the child, and a two-word name is the only kind whose
# camel-case backing field differs from its all-lower-case spelling: EF Core finds that field by its
# camel-case name only, so a lower-cased one compiles and then fails the first migration.
#
# TWO of the three cases go on to add a second module, for two different reasons, and neither
# subsumes the other. Contoso.Support proves the WIRE-UPS (every edit add-module.ps1 makes, the
# child rename, the module-only axes, the slices, the refused rerun) on the default engine.
# Nordic.Books proves the ENGINE reaches the second module at all: --database is declared twice, once
# per template.json, staged by two separate passes, so a module added into a sqlite solution can come
# out SQL-Server-shaped with every one of Contoso's assertions still green. Its run is deliberately
# thin (no slices, no rerun check) to keep the third case's wall clock down; its only child check is
# the backing-field name of the two-word child both its modules share.
#
# --no-description and --event-verb are exercised on the MODULE added further down rather than in a
# case of their own: they are the same two mechanisms (a whole-axis removal and a free-text rename),
# mmca-module declares the identical symbols, and proving them there costs one template
# instantiation instead of a fourth app case.
#
# The three what-ships-switched-on options ride on the existing cases rather than adding a fourth.
# Contoso.Support takes all three together (webhooks off, English only, the integration tier), which
# is also the combination the module added further down has to fit into: add-module.ps1 must notice
# the English-only solution and keep the new module's Spanish resources out. Zeta.Warehouse keeps all
# three at their defaults, so the presence half of each check is proved there. Nordic.Books asks for
# the integration tier on a sqlite scaffold, where the option is ignored with a printed note: the
# case asserts both the note and the absence.
#
# Sign-in (--sign-in) is the one option that earns a FOURTH case, Harbor.Freight: it adds a whole
# module plus the wiring of both hosts and the deploy recipe, and that only proves itself by building
# and testing, which no option riding on another case's run can do without changing what that case
# proves (Contoso.Support's integration tier stays the UNSIGNED one). Harbor.Freight keeps every
# other axis at its default but the main property's name (the live message example is the one place
# where that rename meets a framework interface with a parameter of the same word), adds one module through build/add-module.ps1 and all five
# of its pages through mmca-page BEFORE its build, so the one build and test run of the case covers all three, and its
# module name sorts after Identity, so a script that took the first folder under Source/Modules for
# the app's first module would pick Identity there and fail. Contoso.Support and Zeta.Warehouse leave
# the option out and are swept for every trace of it; Nordic.Books passes it on the sqlite shape with
# no orchestration project, where it is ignored with a printed note. The two other shapes that ignore
# it (--no-aspire alone, --database postgresql) are generated without a build by the probe step below.
#
# Tenancy off (--no-tenancy) is a shape option and rides on Contoso.Support, the case that already
# takes every removable axis away: its whole tree is swept for every trace of tenancy, its module
# migrations are not shipped, its deploy recipe has no tenant parameter, and the module it adds
# through build/add-module.ps1 follows the solution with no flag passed. Zeta.Warehouse, Nordic.Books
# and Harbor.Freight stay tenant-aware and assert the presence half (Harbor.Freight on its later
# module too). The shapes no case takes (every other engine, no orchestration project, sign-in) are
# generated without a build by a probe step below, and canary-integration.ps1 builds and runs the
# signed one.
#
# Zeta.Warehouse asks for the integration tier, so one case still compiles the unsigned, tenant-aware
# tier (its tenant separation tests included) now that Contoso.Support's tier is the tenant-free one;
# Harbor.Freight leaves the option out and is the case that proves the tier is absent by default.
#
# The broker (--broker) rides on Harbor.Freight, the one case that adds a module BEFORE its build: the
# option's own fitness test (every handled integration event has a consumer) has to pass in the
# generated app after build/add-module.ps1 has added a module, and the case's deploy recipe gets the
# Service Bus namespace. Contoso.Support and Zeta.Warehouse leave it out and are swept for every trace
# of it; Nordic.Books passes it on the sqlite shape with no orchestration project, where it is ignored
# with a printed note. The other ignored shapes, and the option beside --no-tenancy, are generated
# without a build by the probe steps below.
#
# Live messages (--notifications) ride on Harbor.Freight too, which makes it the reference app's own
# shape (sign-in, tenancy, broker, live messages) and proves the worked example (a status and an owner)
# through a build and a test run. They earn a FIFTH case, Lumen.Desk, because two things only a build
# proves need a shape no other case has: the option implies sign-in, so Lumen.Desk passes it WITHOUT
# --sign-in and must pass every sign-in presence check; and the worked example needs a status and an
# owner, so Lumen.Desk takes --no-status --no-owner and must build with zero warnings and pass its tests
# with the wiring present and the handler and the event members absent. Contoso.Support and
# Zeta.Warehouse leave the option out and are swept for every trace of it; Nordic.Books passes it on the
# sqlite shape with no orchestration project, where it is ignored with a printed note. The other ignored
# shapes, the option beside --no-tenancy, --no-status or --no-owner alone, and --sign-in without it are
# generated without a build by the probe steps below; canary-integration.ps1 builds the tenant-free one.
$cases = @(
    @{
        Name = 'Contoso.Support'; Module = 'Billing'; Aggregate = 'Invoice'
        Flat = $true; NoStatus = $true; NoOwner = $true; NoDescription = $false
        Title = 'Name'; EventVerb = ''
        Database = ''; NoAspire = $false
        NoWebhooks = $true; NoSpanish = $true; IntegrationTests = $true
        SignIn = $false
        NoTenancy = $true
        Broker = $false
        Notifications = $false
        Child = ''; ChildPlural = ''
    },
    @{
        Name = 'Zeta.Warehouse'; Module = 'Reservations'; Aggregate = 'Reservation'
        Flat = $false; NoStatus = $false; NoOwner = $false; NoDescription = $false
        Title = ''; EventVerb = ''
        Database = ''; NoAspire = $false
        NoWebhooks = $false; NoSpanish = $false; IntegrationTests = $true
        SignIn = $false
        NoTenancy = $false
        Broker = $false
        Notifications = $false
        Child = ''; ChildPlural = ''
    },
    @{
        Name = 'Nordic.Books'; Module = 'Ledgers'; Aggregate = 'Ledger'
        Flat = $false; NoStatus = $false; NoOwner = $false; NoDescription = $false
        Title = ''; EventVerb = ''
        Database = 'sqlite'; NoAspire = $true
        NoWebhooks = $false; NoSpanish = $false; IntegrationTests = $true
        SignIn = $true
        NoTenancy = $false
        Broker = $true
        Notifications = $true
        Child = 'DeliveryAddress'; ChildPlural = 'DeliveryAddresses'
    },
    @{
        Name = 'Harbor.Freight'; Module = 'Parcels'; Aggregate = 'Parcel'
        Flat = $false; NoStatus = $false; NoOwner = $false; NoDescription = $false
        Title = 'Name'; EventVerb = ''
        Database = ''; NoAspire = $false
        NoWebhooks = $false; NoSpanish = $false; IntegrationTests = $false
        SignIn = $true
        NoTenancy = $false
        Broker = $true
        Notifications = $true
        Child = ''; ChildPlural = ''
    },
    @{
        Name = 'Lumen.Desk'; Module = 'Visits'; Aggregate = 'Visit'
        Flat = $false; NoStatus = $true; NoOwner = $true; NoDescription = $false
        Title = ''; EventVerb = ''
        Database = ''; NoAspire = $false
        NoWebhooks = $false; NoSpanish = $false; IntegrationTests = $false
        SignIn = $false
        NoTenancy = $false
        Broker = $false
        Notifications = $true
        Child = ''; ChildPlural = ''
    }
)

# Files exempt from the SHAPE and RENAME sweeps below, by leaf name. All four are copyOnly in
# .template.config/template.json, so no symbol replacement runs over them and each one legitimately
# carries a word the flags rename: the .editorconfig's analyzer descriptions use "comment" as an
# English word, PageHeading.razor holds the browser-tab element whose tag name ends in the --title
# word, SectionHeading.razor holds the MudBlazor typography member spelled "sub" plus that same word,
# and add-module.ps1 passes --title / --event-verb / --child through to dotnet new by name. Every one
# of them is still swept for the SEED's own tokens (helpdesk / ticket) above, and stage.ps1 guards
# their contents on their own terms; only the shape and vocabulary tokens are exempt here.
$copyOnlyLeaves = @('.editorconfig', 'PageHeading.razor', 'SectionHeading.razor', 'add-module.ps1')

# Both the SHAPE sweeps (a flag that removes an axis) and the RENAME sweeps (a flag that renames a
# vocabulary word) reduce to the same question: is the token gone from the generated tree. Three
# exemptions beyond the copyOnly leaves above, all deliberate. The generated README documents the
# flags themselves, so it names every axis by design; the UI page .resx files keep their full key set
# mostly on purpose, because an orphan localization key costs nothing (the keys whose text would be
# wrong in the shape, and the status names, are conditional); and both are already swept for the SEED's own tokens elsewhere.
#
# Patterns stay deliberately narrow and case-sensitive. A blanket "Status" would fire on
# StatusCodes.Status200OK in every controller, which is ASP.NET's and not the aggregate's; the same
# discipline is why the owner axis is swept as "Requester" and not as "User", and why the two
# vocabulary words are swept in both their Pascal and camel spellings rather than case-insensitively
# (the template replaces "Title" and "title" as two separate symbols, and a rename that applies one
# but not the other is exactly the half-applied failure these sweeps exist to catch).
function Find-TokenResidue {
    param([string[]] $Roots, [string[]] $Patterns, [string] $Base)

    $regex = ($Patterns | ForEach-Object { [regex]::Escape($_) }) -join '|'

    foreach ($root in $Roots) {
        if (-not (Test-Path $root)) {
            throw "Token sweep was pointed at $root, which does not exist, so it would have passed having read nothing."
        }

        Get-ChildItem -Path $root -Recurse -File -Force |
            Where-Object {
                $_.FullName -notmatch '[\\/](bin|obj)[\\/]' -and
                $copyOnlyLeaves -notcontains $_.Name -and
                $_.Extension -ne '.resx' -and
                $_.Extension -ne '.md'
            } |
            ForEach-Object {
                $hit = Select-String -Path $_.FullName -Pattern $regex -CaseSensitive -List
                if ($hit) { "$($_.FullName.Substring($Base.Length)) line $($hit.LineNumber): $($hit.Line.Trim())" }
            }
    }
}

# Starts a generated sqlite API host on a free local port, calls it, and stops it again.
function Test-SqliteHostStarts {
    param([string] $AppRoot, [string] $AppName, [string[]] $Modules)

    $hostFolder = Join-Path $AppRoot "Source/Hosts/$AppName.Web"
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $address = "http://127.0.0.1:$($listener.LocalEndpoint.Port)"
    $listener.Stop()

    $output = Join-Path $AppRoot 'host-output.txt'
    $errors = Join-Path $AppRoot 'host-errors.txt'
    $process = Start-Process dotnet -ArgumentList "`"$hostFolder/bin/Release/net10.0/$AppName.Web.dll`"" -WorkingDirectory $hostFolder -PassThru -NoNewWindow `
        -RedirectStandardOutput $output -RedirectStandardError $errors `
        -Environment @{ ASPNETCORE_ENVIRONMENT = 'Development'; ASPNETCORE_URLS = $address }
    try {
        $healthy = $false
        foreach ($attempt in 1..60) {
            if ($process.HasExited) { break }
            $answer = try { Invoke-WebRequest "$address/health" -SkipHttpErrorCheck -TimeoutSec 5 } catch { $null }
            if ($answer -and $answer.StatusCode -eq 200) { $healthy = $true; break }
            Start-Sleep -Seconds 1
        }
        if (-not $healthy) {
            $tail = @(Get-Content $output, $errors -ErrorAction SilentlyContinue | Select-Object -Last 40) -join "`n  "
            throw "$AppName did not become healthy at $address. Its last output:`n  $tail"
        }

        $tenant = @{ 'X-Tenant-Id' = 'acme' }
        foreach ($module in $Modules) {
            $status = (Invoke-WebRequest "$address/$module" -Headers $tenant -SkipHttpErrorCheck -TimeoutSec 30).StatusCode
            if ($status -ne 200) { throw "GET /$module answered $status, expected 200: its tables are missing or its migration does not match." }
        }
        $status = (Invoke-WebRequest "$address/Admin/WebhookSubscriptions" -Headers $tenant -SkipHttpErrorCheck -TimeoutSec 30).StatusCode
        if ($status -ne 401) { throw "GET /Admin/WebhookSubscriptions answered $status to a visitor, expected 401." }
    } finally {
        if (-not $process.HasExited) { $process.Kill($true); $process.WaitForExit() }
    }

    Write-Host "  healthy; $($Modules -join ' and ') answer 200, the webhook administration answers 401"
}

# The child collection's backing field, by name. EF Core finds the field behind a read-only collection
# navigation by convention only (an underscore plus the camel-case property name), so a two-word
# child whose field comes out all lower case (_deliveryaddresses behind DeliveryAddresses) compiles,
# passes every unit test, and then fails the module's first migration with "No backing field was
# found for property". Asserted on the generated text so the failure names the field, and both ways
# round: the camel-case field is declared, and the all-lower-case spelling is nowhere in the module.
# Routes and prose keep the all-lower-case plural without the underscore, so they are not matched.
function Assert-CamelChildField {
    param([string] $ModuleRoot, [string] $AggregateFile, [string] $ChildPlural)

    $camel = '_' + $ChildPlural.Substring(0, 1).ToLowerInvariant() + $ChildPlural.Substring(1)
    $lower = '_' + $ChildPlural.ToLowerInvariant()
    if ($camel -ceq $lower) {
        throw "Child '$ChildPlural' is one word, so its camel-case and all-lower-case fields are spelled alike and this check would prove nothing. Use a two-word child."
    }
    if (-not (Test-Path $ModuleRoot)) { throw "No module tree at $ModuleRoot to sweep for $lower." }
    if (-not (Test-Path $AggregateFile)) { throw "No aggregate at $AggregateFile to read the child field from." }

    $problems = @()
    if ((Get-Content $AggregateFile -Raw) -cnotmatch ([regex]::Escape($camel) + '\b')) {
        $problems += "$(Split-Path $AggregateFile -Leaf) declares no $camel field behind its $ChildPlural navigation"
    }
    $problems += @(Get-ChildItem -Path $ModuleRoot -Recurse -File -Force |
        Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' } |
        ForEach-Object {
            $hit = Select-String -Path $_.FullName -Pattern $lower -SimpleMatch -CaseSensitive -List
            if ($hit) { "$($_.Name) line $($hit.LineNumber) spells it $lower : $($hit.Line.Trim())" }
        })

    if ($problems) {
        throw "The $ChildPlural backing field is not the camel-case $camel that EF Core looks for, so the first migration fails with 'No backing field was found':`n  $($problems -join "`n  ")"
    }
    Write-Host "  $camel declared, no $lower anywhere under $(Split-Path $ModuleRoot -Leaf)"
}

# mmca-page, generated the way an adopter generates it and wired up by following ITS OWN printed
# instructions. The template changes no existing file: it prints the module's client file with the API
# client methods the page calls and the UI host's reference to a later module, so the proof that
# those instructions are right is to apply exactly what was printed and build. Always through the
# explicit create verb: without it dotnet new reads a bare 'list' argument as its own list command.
function Invoke-PageTemplate {
    param([string] $AppRoot, [string] $Pattern, [string[]] $TemplateArgs)

    Push-Location $AppRoot
    try {
        $lines = @(dotnet new create mmca-page --pattern $Pattern @TemplateArgs 2>&1 | ForEach-Object { "$_" })
        $exit = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($exit -ne 0) {
        throw "dotnet new create mmca-page --pattern $Pattern failed with exit code ${exit}:`n  $($lines -join "`n  ")"
    }
    $lines | ForEach-Object { Write-Host "  | $_" }
    return ($lines -join "`n")
}

function Add-PrintedPageWireUp {
    param([string] $AppRoot, [string] $AppName, [string] $Printed)

    $uiRoot = Join-Path $AppRoot "Source/Hosts/UI/$AppName.UI.Web"
    $short = $AppName.Split('.')[-1]
    $csproj = Join-Path $uiRoot "$AppName.UI.Web.csproj"
    $applied = @()

    # The module reference, as printed.
    $reference = [regex]::Match($Printed, '<ProjectReference Include="[^"]+" />')
    if ($reference.Success) {
        $text = Get-Content $csproj -Raw
        if (-not $text.Contains($reference.Value)) {
            $anchor = [regex]::Matches($text, '(?m)^([ \t]*)<ProjectReference [^\r\n]*\r?\n')
            if ($anchor.Count -eq 0) { throw "$csproj has no ProjectReference line to put the printed one beside." }
            $last = $anchor[$anchor.Count - 1]
            $text = $text.Insert($last.Index + $last.Length, $last.Groups[1].Value + $reference.Value + "`r`n")
            Set-Content -Path $csproj -Value $text -NoNewline
            $applied += 'module reference'
        }
    }

    # The module's part of the API client. The printed text names the file and gives it whole: it is
    # created as printed when it is not there, and otherwise each printed method that no part of the
    # class declares yet goes in before its closing brace.
    $block = [regex]::Match($Printed, '(?s)---- client file ----\r?\n(.*?\n\{)\r?\n(.*?)\r?\n\}\r?\n---- end of client file ----')
    if ($block.Success) {
        $named = [regex]::Match($Printed, "in a file of their own, (Source/Hosts/UI/$([regex]::Escape($AppName))\.UI\.Web/Services/${short}ApiClient\.\w+\.cs), a part of")
        if (-not $named.Success) { throw "The printed client methods do not name the module's own client file, Services/${short}ApiClient.<Module>.cs." }
        $client = Join-Path $AppRoot $named.Groups[1].Value
        $shared = Join-Path $uiRoot "Services/${short}ApiClient.cs"
        if ((Get-Content $shared -Raw) -cnotmatch "public sealed partial class ${short}ApiClient\(") { throw "$shared declares no partial class, so a module's client file cannot join it." }

        if (-not (Test-Path $client)) {
            Set-Content -Path $client -Value ((($block.Groups[1].Value -split "\r?\n") -join "`r`n") + "`r`n}`r`n") -NoNewline
            $applied += Split-Path $client -Leaf
        }

        $lines = $block.Groups[2].Value -split "\r?\n"
        # A member starts at a column-four doc line or signature that follows a blank line; the blank
        # lines inside a method body sit before deeper-indented lines, so they never split one.
        $starts = @(for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^    (///|public )' -and ($i -eq 0 -or $lines[$i - 1] -eq '')) { $i }
        })
        $methods = @(for ($s = 0; $s -lt $starts.Count; $s++) {
            $from = $starts[$s]
            $to = if ($s + 1 -lt $starts.Count) { $starts[$s + 1] - 2 } else { $lines.Count - 1 }
            , @($lines[$from..$to])
        })

        $text = Get-Content $client -Raw
        $otherParts = (Get-ChildItem -Path (Split-Path $client) -File -Filter "${short}ApiClient*.cs" | Where-Object { $_.FullName -ne (Get-Item $client).FullName } | Get-Content -Raw) -join "`n"
        foreach ($method in $methods) {
            $name = [regex]::Match(($method -join "`n"), 'public Task<.+> (\w+)\(').Groups[1].Value
            if (-not $name) { throw "A printed client method has no recognizable signature:`n$($method -join "`n")" }
            if ("$text`n$otherParts" -match "public Task<.+> $name\(") { continue }

            $close = [regex]::Match($text, '(?m)^\}\s*\z')
            if (-not $close.Success) { throw "$client does not end in the closing brace of its class, so there is no place for the printed methods." }
            $gap = if ($text.Substring(0, $close.Index) -match '\{\r?\n\z') { '' } else { "`r`n" }
            $text = $text.Insert($close.Index, ($gap + ($method -join "`r`n") + "`r`n"))
            $applied += $name
        }
        Set-Content -Path $client -Value $text -NoNewline
    }

    Write-Host "  applied from the printed instructions: $(if ($applied) { $applied -join ', ' } else { 'nothing new' })"
}

# The deploy recipe: infrastructure as code plus the workflow that runs it. It ships with a SQL
# Server scaffold and with no other engine (the templates provision Azure SQL), so every case below
# asserts one of two things: all six files arrived and compile, or none of them arrived.
$deployRecipeFiles = @(
    'infra/foundation.bicep'
    'infra/main.bicep'
    'infra/main.bicepparam'
    'infra/bootstrap.ps1'
    'infra/DEPLOYMENT.md'
    '.github/workflows/deploy.yml'
)

if (-not $SkipBicep -and -not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw "The Azure CLI (az) is not on PATH, so the generated Bicep cannot be compiled. Install it, or pass -SkipBicep to leave the deploy recipe unchecked on purpose."
}

# Compiles one generated template or parameter file and fails on any diagnostic, warnings included:
# nothing deploys these in CI, so the compiler is the only reader they get before an adopter's first
# deployment. A parameter file is compiled against the template it names, which is what proves that
# every value it sets is a parameter the template still declares, with the type it expects.
function Invoke-BicepCompile {
    param([string] $AppRoot, [string] $Relative)

    $full = Join-Path $AppRoot $Relative
    if (-not (Test-Path $full)) { throw "No $Relative in the generated app, so there is nothing to compile." }

    $verb = if ($Relative -like '*.bicepparam') { 'build-params' } else { 'build' }
    $output = @(& az bicep $verb --file $full --stdout 2>&1 | ForEach-Object { "$_" })
    $exit = $LASTEXITCODE
    $diagnostics = @($output | Where-Object { $_ -match '\) : (Warning|Error) ' })

    if ($exit -ne 0 -or $diagnostics) {
        $shown = if ($diagnostics) { $diagnostics } else { $output | Select-Object -Last 15 }
        throw "az bicep $verb failed for $Relative (exit code $exit, $($diagnostics.Count) diagnostic(s)):`n  $($shown -join "`n  ")"
    }
}

# The recipe's pass-through for an app's OWN settings and secrets: a mail relay, a payment provider,
# anything the template does not know about. Without it an adopter edits main.bicep resource by
# resource. Five parameters carry it (two plain-setting lists, two secret-setting lists, one secure
# object of vault secret values), all empty by default so an unchanged parameter file deploys what it
# deployed before. Read from the COMPILED template rather than the Bicep source, and only by
# parameter name, so the recipe stays free to shape the expressions however it likes. Returns the
# problems found; an empty result is a pass.
function Get-RecipePassThroughProblems {
    param([string] $AppRoot)

    $names = @('apiSettings', 'uiSettings', 'apiSecretSettings', 'uiSecretSettings', 'secretValues')
    $problems = @()

    $json = @(& az bicep build --file (Join-Path $AppRoot 'infra/main.bicep') --stdout 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not $json) { throw "az bicep build produced no template for infra/main.bicep (exit code $LASTEXITCODE)." }
    $arm = ($json -join "`n") | ConvertFrom-Json -AsHashtable

    # 1. The five parameters: declared, typed, and defaulted.
    $definitions = if ($arm.ContainsKey('definitions')) { $arm['definitions'] } else { @{} }
    foreach ($name in $names) {
        if (-not $arm['parameters'].ContainsKey($name)) {
            $problems += "main.bicep declares no '$name' parameter"
            continue
        }
        $declared = $arm['parameters'][$name]
        $type = $declared['type']
        if (-not $type -and $declared['$ref']) {
            $type = $definitions[($declared['$ref'] -split '/')[-1]]['type']
        }
        $wanted = if ($name -eq 'secretValues') { 'secureObject' } else { 'array' }
        if ($type -ne $wanted) { $problems += "parameter '$name' is of type '$type', expected '$wanted'" }
        if (-not $declared.ContainsKey('defaultValue')) {
            $problems += "parameter '$name' has no default, so a parameter file that leaves it out no longer deploys"
        }
    }

    # 2. Where they land. A resource's text is read together with the text of every variable it
    # names, transitively, so a list built in a variable first is still traced to its parameter.
    $toText = { param($Value) (ConvertTo-Json -InputObject $Value -Depth 64 -Compress) -replace '\\u0027', "'" }
    $variableText = @{}
    if ($arm.ContainsKey('variables')) {
        foreach ($key in @($arm['variables'].Keys)) {
            if ($key -eq 'copy') {
                foreach ($loop in @($arm['variables']['copy'])) { $variableText[$loop['name']] = & $toText $loop }
            } else {
                $variableText[$key] = & $toText $arm['variables'][$key]
            }
        }
    }
    $expand = {
        param([string] $Text)
        $seen = @{}
        $pending = [System.Collections.Generic.Queue[string]]::new()
        $pending.Enqueue($Text)
        $all = [System.Text.StringBuilder]::new()
        while ($pending.Count -gt 0) {
            $next = $pending.Dequeue()
            [void] $all.AppendLine($next)
            foreach ($m in [regex]::Matches($next, "variables\('([^']+)'\)")) {
                $variable = $m.Groups[1].Value
                if (-not $seen.ContainsKey($variable) -and $variableText.ContainsKey($variable)) {
                    $seen[$variable] = $true
                    $pending.Enqueue($variableText[$variable])
                }
            }
        }
        $all.ToString()
    }

    $resources = if ($arm['resources'] -is [System.Collections.IDictionary]) { @($arm['resources'].Values) } else { @($arm['resources']) }
    $containerApps = @($resources | Where-Object { $_['type'] -eq 'Microsoft.App/containerApps' })
    foreach ($side in @('api', 'ui')) {
        # Told apart by the image parameter each app's containers run, not by a symbolic name. Read on
        # the containers alone: both apps share a deploy condition that names both images.
        $app = @($containerApps | Where-Object {
                $_['properties'] -and $_['properties']['template'] -and
                (& $toText $_['properties']['template']['containers']).Contains("parameters('${side}Image')")
            })
        if ($app.Count -ne 1) {
            $problems += "found $($app.Count) container app(s) running parameters('${side}Image'), expected 1"
            continue
        }
        $properties = $app[0]['properties']
        $environment = & $expand (& $toText $(if ($properties -and $properties['template']) { $properties['template']['containers'] }))
        $secrets = & $expand (& $toText $(if ($properties) { $properties['configuration'] }))
        foreach ($wanted in @("${side}Settings", "${side}SecretSettings")) {
            if (-not $environment.Contains("parameters('$wanted')")) {
                $problems += "the $side container app's environment does not read parameters('$wanted')"
            }
        }
        if (-not $secrets.Contains("parameters('${side}SecretSettings')")) {
            $problems += "the $side container app's secrets do not read parameters('${side}SecretSettings')"
        }
    }
    $vaultSecrets = @($resources | Where-Object {
            $_['type'] -eq 'Microsoft.KeyVault/vaults/secrets' -and (& $expand (& $toText $_)).Contains("parameters('secretValues')")
        })
    if ($vaultSecrets.Count -eq 0) { $problems += "no Key Vault secret resource is driven by parameters('secretValues')" }

    # 3. A parameter file that fills them in, written beside the real one so its relative using path
    # still resolves, compiles with warnings failing. The secret value comes from an environment
    # variable, the way deploy.yml supplies every other secret, and is a placeholder.
    $paramText = Get-Content (Join-Path $AppRoot 'infra/main.bicepparam') -Raw
    $assigned = @{}
    foreach ($name in $names) {
        $empty = if ($name -eq 'secretValues') { '\{\s*\}' } else { '\[\s*\]' }
        $m = [regex]::Match($paramText, "(?m)^param\s+$name\s*=\s*$empty")
        if ($m.Success) { $assigned[$name] = $m } else { $problems += "infra/main.bicepparam does not assign '$name' an empty value" }
    }
    if ($assigned.Count -eq $names.Count) {
        $filled = @{
            apiSettings       = "param apiSettings = [`r`n  { name: 'Smoke__PlainSetting', value: 'placeholder' }`r`n]"
            apiSecretSettings = "param apiSecretSettings = [`r`n  { name: 'Smoke__SecretSetting', secretName: 'smoke-secret' }`r`n]"
            uiSettings        = "param uiSettings = [`r`n  { name: 'Smoke__UiSetting', value: 'placeholder' }`r`n]"
            secretValues      = "param secretValues = {`r`n  'smoke-secret': readEnvironmentVariable('SMOKE_SECRET_VALUE', '')`r`n}"
        }
        $text = $paramText
        foreach ($m in @($assigned.Values | Sort-Object Index -Descending)) {
            $name = [regex]::Match($m.Value, '^param\s+(\w+)').Groups[1].Value
            if ($filled.ContainsKey($name)) { $text = $text.Remove($m.Index, $m.Length).Insert($m.Index, $filled[$name]) }
        }

        $scratch = Join-Path $AppRoot 'infra/main.smoke.bicepparam'
        $previous = $env:SMOKE_SECRET_VALUE
        try {
            Set-Content -Path $scratch -Value $text -NoNewline
            $env:SMOKE_SECRET_VALUE = 'placeholder'
            try {
                Invoke-BicepCompile -AppRoot $AppRoot -Relative 'infra/main.smoke.bicepparam'
            } catch {
                $problems += "a filled-in copy of main.bicepparam does not compile: $($_.Exception.Message)"
            }
        } finally {
            Remove-Item -Path $scratch -Force -ErrorAction SilentlyContinue
            $env:SMOKE_SECRET_VALUE = $previous
        }
    }

    $problems
}

# ---- sign-in (--sign-in) -------------------------------------------------------------------------
# The option adds an Identity module (five projects, a migrations project with its first migration
# shipped, two test projects), the sign-in wiring of both hosts, two generated secrets in the
# orchestration project, and the deploy recipe's key pair and first administrator. It applies to the
# SQL Server shape with the orchestration project; on any other shape it is ignored and generation
# prints a note, the treatment --integration-tests gets off SQL Server. Every check below returns the
# problems it found (an empty result is a pass), so a step can collect them all before it fails.

# The text of the note that says the option was ignored.
$signInNotePattern = 'sign-in option'

# None of these may appear in ANY generated file of an app without sign-in, documents, resources and
# copy-only files included: the API host's issuer and its role grants, the first administrator, the
# local stack's two generated secrets, the UI host's sign-in wiring, its proxy setting, its account
# helper, its router and its bearer handler, and the token settings in both spellings.
$signInOnlyNames = @(
    'AddCommonAuthentication', 'IdentityPermissions', 'FirstAdministrator', 'jwt-signing-key',
    'first-administrator-password', 'SignInHosting', 'SignedInAccount', 'AuthorizeRouteView',
    'AuthDelegatingHandler', 'SameOriginApiProxy', 'Jwt__', '"Jwt"'
)

# The deploy recipe's names for sign-in. A recipe without sign-in carries none of them in any of its
# six files.
$signInRecipeNames = @(
    'jwtPrivateKeyPem', 'jwtPublicKeyPem', 'jwt-private-key', 'jwt-public-key', 'Jwt__SigningAlgorithm',
    'Jwt__RsaPrivateKeyPem', 'Jwt__RsaPublicKeyPem', 'DataSources__Identity__', 'firstAdministratorEmail',
    'firstAdministratorName', 'firstAdministratorTenant', 'firstAdministratorPassword', 'FirstAdministrator__',
    'first-administrator-password', 'FIRST_ADMINISTRATOR_PASSWORD'
)

# Every file and folder of a generated app outside build output.
function Get-GeneratedTree {
    param([string] $AppRoot)

    if (-not (Test-Path $AppRoot)) { throw "No generated app at $AppRoot, so a sweep would pass having read nothing." }
    @(Get-ChildItem -Path $AppRoot -Recurse -Force | Where-Object { $_.FullName -notmatch '[\\/](bin|obj)([\\/]|$)' })
}

# The integration tier's tests, counted as test METHODS ([Fact] or [Theory] lines), not files: a tier
# that ships a fixture and no test builds clean here and then fails its own workflow, which runs with
# --minimum-expected-tests 1, on the first push. The round trip of the first module's row
# (<Module>/<Aggregate>RoundTripTests.cs) is the one test class every shape of the tier holds, signed
# in or not and with tenancy or without, so it is asserted by name. Returns the problems and the
# method count, which the step prints.
function Get-IntegrationTestProblems {
    param([string] $AppRoot, [string] $AppName, [string] $Module, [string] $Aggregate)

    $project = Join-Path $AppRoot "Tests/Integration/$AppName.Integration.Tests"
    if (-not (Test-Path $project)) {
        return [pscustomobject]@{ Problems = @("no integration project at $project to count test methods in"); Methods = 0 }
    }

    $testAttribute = '(?m)^[ \t]*\[(Fact|Theory)\b'
    $files = @(Get-ChildItem -Path $project -Recurse -File -Filter '*.cs' | Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' })
    $methods = 0
    foreach ($file in $files) {
        $methods += [regex]::Matches((Get-Content $file.FullName -Raw), $testAttribute).Count
    }

    $problems = @()
    if ($methods -eq 0) {
        $problems += "the integration tier holds no test method in its $($files.Count) C# file(s), so its own workflow (--minimum-expected-tests 1) fails on the first run"
    }
    $roundTrip = "$($Aggregate)RoundTripTests"
    $roundTripFile = Join-Path $project "$Module/$roundTrip.cs"
    if (-not (Test-Path $roundTripFile)) {
        $problems += "no $Module/$roundTrip.cs in the integration tier (the round trip of the first module's row, the one test every shape of the tier holds)"
    } else {
        $text = Get-Content $roundTripFile -Raw
        if ($text -notmatch "\bclass\s+$roundTrip\b") { $problems += "$Module/$roundTrip.cs declares no class $roundTrip" }
        if (-not [regex]::IsMatch($text, $testAttribute)) { $problems += "$Module/$roundTrip.cs holds no test method" }
    }
    [pscustomobject]@{ Problems = $problems; Methods = $methods }
}

# ---- the integration workflow (.github/workflows/integration.yml) --------------------------------
# The workflow runs the whole integration SOLUTION, so it has to hold for a second test project the
# owner adds with nothing to edit: one report per project reaches the uploaded artifact, whether the
# run passed or failed. A scaffold has no Redis option and starts no Redis; the file says, beside its
# SQL Server service, what to add once the tests need one. Text checks first, then the Test step's own
# script is run over two small projects, which is the only proof that no report overwrites another.

# The steps of a workflow with one job, each as its own text.
function Get-WorkflowSteps {
    param([string] $Text)

    $steps = [regex]::Match(($Text -replace '\r\n', "`n"), '(?ms)^ +steps:[ \t]*\n(?<body>.*)\z').Groups['body'].Value
    @([regex]::Matches($steps, '(?ms)^(?<indent> +)- .*?(?=^\k<indent>- |\z)') | ForEach-Object { $_.Value })
}

# The script of one step's `run:`, whichever way it is written: on the line, folded (>) or literal (|).
function Get-WorkflowStepScript {
    param([string] $Step)

    $run = [regex]::Match($Step, '(?m)^(?<indent> +(?:- )?)run:[ \t]*(?<rest>.*)$')
    if (-not $run.Success) { return '' }
    $rest = $run.Groups['rest'].Value.Trim()
    if ($rest -notmatch '^[>|][+-]?$') { return $rest }

    $lines = @()
    foreach ($line in @($Step.Substring($run.Index + $run.Length).TrimStart("`n") -split "`n")) {
        if ($line.Trim() -and ($line.Length - $line.TrimStart().Length) -le $run.Groups['indent'].Length) { break }
        $lines += $line
    }
    $indent = (@($lines | Where-Object { $_.Trim() } | ForEach-Object { $_.Length - $_.TrimStart().Length }) | Measure-Object -Minimum).Minimum
    $lines = @($lines | ForEach-Object { if ($_.Trim()) { $_.Substring($indent) } else { '' } })
    if ($rest[0] -eq '>') { return (@($lines | Where-Object { $_ } | ForEach-Object { $_.Trim() }) -join ' ') }
    ($lines -join "`n").TrimEnd()
}

# What the workflow's text has to say: one artifact under its known name, kept after a failed run too,
# the floor of one test on every run, and Redis as a service to uncomment beside the live SQL Server.
function Get-IntegrationWorkflowProblems {
    param([string] $AppRoot)

    $path = Join-Path $AppRoot '.github/workflows/integration.yml'
    if (-not (Test-Path $path)) { return 'no .github/workflows/integration.yml' }
    $text = (Get-Content $path -Raw) -replace '\r\n', "`n"
    $steps = @(Get-WorkflowSteps -Text $text)

    $scripts = @($steps | ForEach-Object { Get-WorkflowStepScript -Step $_ } | Where-Object { $_ -match '\bdotnet test\b' })
    if ($scripts.Count -ne 1) {
        "integration.yml has $($scripts.Count) step(s) that run dotnet test, expected one"
    } else {
        $runs = [regex]::Matches($scripts[0], '\bdotnet test\b').Count
        $floors = [regex]::Matches($scripts[0], '--minimum-expected-tests[ =]1(?!\d)').Count
        if ($floors -ne $runs) { "integration.yml passes --minimum-expected-tests 1 to $floors of its $runs dotnet test run(s), so a run that found no test could pass" }
    }

    $uploads = @($steps | Where-Object { $_ -match '(?m)^\s*(- )?uses:\s*actions/upload-artifact@' })
    if ($uploads.Count -ne 1) {
        "integration.yml has $($uploads.Count) upload step(s), expected one artifact with every report in it"
    } else {
        if ($uploads[0] -notmatch '(?m)^\s+name:\s*integration-test-results\s*$') { 'integration.yml does not name its artifact integration-test-results' }
        if ($uploads[0] -notmatch '(?m)^\s*(- )?if:.*!cancelled\(\)') { 'integration.yml does not upload the reports of a failed run (if: !cancelled())' }
        if ($uploads[0] -notmatch '(?m)^\s+if-no-files-found:\s*error\s*$') { 'integration.yml uploads nothing without failing (if-no-files-found: error)' }
    }

    # The Redis block, read the way it would be once its "# " is taken away: a sibling of mssql.
    $services = [regex]::Match($text, '(?ms)^ +services:[ \t]*\n(?<body>.*?)^ +steps:').Groups['body'].Value
    if ($services -match '(?m)^\s+redis:') { 'integration.yml starts a Redis service, which no scaffold needs' }
    $sqlServer = [regex]::Match($services, '(?m)^(?<indent> +)mssql:[ \t]*$')
    $redis = [regex]::Match($services, '(?m)^ *# *redis:[ \t]*\n(?: *#.*(?:\n|\z))+')
    if (-not $sqlServer.Success) { 'integration.yml has no mssql service to put another one beside' }
    if (-not $redis.Success) {
        'integration.yml does not say, beside its SQL Server service, what to add when the tests need Redis (a commented redis: service block)'
    } elseif ($sqlServer.Success) {
        $block = [regex]::Replace($redis.Value, '(?m)^( *)# ?', '$1')
        if ($block -notmatch "\A$($sqlServer.Groups['indent'].Value)redis:") { 'the commented redis: block does not line up with mssql: once its "# " is removed, so uncommenting it breaks the file' }
        $image = [regex]::Match($block, '(?m)^\s+image:\s*(?<image>\S+)').Groups['image'].Value
        if ($image -notmatch 'redis(:\d[\w.-]*)?@sha256:[0-9a-f]{64}$|redis:\d[\w.-]*$') { "the commented redis: block runs image '$image', which pins neither a version nor a digest" }
        if ($block -notmatch '(?m)^\s+- [''"]?6379:6379[''"]?\s*$') { 'the commented redis: block does not publish port 6379 to the runner' }
        if ($block -notmatch '--health-cmd') { 'the commented redis: block has no health check, so the tests could start before Redis answers' }
    }

    # The README says it too, where it describes the workflow: in one table row or one paragraph.
    $readme = Join-Path $AppRoot 'README.md'
    $passages = if (Test-Path $readme) { @(((Get-Content $readme -Raw) -replace '\r\n', "`n") -split '\n\s*\n|\n(?=\|)') } else { @() }
    if (-not @($passages | Where-Object { $_ -match 'integration\.yml' -and $_ -cmatch '\bRedis\b' })) {
        'README.md does not say, where it names integration.yml, how the tests get a Redis'
    }
}

# The bash that runs a workflow step here: Git's own on Windows, where the first bash on the path can
# be the Linux subsystem's, which sees neither this dotnet nor these paths.
function Get-BashPath {
    if (-not $IsWindows) { return (Get-Command bash -ErrorAction Stop | Select-Object -First 1).Source }
    $git = (Get-Command git -ErrorAction Stop | Select-Object -First 1).Source
    foreach ($relative in '../bin/bash.exe', '../../bin/bash.exe') {
        $bash = [IO.Path]::GetFullPath((Join-Path (Split-Path $git) $relative))
        if (Test-Path $bash) { return $bash }
    }
    throw "No Git bash beside $git, so the workflow's Test step cannot be run."
}

# Runs the workflow's own Test script over an integration solution of two projects, as the runner
# would after a second one is added: once with a failing test in the FIRST project and once green. The
# second project sits outside Tests/Integration, because the solution is what says which projects run.
# Each run must give the upload one report per project, and each report's path must name its project:
# a name made of the clock is unique only until two projects finish in the same instant. The two
# projects take the app's SDK pin and package source and nothing else of it, so the workflow alone has
# to keep the reports apart.
function Get-IntegrationReportProblems {
    param([string] $AppRoot, [string] $AppName, [string] $ProbeRoot)

    $steps = @(Get-WorkflowSteps -Text (Get-Content (Join-Path $AppRoot '.github/workflows/integration.yml') -Raw))
    $test = @($steps | Where-Object { (Get-WorkflowStepScript -Step $_) -match '\bdotnet test\b' })
    $upload = @($steps | Where-Object { $_ -match 'uses:\s*actions/upload-artifact@' })
    if ($test.Count -ne 1 -or $upload.Count -ne 1) { return 'integration.yml has no single Test step and upload step to run' }
    $script = Get-WorkflowStepScript -Step $test[0]
    $uploadPath = [regex]::Match($upload[0], '(?m)^\s+path:[ \t]*(?<path>[^|>\s].*?)[ \t]*$').Groups['path'].Value
    if (-not $uploadPath) { return 'the upload step of integration.yml gives no one-line path' }
    $xunit = [regex]::Match((Get-Content (Join-Path $AppRoot 'Directory.Packages.props') -Raw), 'Include="xunit\.v3" Version="([^"]+)"').Groups[1].Value
    if (-not $xunit) { return 'Directory.Packages.props pins no xunit.v3 to build the two small projects with' }

    if (Test-Path $ProbeRoot) { Remove-Item -Recurse -Force $ProbeRoot }
    $projects = @("Tests/Integration/$AppName.Integration.Tests/$AppName.Integration.Tests.csproj", "Tests/Storage/$AppName.Storage.Tests/$AppName.Storage.Tests.csproj")
    $names = @($projects | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) })
    foreach ($project in $projects) {
        $file = Join-Path $ProbeRoot $project
        New-Item -ItemType Directory -Path (Split-Path $file) -Force | Out-Null
        Set-Content $file '<Project Sdk="Microsoft.NET.Sdk" />'
        $body = if ($project -eq $projects[0]) { 'Xunit.Assert.Null(System.Environment.GetEnvironmentVariable("REPORT_PROBE_FAIL"));' } else { '' }
        Set-Content (Join-Path (Split-Path $file) 'ProbeTests.cs') "public class ProbeTests { [Xunit.Fact] public void Runs() { $body } }"
    }
    Set-Content (Join-Path $ProbeRoot "$AppName.Integration.slnx") (@('<Solution>') + @($projects | ForEach-Object { "  <Project Path=`"$_`" />" }) + @('</Solution>'))
    Set-Content (Join-Path $ProbeRoot 'Directory.Build.props') "<Project><PropertyGroup><TargetFramework>net10.0</TargetFramework><OutputType>Exe</OutputType><IsTestProject>true</IsTestProject></PropertyGroup><ItemGroup><PackageReference Include=`"xunit.v3`" Version=`"$xunit`" /></ItemGroup></Project>"
    foreach ($empty in 'Directory.Build.targets', 'Directory.Packages.props') { Set-Content (Join-Path $ProbeRoot $empty) '<Project />' }
    foreach ($own in 'global.json', 'nuget.config') { Copy-Item (Join-Path $AppRoot $own) $ProbeRoot }

    $bash = Get-BashPath
    $shell = @(if ($test[0] -match '(?m)^\s+shell:\s*bash\s*$') { '-eo'; 'pipefail' } else { '-e' })
    $saved = @{ RUNNER_TEMP = $env:RUNNER_TEMP; REPORT_PROBE_FAIL = $env:REPORT_PROBE_FAIL }
    Push-Location $ProbeRoot
    try {
        $build = @(dotnet build "$AppName.Integration.slnx" -c Release 2>&1 | ForEach-Object { "$_" })
        if ($LASTEXITCODE -ne 0) { return "the two small projects do not build:`n    $(($build | Select-Object -Last 5) -join "`n    ")" }

        foreach ($failing in $true, $false) {
            $label = if ($failing) { 'a failing test in the first project' } else { 'every test green' }
            $runnerTemp = (Join-Path $ProbeRoot "runner-$(if ($failing) { 'red' } else { 'green' })") -replace '\\', '/'
            New-Item -ItemType Directory -Path $runnerTemp | Out-Null
            $scriptText = $script -replace '\$\{\{\s*runner\.temp\s*\}\}', $runnerTemp
            if ($scriptText.Contains('${{')) { return "the Test step holds an expression only GitHub can resolve: $script" }
            [IO.File]::WriteAllText((Join-Path $ProbeRoot 'test-step.sh'), "$scriptText`n")

            $env:RUNNER_TEMP = $runnerTemp
            $env:REPORT_PROBE_FAIL = if ($failing) { '1' } else { $null }
            $output = @(& $bash @shell 'test-step.sh' 2>&1 | ForEach-Object { "$_" })
            $exit = $LASTEXITCODE
            if ($failing -and $exit -eq 0) { "with ${label}, the Test step passed" }
            if (-not $failing -and $exit -ne 0) { "with ${label}, the Test step failed with exit code ${exit}:`n    $(($output | Select-Object -Last 8) -join "`n    ")" }

            # What the upload would take: its glob, over what this run left on the disk.
            $glob = $uploadPath -replace '\$\{\{\s*runner\.temp\s*\}\}', $runnerTemp
            if ($glob -notmatch '^([A-Za-z]:)?/') { $glob = ($ProbeRoot -replace '\\', '/') + "/$glob" }
            $pattern = '^' + ([regex]::Escape($glob) -replace '\\\*\\\*/', '(?:.*/)?' -replace '\\\*\\\*', '.*' -replace '\\\*', '[^/]*') + '$'
            $reports = @(Get-ChildItem -Path $ProbeRoot -Recurse -File -Filter '*.xml' |
                Where-Object { $_.FullName -notmatch '[\\/]obj[\\/]' -and ($_.FullName -replace '\\', '/') -match $pattern })
            $reported = @()
            foreach ($report in $reports) {
                $relative = $report.FullName.Substring($ProbeRoot.Length).TrimStart('\', '/')
                foreach ($assembly in @(([xml](Get-Content $report.FullName -Raw)).SelectNodes('//assembly/@name'))) {
                    $name = [IO.Path]::GetFileNameWithoutExtension(($assembly.Value -replace '\\', '/'))
                    $reported += $name
                    if (-not $relative.Contains($name)) { "with ${label}, the report of $name is $relative, a path that does not name its project, so another project's report can take its place" }
                }
            }
            foreach ($name in $names) {
                $count = @($reported | Where-Object { $_ -eq $name }).Count
                if ($count -ne 1) { "with ${label}, the artifact holds $count report(s) of $name, expected one ($($reports.Count) file(s) uploaded: $(($reports | ForEach-Object { $_.Name }) -join ', '))" }
            }
        }
    } finally {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
        $global:LASTEXITCODE = 0
        Pop-Location
    }
}

# ---- the first administrator of a local run ------------------------------------------------------
# The AppHost reads the email and the name from its own configuration, so a developer signs in under
# their own address without editing the file, and falls back to the example values of the shape. The
# README gives the command that sets them in the AppHost's user secrets. The seed's fitness test pins
# the AppHost in every app that builds it; here every shape's generated text is read, no build needed.
function Get-FirstAdministratorReadmeProblems {
    param([string] $ReadmePath, [string] $AppHostProject, [string] $Email)

    if (-not (Test-Path $ReadmePath)) { return "no README at $ReadmePath" }
    $text = (Get-Content $ReadmePath -Raw) -replace '\\\r?\n\s*', ' '
    $command = '(?m)^.*\bdotnet user-secrets\b(?=.*--project[ =]"?' + [regex]::Escape($AppHostProject) + '\b).*$'
    if ($text -notmatch $command) { "the README gives no 'dotnet user-secrets' command for $AppHostProject, so nothing says how to sign in under one's own address" }
    foreach ($key in 'FirstAdministrator:Email', 'FirstAdministrator:Name') {
        if (-not $text.Contains($key)) { "the README does not name the setting $key" }
    }
    if (-not $text.Contains($Email)) { "the README does not name $Email, the address when nobody set one" }
}

function Get-FirstAdministratorConfigurationProblems {
    param([string] $AppRoot, [string] $AppName, [bool] $Tenancy)

    $email, $name = if ($Tenancy) { 'admin@acme.example', 'Acme Administrator' } else { 'admin@example.com', 'Administrator' }
    $appHostProject = "Source/Hosting/$AppName.AppHost"
    $program = Join-Path $AppRoot "$appHostProject/Program.cs"
    if (-not (Test-Path $program)) { return "no $appHostProject/Program.cs" }
    $source = Get-Content $program -Raw
    foreach ($setting in @{ Key = 'Email'; Fallback = $email }, @{ Key = 'Name'; Fallback = $name }) {
        $read = '\bbuilder\.Configuration\b[^";]*"FirstAdministrator:' + $setting.Key + '"[^";]*"' + [regex]::Escape($setting.Fallback) + '"'
        if ($source -notmatch $read) { "the AppHost does not read FirstAdministrator:$($setting.Key) from its configuration with '$($setting.Fallback)' as the fallback" }
    }
    $project = Join-Path $AppRoot "$appHostProject/$AppName.AppHost.csproj"
    if (-not (Test-Path $project) -or (Get-Content $project -Raw) -notmatch '<UserSecretsId>[^<\s]+</UserSecretsId>') { 'the AppHost project has no UserSecretsId, so it reads no user secrets' }

    Get-FirstAdministratorReadmeProblems -ReadmePath (Join-Path $AppRoot 'README.md') -AppHostProject $appHostProject -Email $email
}

# A member of parsed JSON by path, or $null when any step of the path is missing (strict mode throws
# on a missing property otherwise).
function Get-JsonMember {
    param($Object, [string[]] $Path)

    foreach ($name in $Path) {
        if ($null -eq $Object -or -not $Object.PSObject.Properties[$name]) { return $null }
        $Object = $Object.$name
    }
    $Object
}

# The entries of the multi-line `param modules = [` array of infra/main.bicepparam, in order.
function Get-RecipeModules {
    param([string] $AppRoot)

    $paramFile = Join-Path $AppRoot 'infra/main.bicepparam'
    if (-not (Test-Path $paramFile)) { return @() }
    $block = [regex]::Match((Get-Content $paramFile -Raw), '(?ms)^param\s+modules\s*=\s*\[(.*?)^\s*\]')
    @([regex]::Matches($block.Groups[1].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
}

# A controller's own authorization, read from its attribute lines only: a comment that names an
# attribute (the prose about when to switch one) is not the attribute.
function Get-ControllerAuthorizationProblems {
    param([string] $Path, [bool] $SignedIn)

    if (-not (Test-Path $Path)) { return "no controller at $Path" }
    $text = Get-Content $Path -Raw
    $leaf = Split-Path $Path -Leaf
    $authorize = $text -match '(?m)^\s*\[Authorize\b'
    $anonymous = $text -match '(?m)^\s*\[AllowAnonymous\]'
    if ($SignedIn) {
        if (-not $authorize) { "$leaf carries no [Authorize] in an app with sign-in" }
        if ($anonymous) { "$leaf carries [AllowAnonymous] in an app with sign-in" }
    } else {
        if ($authorize) { "$leaf carries [Authorize] in an app without sign-in, where nothing issues a token, so every call is refused" }
        if (-not $anonymous) { "$leaf carries no [AllowAnonymous] in an app without sign-in" }
    }
}

# Whether a page requires a signed-in visitor: an [Authorize] attribute on the page, on its
# code-behind, or on an _Imports.razor in its folder or any folder above it up to the UI host's root.
function Test-PageAuthorized {
    param([string] $PagePath, [string] $UiRoot)

    $attribute = '(?m)^\s*@attribute\s+\[Authorize\b'
    $page = [IO.Path]::GetFullPath($PagePath)
    if ((Get-Content $page -Raw) -match $attribute) { return $true }
    if ((Test-Path "$page.cs") -and (Get-Content "$page.cs" -Raw) -match '(?m)^\s*\[Authorize\b') { return $true }

    $stop = [IO.Path]::GetFullPath($UiRoot).TrimEnd('\', '/')
    $folder = [IO.Path]::GetDirectoryName($page)
    while ($folder -and $folder.Length -ge $stop.Length) {
        $imports = Join-Path $folder '_Imports.razor'
        if ((Test-Path $imports) -and (Get-Content $imports -Raw) -match $attribute) { return $true }
        if ($folder.TrimEnd('\', '/') -eq $stop) { break }
        $folder = [IO.Path]::GetDirectoryName($folder)
    }
    return $false
}

function Get-PageAuthorizationProblems {
    param([string] $UiRoot, [string[]] $Pages, [bool] $SignedIn)

    foreach ($page in $Pages) {
        # Each page is in its aggregate's folder; the name alone finds it, and only once.
        $found = @(Get-ChildItem -Path (Join-Path $UiRoot 'Components/Pages') -Recurse -File -Filter "$page.razor")
        if ($found.Count -ne 1) { "$($found.Count) pages named $page.razor under $UiRoot, expected 1"; continue }
        $path = $found[0].FullName
        $authorized = Test-PageAuthorized -PagePath $path -UiRoot $UiRoot
        if ($SignedIn -and -not $authorized) { "$page.razor carries no [Authorize] (on the page, its code-behind or an _Imports.razor above it) in an app with sign-in" }
        if (-not $SignedIn -and $authorized) { "$page.razor carries [Authorize] in an app without sign-in" }
    }
}

# C3: an app without sign-in holds nothing of it. No path names Identity, no file names a piece of
# sign-in, the first module's controller stays anonymous and no UI component requires a signed-in
# visitor. Asserted on every case that leaves the option out or has it ignored.
function Get-SignInAbsenceProblems {
    param([string] $AppRoot, [string] $AppName, [string] $Module)

    $problems = @()
    $tree = Get-GeneratedTree -AppRoot $AppRoot

    $named = @($tree | ForEach-Object { $_.FullName.Substring($AppRoot.Length) } | Where-Object { $_ -cmatch 'Identity' })
    if ($named) {
        $problems += "$($named.Count) path(s) name Identity, e.g.:`n    $(($named | Select-Object -First 5) -join "`n    ")"
    }

    $regex = ($signInOnlyNames | ForEach-Object { [regex]::Escape($_) }) -join '|'
    $hits = @($tree | Where-Object { -not $_.PSIsContainer } | ForEach-Object {
            $hit = Select-String -Path $_.FullName -Pattern $regex -CaseSensitive -List
            if ($hit) { "$($_.FullName.Substring($AppRoot.Length)) line $($hit.LineNumber) names $($hit.Matches[0].Value)" }
        })
    if ($hits) {
        $problems += "$($hits.Count) file(s) name a piece of sign-in, e.g.:`n    $(($hits | Select-Object -First 10) -join "`n    ")"
    }

    $problems += @(Get-ControllerAuthorizationProblems -SignedIn $false `
            -Path (Join-Path $AppRoot "Source/Modules/$Module/$AppName.$Module.API/Controllers/${Module}Controller.cs"))

    $components = Join-Path $AppRoot "Source/Hosts/UI/$AppName.UI.Web/Components"
    if (-not (Test-Path $components)) {
        $problems += "no UI host components folder at $components"
    } else {
        $gated = @(Get-ChildItem -Path $components -Recurse -File -Include '*.razor', '*.razor.cs' |
            Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' } |
            Where-Object {
                $text = Get-Content $_.FullName -Raw
                $text -match '(?m)^\s*@attribute\s+\[Authorize\b' -or $text -match '(?m)^\s*\[Authorize\b'
            } | ForEach-Object { $_.Name })
        if ($gated) { $problems += "$($gated.Count) UI component file(s) carry [Authorize]: $($gated -join ', ')" }
    }

    $problems
}

# C2: an app with sign-in holds all of it. The module's eight projects on disk and in the solution, a
# shipped first migration, both hosts and the orchestration project wired, the module registered with
# the identifier alias and the architecture map, the first module behind [Authorize], and no template
# marker left anywhere.
function Get-SignInPresenceProblems {
    param([string] $AppRoot, [string] $AppName, [string] $Module)

    $problems = @()
    $read = {
        param([string] $Relative)
        $full = Join-Path $AppRoot $Relative
        if (Test-Path $full) { Get-Content $full -Raw } else { $script:missingFiles += $Relative; '' }
    }
    $script:missingFiles = @()

    $solution = & $read "$AppName.slnx"
    $projects = @(
        foreach ($layer in 'Shared', 'Domain', 'Application', 'Infrastructure', 'API') {
            "Source/Modules/Identity/$AppName.Identity.$layer/$AppName.Identity.$layer.csproj"
        }
        "Source/Hosting/$AppName.Migrations.SqlServer.Identity/$AppName.Migrations.SqlServer.Identity.csproj"
        foreach ($tested in 'Domain', 'Application') {
            "Tests/Modules/Identity/$AppName.Identity.$tested.Tests/$AppName.Identity.$tested.Tests.csproj"
        }
    )
    foreach ($project in $projects) {
        if (-not (Test-Path (Join-Path $AppRoot $project))) { $problems += "no $project" }
        if (-not $solution.Contains("Path=`"$project`"")) { $problems += "$AppName.slnx does not list $project" }
    }

    # The host migrates the Identity database at startup, so its first migration ships.
    $migrations = @(Get-ChildItem -Path (Join-Path $AppRoot "Source/Hosting/$AppName.Migrations.SqlServer.Identity/Migrations") -File -Filter '*.cs' -ErrorAction SilentlyContinue)
    if (-not @($migrations | Where-Object { $_.Name -match '^\d{14}_\w+\.cs$' })) { $problems += 'the Identity migrations project ships no migration' }
    if (-not @($migrations | Where-Object { $_.Name -like '*ModelSnapshot.cs' })) { $problems += 'the Identity migrations project ships no model snapshot' }

    # The API host: the module loaded, its two projects referenced, its own token issuer, its settings.
    $webProgram = & $read "Source/Hosts/$AppName.Web/Program.cs"
    if ($webProgram -notmatch 'AddCommonAuthentication\(') { $problems += 'the API host does not call AddCommonAuthentication' }
    if ($webProgram -notmatch 'typeof\(IdentityModule\)\.Assembly') { $problems += 'the API host does not load the Identity module (typeof(IdentityModule).Assembly)' }
    $webProject = & $read "Source/Hosts/$AppName.Web/$AppName.Web.csproj"
    foreach ($reference in "$AppName.Identity.API.csproj", "$AppName.Migrations.SqlServer.Identity.csproj") {
        if (-not $webProject.Contains($reference)) { $problems += "the API host does not reference $reference" }
    }
    $settingsText = & $read "Source/Hosts/$AppName.Web/appsettings.json"
    if ($settingsText) {
        $settings = $settingsText | ConvertFrom-Json
        if ((Get-JsonMember $settings 'Modules', 'Identity', 'Enabled') -ne $true) { $problems += 'appsettings.json does not enable Modules:Identity' }
        $assembly = Get-JsonMember $settings 'DataSources', 'Identity', 'SQLServerMigrationsAssembly'
        if ($assembly -ne "$AppName.Migrations.SqlServer.Identity") { $problems += "DataSources:Identity pins '$assembly', expected $AppName.Migrations.SqlServer.Identity" }
        foreach ($section in 'Jwt', 'FirstAdministrator') {
            if ($null -eq (Get-JsonMember $settings $section)) { $problems += "appsettings.json has no $section section" }
        }
    }

    # The UI host: the bearer on its typed client, the authorizing router, the first module's pages.
    $uiRoot = Join-Path $AppRoot "Source/Hosts/UI/$AppName.UI.Web"
    if ((& $read "Source/Hosts/UI/$AppName.UI.Web/Program.cs") -notmatch 'AuthDelegatingHandler') { $problems += 'the UI host puts no AuthDelegatingHandler on its typed client' }
    if ((& $read "Source/Hosts/UI/$AppName.UI.Web/Components/Routes.razor") -notmatch 'AuthorizeRouteView') { $problems += 'the UI router is not an AuthorizeRouteView' }
    $uiSettingsText = & $read "Source/Hosts/UI/$AppName.UI.Web/appsettings.json"
    if ($uiSettingsText -and (Get-JsonMember ($uiSettingsText | ConvertFrom-Json) 'SameOriginApiProxy', 'ForwardApiRequests') -ne $false) {
        $problems += 'the UI host does not turn SameOriginApiProxy:ForwardApiRequests off, so its public address forwards /api to the API'
    }
    if ($uiSettingsText -and (Get-JsonMember ($uiSettingsText | ConvertFrom-Json) 'SignIn', 'OfferPasswordReset') -ne $false) {
        $problems += 'the UI host does not turn SignIn:OfferPasswordReset off, so the sign-in page leads to a password recovery the API does not have'
    }
    $problems += @(Get-PageAuthorizationProblems -UiRoot $uiRoot -Pages @($Module) -SignedIn $true)

    # The orchestration project: the module's database and the two generated secrets.
    $appHost = & $read "Source/Hosting/$AppName.AppHost/Program.cs"
    if ($appHost -notmatch 'WithSQLServerDataSource\(\s*\w+\s*,\s*"Identity"\s*\)') { $problems += 'the AppHost routes no database to the Identity data source' }
    foreach ($parameter in 'jwt-signing-key', 'first-administrator-password') {
        if (-not $appHost.Contains("`"$parameter`"")) { $problems += "the AppHost declares no $parameter parameter" }
    }

    # Registered like every module: the identifier alias linked solution-wide, five lines in the map.
    if (-not (& $read 'Directory.Build.props').Contains("$AppName.Identity.GlobalUsings.IdentifierType.cs")) { $problems += 'Directory.Build.props does not link the Identity identifier alias' }
    $map = @(Get-ChildItem -Path (Join-Path $AppRoot "Tests/Architecture/$AppName.Architecture.Tests") -File -Filter '*ArchitectureMap.cs' -ErrorAction SilentlyContinue)
    $mapLines = if ($map.Count -eq 1) { ([regex]::Matches((Get-Content $map[0].FullName -Raw), [regex]::Escape('Module("Identity",'))).Count } else { 0 }
    if ($mapLines -ne 5) { $problems += "the architecture map names the Identity module on $mapLines line(s), expected 5 (one per layer)" }

    $problems += @(Get-ControllerAuthorizationProblems -SignedIn $true `
            -Path (Join-Path $AppRoot "Source/Modules/$Module/$AppName.$Module.API/Controllers/${Module}Controller.cs"))

    # No template marker survives anywhere: an unconverted region ships disabled code or a stray line.
    $markers = 'template:(begin|end)\b|//#(if|else|elif|endif)\b|<!--#(if|else|elif|endif)\b|@\*#(if|else|elif|endif)\b'
    $marked = @(Get-GeneratedTree -AppRoot $AppRoot | Where-Object { -not $_.PSIsContainer } | ForEach-Object {
            $hit = Select-String -Path $_.FullName -Pattern $markers -List
            if ($hit) { "$($_.FullName.Substring($AppRoot.Length)) line $($hit.LineNumber): $($hit.Line.Trim())" }
        })
    if ($marked) { $problems += "$($marked.Count) file(s) still carry a template marker:`n    $(($marked | Select-Object -First 10) -join "`n    ")" }

    foreach ($missing in @($script:missingFiles | Sort-Object -Unique)) { $problems += "no $missing" }
    $problems
}

# C4: what build/add-module.ps1 does in a sign-in app. Identity is a module folder like any other, so
# a script that takes the first folder under Source/Modules for the app's first module would hand
# Identity the outbox pin and the Default source. The first module stays the one the app was
# generated with: the outbox, every module's own DataSources entry (Identity's untouched), and the
# head of the recipe's modules array.
function Get-FirstModuleProblems {
    param([string] $AppRoot, [string] $AppName, [string] $FirstModule, [string] $NewModule)

    $problems = @()
    $settings = Get-Content (Join-Path $AppRoot "Source/Hosts/$AppName.Web/appsettings.json") -Raw | ConvertFrom-Json
    $outbox = Get-JsonMember $settings 'Outbox', 'DatabaseName'
    if ($outbox -ne $FirstModule) {
        $problems += "Outbox:DatabaseName is '$outbox', expected the first module $FirstModule"
    }
    foreach ($module in $FirstModule, $NewModule, 'Identity') {
        $assembly = Get-JsonMember $settings 'DataSources', $module, 'SQLServerMigrationsAssembly'
        if ($assembly -ne "$AppName.Migrations.SqlServer.$module") {
            $problems += "DataSources:$module pins '$assembly', expected $AppName.Migrations.SqlServer.$module"
        }
    }
    if ($null -eq (Get-JsonMember $settings 'ConnectionStrings', 'SQLServerConnectionString')) {
        $problems += 'the top-level SQLServerConnectionString (the Default fallback) was removed'
    }

    if (Test-Path (Join-Path $AppRoot 'infra/main.bicepparam')) {
        $modules = @(Get-RecipeModules -AppRoot $AppRoot)
        $head = if ($modules) { $modules[0] } else { '' }
        if ($head -ne $FirstModule) {
            $problems += "the modules array of infra/main.bicepparam starts with '$head', expected $FirstModule (its first entry is the Default source)"
        }
        $listed = @($modules | Where-Object { $_ -eq $NewModule }).Count
        if ($listed -ne 1) { $problems += "the modules array of infra/main.bicepparam lists $NewModule $listed time(s), expected 1" }
    }

    $problems
}

# C4, the other half: a module and pages added later follow the solution. With sign-in the module's
# controller carries [Authorize] and no [AllowAnonymous] and each page requires a signed-in visitor;
# without it both are anonymous as before.
function Get-LaterModuleAuthorizationProblems {
    param([string] $AppRoot, [string] $AppName, [string] $Module, [string[]] $Pages, [bool] $SignedIn)

    @(Get-ControllerAuthorizationProblems -SignedIn $SignedIn `
            -Path (Join-Path $AppRoot "Source/Modules/$Module/$AppName.$Module.API/Controllers/${Module}Controller.cs"))
    @(Get-PageAuthorizationProblems -UiRoot (Join-Path $AppRoot "Source/Hosts/UI/$AppName.UI.Web") -Pages $Pages -SignedIn $SignedIn)
}

# C5, absent: a recipe without sign-in names none of its pieces, and gives no Identity module a
# database.
function Get-SignInRecipeAbsenceProblems {
    param([string] $AppRoot)

    $regex = ($signInRecipeNames | ForEach-Object { [regex]::Escape($_) }) -join '|'
    $problems = @(foreach ($file in $deployRecipeFiles) {
            $full = Join-Path $AppRoot $file
            if (-not (Test-Path $full)) { "no $file"; continue }
            $hit = Select-String -Path $full -Pattern $regex -CaseSensitive -List
            if ($hit) { "$file line $($hit.LineNumber) names $($hit.Matches[0].Value)" }
        })
    if (@(Get-RecipeModules -AppRoot $AppRoot) -contains 'Identity') { $problems += 'the modules array of infra/main.bicepparam lists Identity' }
    $problems
}

# C5, present: the deploy recipe of a sign-in app. The parameter file, the workflow and the guide are
# read as text; main.bicep is read COMPILED (as the pass-through check above reads it), so the recipe
# stays free to shape its expressions, and a filled-in parameter file is compiled with warnings
# failing. Under -SkipBicep only the text half runs.
function Get-SignInRecipeProblems {
    param([string] $AppRoot, [switch] $SkipCompile)

    $problems = @()
    $read = {
        param([string] $Relative)
        $full = Join-Path $AppRoot $Relative
        if (Test-Path $full) { Get-Content $full -Raw } else { '' }
    }
    $mainBicep = & $read 'infra/main.bicep'
    $paramText = & $read 'infra/main.bicepparam'
    $workflow = & $read '.github/workflows/deploy.yml'
    $guide = & $read 'infra/DEPLOYMENT.md'

    # 1. main.bicepparam assigns every parameter; the two keys and the password come from the
    # environment with an empty default, never from a literal.
    $variables = @{}
    foreach ($name in 'jwtPrivateKeyPem', 'jwtPublicKeyPem', 'firstAdministratorPassword') {
        $m = [regex]::Match($paramText, "(?m)^param\s+$name\s*=\s*readEnvironmentVariable\(\s*'([A-Za-z_][A-Za-z0-9_]*)'\s*,\s*''\s*\)[ \t]*\r?$")
        if ($m.Success) { $variables[$name] = $m.Groups[1].Value } else { $problems += "infra/main.bicepparam does not read '$name' from readEnvironmentVariable('<VARIABLE>', '')" }
    }
    foreach ($name in 'firstAdministratorEmail', 'firstAdministratorName', 'firstAdministratorTenant') {
        if ($paramText -notmatch "(?m)^param\s+$name\s*=\s*\S") { $problems += "infra/main.bicepparam does not assign '$name'" }
    }

    # 2. deploy.yml: the key pair generated once (both halves held: left; none: generated; one: an
    # error), and the password handed over from the environment secret of the same name.
    foreach ($name in 'jwtPrivateKeyPem', 'jwtPublicKeyPem') {
        if ($variables.ContainsKey($name) -and -not $workflow.Contains($variables[$name])) {
            $problems += ".github/workflows/deploy.yml never sets $($variables[$name]), which main.bicepparam reads for '$name'"
        }
    }
    foreach ($secret in 'jwt-private-key', 'jwt-public-key') {
        if (-not $workflow.Contains($secret)) { $problems += ".github/workflows/deploy.yml never checks the vault for $secret" }
    }
    if ($workflow -notmatch 'openssl\s+(genpkey|genrsa)\b') { $problems += '.github/workflows/deploy.yml generates no key pair (openssl genpkey)' }
    $lines = @($workflow -split "\r?\n")
    $errorAt = @(for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '::error::' -and $lines[$i] -match 'jwt-(private|public)-key') { $i }
        })
    if (-not $errorAt) {
        $problems += '.github/workflows/deploy.yml reports no ::error:: naming the key pair, for a vault that holds only one half'
    } elseif (-not @($errorAt | Where-Object { ($lines[$_..([Math]::Min($_ + 2, $lines.Count - 1))] -join "`n") -match '\bexit\s+1\b' })) {
        $problems += '.github/workflows/deploy.yml reports a half-held key pair but does not exit 1 on it'
    }
    if ($variables.ContainsKey('firstAdministratorPassword')) {
        $handOver = '(?m)^\s*' + [regex]::Escape($variables['firstAdministratorPassword']) + '\s*:\s*\$\{\{\s*secrets\.FIRST_ADMINISTRATOR_PASSWORD\s*\}\}'
        if ($workflow -notmatch $handOver) {
            $problems += ".github/workflows/deploy.yml does not set $($variables['firstAdministratorPassword']) from the FIRST_ADMINISTRATOR_PASSWORD environment secret"
        }
    }

    # 3. DEPLOYMENT.md: a section on sign-in that sets the password from the clipboard and says to
    # delete it after the first sign-in.
    $section = @([regex]::Split($guide, '(?m)^(?=#{2,3} )') | Where-Object { $_ -match '^#{2,3} [^\r\n]*(?i:sign[- ]?in)' }) | Select-Object -First 1
    if (-not $section) {
        $problems += 'infra/DEPLOYMENT.md has no section on sign-in'
    } else {
        if ($section -notmatch 'Get-Clipboard\s*\|\s*gh secret set FIRST_ADMINISTRATOR_PASSWORD\b[^\r\n]*--env production') {
            $problems += 'the sign-in section of infra/DEPLOYMENT.md does not set FIRST_ADMINISTRATOR_PASSWORD from the clipboard (Get-Clipboard | gh secret set FIRST_ADMINISTRATOR_PASSWORD --env production)'
        }
        if ($section -notmatch '(?i)\bdelete') { $problems += 'the sign-in section of infra/DEPLOYMENT.md does not say to delete FIRST_ADMINISTRATOR_PASSWORD after the first sign-in' }
    }

    # 4. The Identity module's database, on the one SQL server the recipe declares: either as an entry
    # of the modules array (never the first, which is the Default source) or declared in main.bicep.
    $servers = ([regex]::Matches($mainBicep, "(?m)^resource\s+\w+\s+'Microsoft\.Sql/servers@")).Count
    if ($servers -ne 1) { $problems += "infra/main.bicep declares $servers SQL server(s), expected the one every module's database sits on" }
    $modules = @(Get-RecipeModules -AppRoot $AppRoot)
    if ($modules -contains 'Identity') {
        if ($modules[0] -eq 'Identity') { $problems += 'Identity heads the modules array of infra/main.bicepparam, which makes it the Default source' }
    } else {
        if ($mainBicep -notmatch 'DataSources__Identity__SQLServerConnectionString') {
            $problems += 'infra/main.bicep gives the API app no DataSources__Identity__SQLServerConnectionString'
        }
        $identityDatabase = @([regex]::Split($mainBicep, '(?m)^(?=resource\s)') | Where-Object {
                $_ -match "^resource\s+\w+\s+'Microsoft\.Sql/servers/databases@" -and $_ -cmatch 'Identity'
            })
        if (-not $identityDatabase) { $problems += 'infra/main.bicep creates no database for the Identity module' }
    }

    if ($SkipCompile) { return $problems }

    # 5. The compiled template: the parameters and their types, the vault secrets written only when
    # given, and what the API app reads.
    $json = @(& az bicep build --file (Join-Path $AppRoot 'infra/main.bicep') --stdout 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not $json) {
        $problems += "az bicep build produced no template for infra/main.bicep (exit code $LASTEXITCODE)"
        return $problems
    }
    $arm = ($json -join "`n") | ConvertFrom-Json -AsHashtable
    $definitions = if ($arm.ContainsKey('definitions')) { $arm['definitions'] } else { @{} }
    $wantedTypes = [ordered]@{
        jwtPrivateKeyPem = 'securestring'; jwtPublicKeyPem = 'securestring'; firstAdministratorPassword = 'securestring'
        firstAdministratorEmail = 'string'; firstAdministratorName = 'string'; firstAdministratorTenant = 'string'
    }
    foreach ($name in $wantedTypes.Keys) {
        if (-not $arm['parameters'].ContainsKey($name)) { $problems += "infra/main.bicep declares no '$name' parameter"; continue }
        $declared = $arm['parameters'][$name]
        $type = if ($declared.ContainsKey('type')) { $declared['type'] } else { $null }
        if (-not $type -and $declared.ContainsKey('$ref')) { $type = $definitions[($declared['$ref'] -split '/')[-1]]['type'] }
        if ($type -ne $wantedTypes[$name]) { $problems += "parameter '$name' is of type '$type', expected '$($wantedTypes[$name])'" }
    }

    $toText = { param($Value) (ConvertTo-Json -InputObject $Value -Depth 64 -Compress) -replace '\\u0027', "'" }
    $variableText = @{}
    if ($arm.ContainsKey('variables')) {
        foreach ($key in @($arm['variables'].Keys)) {
            if ($key -eq 'copy') {
                foreach ($loop in @($arm['variables']['copy'])) { $variableText[$loop['name']] = & $toText $loop }
            } else {
                $variableText[$key] = & $toText $arm['variables'][$key]
            }
        }
    }
    $expand = {
        param([string] $Text)
        $seen = @{}
        $pending = [System.Collections.Generic.Queue[string]]::new()
        $pending.Enqueue($Text)
        $all = [System.Text.StringBuilder]::new()
        while ($pending.Count -gt 0) {
            $next = $pending.Dequeue()
            [void] $all.AppendLine($next)
            foreach ($m in [regex]::Matches($next, "variables\('([^']+)'\)")) {
                $variable = $m.Groups[1].Value
                if (-not $seen.ContainsKey($variable) -and $variableText.ContainsKey($variable)) {
                    $seen[$variable] = $true
                    $pending.Enqueue($variableText[$variable])
                }
            }
        }
        $all.ToString()
    }

    $resources = if ($arm['resources'] -is [System.Collections.IDictionary]) { @($arm['resources'].Values) } else { @($arm['resources']) }
    $vaultSecrets = @($resources | Where-Object { $_['type'] -eq 'Microsoft.KeyVault/vaults/secrets' })
    foreach ($pair in @(
            @('jwtPrivateKeyPem', 'jwt-private-key'), @('jwtPublicKeyPem', 'jwt-public-key'),
            @('firstAdministratorPassword', 'first-administrator-password'))) {
        $parameter = $pair[0]
        $secretName = $pair[1]
        $writers = @($vaultSecrets | Where-Object { $_.ContainsKey('properties') -and (& $expand (& $toText $_['properties'])).Contains("parameters('$parameter')") })
        if ($writers.Count -ne 1) { $problems += "found $($writers.Count) vault secret resource(s) written from parameters('$parameter'), expected 1"; continue }
        if (-not (& $expand (& $toText $writers[0]['name'])).Contains($secretName)) {
            $problems += "the vault secret written from parameters('$parameter') is not named $secretName"
        }
        $condition = if ($writers[0].ContainsKey('condition')) { & $expand (& $toText $writers[0]['condition']) } else { '' }
        if (-not $condition.Contains("empty(parameters('$parameter'))")) {
            $problems += "the vault secret $secretName is written even when parameters('$parameter') is empty, so a run that does not supply it would overwrite the stored value"
        }
    }

    $api = @($resources | Where-Object {
            $_['type'] -eq 'Microsoft.App/containerApps' -and $_['properties'] -and $_['properties']['template'] -and
            (& $toText $_['properties']['template']['containers']).Contains("parameters('apiImage')")
        })
    if ($api.Count -ne 1) {
        $problems += "found $($api.Count) container app(s) running parameters('apiImage'), expected 1"
    } else {
        $environment = & $expand (& $toText $api[0]['properties']['template']['containers'])
        $secrets = & $expand (& $toText $api[0]['properties']['configuration'])
        # Matched in both spellings the compiler emits: a JSON object and a createObject() call.
        $entries = [ordered]@{
            'Jwt__SigningAlgorithm = RS256'                                      = 'Jwt__SigningAlgorithm["'']\s*,\s*["'']value["'']\s*[,:]\s*["'']RS256["'']'
            'Jwt__RsaPrivateKeyPem as a secret reference'                        = 'Jwt__RsaPrivateKeyPem["'']\s*,\s*["'']secretRef["'']'
            'Jwt__RsaPublicKeyPem as a secret reference'                         = 'Jwt__RsaPublicKeyPem["'']\s*,\s*["'']secretRef["'']'
            'FirstAdministrator__Email from parameters(firstAdministratorEmail)'   = 'FirstAdministrator__Email["'']\s*,\s*["'']value["'']\s*[,:]\s*"?\[?parameters\(''firstAdministratorEmail''\)'
            'FirstAdministrator__Name from parameters(firstAdministratorName)'     = 'FirstAdministrator__Name["'']\s*,\s*["'']value["'']\s*[,:]\s*"?\[?parameters\(''firstAdministratorName''\)'
            'FirstAdministrator__Tenant from parameters(firstAdministratorTenant)' = 'FirstAdministrator__Tenant["'']\s*,\s*["'']value["'']\s*[,:]\s*"?\[?parameters\(''firstAdministratorTenant''\)'
            'FirstAdministrator__Password as a secret reference'                 = 'FirstAdministrator__Password["'']\s*,\s*["'']secretRef["'']'
        }
        foreach ($what in $entries.Keys) {
            if ($environment -notmatch $entries[$what]) { $problems += "the API app's environment has no $what" }
        }
        if (-not $environment.Contains("empty(parameters('firstAdministratorPassword'))")) {
            $problems += "the API app reads FirstAdministrator__Password whether or not parameters('firstAdministratorPassword') is empty, so removing the secret after the first sign-in breaks the next deployment"
        }
        foreach ($secret in 'jwt-private-key', 'jwt-public-key', 'first-administrator-password') {
            if (-not $secrets.Contains($secret)) { $problems += "the API app's secrets do not reference the vault secret $secret" }
        }
        if (-not $secrets.Contains("empty(parameters('firstAdministratorPassword'))")) {
            $problems += "the API app references the vault secret first-administrator-password whether or not parameters('firstAdministratorPassword') is empty"
        }
    }

    # 6. A filled-in parameter file compiles, written beside the real one so its using path resolves;
    # the three secrets come from placeholder environment variables, as deploy.yml supplies them.
    $literals = @{ firstAdministratorEmail = 'admin@example.com'; firstAdministratorName = 'First Administrator'; firstAdministratorTenant = 'acme' }
    $filled = $paramText
    foreach ($name in $literals.Keys) {
        $filled = [regex]::Replace($filled, "(?m)^param\s+$name\s*=[^\r\n]*", "param $name = '$($literals[$name])'")
    }
    $scratch = Join-Path $AppRoot 'infra/main.signin.bicepparam'
    $saved = @{}
    try {
        Set-Content -Path $scratch -Value $filled -NoNewline
        foreach ($variable in @($variables.Values)) {
            $saved[$variable] = [Environment]::GetEnvironmentVariable($variable)
            [Environment]::SetEnvironmentVariable($variable, 'placeholder')
        }
        try {
            Invoke-BicepCompile -AppRoot $AppRoot -Relative 'infra/main.signin.bicepparam'
        } catch {
            $problems += "a filled-in copy of main.bicepparam does not compile: $($_.Exception.Message)"
        }
    } finally {
        Remove-Item -Path $scratch -Force -ErrorAction SilentlyContinue
        foreach ($variable in @($saved.Keys)) { [Environment]::SetEnvironmentVariable($variable, $saved[$variable]) }
    }

    $problems
}

# ---- tenancy off (--no-tenancy) ------------------------------------------------------------------
# The reference app is multi-tenant: its entities carry a tenant (ITenantEntity, TenantId), the API
# host resolves one (AddMultiTenancy and its Tenancy section), the UI host names it from the address
# the visitor used (AddTenantFromBrowserHost, BrowserHostTenants), the local stack runs two of them
# and the deploy recipe has parameters for them. --no-tenancy is a shape option like --flat: it
# removes all of that and adds nothing, on every shape (every engine, with or without the
# orchestration project, with or without sign-in), and like every shape option it drops the shipped
# migrations, which describe a schema with a tenant column. Every check below returns the problems
# it found (an empty result is a pass), the way the sign-in checks above do.

# The names of tenancy, the word tenant itself among them, matched case-insensitively in EVERY
# generated file: documents, resources and copy-only files included, as the sign-in absence sweep
# reads them. A copy-only file ships the same text to both shapes, so it says nothing of tenancy or
# comes in two whole-file variants. Tenancy with a capital T is matched case-sensitively on top: that
# is how a settings section or a C# identifier spells it, while prose may still say multi-tenancy.
$tenancyNames = @(
    'ITenantEntity', 'TenantId', 'AddMultiTenancy', 'BrowserHostTenants', 'AddTenantFromBrowserHost',
    'X-Tenant-Id', 'tenant_id', 'acme', 'globex', 'dedicatedTenants', 'generatedAddressTenant',
    'customDomainTenants', 'firstAdministratorTenant', 'FirstAdministrator__Tenant', 'tenant'
)

# The one other meaning of the word: the Entra directory the deploy recipe signs in to and creates
# its Key Vault in. Azure spells that tenant and accepts nothing else (the azure/login input, the
# vault's tenantId property, the repository variable bootstrap.ps1 prints), so these exact spellings,
# in the six recipe files only, are taken out of a line before it is read. Longest first.
$azureDirectorySpellings = @(
    'tenant-id: ${{ vars.AZURE_TENANT_ID }}'
    'tenantId: subscription().tenantId'
    '$($account.tenantId)'
    'AZURE_TENANT_ID'
)

# The first line of each file that names tenancy, and every path that does, under the given roots
# (folders or single files). Build output is skipped.
function Find-TenancyResidue {
    param([string] $AppRoot, [string[]] $Roots)

    $named = '(?i)' + (($tenancyNames | ForEach-Object { [regex]::Escape($_) }) -join '|')
    $recipe = @($deployRecipeFiles | ForEach-Object { [IO.Path]::GetFullPath((Join-Path $AppRoot $_)) })
    foreach ($root in $Roots) {
        if (-not (Test-Path $root)) { "no $root to read, so the sweep would pass having read nothing"; continue }
        $items = if (Test-Path $root -PathType Leaf) {
            @(Get-Item -Path $root -Force)
        } else {
            @(Get-ChildItem -Path $root -Recurse -Force | Where-Object { $_.FullName -notmatch '[\\/](bin|obj)([\\/]|$)' })
        }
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

# N1: the option, as dotnet new describes it: a switch, off unless given.
function Get-NoTenancyOptionProblems {
    $help = @(dotnet new mmca-app -h 2>&1 | ForEach-Object { "$_" })
    $global:LASTEXITCODE = 0
    $at = -1
    for ($i = 0; $i -lt $help.Count; $i++) {
        if ($help[$i] -match '^\s+(-[\w-]+, )?--no-tenancy(\s|$)') { $at = $i; break }
    }
    if ($at -lt 0) { return 'dotnet new mmca-app -h lists no --no-tenancy option' }

    $block = @($help[$at])
    for ($i = $at + 1; $i -lt $help.Count -and $help[$i] -notmatch '^\s+-'; $i++) { $block += $help[$i] }
    $text = $block -join "`n"
    if ($text -notmatch 'Type:\s*bool\b') { '--no-tenancy is not a switch (Type: bool)' }
    if ($text -notmatch 'Default:\s*false\b') { '--no-tenancy is not off unless given (Default: false)' }
}

# N2: an app generated with --no-tenancy names no tenancy anywhere, in no file and in no path.
function Get-TenancyAbsenceProblems {
    param([string] $AppRoot)

    $null = Get-GeneratedTree -AppRoot $AppRoot
    $hits = @(Find-TenancyResidue -AppRoot $AppRoot -Roots @($AppRoot))
    if ($hits) {
        "$($hits.Count) file(s) or path(s) name tenancy, e.g.:`n    $(($hits | Select-Object -First 15) -join "`n    ")"
    }
}

# N4 and N5: whether one module is tenant-aware. With tenancy its aggregate implements ITenantEntity
# and declares TenantId; without it nothing in the module's own two trees names tenancy (its
# migrations project is left out: once dotnet ef has run there, the framework's own tables carry a
# tenant column whatever the app's shape, and that is provider output, not template output).
function Get-ModuleTenancyProblems {
    param([string] $AppRoot, [string] $AppName, [string] $Module, [string] $Aggregate, [bool] $Tenancy)

    $aggregateFile = Join-Path $AppRoot "Source/Modules/$Module/$AppName.$Module.Domain/$Module/$Aggregate.cs"
    if (-not (Test-Path $aggregateFile)) { return "no aggregate at $aggregateFile" }

    if ($Tenancy) {
        $text = Get-Content $aggregateFile -Raw
        if ($text -cnotmatch "(?m)^\s*public\s+(sealed\s+)?class\s+$Aggregate\b[^\r\n{]*\bITenantEntity\b") { "$Aggregate does not implement ITenantEntity in a tenant-aware app" }
        if ($text -cnotmatch '(?m)^\s*public\s+string\s+TenantId\b') { "$Aggregate declares no TenantId in a tenant-aware app" }
    } else {
        $hits = @(Find-TenancyResidue -AppRoot $AppRoot -Roots @(
                (Join-Path $AppRoot "Source/Modules/$Module"),
                (Join-Path $AppRoot "Tests/Modules/$Module")))
        if ($hits) { "module $Module names tenancy in an app without it, e.g.:`n    $(($hits | Select-Object -First 10) -join "`n    ")" }
    }
}

# N4: the default still carries tenancy, so a wiring mistake that strips it from every shape fails.
function Get-TenancyPresenceProblems {
    param([string] $AppRoot, [string] $AppName, [string] $Module, [string] $Aggregate)

    @(Get-ModuleTenancyProblems -AppRoot $AppRoot -AppName $AppName -Module $Module -Aggregate $Aggregate -Tenancy $true)
    $program = Join-Path $AppRoot "Source/Hosts/$AppName.Web/Program.cs"
    if (-not (Test-Path $program)) {
        "no API host Program.cs at $program"
    } elseif ((Get-Content $program -Raw) -cnotmatch '(?m)^[^/\r\n]*\bAddMultiTenancy\(') {
        'the API host does not call AddMultiTenancy'
    }
}

# The `dotnet ef migrations add` commands a generated README gives, one line each.
function Get-ReadmeMigrationCommands {
    param([string] $Text)

    $joined = $Text -replace '\\\r?\n\s*', ' '
    @([regex]::Matches($joined, '(?m)^[ \t]*dotnet ef migrations add [^\r\n]+') | ForEach-Object { $_.Value.Trim() })
}

# N3: like the other shape options, no module migration ships: each named module's Migrations folder
# holds its .editorconfig and no migration, and the generated README gives the command that creates
# the first one for that module's migrations project.
function Get-UnshippedMigrationProblems {
    param([string] $AppRoot, [string] $AppName, [string] $Engine, [string[]] $Modules)

    $readme = Join-Path $AppRoot 'README.md'
    $commands = if (Test-Path $readme) { @(Get-ReadmeMigrationCommands -Text (Get-Content $readme -Raw)) } else { @() }
    if (-not (Test-Path $readme)) { 'no README.md' }
    foreach ($module in $Modules) {
        $project = "Source/Hosting/$AppName.Migrations.$Engine.$module"
        $folder = Join-Path $AppRoot "$project/Migrations"
        if (-not (Test-Path $folder)) { "no $project/Migrations folder"; continue }
        $shipped = @(Get-ChildItem -Path $folder -File -Filter '*.cs')
        if ($shipped) { "$project ships $($shipped.Count) migration file(s) (e.g. $($shipped[0].Name)), which describe a schema this shape does not have" }
        if (-not (Test-Path (Join-Path $folder '.editorconfig'))) { "$project/Migrations has no .editorconfig, so the first migration fails the build on analyzer errors" }
        if (-not @($commands | Where-Object { $_ -match ('--project\s+' + [regex]::Escape($project) + '(\s|$)') })) {
            "README.md gives no 'dotnet ef migrations add' command for $project, so nothing tells the reader to create its first migration"
        }
    }
}

# The text of a compiled template value with the text of every variable it names, transitively.
function Expand-ArmText {
    param($Arm, $Value)

    $toText = { param($Item) (ConvertTo-Json -InputObject $Item -Depth 64 -Compress) -replace '\\u0027', "'" }
    $variableText = @{}
    if ($Arm.ContainsKey('variables')) {
        foreach ($key in @($Arm['variables'].Keys)) {
            if ($key -eq 'copy') {
                foreach ($loop in @($Arm['variables']['copy'])) { $variableText[$loop['name']] = & $toText $loop }
            } else {
                $variableText[$key] = & $toText $Arm['variables'][$key]
            }
        }
    }
    $seen = @{}
    $pending = [System.Collections.Generic.Queue[string]]::new()
    $pending.Enqueue((& $toText $Value))
    $all = [System.Text.StringBuilder]::new()
    while ($pending.Count -gt 0) {
        $next = $pending.Dequeue()
        [void] $all.AppendLine($next)
        foreach ($m in [regex]::Matches($next, "variables\('([^']+)'\)")) {
            $variable = $m.Groups[1].Value
            if (-not $seen.ContainsKey($variable) -and $variableText.ContainsKey($variable)) {
                $seen[$variable] = $true
                $pending.Enqueue($variableText[$variable])
            }
        }
    }
    $all.ToString()
}

# N6: the deploy recipe of an app without tenancy. None of the tenant parameters, in the text or in
# the compiled template; and a custom domain is still offered, as a plain host name: the managed
# certificate is issued per entry of one array parameter of strings, empty by default, which the UI
# app's ingress binds too, and a parameter file that names one domain compiles with warnings failing.
# Under -SkipBicep only the text half runs.
function Get-TenancyRecipeProblems {
    param([string] $AppRoot, [switch] $SkipCompile)

    $problems = @()
    $tenantParameters = @('dedicatedTenants', 'generatedAddressTenant', 'customDomainTenants', 'firstAdministratorTenant')
    foreach ($file in 'infra/main.bicep', 'infra/main.bicepparam') {
        $full = Join-Path $AppRoot $file
        if (-not (Test-Path $full)) { $problems += "no $file"; continue }
        $text = Get-Content $full -Raw
        foreach ($name in $tenantParameters) {
            if ($text -match "(?m)^\s*param\s+$name\b") { $problems += "$file declares or assigns the tenant parameter '$name'" }
        }
    }
    if ($SkipCompile) { return $problems }

    $json = @(& az bicep build --file (Join-Path $AppRoot 'infra/main.bicep') --stdout 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not $json) {
        $problems += "az bicep build produced no template for infra/main.bicep (exit code $LASTEXITCODE)"
        return $problems
    }
    $arm = ($json -join "`n") | ConvertFrom-Json -AsHashtable
    $parameters = $arm['parameters']
    $definitions = if ($arm.ContainsKey('definitions')) { $arm['definitions'] } else { @{} }
    foreach ($name in @($parameters.Keys | Where-Object { $_ -match '(?i)tenant' })) {
        $problems += "the compiled template declares the parameter '$name'"
    }

    $resources = if ($arm['resources'] -is [System.Collections.IDictionary]) { @($arm['resources'].Values) } else { @($arm['resources']) }
    $certificates = @($resources | Where-Object { $_['type'] -eq 'Microsoft.App/managedEnvironments/managedCertificates' })
    if ($certificates.Count -ne 1) {
        $problems += "found $($certificates.Count) managed certificate resource(s), expected the one issued per custom domain"
        return $problems
    }
    $certificateText = Expand-ArmText -Arm $arm -Value $certificates[0]
    $lists = @([regex]::Matches($certificateText, "parameters\('([^']+)'\)") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique |
        Where-Object { $parameters.ContainsKey($_) -and $parameters[$_]['type'] -eq 'array' })
    if ($lists.Count -ne 1) {
        $problems += "the managed certificate resource reads $($lists.Count) array parameter(s), expected the one list of custom domains"
        return $problems
    }
    $domains = $lists[0]
    $declared = $parameters[$domains]
    if ($declared.ContainsKey('items')) {
        $items = $declared['items']
        $itemType = if ($items.ContainsKey('type')) { $items['type'] } elseif ($items.ContainsKey('$ref')) { $definitions[($items['$ref'] -split '/')[-1]]['type'] } else { $null }
        if ($itemType -ne 'string') { $problems += "parameter '$domains' takes '$itemType' entries, expected plain host names (string)" }
    }
    if (-not $declared.ContainsKey('defaultValue') -or @($declared['defaultValue']).Count -ne 0) {
        $problems += "parameter '$domains' has no empty default, so an app with no custom domain must still name one"
    }

    $ui = @($resources | Where-Object {
            $_['type'] -eq 'Microsoft.App/containerApps' -and $_['properties'] -and $_['properties']['template'] -and
            (Expand-ArmText -Arm $arm -Value $_['properties']['template']['containers']).Contains("parameters('uiImage')")
        })
    if ($ui.Count -ne 1) {
        $problems += "found $($ui.Count) container app(s) running parameters('uiImage'), expected 1"
    } elseif (-not (Expand-ArmText -Arm $arm -Value $ui[0]['properties']['configuration']).Contains("parameters('$domains')")) {
        $problems += "the UI app's ingress does not bind the custom domains of parameters('$domains')"
    }

    # A parameter file that names one custom domain, written beside the real one so its using path
    # resolves, compiles with warnings failing.
    $paramText = Get-Content (Join-Path $AppRoot 'infra/main.bicepparam') -Raw
    $oneDomain = "param $domains = [`r`n  'support.example.com'`r`n]"
    $assignment = [regex]::Match($paramText, "(?m)^param\s+$domains\s*=\s*\[\s*\]")
    $filled = if ($assignment.Success) {
        $paramText.Remove($assignment.Index, $assignment.Length).Insert($assignment.Index, $oneDomain)
    } else {
        $paramText.TrimEnd() + "`r`n" + $oneDomain + "`r`n"
    }
    $scratch = Join-Path $AppRoot 'infra/main.notenancy.bicepparam'
    try {
        Set-Content -Path $scratch -Value $filled -NoNewline
        try {
            Invoke-BicepCompile -AppRoot $AppRoot -Relative 'infra/main.notenancy.bicepparam'
        } catch {
            $problems += "a parameter file naming one custom domain in '$domains' does not compile: $($_.Exception.Message)"
        }
    } finally {
        Remove-Item -Path $scratch -Force -ErrorAction SilentlyContinue
    }

    $problems
}

# N7: with sign-in and without tenancy, the first administrator needs no tenant. No tenant setting
# for it anywhere (the local stack, every settings file, the recipe), and an account's email is
# unique on its own rather than within a tenant.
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

    $places = @("Source/Hosting/$AppName.AppHost/Program.cs") + @($deployRecipeFiles)
    foreach ($relative in $places) {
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
        if ($null -ne (Get-JsonMember $settings 'FirstAdministrator', 'Tenant')) {
            $problems += "$($settingsFile.FullName.Substring($AppRoot.Length)) sets FirstAdministrator:Tenant"
        }
    }

    $problems
}

# ---- message broker (--broker) -------------------------------------------------------------------
# The option runs the app over a message broker. The local stack starts one at every start (RabbitMQ,
# or the Azure Service Bus emulator when the app's <APP>_BROKER variable reads servicebus) and attaches
# it to the API host; the API host registers the Azure Service Bus transport before its broker call and
# declares every integration event a module handles in Hosting/BrokerConsumers.cs; the deploy recipe
# adds a Service Bus namespace that the app's identity reaches with Entra alone. It applies to the SQL
# Server shape with the orchestration project (the emulator keeps its state in that SQL Server); on any
# other shape it is ignored and generation prints a note, the treatment --sign-in gets. Every check
# below returns the problems it found (an empty result is a pass), the way the sign-in checks do.

# The text of the note that says the option was ignored.
$brokerNotePattern = 'broker option'

# None of these may appear in ANY generated file of an app without the option, documents, resources and
# copy-only files included, as the sign-in sweep reads them. AddBrokerMessaging( is not among them:
# every scaffold calls it, and with no provider configured it changes nothing.
$brokerOnlyNames = @(
    'AddSelectedBroker', 'WithSelectedBroker', '_BROKER', 'AddAzureServiceBusTransport', 'BrokerConsumers',
    'RegisterIntegrationEventConsumer', 'Microsoft.ServiceBus', 'MessageBus__AzureServiceBus', 'MessageBus__Provider'
)

# The one exemption. build/add-module.ps1 is copy-only and ships one text to every shape, and in an app
# with the option it adds the new module's consumer to Hosting/BrokerConsumers.cs, so it may name these
# two (acting only where that file exists). Every other name on the list stays forbidden in it too.
$brokerAddModuleNames = @('BrokerConsumers', 'RegisterIntegrationEventConsumer')

# The deploy recipe's names for the broker. A recipe without the option carries none of them in any of
# its six files (Service Bus in either spelling is matched on top, case-insensitively).
$brokerRecipeNames = @(
    'Microsoft.ServiceBus', 'MessageBus__Provider', 'MessageBus__AzureServiceBus', 'Application__Namespace',
    'Azure Service Bus Data Owner'
)

# Never in a recipe WITH the option either: the namespace is reached with an Entra token alone, so no
# shared access policy, key or connection string is declared, read or handed to an app.
$brokerKeyNames = @(
    'AuthorizationRules', 'SharedAccessKey', 'SharedAccessPolicy', 'RootManageSharedAccessKey',
    'MessageBus__ConnectionString', 'Endpoint=sb://'
)

# The provider name the framework's Azure Service Bus adapter registers its transport under.
$serviceBusProvider = 'AzureServiceBus'

# The seed's test classes of the option (beside their helper, BrokerHostComposition), which a generated
# app with it holds under its own names and an app without it does not hold at all.
$brokerSeedTests = @('BrokerAppHostTests', 'BrokerHostWiringTests', 'BrokerConsumerCoverageTests', 'BrokerInProcessTests', 'BrokerNamespaceTests')

# A C# file's text with its code notes removed, so a note that names a call is not taken for the call.
# $null when the file does not exist.
function Get-CodeWithoutNotes {
    param([string] $Path)

    if (-not (Test-Path $Path)) { return $null }
    ("$(Get-Content $Path -Raw)" -replace '(?s)/\*.*?\*/', '') -replace '//[^\r\n]*', ''
}

# The integration events the handlers under the given roots handle, by type name, distinct.
function Get-HandledEventNames {
    param([string[]] $Roots)

    @(foreach ($root in $Roots) {
            if (-not (Test-Path $root)) { continue }
            Get-ChildItem -Path $root -Recurse -File -Filter '*.cs' |
                Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' } |
                ForEach-Object {
                    foreach ($m in [regex]::Matches("$(Get-Content $_.FullName -Raw)", 'IIntegrationEventHandler<\s*(?:\w+\.)*(\w+)\s*>')) { $m.Groups[1].Value }
                }
        }) | Sort-Object -Unique
}

# Whether the AppHost statement that matches $Pattern is the API host resource's own: the statement
# starts with the variable the "web" project resource is assigned to, or is that assignment.
function Test-ApiHostStatement {
    param([string] $AppHostCode, [string] $Pattern)

    $web = [regex]::Match($AppHostCode, 'var\s+(\w+)\s*=\s*builder\.AddDotnetProject\(\s*"web"')
    if (-not $web.Success) { return $false }
    $name = [regex]::Escape($web.Groups[1].Value)
    @($AppHostCode -split ';' | Where-Object { $_ -match $Pattern -and $_ -match "^\s*($name\b|var\s+$name\s*=)" }).Count -gt 0
}

# B1: the option, as dotnet new describes it: a switch, off unless given.
function Get-BrokerOptionProblems {
    $help = @(dotnet new mmca-app -h 2>&1 | ForEach-Object { "$_" })
    $global:LASTEXITCODE = 0
    $at = -1
    for ($i = 0; $i -lt $help.Count; $i++) {
        if ($help[$i] -match '^\s+(-[\w-]+, )?--broker(\s|$)') { $at = $i; break }
    }
    if ($at -lt 0) { return 'dotnet new mmca-app -h lists no --broker option' }

    $block = @($help[$at])
    for ($i = $at + 1; $i -lt $help.Count -and $help[$i] -notmatch '^\s+-'; $i++) { $block += $help[$i] }
    $text = $block -join "`n"
    if ($text -notmatch 'Type:\s*bool\b') { '--broker is not a switch (Type: bool)' }
    if ($text -notmatch 'Default:\s*false\b') { '--broker is not off unless given (Default: false)' }
}

# B2: an app without the option (left out, or ignored on its shape) holds nothing of it. No path names
# Broker (the seed's tests of the option and the host's declarations among them), no file names a piece
# of it, and the API host still makes the broker call every scaffold makes.
function Get-BrokerAbsenceProblems {
    param([string] $AppRoot, [string] $AppName)

    $problems = @()
    $tree = Get-GeneratedTree -AppRoot $AppRoot

    $named = @($tree | ForEach-Object { $_.FullName.Substring($AppRoot.Length) } | Where-Object { $_ -cmatch 'Broker' })
    if ($named) {
        $problems += "$($named.Count) path(s) name Broker, e.g.:`n    $(($named | Select-Object -First 5) -join "`n    ")"
    }

    $all = ($brokerOnlyNames | ForEach-Object { [regex]::Escape($_) }) -join '|'
    $narrow = ($brokerOnlyNames | Where-Object { $brokerAddModuleNames -notcontains $_ } | ForEach-Object { [regex]::Escape($_) }) -join '|'
    $addModule = [IO.Path]::GetFullPath((Join-Path $AppRoot 'build/add-module.ps1'))
    $hits = @($tree | Where-Object { -not $_.PSIsContainer } | ForEach-Object {
            $regex = if ([IO.Path]::GetFullPath($_.FullName) -eq $addModule) { $narrow } else { $all }
            $hit = Select-String -Path $_.FullName -Pattern $regex -CaseSensitive -List
            if ($hit) { "$($_.FullName.Substring($AppRoot.Length)) line $($hit.LineNumber) names $($hit.Matches[0].Value)" }
        })
    if ($hits) {
        $problems += "$($hits.Count) file(s) name a piece of the broker option, e.g.:`n    $(($hits | Select-Object -First 10) -join "`n    ")"
    }

    $program = Get-CodeWithoutNotes (Join-Path $AppRoot "Source/Hosts/$AppName.Web/Program.cs")
    if ($null -eq $program) {
        $problems += "no Source/Hosts/$AppName.Web/Program.cs"
    } elseif ($program -notmatch '\.AddBrokerMessaging\(') {
        $problems += 'the API host no longer calls AddBrokerMessaging, which every scaffold keeps (with no provider it changes nothing)'
    }

    $problems
}

# B3: an app with the option holds the subjects of the seed's five tests of it, under its own names.
# S1 the local stack starts the selected broker on its SQL Server resource and attaches it to the API
# host; S2 the API host registers the Service Bus transport before its broker call and hands that call
# its declarations; S3 the declarations name every integration event a module handles; S4 no settings
# file of the API host names a provider; S5 Application:Namespace reaches the API host (its base
# settings, or both the local stack and the recipe). The five tests themselves arrived too.
function Get-BrokerPresenceProblems {
    param([string] $AppRoot, [string] $AppName)

    $problems = @()
    $variable = $AppName.Split('.')[-1].ToUpperInvariant() + '_BROKER'

    # S1
    $appHost = Get-CodeWithoutNotes (Join-Path $AppRoot "Source/Hosting/$AppName.AppHost/Program.cs")
    if ($null -eq $appHost) {
        $problems += "no Source/Hosting/$AppName.AppHost/Program.cs"
        $appHost = ''
    } else {
        $sql = [regex]::Match($appHost, 'var\s+(\w+)\s*=\s*builder\.AddSqlServer\(')
        $selector = [regex]::Match($appHost, 'var\s+(?<attach>\w+)\s*=\s*builder\.AddSelectedBroker\(\s*"' + [regex]::Escape($variable) + '"\s*,\s*(?<sql>\w+)\s*\)')
        if (-not $selector.Success) {
            $problems += "the AppHost does not start its broker with builder.AddSelectedBroker(`"$variable`", <the SQL Server resource>)"
        } else {
            if (-not $sql.Success -or $selector.Groups['sql'].Value -ne $sql.Groups[1].Value) {
                $problems += 'AddSelectedBroker is not handed the SQL Server resource the AppHost declares (builder.AddSqlServer)'
            }
            $attach = '\.WithSelectedBroker\(\s*' + [regex]::Escape($selector.Groups['attach'].Value) + '\s*\)'
            if (-not (Test-ApiHostStatement -AppHostCode $appHost -Pattern $attach)) {
                $problems += "the API host resource (`"web`") does not take the selected broker (WithSelectedBroker($($selector.Groups['attach'].Value)))"
            }
        }
    }

    # S2
    $program = Get-CodeWithoutNotes (Join-Path $AppRoot "Source/Hosts/$AppName.Web/Program.cs")
    if ($null -eq $program) {
        $problems += "no Source/Hosts/$AppName.Web/Program.cs"
    } else {
        $transport = [regex]::Match($program, '\.AddAzureServiceBusTransport\(\s*\)')
        $brokerCall = [regex]::Match($program, '\.AddBrokerMessaging\(')
        if (-not $transport.Success) {
            $problems += 'the API host does not call AddAzureServiceBusTransport()'
        } elseif ($brokerCall.Success -and $transport.Index -gt $brokerCall.Index) {
            $problems += 'the API host calls AddAzureServiceBusTransport() after AddBrokerMessaging, which resolves the transport while it registers'
        }
        if ($program -notmatch 'AddBrokerMessaging\(\s*[\w.]+\s*,\s*(\w+\.)*BrokerConsumers\.Register\s*\)') {
            $problems += 'the API host does not hand BrokerConsumers.Register to AddBrokerMessaging'
        }
    }

    # S3
    $handled = @(Get-HandledEventNames -Roots @(Join-Path $AppRoot 'Source/Modules'))
    if (-not $handled) { $problems += 'no module handles an integration event, so the declarations were compared with nothing' }
    $consumers = Get-CodeWithoutNotes (Join-Path $AppRoot "Source/Hosts/$AppName.Web/Hosting/BrokerConsumers.cs")
    if ($null -eq $consumers) {
        $problems += "no Source/Hosts/$AppName.Web/Hosting/BrokerConsumers.cs"
    } else {
        if ($consumers -notmatch '\bclass\s+BrokerConsumers\b') { $problems += 'Hosting/BrokerConsumers.cs declares no class BrokerConsumers' }
        if ($consumers -notmatch '\bstatic\s+void\s+Register\(\s*IBrokerConsumerBuilder\s+\w+\s*\)') { $problems += 'BrokerConsumers declares no static void Register(IBrokerConsumerBuilder ...)' }
        foreach ($event in $handled) {
            if ($consumers -notmatch ('RegisterIntegrationEventConsumer<\s*(\w+\.)*' + [regex]::Escape($event) + '\s*>')) {
                $problems += "BrokerConsumers declares no consumer for $event, which a module handles"
            }
        }
    }

    # S4
    $hostRoot = Join-Path $AppRoot "Source/Hosts/$AppName.Web"
    $settingsFiles = @(Get-ChildItem -Path $hostRoot -File -Filter 'appsettings*.json' -ErrorAction SilentlyContinue)
    if (-not @($settingsFiles | Where-Object { $_.Name -eq 'appsettings.json' })) { $problems += "no appsettings.json in $hostRoot" }
    foreach ($settingsFile in $settingsFiles) {
        if ($null -ne (Get-JsonMember (Get-Content $settingsFile.FullName -Raw | ConvertFrom-Json) 'MessageBus', 'Provider')) {
            $problems += "$($settingsFile.Name) of the API host names MessageBus:Provider, so a host started without the local stack or the recipe is not in-process"
        }
    }
    $launch = Join-Path $hostRoot 'Properties/launchSettings.json'
    if ((Test-Path $launch) -and (Select-String -Path $launch -Pattern 'MessageBus__Provider' -SimpleMatch -Quiet)) {
        $problems += 'a launch profile of the API host sets MessageBus__Provider'
    }

    # S5
    $baseSettings = Join-Path $hostRoot 'appsettings.json'
    $inBase = (Test-Path $baseSettings) -and -not [string]::IsNullOrWhiteSpace((Get-JsonMember (Get-Content $baseSettings -Raw | ConvertFrom-Json) 'Application', 'Namespace'))
    $inLocalStack = Test-ApiHostStatement -AppHostCode $appHost -Pattern '"Application__Namespace"'
    $mainBicep = Join-Path $AppRoot 'infra/main.bicep'
    $inRecipe = (Test-Path $mainBicep) -and (Select-String -Path $mainBicep -Pattern 'Application__Namespace' -SimpleMatch -Quiet)
    if (-not ($inBase -or ($inLocalStack -and $inRecipe))) {
        $problems += "Application:Namespace does not reach the API host wherever a broker runs (base settings $inBase, AppHost $inLocalStack, recipe $inRecipe): set it in its appsettings.json, or in both the AppHost and infra/main.bicep"
    }

    # The tests of the option, under the app's names.
    foreach ($class in $brokerSeedTests) {
        $file = Join-Path $AppRoot "Tests/Architecture/$AppName.Architecture.Tests/Messaging/$class.cs"
        if (-not (Test-Path $file)) {
            $problems += "no Tests/Architecture/$AppName.Architecture.Tests/Messaging/$class.cs"
        } elseif ((Get-Content $file -Raw) -notmatch "\bclass\s+$class\b") {
            $problems += "Messaging/$class.cs declares no class $class"
        }
    }

    $problems
}

# B4: a module added later through build/add-module.ps1 (told nothing about the broker) has every
# integration event it handles declared in Hosting/BrokerConsumers.cs. The generated app's own
# BrokerConsumerCoverageTests proves the same after the build; this names the cause when it fails.
function Get-LaterModuleBrokerProblems {
    param([string] $AppRoot, [string] $AppName, [string] $Module)

    $events = @(Get-HandledEventNames -Roots @(Join-Path $AppRoot "Source/Modules/$Module"))
    if (-not $events) { return "module $Module handles no integration event, so the check would pass having compared nothing" }
    $consumers = Get-CodeWithoutNotes (Join-Path $AppRoot "Source/Hosts/$AppName.Web/Hosting/BrokerConsumers.cs")
    if ($null -eq $consumers) { return "no Source/Hosts/$AppName.Web/Hosting/BrokerConsumers.cs to read the declarations from" }
    foreach ($event in $events) {
        if ($consumers -notmatch ('RegisterIntegrationEventConsumer<\s*(\w+\.)*' + [regex]::Escape($event) + '\s*>')) {
            "BrokerConsumers declares no consumer for $event, which the module $Module added through build/add-module.ps1 handles"
        }
    }
}

# B5, absent: a recipe without the option names none of its pieces in any of its six files.
function Get-BrokerRecipeAbsenceProblems {
    param([string] $AppRoot)

    $regex = (($brokerRecipeNames | ForEach-Object { [regex]::Escape($_) }) + @('(?i:service\s?bus)')) -join '|'
    @(foreach ($file in $deployRecipeFiles) {
            $full = Join-Path $AppRoot $file
            if (-not (Test-Path $full)) { "no $file"; continue }
            $hit = Select-String -Path $full -Pattern $regex -CaseSensitive -List
            if ($hit) { "$file line $($hit.LineNumber) names $($hit.Matches[0].Value)" }
        })
}

# B5, present: the deploy recipe of an app with the option. One Service Bus namespace, Standard tier,
# local (key) authentication disabled; the app's identity granted Azure Service Bus Data Owner on it by
# the bootstrap script (the role that includes management rights: the host creates its own topics and
# subscriptions, and the recipe names roles by name, never by id); the API app given the provider, the
# namespace's host name, the identity's client id and Application__Namespace; no key, policy or
# connection string anywhere; and a section of DEPLOYMENT.md on the broker. main.bicep is read
# COMPILED, as the sign-in check reads it; under -SkipBicep only the text half runs.
function Get-BrokerRecipeProblems {
    param([string] $AppRoot, [switch] $SkipCompile)

    $problems = @()
    $read = {
        param([string] $Relative)
        $full = Join-Path $AppRoot $Relative
        if (Test-Path $full) { Get-Content $full -Raw } else { '' }
    }

    # 1. No key, policy or connection string in any of the six files.
    $keys = ($brokerKeyNames | ForEach-Object { [regex]::Escape($_) }) -join '|'
    foreach ($file in $deployRecipeFiles) {
        $full = Join-Path $AppRoot $file
        if (-not (Test-Path $full)) { $problems += "no $file"; continue }
        $hit = Select-String -Path $full -Pattern $keys -List
        if ($hit) { $problems += "$file line $($hit.LineNumber) names $($hit.Matches[0].Value): the namespace is reached with an Entra token alone" }
    }

    # 2. The bootstrap script grants the app's identity the data role that includes management, on the
    # namespace (a scope it reads from the namespace itself).
    $bootstrap = & $read 'infra/bootstrap.ps1'
    $grant = @($bootstrap -split "\r?\n" | Where-Object { $_ -match "^\s*Grant-Role\b" -and $_ -match "-RoleName\s+'Azure Service Bus Data Owner'" })
    if ($grant.Count -ne 1) {
        $problems += "infra/bootstrap.ps1 grants 'Azure Service Bus Data Owner' $($grant.Count) time(s), expected once, to the app's identity on the namespace"
    } else {
        if ($grant[0] -notmatch '-PrincipalId\s+\$identity\.principalId\b') { $problems += "the 'Azure Service Bus Data Owner' grant in infra/bootstrap.ps1 is not for the app's identity (`$identity.principalId)" }
        $scope = [regex]::Match($grant[0], '-Scope\s+\$(\w+)')
        if (-not $scope.Success) {
            $problems += "the 'Azure Service Bus Data Owner' grant in infra/bootstrap.ps1 names no scope variable"
        } elseif ($bootstrap -notmatch ('(?m)^\s*\$' + [regex]::Escape($scope.Groups[1].Value) + '\s*=[^\r\n]*(?i:servicebus)')) {
            $problems += "the scope `$$($scope.Groups[1].Value) of the 'Azure Service Bus Data Owner' grant is not read from the Service Bus namespace"
        }
    }

    # 3. DEPLOYMENT.md: a section on the broker with its tier, its network posture and its base price.
    $guide = & $read 'infra/DEPLOYMENT.md'
    $section = @([regex]::Split($guide, '(?m)^(?=#{2,3} )') | Where-Object { $_ -match '^#{2,3} [^\r\n]*(?i:broker|service bus|messaging)' }) | Select-Object -First 1
    if (-not $section) {
        $problems += 'infra/DEPLOYMENT.md has no section on the broker'
    } else {
        if ($section -cnotmatch '\bStandard\b') { $problems += 'the broker section of infra/DEPLOYMENT.md does not state the tier (Standard)' }
        if ($section -notmatch '(?i)public\s+(network|endpoint|internet)') { $problems += 'the broker section of infra/DEPLOYMENT.md does not say the namespace is reached over the public network' }
        if ($section -cnotmatch '\bEntra\b') { $problems += 'the broker section of infra/DEPLOYMENT.md does not say access is Entra-only' }
        if ($section -notmatch '(?i)(\$\s?\d+|\b\d+(\.\d+)?\s?(USD|dollars)\b)') { $problems += 'the broker section of infra/DEPLOYMENT.md states no approximate base price' }
    }

    if ($SkipCompile) { return $problems }

    # 4. The compiled template: the namespace, its tier and authentication, and what the API app reads.
    $json = @(& az bicep build --file (Join-Path $AppRoot 'infra/main.bicep') --stdout 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not $json) {
        $problems += "az bicep build produced no template for infra/main.bicep (exit code $LASTEXITCODE)"
        return $problems
    }
    $arm = ($json -join "`n") | ConvertFrom-Json -AsHashtable
    $resources = if ($arm['resources'] -is [System.Collections.IDictionary]) { @($arm['resources'].Values) } else { @($arm['resources']) }

    $namespaces = @($resources | Where-Object { $_['type'] -eq 'Microsoft.ServiceBus/namespaces' })
    if ($namespaces.Count -ne 1) {
        $problems += "the compiled template declares $($namespaces.Count) Microsoft.ServiceBus/namespaces resource(s), expected 1"
    } else {
        $namespace = $namespaces[0]
        $sku = if ($namespace.ContainsKey('sku') -and $namespace['sku'].ContainsKey('name')) { "$($namespace['sku']['name'])" } else { '' }
        $skuParameter = [regex]::Match($sku, "^\[parameters\('([^']+)'\)\]$")
        if ($skuParameter.Success -and $arm['parameters'].ContainsKey($skuParameter.Groups[1].Value)) {
            $sku = "$($arm['parameters'][$skuParameter.Groups[1].Value]['defaultValue'])"
        }
        if ($sku -ne 'Standard') { $problems += "the Service Bus namespace is on the '$sku' tier, expected Standard (Basic has no topics, Premium costs several hundred USD a month)" }
        $properties = if ($namespace.ContainsKey('properties')) { $namespace['properties'] } else { @{} }
        if (-not ($properties.ContainsKey('disableLocalAuth') -and $properties['disableLocalAuth'] -eq $true)) {
            $problems += 'the Service Bus namespace does not set disableLocalAuth: true, so its shared access keys still work'
        }
    }
    # -eq compares types case-insensitively, as ARM does.
    if (@($resources | Where-Object { $_['type'] -eq 'Microsoft.ServiceBus/namespaces/authorizationRules' })) {
        $problems += 'the compiled template declares a Service Bus shared access policy (namespaces/authorizationRules)'
    }
    $templateText = Expand-ArmText -Arm $arm -Value $arm['resources']
    if ($templateText -match "listKeys\([^)]*Microsoft\.ServiceBus") { $problems += 'the compiled template reads a Service Bus key (listKeys)' }

    $api = @($resources | Where-Object {
            $_['type'] -eq 'Microsoft.App/containerApps' -and $_['properties'] -and $_['properties']['template'] -and
            (Expand-ArmText -Arm $arm -Value $_['properties']['template']['containers']).Contains("parameters('apiImage')")
        })
    if ($api.Count -ne 1) {
        $problems += "found $($api.Count) container app(s) running parameters('apiImage'), expected 1"
    } else {
        $environment = Expand-ArmText -Arm $arm -Value $api[0]['properties']['template']['containers']
        # Matched in both spellings the compiler emits: a JSON object and a createObject() call.
        $entries = [ordered]@{
            "MessageBus__Provider = $serviceBusProvider"            = 'MessageBus__Provider["'']\s*,\s*["'']value["'']\s*[,:]\s*["'']' + $serviceBusProvider + '["'']'
            'MessageBus__AzureServiceBus__FullyQualifiedNamespace'  = 'MessageBus__AzureServiceBus__FullyQualifiedNamespace["'']\s*,\s*["'']value["'']'
            'MessageBus__AzureServiceBus__ManagedIdentityClientId'  = 'MessageBus__AzureServiceBus__ManagedIdentityClientId["'']\s*,\s*["'']value["'']'
            'Application__Namespace'                                = 'Application__Namespace["'']\s*,\s*["'']value["'']'
        }
        foreach ($what in $entries.Keys) {
            if ($environment -notmatch $entries[$what]) { $problems += "the API app's environment has no $what" }
        }
    }

    $problems
}

# ---- live messages (--notifications) -------------------------------------------------------------
# The option adds the framework's SignalR notifications: the API host serves the hub (AddPushNotifications
# after AddInfrastructure, MapNotificationHub after the middleware pipeline, PushNotifications:Enabled in
# its base settings), the UI host registers the hub client (AddNotificationUI after the sign-in
# registrations) and renders NotificationListener for a signed-in person only, and the UI host takes the
# orchestrator's concrete endpoint for a service-discovery API address, so the address the hub client
# connects to has an http(s) scheme a WebSocket client accepts. It implies sign-in (the hub admits only a
# signed-in person). The worked example (a handler that tells the owning user of a status change, three
# optional members on the changed event that the status change sets, and the handler's tests) needs both
# a status and an owner; without either the generated AGENTS.md says how to send a live message from a
# handler. The recipe gives the API app its OWN replica ceiling, pinned to 1: delivery is in-process
# SignalR, and a second API replica needs a backplane (Redis), a later addition. It applies to the SQL
# Server shape with the orchestration project, like --sign-in and --broker; on any other shape it is
# ignored with a printed note and the scaffold holds none of it, nor the sign-in it implies. Every check
# below returns the problems it found (an empty result is a pass).

# The text of the note that says the option was ignored.
$notificationsNotePattern = 'notifications option'

# None of these may appear in ANY generated file of an app without the option, documents, resources and
# copy-only files included: the two hosts' calls, the setting, the listener, the hub path, the sender
# and its send, the address resolution's test, the recipe's API replica ceiling, and the transport.
$notificationsOnlyNames = @(
    'AddPushNotifications', 'MapNotificationHub', 'PushNotifications', 'AddNotificationUI', 'NotificationListener',
    'hubs/notifications', 'IPushNotificationSender', 'SendToUserAsync', 'HubAddress', 'apiMaxReplicas', 'SignalR'
)

# The option's words in prose, matched case-insensitively on top of the names above.
$notificationsOnlyWords = '(?i:live message|backplane)'

# The recipe parameter that caps the API app on its own, and the shared one every other app keeps.
$apiReplicaParameter = 'apiMaxReplicas'
$sharedReplicaParameter = 'maxReplicas'

# The seed's tests of the wiring, which an app with the option holds in every shape under its own names
# (the architecture tests' and the UI host tests' Notifications folders).
$notificationsArchitectureTests = @('NotificationHostSettingsTests', 'NotificationHostWiringTests', 'NotificationHubAuthorizationTests')
$notificationsUiTests = @('NotificationUiRegistrationTests', 'NotificationListenerLayoutTests', 'HubAddressTests')

# The two tenant-specific guards of the option, by test method: the hub path stays behind the tenant
# gate, and the tokens the hub reads name the tenant. Present with tenancy, gone without it.
$notificationsTenantGuards = @('ApiHost_KeepsTheHubPath_BehindTheTenantGate', 'SignIn_MintsThroughTheSessionIssuer_WhoseTokensNameTheTenant')

# L1: the option, as dotnet new describes it on mmca-app (a switch, off unless given), and on no other
# template: mmca-module, mmca-page, mmca-command and mmca-query gain nothing.
function Get-NotificationsOptionProblems {
    $help = @(dotnet new mmca-app -h 2>&1 | ForEach-Object { "$_" })
    $global:LASTEXITCODE = 0
    $at = -1
    for ($i = 0; $i -lt $help.Count; $i++) {
        if ($help[$i] -match '^\s+(-[\w-]+, )?--notifications(\s|$)') { $at = $i; break }
    }
    if ($at -lt 0) {
        'dotnet new mmca-app -h lists no --notifications option'
    } else {
        $block = @($help[$at])
        for ($i = $at + 1; $i -lt $help.Count -and $help[$i] -notmatch '^\s+-'; $i++) { $block += $help[$i] }
        $text = $block -join "`n"
        if ($text -notmatch 'Type:\s*bool\b') { '--notifications is not a switch (Type: bool)' }
        if ($text -notmatch 'Default:\s*false\b') { '--notifications is not off unless given (Default: false)' }
    }

    foreach ($template in 'mmca-module', 'mmca-page', 'mmca-command', 'mmca-query') {
        $other = @(dotnet new $template -h 2>&1 | ForEach-Object { "$_" })
        $global:LASTEXITCODE = 0
        if (-not @($other | Where-Object { $_ -match '^\s+(-[\w-]+, )?--[\w-]+' })) {
            "dotnet new $template -h lists no option at all, so the absence of --notifications there proves nothing"
            continue
        }
        if (@($other | Where-Object { $_ -match '^\s+(-[\w-]+, )?--notifications(\s|$)' })) {
            "dotnet new $template declares --notifications; only mmca-app takes the option"
        }
    }
}

# L2: an app without the option (left out, or ignored on its shape) holds nothing of it. No path names a
# Notification or the address resolution's test, no file names a piece of it or its words, and no code
# of the UI host reads the orchestrator's service endpoints (services:<name>:<scheme>:<n>), which is the
# address resolution itself.
function Get-NotificationsAbsenceProblems {
    param([string] $AppRoot, [string] $AppName)

    $problems = @()
    $tree = Get-GeneratedTree -AppRoot $AppRoot

    $named = @($tree | ForEach-Object { $_.FullName.Substring($AppRoot.Length) } | Where-Object { $_ -cmatch 'Notification|HubAddress' })
    if ($named) {
        $problems += "$($named.Count) path(s) name a Notification, e.g.:`n    $(($named | Select-Object -First 5) -join "`n    ")"
    }

    $regex = (@($notificationsOnlyNames | ForEach-Object { [regex]::Escape($_) }) + @($notificationsOnlyWords)) -join '|'
    $hits = @($tree | Where-Object { -not $_.PSIsContainer } | ForEach-Object {
            $hit = Select-String -Path $_.FullName -Pattern $regex -CaseSensitive -List
            if ($hit) { "$($_.FullName.Substring($AppRoot.Length)) line $($hit.LineNumber) names $($hit.Matches[0].Value)" }
        })
    if ($hits) {
        $problems += "$($hits.Count) file(s) name a piece of the notifications option, e.g.:`n    $(($hits | Select-Object -First 10) -join "`n    ")"
    }

    $uiRoot = Join-Path $AppRoot "Source/Hosts/UI/$AppName.UI.Web"
    if (-not (Test-Path $uiRoot)) {
        $problems += "no UI host at Source/Hosts/UI/$AppName.UI.Web"
    } else {
        $resolving = @(Get-ChildItem -Path $uiRoot -Recurse -File -Filter '*.cs' |
            Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' -and (Get-CodeWithoutNotes $_.FullName) -match '"services(:|"\s*\))' } |
            ForEach-Object { $_.FullName.Substring($AppRoot.Length) })
        if ($resolving) { $problems += "the UI host reads the orchestrator's service endpoints (the option's address resolution) in: $($resolving -join ', ')" }
    }

    $problems
}

# L3: an app with the option holds its wiring in every shape. The API host adds the push sender after
# the infrastructure and maps the hub after the middleware pipeline and before it runs, with the setting
# on in its base settings and the hub path under no tenancy exclusion; the UI host registers the hub
# client after the sign-in registrations and renders the listener in the signed-in branch of the layout
# only; the seed's wiring tests arrived under the app's names, the tenant-specific guards with tenancy and
# not without it; and the generated AGENTS.md says how a handler sends a live message.
function Get-NotificationsPresenceProblems {
    param([string] $AppRoot, [string] $AppName, [bool] $Tenancy)

    $problems = @()

    $program = Get-CodeWithoutNotes (Join-Path $AppRoot "Source/Hosts/$AppName.Web/Program.cs")
    if ($null -eq $program) {
        $problems += "no Source/Hosts/$AppName.Web/Program.cs"
    } else {
        $infrastructure = [regex]::Match($program, '\.AddInfrastructure\(')
        $push = [regex]::Match($program, '\.AddPushNotifications\(')
        if (-not $push.Success) {
            $problems += 'the API host does not call AddPushNotifications'
        } elseif (-not $infrastructure.Success -or $push.Index -lt $infrastructure.Index) {
            $problems += 'the API host calls AddPushNotifications before AddInfrastructure, whose null sender then stays the one resolved'
        }
        $pipeline = [regex]::Match($program, '\.UseCommonMiddlewarePipeline\(')
        $hub = [regex]::Match($program, '\.MapNotificationHub\(\s*\)')
        $run = [regex]::Match($program, '\.RunAsync\(')
        if (-not $hub.Success) {
            $problems += 'the API host does not call MapNotificationHub()'
        } elseif (-not $pipeline.Success -or $hub.Index -lt $pipeline.Index -or ($run.Success -and $hub.Index -gt $run.Index)) {
            $problems += 'the API host does not map the hub after UseCommonMiddlewarePipeline and before RunAsync, so a connection skips authentication and the tenant gate, or the hub is never mapped'
        }
    }

    $hostRoot = Join-Path $AppRoot "Source/Hosts/$AppName.Web"
    $baseSettings = Join-Path $hostRoot 'appsettings.json'
    if (-not (Test-Path $baseSettings)) {
        $problems += "no appsettings.json in $hostRoot"
    } elseif ((Get-JsonMember (Get-Content $baseSettings -Raw | ConvertFrom-Json) 'PushNotifications', 'Enabled') -ne $true) {
        $problems += 'the API host appsettings.json does not set PushNotifications:Enabled to true, so the hub maps nothing'
    }
    foreach ($settingsFile in @(Get-ChildItem -Path $hostRoot -File -Filter 'appsettings*.json' -ErrorAction SilentlyContinue)) {
        $excluded = @(Get-JsonMember (Get-Content $settingsFile.FullName -Raw | ConvertFrom-Json) 'Tenancy', 'ExcludedPathPrefixes')
        if (@($excluded | Where-Object { "$_" -like '/hubs*' })) {
            $problems += "$($settingsFile.Name) of the API host excludes the hub path from the tenant gate"
        }
    }

    $uiProgram = Get-CodeWithoutNotes (Join-Path $AppRoot "Source/Hosts/UI/$AppName.UI.Web/Program.cs")
    if ($null -eq $uiProgram) {
        $problems += "no Source/Hosts/UI/$AppName.UI.Web/Program.cs"
    } else {
        $signIn = [regex]::Match($uiProgram, '\.AddSignIn\(')
        $ui = [regex]::Match($uiProgram, '\.AddNotificationUI\(\s*\)')
        if (-not $ui.Success) {
            $problems += 'the UI host does not call AddNotificationUI()'
        } elseif (-not $signIn.Success -or $ui.Index -lt $signIn.Index) {
            $problems += 'the UI host does not call AddNotificationUI() after its sign-in registrations (AddSignIn)'
        }
    }

    $layout = Join-Path $AppRoot "Source/Hosts/UI/$AppName.UI.Web/Components/Layout/MainLayout.razor"
    if (-not (Test-Path $layout)) {
        $problems += "no Source/Hosts/UI/$AppName.UI.Web/Components/Layout/MainLayout.razor"
    } else {
        $layoutText = ("$(Get-Content $layout -Raw)" -replace '(?s)@\*.*?\*@', '')
        $listeners = [regex]::Matches($layoutText, '<NotificationListener\b').Count
        if ($listeners -ne 1) {
            $problems += "MainLayout.razor renders NotificationListener $listeners time(s), expected once"
        } elseif ($layoutText -notmatch '(?s)<Authorized>(?:(?!</Authorized>).)*<NotificationListener\b') {
            $problems += 'MainLayout.razor renders NotificationListener outside the signed-in branch (<Authorized>), so a visitor opens a hub connection'
        }
    }

    foreach ($class in $notificationsArchitectureTests) {
        $file = Join-Path $AppRoot "Tests/Architecture/$AppName.Architecture.Tests/Notifications/$class.cs"
        if (-not (Test-Path $file)) {
            $problems += "no Tests/Architecture/$AppName.Architecture.Tests/Notifications/$class.cs"
        } elseif ((Get-Content $file -Raw) -notmatch "\bclass\s+$class\b") {
            $problems += "Notifications/$class.cs declares no class $class"
        }
    }
    foreach ($class in $notificationsUiTests) {
        $file = Join-Path $AppRoot "Tests/Hosts/UI/$AppName.UI.Web.Tests/Notifications/$class.cs"
        if (-not (Test-Path $file)) {
            $problems += "no Tests/Hosts/UI/$AppName.UI.Web.Tests/Notifications/$class.cs"
        } elseif ((Get-Content $file -Raw) -notmatch "\bclass\s+$class\b") {
            $problems += "Notifications/$class.cs declares no class $class"
        }
    }

    $settingsTests = Join-Path $AppRoot "Tests/Architecture/$AppName.Architecture.Tests/Notifications/NotificationHostSettingsTests.cs"
    $settingsTestsText = if (Test-Path $settingsTests) { Get-Content $settingsTests -Raw } else { '' }
    if ($settingsTestsText -notmatch '\bApiHost_SwitchesPushNotificationsOn_InItsBaseSettings\b') {
        $problems += 'NotificationHostSettingsTests does not test that PushNotifications:Enabled is on (ApiHost_SwitchesPushNotificationsOn_InItsBaseSettings)'
    }
    foreach ($guard in $notificationsTenantGuards) {
        $present = $settingsTestsText -match "\b$guard\b"
        if ($Tenancy -and -not $present) { $problems += "NotificationHostSettingsTests lost the tenant guard $guard in a tenant-aware app" }
        if (-not $Tenancy -and $present) { $problems += "NotificationHostSettingsTests keeps the tenant guard $guard in an app without tenancy" }
    }

    $agents = Join-Path $AppRoot 'AGENTS.md'
    $agentsText = if (Test-Path $agents) { Get-Content $agents -Raw } else { '' }
    if ($agentsText -cnotmatch 'IPushNotificationSender' -or $agentsText -cnotmatch 'SendToUserAsync') {
        $problems += 'the generated AGENTS.md does not say how a handler sends a live message (IPushNotificationSender, SendToUserAsync)'
    }
    $readme = Join-Path $AppRoot 'README.md'
    $readmeText = if (Test-Path $readme) { Get-Content $readme -Raw } else { '' }
    if ($readmeText -notmatch '(?i)live message|NotificationListener|AddPushNotifications') {
        $problems += 'the generated README.md says nothing of live messages'
    }

    $problems
}

# L4: the worked example, present or absent by shape. Present (the option, a status and an owner): one
# handler in the module's Application project that handles <Aggregate>Changed and sends with
# SendToUserAsync, the event declaring the three optional members (five parameters, NewStatus and
# RequesterUserId among them), exactly one raise of the event that passes them (the status change), and
# the handler's tests (a Notifications folder of the module's application tests with a test method).
# Absent (no option, no status or no owner, and every module added later): no sender in the module, the
# event as it was (two parameters, every raise passing two arguments) and no such test folder.
function Get-NotificationsExampleProblems {
    param([string] $AppRoot, [string] $AppName, [string] $Module, [string] $Aggregate, [bool] $Expected)

    $problems = @()
    $event = "${Aggregate}Changed"

    $application = Join-Path $AppRoot "Source/Modules/$Module/$AppName.$Module.Application"
    if (-not (Test-Path $application)) {
        $problems += "no Source/Modules/$Module/$AppName.$Module.Application"
    } else {
        $senders = @(Get-ChildItem -Path $application -Recurse -File -Filter '*.cs' |
            Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' } |
            Where-Object { (Get-CodeWithoutNotes $_.FullName) -match 'SendToUserAsync\(|IPushNotificationSender' })
        $handlers = @($senders | Where-Object { (Get-CodeWithoutNotes $_.FullName) -match "(SafeDomainEventHandler|IDomainEventHandler)<\s*(\w+\.)*$event\s*>" })
        if ($Expected -and $handlers.Count -ne 1) {
            $problems += "module $Module holds $($handlers.Count) handler(s) of $event that send with SendToUserAsync, expected 1 (the worked example)"
        }
        if (-not $Expected -and $senders) {
            $problems += "module $Module sends a live message in $(($senders | ForEach-Object { $_.Name }) -join ', '), which this shape does not hold"
        }
    }

    $eventFile = Join-Path $AppRoot "Source/Modules/$Module/$AppName.$Module.Domain/$Module/DomainEvents/$event.cs"
    $eventCode = Get-CodeWithoutNotes $eventFile
    if ($null -eq $eventCode) {
        $problems += "no Source/Modules/$Module/$AppName.$Module.Domain/$Module/DomainEvents/$event.cs"
    } else {
        $declaration = [regex]::Match($eventCode, "record\s+(class\s+)?$event\s*\((?<parameters>[^)]*)\)")
        if (-not $declaration.Success) {
            $problems += "$event.cs declares no positional record $event"
        } else {
            $parameters = @($declaration.Groups['parameters'].Value -split ',' | Where-Object { $_.Trim() })
            if ($Expected) {
                if ($parameters.Count -ne 5 -or $declaration.Groups['parameters'].Value -notmatch '\bNewStatus\b' -or $declaration.Groups['parameters'].Value -notmatch '\bRequesterUserId\b') {
                    $problems += "$event declares $($parameters.Count) member(s), expected 5: the state, the id, and the optional NewStatus, RequesterUserId and title"
                }
            } elseif ($parameters.Count -ne 2) {
                $problems += "$event declares $($parameters.Count) member(s), expected the 2 it had before the option (the state and the id)"
            }
        }
    }

    $aggregateCode = Get-CodeWithoutNotes (Join-Path $AppRoot "Source/Modules/$Module/$AppName.$Module.Domain/$Module/$Aggregate.cs")
    if ($null -eq $aggregateCode) {
        $problems += "no Source/Modules/$Module/$AppName.$Module.Domain/$Module/$Aggregate.cs"
    } else {
        $raises = @([regex]::Matches($aggregateCode, "new\s+$event\(([^()]*)\)") | ForEach-Object { $_.Groups[1].Value })
        if (-not $raises) { $problems += "$Aggregate raises no $event" }
        $carrying = @($raises | Where-Object { @($_ -split ',' | Where-Object { $_.Trim() }).Count -gt 2 })
        if ($Expected -and ($carrying.Count -ne 1 -or $carrying[0] -notmatch '\bRequesterUserId\b')) {
            $problems += "$Aggregate raises $event with the status, the owner and the title $($carrying.Count) time(s), expected once (its status change)"
        }
        if (-not $Expected -and $carrying) {
            $problems += "$Aggregate raises $event with more than the state and the id: $($carrying[0].Trim())"
        }
    }

    $tests = Join-Path $AppRoot "Tests/Modules/$Module/$AppName.$Module.Application.Tests/Notifications"
    if ($Expected) {
        $methods = @(Get-ChildItem -Path $tests -File -Filter '*.cs' -ErrorAction SilentlyContinue |
            Where-Object { (Get-Content $_.FullName -Raw) -match '(?m)^[ \t]*\[(Fact|Theory)\b' })
        if (-not $methods) { $problems += "no test of the worked example under Tests/Modules/$Module/$AppName.$Module.Application.Tests/Notifications" }
    } elseif (Test-Path $tests) {
        $problems += "Tests/Modules/$Module/$AppName.$Module.Application.Tests/Notifications arrived without the worked example"
    }

    $problems
}

# L5, absent: a recipe without the option names none of its pieces in any of its six files, and every
# app keeps the one shared replica ceiling (both apps on maxReplicas).
function Get-NotificationsRecipeAbsenceProblems {
    param([string] $AppRoot)

    $regex = (@($notificationsOnlyNames | ForEach-Object { [regex]::Escape($_) }) + @($notificationsOnlyWords)) -join '|'
    $problems = @(foreach ($file in $deployRecipeFiles) {
            $full = Join-Path $AppRoot $file
            if (-not (Test-Path $full)) { "no $file"; continue }
            $hit = Select-String -Path $full -Pattern $regex -CaseSensitive -List
            if ($hit) { "$file line $($hit.LineNumber) names $($hit.Matches[0].Value)" }
        })
    $mainBicep = Join-Path $AppRoot 'infra/main.bicep'
    if (Test-Path $mainBicep) {
        $shared = [regex]::Matches((Get-Content $mainBicep -Raw), "maxReplicas:\s*$sharedReplicaParameter\b").Count
        if ($shared -ne 2) { $problems += "infra/main.bicep gives $shared app(s) the shared ceiling ($sharedReplicaParameter), expected both" }
    }
    $problems
}

# L5, present: the recipe of an app with the option. The API app scales on a parameter of its own,
# apiMaxReplicas, declared with a default of 1 and pinned there by @maxValue(1), and the parameter file
# sets it to nothing else; the UI app keeps the shared maxReplicas, still declared and not pinned to 1;
# DEPLOYMENT.md has a section on live messages that says the API runs one replica and names Redis as the
# backplane a second one needs. main.bicep is read COMPILED as the other recipe checks read it; under
# -SkipBicep only the text half runs.
function Get-NotificationsRecipeProblems {
    param([string] $AppRoot, [switch] $SkipCompile)

    $problems = @()
    $read = {
        param([string] $Relative)
        $full = Join-Path $AppRoot $Relative
        if (Test-Path $full) { Get-Content $full -Raw } else { '' }
    }

    # 1. main.bicep as text: the parameter, its pin, and which app scales on which ceiling.
    $bicep = & $read 'infra/main.bicep'
    $lines = @($bicep -split "\r?\n")
    $at = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^\s*param\s+$apiReplicaParameter\s+int\b") { $at = $i; break }
    }
    if ($at -lt 0) {
        $problems += "infra/main.bicep declares no param $apiReplicaParameter int"
    } else {
        if ($lines[$at] -notmatch "=\s*1\s*(//.*)?$") { $problems += "param $apiReplicaParameter does not default to 1: $($lines[$at].Trim())" }
        $decorators = @()
        for ($i = $at - 1; $i -ge 0 -and $lines[$i] -match '^\s*@'; $i--) { $decorators += $lines[$i].Trim() }
        if (-not @($decorators | Where-Object { $_ -match '^@maxValue\(\s*1\s*\)' })) {
            $problems += "param $apiReplicaParameter is not pinned with @maxValue(1), so a parameter file can raise the API past one replica with no backplane"
        }
    }
    if ([regex]::Matches($bicep, "maxReplicas:\s*$apiReplicaParameter\b").Count -ne 1) {
        $problems += "infra/main.bicep does not scale exactly one app (the API) on $apiReplicaParameter"
    }
    if ([regex]::Matches($bicep, "maxReplicas:\s*$sharedReplicaParameter\b").Count -lt 1) {
        $problems += "no app in infra/main.bicep scales on the shared $sharedReplicaParameter any more"
    }
    if ($bicep -notmatch "(?m)^\s*param\s+$sharedReplicaParameter\s+int\b") {
        $problems += "infra/main.bicep no longer declares the shared param $sharedReplicaParameter"
    }

    # 2. The parameter file leaves the API ceiling at 1.
    $paramFile = & $read 'infra/main.bicepparam'
    foreach ($m in [regex]::Matches($paramFile, "(?m)^\s*param\s+$apiReplicaParameter\s*=\s*([^\r\n/]+)")) {
        if ($m.Groups[1].Value.Trim() -ne '1') { $problems += "infra/main.bicepparam sets $apiReplicaParameter to $($m.Groups[1].Value.Trim())" }
    }

    # 3. DEPLOYMENT.md: a section on live messages, the one API replica, and Redis as the later backplane.
    $guide = & $read 'infra/DEPLOYMENT.md'
    $section = @([regex]::Split($guide, '(?m)^(?=#{2,3} )') | Where-Object { $_ -match '^#{2,3} [^\r\n]*(?i:live message|notification|signalr)' }) | Select-Object -First 1
    if (-not $section) {
        $problems += 'infra/DEPLOYMENT.md has no section on live messages'
    } else {
        if ($section -notmatch '(?i)\b(one|1|single)\b[^.]{0,60}\breplica') { $problems += 'the live-message section of infra/DEPLOYMENT.md does not say the API runs one replica' }
        if ($section -cnotmatch '\bRedis\b') { $problems += 'the live-message section of infra/DEPLOYMENT.md does not name Redis as the later addition' }
        if ($section -notmatch '(?i)\bbackplane\b') { $problems += 'the live-message section of infra/DEPLOYMENT.md does not say a second API replica needs a backplane' }
    }

    if ($SkipCompile) { return $problems }

    # 4. The compiled template: the parameter's default and pin, and each app's ceiling.
    $json = @(& az bicep build --file (Join-Path $AppRoot 'infra/main.bicep') --stdout 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not $json) {
        $problems += "az bicep build produced no template for infra/main.bicep (exit code $LASTEXITCODE)"
        return $problems
    }
    $arm = ($json -join "`n") | ConvertFrom-Json -AsHashtable
    $parameters = $arm['parameters']
    $api = if ($parameters -and $parameters.ContainsKey($apiReplicaParameter)) { $parameters[$apiReplicaParameter] } else { $null }
    if ($null -eq $api) {
        $problems += "the compiled template declares no parameter $apiReplicaParameter"
    } else {
        if ("$($api['defaultValue'])" -ne '1') { $problems += "the compiled $apiReplicaParameter defaults to '$($api['defaultValue'])', expected 1" }
        if ("$($api['maxValue'])" -ne '1') { $problems += "the compiled $apiReplicaParameter has maxValue '$($api['maxValue'])', expected 1" }
    }
    $shared = if ($parameters -and $parameters.ContainsKey($sharedReplicaParameter)) { $parameters[$sharedReplicaParameter] } else { $null }
    if ($null -eq $shared) {
        $problems += "the compiled template no longer declares $sharedReplicaParameter"
    } elseif ("$($shared['maxValue'])" -eq '1') {
        $problems += "the shared $sharedReplicaParameter is pinned to 1, which the option asks of the API app alone"
    }

    $resources = if ($arm['resources'] -is [System.Collections.IDictionary]) { @($arm['resources'].Values) } else { @($arm['resources']) }
    foreach ($app in @(
            @{ Image = 'apiImage'; Ceiling = $apiReplicaParameter; What = 'the API app' }
            @{ Image = 'uiImage'; Ceiling = $sharedReplicaParameter; What = 'the UI app' }
        )) {
        $found = @($resources | Where-Object {
                $_['type'] -eq 'Microsoft.App/containerApps' -and $_['properties'] -and $_['properties']['template'] -and
                (Expand-ArmText -Arm $arm -Value $_['properties']['template']['containers']).Contains("parameters('$($app.Image)')")
            })
        if ($found.Count -ne 1) {
            $problems += "found $($found.Count) container app(s) running parameters('$($app.Image)'), expected 1"
            continue
        }
        $scale = $found[0]['properties']['template']['scale']
        $ceiling = if ($scale) { "$($scale['maxReplicas'])" } else { '' }
        if ($ceiling -ne "[parameters('$($app.Ceiling)')]") {
            $problems += "$($app.What) scales to '$ceiling', expected [parameters('$($app.Ceiling)')]"
        }
    }

    $problems
}

$mmcaPinPattern = '<PackageVersion\s+Include="(MMCA\.Common[^"]*)"\s+Version="([^"]+)"'

function Get-MmcaPins {
    param([string] $PropsPath)

    if (-not (Test-Path $PropsPath)) { throw "No Directory.Packages.props at $PropsPath" }
    $pins = @(Select-String -Path $PropsPath -Pattern $mmcaPinPattern)
    if (-not $pins) { throw "No MMCA.Common.* PackageVersion entries in $PropsPath" }
    # Emitted one per pin so callers can pipe into Sort-Object / Where-Object. Every call site wraps
    # the result in @(): Set-StrictMode -Version Latest is on, and a one-element pipeline comes back
    # as a scalar whose .Count would then throw.
    $pins | ForEach-Object { $_.Matches[0].Groups[2].Value }
}

# What the seed itself pins. A generated app must land on exactly this by default: the template
# carries no version of its own, it inherits Directory.Packages.props from the tree it is staged from.
$seedVersions = @(Get-MmcaPins (Join-Path $repoRoot 'Directory.Packages.props') | Sort-Object -Unique)
if ($seedVersions.Count -ne 1) {
    throw "The seed's MMCA.Common.* pins are not in lockstep (ADR-016): $($seedVersions -join ', ')"
}
$seedVersion = $seedVersions[0]
Write-Host "Seed pins MMCA.Common.* at $seedVersion"

# --framework-version works by replacing that literal, so the token in template.json has to track the
# seed's pin. When it drifts it does not fail: it matches nothing, and the flag is accepted and
# silently ignored. Proving it here is cheap (no restore, no build) and it is the only check that
# would have caught the token sitting a hundred releases behind the tree it was replacing in.
Invoke-Step 'Explicit --framework-version is honored' {
    $probe = '9.9.9-smoke'
    $probeApp = 'Acme.Pin'

    Push-Location $WorkPath
    try {
        dotnet new mmca-app -n $probeApp --module Widgets --aggregate Widget --framework-version $probe --no-restore
        if ($LASTEXITCODE -ne 0) { throw "mmca-app --framework-version failed with exit code $LASTEXITCODE" }
    } finally {
        Pop-Location
    }

    $probeRoot = Join-Path $WorkPath $probeApp
    $stuck = @(Get-MmcaPins (Join-Path $probeRoot 'Directory.Packages.props') | Where-Object { $_ -ne $probe })
    if ($stuck) {
        throw "--framework-version $probe was accepted but $($stuck.Count) MMCA.Common.* pin(s) still read $($stuck[0]). The replace token in .template.config/template.json no longer matches the seed's version literal."
    }

    Write-Host "  every MMCA.Common.* pin moved to $probe"
    Remove-Item -Recurse -Force $probeRoot
}

# C1 on the two shapes no case below takes: --sign-in beside --no-aspire alone, and beside --database
# postgresql. Each is ignored with the printed note and leaves nothing of sign-in behind. Generation
# only (no restore, no build), so the two shapes cost seconds rather than a case each; Nordic.Books
# proves the third ignored shape through a full run.
Invoke-Step 'Ignored --sign-in prints its note (generation only)' {
    $probeApp = 'Acme.Gate'
    foreach ($probe in @(
            @{ Label = '--no-aspire'; Flags = @('--no-aspire') }
            @{ Label = '--database postgresql'; Flags = @('--database', 'postgresql') }
        )) {
        $flags = $probe.Flags
        Push-Location $WorkPath
        try {
            $lines = @(dotnet new mmca-app -n $probeApp --module Widgets --aggregate Widget @flags --sign-in --no-restore 2>&1 | ForEach-Object { "$_" })
            $exit = $LASTEXITCODE
        } finally {
            Pop-Location
        }
        if ($exit -ne 0) {
            throw "dotnet new mmca-app $($probe.Label) --sign-in failed with exit code ${exit}:`n  $($lines -join "`n  ")"
        }

        $probeRoot = Join-Path $WorkPath $probeApp
        $problems = @()
        if (($lines -join "`n") -notmatch $signInNotePattern) { $problems += 'the sign-in option was ignored without the printed note' }
        $problems += @(Get-SignInAbsenceProblems -AppRoot $probeRoot -AppName $probeApp -Module 'Widgets')
        Remove-Item -Recurse -Force $probeRoot
        if ($problems) {
            throw "mmca-app $($probe.Label) --sign-in:`n  $($problems -join "`n  ")"
        }
        Write-Host "  $($probe.Label): ignored with the note, nothing of sign-in generated"
    }
}

# N1 to N3 and N7 on the shapes no case takes: --no-tenancy on its own (the module axes at their
# defaults, so the dropped migrations are the option's doing and not another shape flag's), beside
# sign-in, beside each other engine and beside --no-aspire. Generation only (no restore, no build), so
# five shapes cost seconds; Contoso.Support builds and tests the option and the integration canary
# runs the signed shape against a server. Every one of them names no tenancy anywhere, ships no
# module migration and has a README that says how to create each first one.
Invoke-Step '--no-tenancy on every shape (generation only)' {
    $problems = @(Get-NoTenancyOptionProblems)
    if ($problems) { throw "mmca-app --no-tenancy:`n  $($problems -join "`n  ")" }
    Write-Host "  --no-tenancy is a switch, off unless given"

    $probeApp = 'Solo.Probe'
    foreach ($probe in @(
            @{ Label = 'default shape'; Flags = @(); Engine = 'SqlServer'; SignIn = $false }
            @{ Label = '--sign-in'; Flags = @('--sign-in'); Engine = 'SqlServer'; SignIn = $true }
            @{ Label = '--database sqlite --no-aspire'; Flags = @('--database', 'sqlite', '--no-aspire'); Engine = 'Sqlite'; SignIn = $false }
            @{ Label = '--database postgresql'; Flags = @('--database', 'postgresql'); Engine = 'PostgreSQL'; SignIn = $false }
            @{ Label = '--no-aspire'; Flags = @('--no-aspire'); Engine = 'SqlServer'; SignIn = $false }
        )) {
        $flags = $probe.Flags
        Push-Location $WorkPath
        try {
            $lines = @(dotnet new mmca-app -n $probeApp --module Widgets --aggregate Widget @flags --no-tenancy --no-restore 2>&1 | ForEach-Object { "$_" })
            $exit = $LASTEXITCODE
        } finally {
            $global:LASTEXITCODE = 0
            Pop-Location
        }
        $probeRoot = Join-Path $WorkPath $probeApp
        if ($exit -ne 0) {
            if (Test-Path $probeRoot) { Remove-Item -Recurse -Force $probeRoot }
            throw "dotnet new mmca-app $($probe.Label) --no-tenancy failed with exit code ${exit}:`n  $($lines -join "`n  ")"
        }

        $modules = @('Widgets')
        if ($probe.SignIn) { $modules += 'Identity' }
        $problems = @(Get-TenancyAbsenceProblems -AppRoot $probeRoot)
        $problems += @(Get-UnshippedMigrationProblems -AppRoot $probeRoot -AppName $probeApp -Engine $probe.Engine -Modules $modules)
        if ($probe.SignIn) {
            if (-not (Test-Path (Join-Path $probeRoot 'Source/Modules/Identity'))) { $problems += 'the sign-in option was not applied, so the Identity module was never read' }
            $problems += @(Get-FirstAdministratorTenancyProblems -AppRoot $probeRoot -AppName $probeApp)
        }
        Remove-Item -Recurse -Force $probeRoot
        if ($problems) {
            throw "mmca-app $($probe.Label) --no-tenancy:`n  $($problems -join "`n  ")"
        }
        Write-Host "  $($probe.Label): no tenancy anywhere, no shipped migration for $($modules -join ' or '), the README names each first migration$(if ($probe.SignIn) { ', a first administrator with no tenant' })"
    }
}

# The first administrator's settings and the integration workflow, on every shape that changes the text
# around them: signed in or not, with tenancy or without, with the AppHost or without. Generation only,
# then ONE run of the workflow's Test script over two small projects, because the file is the same in
# every shape (asserted). Every problem of every shape is collected before the step fails.
Invoke-Step 'First administrator settings, and one integration report per test project' {
    $problems = @(Get-FirstAdministratorReadmeProblems -ReadmePath (Join-Path $repoRoot 'README.md') -AppHostProject 'Source/Hosting/MMCA.Helpdesk.AppHost' -Email 'admin@acme.example' |
            ForEach-Object { "the seed: $_" })
    $probeApp = 'Solo.Tier'
    $workflow = $null
    foreach ($probe in @(
            @{ Label = '--sign-in'; Flags = @('--sign-in'); SignIn = $true; Tenancy = $true }
            @{ Label = '--sign-in --no-tenancy'; Flags = @('--sign-in', '--no-tenancy'); SignIn = $true; Tenancy = $false }
            @{ Label = 'default shape'; Flags = @(); SignIn = $false; Tenancy = $true }
            @{ Label = '--no-tenancy'; Flags = @('--no-tenancy'); SignIn = $false; Tenancy = $false }
            @{ Label = '--no-aspire'; Flags = @('--no-aspire'); SignIn = $false; Tenancy = $true }
            @{ Label = '--no-aspire --no-tenancy'; Flags = @('--no-aspire', '--no-tenancy'); SignIn = $false; Tenancy = $false }
        )) {
        $flags = $probe.Flags
        Push-Location $WorkPath
        try {
            $lines = @(dotnet new mmca-app -n $probeApp --module Widgets --aggregate Widget @flags --integration-tests --no-restore 2>&1 | ForEach-Object { "$_" })
            $exit = $LASTEXITCODE
        } finally {
            $global:LASTEXITCODE = 0
            Pop-Location
        }
        $probeRoot = Join-Path $WorkPath $probeApp
        if ($exit -ne 0) {
            if (Test-Path $probeRoot) { Remove-Item -Recurse -Force $probeRoot }
            throw "dotnet new mmca-app $($probe.Label) --integration-tests failed with exit code ${exit}:`n  $($lines -join "`n  ")"
        }

        $found = @(Get-IntegrationWorkflowProblems -AppRoot $probeRoot)
        if ($probe.SignIn) {
            $found += @(Get-FirstAdministratorConfigurationProblems -AppRoot $probeRoot -AppName $probeApp -Tenancy $probe.Tenancy)
        } else {
            $found += @(Get-SignInAbsenceProblems -AppRoot $probeRoot -AppName $probeApp -Module 'Widgets')
        }
        $workflowFile = Join-Path $probeRoot '.github/workflows/integration.yml'
        $text = if (Test-Path $workflowFile) { Get-Content $workflowFile -Raw } else { '' }
        if ($null -eq $workflow -and $text) {
            $workflow = $text
            $found += @(Get-IntegrationReportProblems -AppRoot $probeRoot -AppName $probeApp -ProbeRoot (Join-Path $WorkPath 'report-probe'))
        } elseif ($text -cne $workflow) {
            $found += "integration.yml differs from the first shape's, so the run of its Test step proves nothing here"
        }
        Remove-Item -Recurse -Force $probeRoot
        Write-Host "  $($probe.Label): $($found.Count) problem(s)"
        $problems += @($found | ForEach-Object { "$($probe.Label): $_" })
    }
    if ($problems) { throw "First administrator settings and integration reports:`n  $($problems -join "`n  ")" }
    Write-Host "  the administrator's settings, their fallback and the README command where people sign in and nothing of them elsewhere; one report per project after a red run and a green one"
}

# B1 and B2 on the shapes no case takes: --broker is a switch, off unless given, and beside --no-aspire
# alone or --database postgresql it is ignored with the printed note and leaves nothing of itself
# behind. Generation only (no restore, no build); Nordic.Books proves the third ignored shape through a
# full run.
Invoke-Step '--broker is an option, ignored with its note where it does not apply (generation only)' {
    $problems = @(Get-BrokerOptionProblems)
    if ($problems) { throw "mmca-app --broker:`n  $($problems -join "`n  ")" }
    Write-Host "  --broker is a switch, off unless given"

    $probeApp = 'Acme.Relay'
    foreach ($probe in @(
            @{ Label = '--no-aspire'; Flags = @('--no-aspire') }
            @{ Label = '--database postgresql'; Flags = @('--database', 'postgresql') }
        )) {
        $flags = $probe.Flags
        Push-Location $WorkPath
        try {
            $lines = @(dotnet new mmca-app -n $probeApp --module Widgets --aggregate Widget @flags --broker --no-restore 2>&1 | ForEach-Object { "$_" })
            $exit = $LASTEXITCODE
        } finally {
            $global:LASTEXITCODE = 0
            Pop-Location
        }
        $probeRoot = Join-Path $WorkPath $probeApp
        if ($exit -ne 0) {
            if (Test-Path $probeRoot) { Remove-Item -Recurse -Force $probeRoot }
            throw "dotnet new mmca-app $($probe.Label) --broker failed with exit code ${exit}:`n  $($lines -join "`n  ")"
        }

        $problems = @()
        if (($lines -join "`n") -notmatch $brokerNotePattern) { $problems += 'the broker option was ignored without the printed note' }
        $problems += @(Get-BrokerAbsenceProblems -AppRoot $probeRoot -AppName $probeApp)
        if (Test-Path (Join-Path $probeRoot 'infra/main.bicep')) { $problems += @(Get-BrokerRecipeAbsenceProblems -AppRoot $probeRoot) }
        Remove-Item -Recurse -Force $probeRoot
        if ($problems) {
            throw "mmca-app $($probe.Label) --broker:`n  $($problems -join "`n  ")"
        }
        Write-Host "  $($probe.Label): ignored with the note, nothing of the broker generated"
    }
}

# B3 on the two shapes with the option that no case takes: beside --no-tenancy, without and with
# sign-in. Generation only: the subjects of the option's five seed tests are there under the probe's
# names, its recipe carries the namespace (compiled unless -SkipBicep), and nothing names tenancy, so
# the option's own files hold no tenant either. Harbor.Freight builds and tests the option.
Invoke-Step '--broker beside --no-tenancy (generation only)' {
    $probeApp = 'Solo.Relay'
    foreach ($probe in @(
            @{ Label = '--broker --no-tenancy'; Flags = @() }
            @{ Label = '--broker --sign-in --no-tenancy'; Flags = @('--sign-in') }
        )) {
        $flags = $probe.Flags
        Push-Location $WorkPath
        try {
            $lines = @(dotnet new mmca-app -n $probeApp --module Widgets --aggregate Widget @flags --broker --no-tenancy --no-restore 2>&1 | ForEach-Object { "$_" })
            $exit = $LASTEXITCODE
        } finally {
            $global:LASTEXITCODE = 0
            Pop-Location
        }
        $probeRoot = Join-Path $WorkPath $probeApp
        if ($exit -ne 0) {
            if (Test-Path $probeRoot) { Remove-Item -Recurse -Force $probeRoot }
            throw "dotnet new mmca-app $($probe.Label) failed with exit code ${exit}:`n  $($lines -join "`n  ")"
        }

        $problems = @()
        if (($lines -join "`n") -match $brokerNotePattern) { $problems += 'the ignored-broker note printed on a shape the option applies to' }
        $problems += @(Get-BrokerPresenceProblems -AppRoot $probeRoot -AppName $probeApp)
        $problems += @(Get-BrokerRecipeProblems -AppRoot $probeRoot -SkipCompile:$SkipBicep)
        $problems += @(Get-TenancyAbsenceProblems -AppRoot $probeRoot)
        Remove-Item -Recurse -Force $probeRoot
        if ($problems) {
            throw "mmca-app $($probe.Label):`n  $($problems -join "`n  ")"
        }
        Write-Host "  $($probe.Label): the option's subjects and recipe are there, and nothing names tenancy"
    }
}

# L1 and L2 on the shapes no case takes: --notifications is a switch on mmca-app alone, off unless given,
# and beside --no-aspire alone or --database postgresql it is ignored with the printed note and leaves
# nothing of itself behind, nor of the sign-in it implies. Generation only; Nordic.Books proves the third
# ignored shape through a full run.
Invoke-Step '--notifications is an option, ignored with its note where it does not apply (generation only)' {
    $problems = @(Get-NotificationsOptionProblems)
    if ($problems) { throw "mmca-app --notifications:`n  $($problems -join "`n  ")" }
    Write-Host "  --notifications is a switch on mmca-app, off unless given, and no other template declares it"

    $probeApp = 'Acme.Bell'
    foreach ($probe in @(
            @{ Label = '--no-aspire'; Flags = @('--no-aspire') }
            @{ Label = '--database postgresql'; Flags = @('--database', 'postgresql') }
        )) {
        $flags = $probe.Flags
        Push-Location $WorkPath
        try {
            $lines = @(dotnet new mmca-app -n $probeApp --module Widgets --aggregate Widget @flags --notifications --no-restore 2>&1 | ForEach-Object { "$_" })
            $exit = $LASTEXITCODE
        } finally {
            $global:LASTEXITCODE = 0
            Pop-Location
        }
        $probeRoot = Join-Path $WorkPath $probeApp
        if ($exit -ne 0) {
            if (Test-Path $probeRoot) { Remove-Item -Recurse -Force $probeRoot }
            throw "dotnet new mmca-app $($probe.Label) --notifications failed with exit code ${exit}:`n  $($lines -join "`n  ")"
        }

        $problems = @()
        if (($lines -join "`n") -notmatch $notificationsNotePattern) { $problems += 'the notifications option was ignored without the printed note' }
        $problems += @(Get-NotificationsAbsenceProblems -AppRoot $probeRoot -AppName $probeApp)
        $problems += @(Get-NotificationsExampleProblems -AppRoot $probeRoot -AppName $probeApp -Module 'Widgets' -Aggregate 'Widget' -Expected $false)
        $problems += @(Get-SignInAbsenceProblems -AppRoot $probeRoot -AppName $probeApp -Module 'Widgets')
        if (Test-Path (Join-Path $probeRoot 'infra/main.bicep')) { $problems += @(Get-NotificationsRecipeAbsenceProblems -AppRoot $probeRoot) }
        Remove-Item -Recurse -Force $probeRoot
        if ($problems) {
            throw "mmca-app $($probe.Label) --notifications:`n  $($problems -join "`n  ")"
        }
        Write-Host "  $($probe.Label): ignored with the note, nothing of live messages or sign-in generated"
    }
}

# L2 to L5 on the shapes no case takes, generation only. With the option and without --sign-in each time,
# so every probe proves the implication too: beside --no-tenancy (the worked example, the tenant guards
# gone, nothing naming tenancy; the integration canary builds and tests this shape), beside --no-status
# and beside --no-owner (wiring without the worked example). And --sign-in WITHOUT the option, the shape
# whose layout and sign-out test sit next to the listener: none of the option. Harbor.Freight and
# Lumen.Desk build and test the option.
Invoke-Step '--notifications on the shapes no case takes (generation only)' {
    $probeApp = 'Solo.Bell'
    foreach ($probe in @(
            @{ Label = '--notifications --no-tenancy'; Flags = @('--notifications', '--no-tenancy'); Notifications = $true; Tenancy = $false; Example = $true }
            @{ Label = '--notifications --no-status'; Flags = @('--notifications', '--no-status'); Notifications = $true; Tenancy = $true; Example = $false }
            @{ Label = '--notifications --no-owner'; Flags = @('--notifications', '--no-owner'); Notifications = $true; Tenancy = $true; Example = $false }
            @{ Label = '--sign-in without --notifications'; Flags = @('--sign-in'); Notifications = $false; Tenancy = $true; Example = $false }
        )) {
        $flags = $probe.Flags
        Push-Location $WorkPath
        try {
            $lines = @(dotnet new mmca-app -n $probeApp --module Widgets --aggregate Widget @flags --no-restore 2>&1 | ForEach-Object { "$_" })
            $exit = $LASTEXITCODE
        } finally {
            $global:LASTEXITCODE = 0
            Pop-Location
        }
        $probeRoot = Join-Path $WorkPath $probeApp
        if ($exit -ne 0) {
            if (Test-Path $probeRoot) { Remove-Item -Recurse -Force $probeRoot }
            throw "dotnet new mmca-app $($probe.Label) failed with exit code ${exit}:`n  $($lines -join "`n  ")"
        }

        $problems = @()
        if (($lines -join "`n") -match $notificationsNotePattern) { $problems += 'the ignored-notifications note printed on a shape the option applies to' }
        if ($probe.Notifications) {
            # The implication: the sign-in module and both hosts' sign-in wiring, with no --sign-in passed.
            # Without tenancy the Identity migration is not shipped, so that probe checks the module only.
            if ($probe.Tenancy) {
                $problems += @(Get-SignInPresenceProblems -AppRoot $probeRoot -AppName $probeApp -Module 'Widgets')
            } elseif (-not (Test-Path (Join-Path $probeRoot 'Source/Modules/Identity'))) {
                $problems += 'the notifications option did not bring sign-in with it: no Source/Modules/Identity'
            }
            $problems += @(Get-NotificationsPresenceProblems -AppRoot $probeRoot -AppName $probeApp -Tenancy $probe.Tenancy)
            $problems += @(Get-NotificationsRecipeProblems -AppRoot $probeRoot -SkipCompile:$SkipBicep)
        } else {
            $problems += @(Get-NotificationsAbsenceProblems -AppRoot $probeRoot -AppName $probeApp)
            $problems += @(Get-NotificationsRecipeAbsenceProblems -AppRoot $probeRoot)
        }
        $problems += @(Get-NotificationsExampleProblems -AppRoot $probeRoot -AppName $probeApp -Module 'Widgets' -Aggregate 'Widget' -Expected $probe.Example)
        if (-not $probe.Tenancy) { $problems += @(Get-TenancyAbsenceProblems -AppRoot $probeRoot) }
        Remove-Item -Recurse -Force $probeRoot
        if ($problems) {
            throw "mmca-app $($probe.Label):`n  $($problems -join "`n  ")"
        }
        Write-Host "  $($probe.Label): $(if ($probe.Notifications) { "sign-in by implication, the wiring, the recipe's own API ceiling$(if ($probe.Example) { ', the worked example' } else { ', no worked example' })$(if (-not $probe.Tenancy) { ', nothing naming tenancy' })" } else { 'nothing of live messages' })"
    }
}

foreach ($case in $cases) {
    $appName = $case.Name

    $shapeFlags = @()
    if ($case.Flat) { $shapeFlags += '--flat' }
    if ($case.NoStatus) { $shapeFlags += '--no-status' }
    if ($case.NoOwner) { $shapeFlags += '--no-owner' }
    if ($case.NoDescription) { $shapeFlags += '--no-description' }
    if ($case.Title) { $shapeFlags += @('--title', $case.Title) }
    if ($case.EventVerb) { $shapeFlags += @('--event-verb', $case.EventVerb) }
    if ($case.Database) { $shapeFlags += @('--database', $case.Database) }
    if ($case.NoAspire) { $shapeFlags += '--no-aspire' }
    if ($case.Child) { $shapeFlags += @('--child', $case.Child) }
    if ($case.NoTenancy) { $shapeFlags += '--no-tenancy' }
    # The option flags change what ships switched on, not the code shape the Shape sweep reads, so
    # they are kept apart from $shapeFlags and checked by the Options step below.
    $optionFlags = @()
    if ($case.NoWebhooks) { $optionFlags += '--no-webhooks' }
    if ($case.NoSpanish) { $optionFlags += '--no-spanish' }
    if ($case.IntegrationTests) { $optionFlags += '--integration-tests' }
    if ($case.SignIn) { $optionFlags += '--sign-in' }
    if ($case.Broker) { $optionFlags += '--broker' }
    if ($case.Notifications) { $optionFlags += '--notifications' }
    $includesIntegration = $case.IntegrationTests -and -not $case.Database
    # Sign-in applies to the SQL Server shape with the orchestration project, and to nothing else. The
    # notifications option implies it there (the hub admits only a signed-in person).
    $includesSignIn = ($case.SignIn -or $case.Notifications) -and -not $case.Database -and -not $case.NoAspire
    # So does the broker: the Service Bus emulator keeps its state in the AppHost's SQL Server.
    $includesBroker = $case.Broker -and -not $case.Database -and -not $case.NoAspire
    # And live messages, which ride on the sign-in they imply.
    $includesNotifications = $case.Notifications -and -not $case.Database -and -not $case.NoAspire
    # The worked example needs a status to change and an owner to tell.
    $includesNotificationsExample = $includesNotifications -and -not $case.NoStatus -and -not $case.NoOwner
    $shape = if ($shapeFlags -or $optionFlags) { ($shapeFlags + $optionFlags) -join ' ' } else { 'default shape' }

    # Generate straight into WorkPath: preferNameDirectory already creates the <AppName> folder, so
    # a per-case subdirectory would nest it twice and cost 20 more characters of path budget.
    $generateOutput = ''
    Invoke-Step "Generate $appName (module $($case.Module), aggregate $($case.Aggregate), $shape)" {
        Push-Location $WorkPath
        try {
            $lines = @(dotnet new mmca-app -n $appName --module $case.Module --aggregate $case.Aggregate @shapeFlags @optionFlags --no-restore 2>&1 | ForEach-Object { "$_" })
            $lines | ForEach-Object { Write-Host $_ }
            $script:generateOutput = $lines -join "`n"
        } finally {
            Pop-Location
        }
    }

    $appRoot = Join-Path $WorkPath $appName
    $slnx = Join-Path $appRoot "$appName.slnx"
    if (-not (Test-Path $slnx)) { throw "Generated no $appName.slnx under $appRoot" }

    Invoke-Step "Token sweep $appName" {
        # The README's link to the reference app is the one place the seed's name belongs. The rename
        # must not reach it (the link would name a repository that does not exist), so it is required
        # there, and everything else on its line is still swept.
        $referenceLink = '[MMCA.Helpdesk](https://github.com/ivanball/MMCA.Helpdesk)'
        $readme = Join-Path $appRoot 'README.md'
        if (-not (Get-Content $readme -Raw).Contains($referenceLink)) {
            throw "The generated README.md does not hold $referenceLink. Check the referenceApp symbol in .template.config/template.json."
        }

        $offenders = Get-ChildItem -Path $appRoot -Recurse -File -Force |
            Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' } |
            ForEach-Object {
                $file = $_.FullName
                $hit = Select-String -Path $file -Pattern 'helpdesk|ticket' -SimpleMatch:$false -CaseSensitive:$false |
                    Where-Object { $file -ne $readme -or $_.Line.Replace($referenceLink, '') -match 'helpdesk|ticket' } |
                    Select-Object -First 1
                if ($hit) { "$($file.Substring($appRoot.Length)): $($hit.Line.Trim())" }
            }

        if ($offenders) {
            throw @"
Residual seed tokens survived the rename in $($offenders.Count) file(s):
  $($offenders -join "`n  ")
"@
        }
        Write-Host "  no residual 'helpdesk' or 'ticket' tokens, and the README links to the reference app"
    }

    # mmca-app's own child rename, which the module added further down cannot prove: the two
    # template.json files declare the child symbols separately.
    if ($case.Child) {
        Invoke-Step "Child backing field $appName (--child $($case.Child))" {
            Assert-CamelChildField -ModuleRoot (Join-Path $appRoot "Source/Modules/$($case.Module)") `
                -AggregateFile (Join-Path $appRoot "Source/Modules/$($case.Module)/$appName.$($case.Module).Domain/$($case.Module)/$($case.Aggregate).cs") `
                -ChildPlural $case.ChildPlural
        }
    }

    $shipsDeployRecipe = -not $case.Database

    if (-not $shipsDeployRecipe) {
        # The templates provision Azure SQL, so a scaffold on another engine must get no recipe at
        # all rather than one that deploys a database its code cannot talk to.
        Invoke-Step "No deploy recipe in $appName (--database $($case.Database))" {
            $arrived = @($deployRecipeFiles | Where-Object { Test-Path (Join-Path $appRoot $_) })
            if (Test-Path (Join-Path $appRoot 'infra')) { $arrived += 'infra/' }
            if ($arrived) {
                throw "A --database $($case.Database) scaffold received deploy recipe file(s) that provision SQL Server: $($arrived -join ', '). Check the exclusion in .template.config/template.json."
            }
            Write-Host "  none of the $($deployRecipeFiles.Count) recipe files arrived"
        }
    } else {
        Invoke-Step "Deploy recipe of $appName" {
            $missing = @($deployRecipeFiles | Where-Object { -not (Test-Path (Join-Path $appRoot $_)) })
            if ($missing) {
                throw "The generated app is missing deploy recipe file(s): $($missing -join ', '). Check build/templates/overlay/mmca-app/ and the must-land list in build/templates/stage.ps1."
            }

            if ($SkipBicep) {
                Write-Host "  skipped: -SkipBicep was passed, so the generated Bicep was not compiled"
            } else {
                foreach ($file in @('infra/foundation.bicep', 'infra/main.bicep', 'infra/main.bicepparam')) {
                    Invoke-BicepCompile -AppRoot $appRoot -Relative $file
                }
                Write-Host "  both templates and the parameter file compile with no diagnostic"

                $passThrough = @(Get-RecipePassThroughProblems -AppRoot $appRoot)
                if ($passThrough) {
                    throw "The deploy recipe cannot pass an app's own settings and secrets through ($($passThrough.Count) problem(s)):`n  $($passThrough -join "`n  ")"
                }
                Write-Host "  the five pass-through parameters are declared, reach both apps and the vault, and a filled-in parameter file compiles"
            }

            $mainBicep = Get-Content (Join-Path $appRoot 'infra/main.bicep') -Raw
            $paramFile = Get-Content (Join-Path $appRoot 'infra/main.bicepparam') -Raw
            $workflow = Get-Content (Join-Path $appRoot '.github/workflows/deploy.yml') -Raw

            # One database per module: the scaffold's own module is the parameter file's one entry.
            $moduleEntries = ([regex]::Matches($paramFile, "'" + [regex]::Escape($case.Module) + "'")).Count
            if ($moduleEntries -ne 1) {
                throw "infra/main.bicepparam names module '$($case.Module)' $moduleEntries time(s); expected exactly 1. The module rename did not reach the parameter file, or reached it twice."
            }

            # The deployed API must be given every setting the local orchestration gives it, or the
            # app that ran under the AppHost starts in Azure with a setting missing. The names are
            # read from the generated AppHost rather than listed here, so a setting added there
            # later fails this step until the template carries it too. Two name parts differ by
            # deployment and are matched loosely: the tenant a per-tenant override belongs to, and
            # the id of a signing key.
            $appHostProgram = Join-Path $appRoot "Source/Hosting/$appName.AppHost/Program.cs"
            if (Test-Path $appHostProgram) {
                $localSettings = @([regex]::Matches((Get-Content $appHostProgram -Raw), 'WithEnvironment\(\s*"([^"]+)"') |
                    ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
                if ($localSettings.Count -lt 5) {
                    throw "Read only $($localSettings.Count) setting name(s) from $appHostProgram; the parity check would pass having compared almost nothing. Its WithEnvironment pattern moved."
                }

                $absent = @(foreach ($setting in $localSettings) {
                    $pattern = [regex]::Escape($setting)
                    $pattern = $pattern -replace '(?<=Tenancy__Tenants__)[^_]+(?=__)', '[^_]+'
                    $pattern = $pattern -replace '(?<=__Keys__).+$', ''
                    if ($mainBicep -notmatch $pattern) { $setting }
                })
                if ($absent) {
                    throw "infra/main.bicep does not set $($absent.Count) setting(s) the AppHost gives the app locally:`n  $($absent -join "`n  ")"
                }

                # WithSQLServerDataSource sets this one itself, per module, so no literal names it.
                if ($mainBicep -notmatch 'DataSources__' -or $mainBicep -notmatch '__SQLServerConnectionString') {
                    throw "infra/main.bicep sets no per-module data source (DataSources__<Module>__SQLServerConnectionString), which is what routes a module to its own database."
                }
                Write-Host "  all $($localSettings.Count) AppHost settings and the per-module data source are set by main.bicep"
            }

            # The posture the recipe promises: no password on the SQL server, nothing reachable from
            # the public internet, and no rule admitting every address inside Azure.
            foreach ($promise in @(
                @{ Pattern = 'azureADOnlyAuthentication:\s*true'; What = 'Entra-only authentication on the SQL server' }
                @{ Pattern = "Microsoft\.Network/privateEndpoints@"; What = 'a private endpoint' }
                @{ Pattern = "Microsoft\.Network/virtualNetworks@"; What = 'a virtual network for the container apps' }
            )) {
                if ($mainBicep -notmatch $promise.Pattern) { throw "infra/main.bicep no longer declares $($promise.What)." }
            }
            $closed = ([regex]::Matches($mainBicep, "publicNetworkAccess:\s*'Disabled'")).Count
            if ($closed -lt 2) {
                throw "infra/main.bicep turns public network access off on $closed resource(s); the SQL server and the storage account both have to be closed."
            }
            foreach ($refusal in @(
                @{ Pattern = '0\.0\.0\.0'; What = 'the firewall rule that admits every Azure-hosted address' }
                @{ Pattern = "publicNetworkAccess:\s*'Enabled'"; What = 'a resource with public network access on' }
                @{ Pattern = 'administratorLoginPassword'; What = 'a SQL administrator password' }
            )) {
                if ($mainBicep -match $refusal.Pattern) { throw "infra/main.bicep declares $($refusal.What)." }
            }

            # Nothing that identifies one subscription, tenant or principal may ship in a public
            # template: those arrive as parameters and repository variables. Built-in role ids are
            # identifiers of the same shape, which is one more reason the role grants live in the
            # bootstrap script by role NAME and not in the templates.
            $identifier = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
            foreach ($file in $deployRecipeFiles) {
                $hit = Select-String -Path (Join-Path $appRoot $file) -Pattern $identifier -List
                if ($hit) { throw "$file line $($hit.LineNumber) carries an identifier literal: $($hit.Line.Trim())" }
            }

            # The workflow runs when someone starts it and never on a push, signs in with a
            # short-lived token rather than a stored credential, and builds its images with the SDK.
            foreach ($promise in @(
                @{ Pattern = '(?m)^\s*workflow_dispatch:'; What = 'the workflow_dispatch trigger' }
                @{ Pattern = 'id-token:\s*write'; What = 'the id-token permission OIDC sign-in needs' }
                @{ Pattern = '(?m)^\s*environment:\s*production\s*$'; What = 'the production environment on its deploying job(s)' }
                @{ Pattern = 'PublishContainer'; What = 'the SDK container publish' }
            )) {
                if ($workflow -notmatch $promise.Pattern) { throw ".github/workflows/deploy.yml no longer has $($promise.What)." }
            }
            foreach ($refusal in @(
                @{ Pattern = '(?m)^\s*(push|pull_request|pull_request_target|schedule):'; What = 'a trigger other than workflow_dispatch, which would deploy without anyone asking' }
                @{ Pattern = 'AZURE_CREDENTIALS|client-secret'; What = 'a stored Azure credential' }
            )) {
                if ($workflow -match $refusal.Pattern) { throw ".github/workflows/deploy.yml has $($refusal.What)." }
            }
            if (Test-Path (Join-Path $appRoot 'Dockerfile')) { throw "A Dockerfile arrived at the root of $appName; the recipe builds its images with the SDK." }

            Write-Host "  module entry, network posture, no identifier literal, manual OIDC workflow"
        }

        # C5: the recipe of a sign-in app carries the key pair, the Identity database and the first
        # administrator; the recipe of any other app carries none of their names.
        Invoke-Step "Sign-in deploy recipe of $appName ($(if ($includesSignIn) { 'with sign-in' } else { 'without sign-in' }))" {
            $problems = if ($includesSignIn) {
                @(Get-SignInRecipeProblems -AppRoot $appRoot -SkipCompile:$SkipBicep)
            } else {
                @(Get-SignInRecipeAbsenceProblems -AppRoot $appRoot)
            }
            if ($problems) {
                throw "The deploy recipe of $appName does not match its sign-in option ($($problems.Count) problem(s)):`n  $($problems -join "`n  ")"
            }
            if ($includesSignIn) {
                Write-Host "  key pair, Identity database and first administrator in all four files$(if ($SkipBicep) { ' (compiled half skipped: -SkipBicep)' } else { ', and a filled-in parameter file compiles' })"
            } else {
                Write-Host "  none of the $($signInRecipeNames.Count) sign-in names in the $($deployRecipeFiles.Count) recipe files"
            }
        }

        # B5: the recipe of a broker app carries the Service Bus namespace, its role and the API app's
        # four settings, and no key; the recipe of any other app carries none of the broker's names.
        Invoke-Step "Broker deploy recipe of $appName ($(if ($includesBroker) { 'with the broker' } else { 'without the broker' }))" {
            $problems = if ($includesBroker) {
                @(Get-BrokerRecipeProblems -AppRoot $appRoot -SkipCompile:$SkipBicep)
            } else {
                @(Get-BrokerRecipeAbsenceProblems -AppRoot $appRoot)
            }
            if ($problems) {
                throw "The deploy recipe of $appName does not match its broker option ($($problems.Count) problem(s)):`n  $($problems -join "`n  ")"
            }
            if ($includesBroker) {
                Write-Host "  one Standard namespace with local authentication off, the Data Owner grant, the API app's four settings, no key, and the guide's section$(if ($SkipBicep) { ' (compiled half skipped: -SkipBicep)' })"
            } else {
                Write-Host "  none of the broker's names in the $($deployRecipeFiles.Count) recipe files"
            }
        }

        # L5: the recipe of an app with live messages caps the API app at one replica on a parameter of
        # its own and says why in the guide; the recipe of any other app names none of it and keeps one
        # shared ceiling.
        Invoke-Step "Notifications deploy recipe of $appName ($(if ($includesNotifications) { 'with live messages' } else { 'without live messages' }))" {
            $problems = if ($includesNotifications) {
                @(Get-NotificationsRecipeProblems -AppRoot $appRoot -SkipCompile:$SkipBicep)
            } else {
                @(Get-NotificationsRecipeAbsenceProblems -AppRoot $appRoot)
            }
            if ($problems) {
                throw "The deploy recipe of $appName does not match its notifications option ($($problems.Count) problem(s)):`n  $($problems -join "`n  ")"
            }
            if ($includesNotifications) {
                Write-Host "  the API app on $apiReplicaParameter (1, pinned), the UI app on the shared $sharedReplicaParameter, and the guide's section naming Redis$(if ($SkipBicep) { ' (compiled half skipped: -SkipBicep)' })"
            } else {
                Write-Host "  none of the option's names in the $($deployRecipeFiles.Count) recipe files, both apps on the shared $sharedReplicaParameter"
            }
        }
    }

    # The shape flags remove code rather than disable it, and the vocabulary flags rename it rather
    # than alias it, so in both cases the proof is that the token is GONE, not that the app happens
    # to build: a marker region that removed one line too few, and a rename that only half applied,
    # both compile more often than not.
    if ($shapeFlags) {
        Invoke-Step "Shape sweep $appName ($shape)" {
            $shapePatterns = @()
            if ($case.Flat) { $shapePatterns += 'Comment' }
            if ($case.NoStatus) { $shapePatterns += "$($case.Aggregate)Status", "$($case.Aggregate)Lifecycle", 'ChangeStatus' }
            if ($case.NoOwner) { $shapePatterns += 'Requester', 'requester' }
            if ($case.NoDescription) { $shapePatterns += 'Description', 'description' }
            if ($case.Title) { $shapePatterns += 'Title', 'title' }
            if ($case.EventVerb) { $shapePatterns += 'Opened', 'opened' }
            # The solution axes remove code the same way the module axes do, so they answer the same
            # question. Both engine spellings, because the two are separate symbols and a rename that
            # applies one and not the other leaves a solution pointing at two engines at once.
            if ($case.Database -eq 'sqlite') { $shapePatterns += 'SqlServer', 'SQLServer' }
            if ($case.NoAspire) { $shapePatterns += 'AppHost' }
            if ($case.NoTenancy) { $shapePatterns += 'ITenantEntity', 'TenantId' }

            $offenders = @(Find-TokenResidue -Roots @($appRoot) -Patterns $shapePatterns -Base $appRoot)

            if ($offenders) {
                throw @"
Generated with $shape but $($offenders.Count) file(s) still carry a removed axis or an un-renamed word:
  $($offenders -join "`n  ")
"@
            }
            Write-Host "  no '$($shapePatterns -join "' / '")' tokens survive $shape"
        }
    }

    # The mirror of the sweep above, and the whole reason it is not vacuous. An absence check passes
    # just as happily when an axis was DELETED as when it was correctly conditionalized, and it
    # passes at its very happiest when the axis never reached the template at all: a symbol dropped
    # from template.json, a marker region that swallowed the property it was meant to guard, or a
    # sources.modifiers path typo that excludes a file unconditionally would all read as "clean".
    # So every token this case did NOT ask to lose is asserted PRESENT, in the same tree and under
    # the same file filter, which is what makes the default case carry its weight.
    Invoke-Step "Retained-token presence $appName" {
        $expected = @()
        if (-not $case.Flat) { $expected += $(if ($case.Child) { $case.Child } else { 'Comment' }) }
        if (-not $case.NoStatus) { $expected += "$($case.Aggregate)Status", "$($case.Aggregate)Lifecycle" }
        if (-not $case.NoOwner) { $expected += 'RequesterUserId' }
        if (-not $case.NoDescription) { $expected += 'Description' }
        if (-not $case.Title) { $expected += 'Title' }
        if (-not $case.EventVerb) { $expected += 'Opened' }
        # The mirror of the two solution-axis sweeps above, and the reason they are not vacuous: a
        # sqlite app must actually SAY Sqlite somewhere (the engine rename produced something, rather
        # than the SQL Server code simply going missing), and a SQL Server app must still name the
        # engine at all.
        if ($case.Database -eq 'sqlite') { $expected += 'Sqlite' } else { $expected += 'SQLServer' }
        if (-not $case.NoAspire) { $expected += 'AppHost' }

        $missing = @($expected | Where-Object {
            -not @(Find-TokenResidue -Roots @($appRoot) -Patterns @($_) -Base $appRoot)
        })

        if ($missing) {
            throw @"
$($missing.Count) token(s) that $appName never asked to drop are absent from its generated tree:
  $($missing -join "`n  ")
A rename that half-applies and an axis that was deleted rather than made conditional both look
identical to the shape sweep above. This is the check that tells them apart.
"@
        }
        Write-Host "  $($expected.Count) retained token(s) still present: $($expected -join ', ')"
    }

    # The three what-ships-switched-on options, both ways round in one step: every case asserts the
    # branch it asked for AND the absence of the one it did not, so the default case (Zeta) proves
    # the presence half and the option cases prove the removal half.
    Invoke-Step "Options $appName (webhooks $(if ($case.NoWebhooks) { 'off' } else { 'on' }), $(if ($case.NoSpanish) { 'English only' } else { 'English and Spanish' }), integration tier $(if ($includesIntegration) { 'yes' } else { 'no' }))" {
        $problems = @()

        # Webhooks: a setting, so the wiring is asserted present either way and only the value moves.
        $apiSettings = Get-ChildItem -Path (Join-Path $appRoot 'Source/Hosts') -Recurse -File -Filter 'appsettings.json' |
            Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' -and $_.Directory.Name -notmatch '\.UI\.' }
        if (@($apiSettings).Count -ne 1) { $problems += "expected one API host appsettings.json, found $(@($apiSettings).Count)" }
        foreach ($settingsFile in @($apiSettings)) {
            $raw = Get-Content $settingsFile.FullName -Raw
            if ($raw -match '//#|template:') { $problems += "$($settingsFile.Name) still carries a template directive" }
            $wanted = if ($case.NoWebhooks) { 'false' } else { 'true' }
            if ($raw -notmatch "(?s)`"Webhooks`"\s*:\s*\{\s*`"Enabled`"\s*:\s*$wanted\b") {
                $problems += "$($settingsFile.Name) does not set Webhooks:Enabled to $wanted"
            }
        }
        foreach ($token in @('AddWebhooks', 'AddWebhookDelivery', 'WebhookSubscriptionsController')) {
            if (-not @(Find-TokenResidue -Roots @($appRoot) -Patterns @($token) -Base $appRoot)) {
                $problems += "the webhook wiring '$token' is missing (the option switches the feature off, it never removes it)"
            }
        }
        $webhookTest = if ($case.NoWebhooks) { 'Webhooks_AreDisabled_InEveryEnvironment' } else { 'Webhooks_AreEnabled_InEveryEnvironment' }
        $otherTest = if ($case.NoWebhooks) { 'Webhooks_AreEnabled_InEveryEnvironment' } else { 'Webhooks_AreDisabled_InEveryEnvironment' }
        if (-not @(Find-TokenResidue -Roots @($appRoot) -Patterns @($webhookTest) -Base $appRoot)) { $problems += "no $webhookTest test" }
        if (@(Find-TokenResidue -Roots @($appRoot) -Patterns @($otherTest) -Base $appRoot)) { $problems += "$otherTest survived" }

        # Spanish: resource files and the switching wiring go; the English resources stay.
        $spanishFiles = @(Get-ChildItem -Path $appRoot -Recurse -File -Filter '*.es.resx' | Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' })
        $englishFiles = @(Get-ChildItem -Path $appRoot -Recurse -File -Filter '*.resx' | Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' -and $_.Name -notmatch '\.[a-z]{2}(-[A-Za-z]+)?\.resx$' })
        if (-not $englishFiles) { $problems += 'no English (neutral) resource file at all' }
        $spanishTokens = @('CultureSwitcher', 'MapCultureEndpoint', 'UseCommonRequestLocalization', 'EndpointCultureApplier', 'SpanishAccent', 'TranslationCompleteness')
        if ($case.NoSpanish) {
            if ($spanishFiles) { $problems += "$($spanishFiles.Count) Spanish resource file(s) survived, e.g. $($spanishFiles[0].Name)" }
            $left = @(Find-TokenResidue -Roots @($appRoot) -Patterns $spanishTokens -Base $appRoot)
            if ($left) { $problems += "language-switching code survived: $($left -join '; ')" }
            if (-not @(Find-TokenResidue -Roots @($appRoot) -Patterns @('SupportedCultures.Default') -Base $appRoot)) { $problems += 'the UI host does not pin the default culture' }
        } else {
            if (-not $spanishFiles) { $problems += 'no Spanish resource file arrived' }
            $missing = @($spanishTokens | Where-Object { -not @(Find-TokenResidue -Roots @($appRoot) -Patterns @($_) -Base $appRoot) })
            if ($missing) { $problems += "language-switching code missing: $($missing -join ', ')" }
        }

        # The integration tier: all three pieces or none, and the note when the engine refused it.
        $integrationPieces = @("Tests/Integration/$appName.Integration.Tests", "$appName.Integration.slnx", '.github/workflows/integration.yml')
        $arrived = @($integrationPieces | Where-Object { Test-Path (Join-Path $appRoot $_) })
        if ($includesIntegration -and $arrived.Count -ne $integrationPieces.Count) {
            $problems += "integration tier incomplete, arrived: $($arrived -join ', ')"
        }
        if (-not $includesIntegration -and $arrived) { $problems += "integration tier arrived unasked: $($arrived -join ', ')" }
        if (-not $includesIntegration -and (Test-Path (Join-Path $appRoot 'Tests/Integration'))) { $problems += 'a Tests/Integration folder arrived' }
        $noteShown = $generateOutput -match 'integration-tests option builds on SQL Server only'
        if ($case.IntegrationTests -and $case.Database -and -not $noteShown) { $problems += 'the integration-tests option was ignored without the printed note' }
        if ($noteShown -and -not ($case.IntegrationTests -and $case.Database)) { $problems += 'the ignored-option note printed for a case it does not apply to' }
        if ($includesIntegration -and (Select-String -Path $slnx -Pattern 'Integration' -SimpleMatch -Quiet)) { $problems += 'the integration project is listed in the main solution' }

        if ($problems) {
            throw "Options check failed for ${appName}:`n  $($problems -join "`n  ")"
        }
        Write-Host "  webhooks, languages and the integration tier all match the flags"
    }

    # The integration tier's pieces arriving is not the tier working: its workflow needs at least one
    # test, and every shape (signed in or not, with tenancy or without) must hold the round trip.
    if ($includesIntegration) {
        Invoke-Step "Integration tier tests $appName (at least one test method, the round trip among them)" {
            $tier = Get-IntegrationTestProblems -AppRoot $appRoot -AppName $appName -Module $case.Module -Aggregate $case.Aggregate
            if ($tier.Problems) {
                throw "Integration tier tests check failed for ${appName}:`n  $($tier.Problems -join "`n  ")"
            }
            Write-Host "  $($tier.Methods) test method(s) in the integration tier, $($case.Module)/$($case.Aggregate)RoundTripTests.cs among them"
        }
    }

    # C1 to C3: the sign-in option, both ways round. The case that gets it gets all of it; every other
    # case gets none of it, and a case that asked for it on a shape it does not apply to gets the note.
    Invoke-Step "Sign-in $appName ($(if ($includesSignIn) { 'with sign-in' } elseif ($case.SignIn) { 'asked for, ignored on this shape' } else { 'without sign-in' }))" {
        $problems = @()
        $noteShown = $generateOutput -match $signInNotePattern
        $ignored = $case.SignIn -and -not $includesSignIn
        if ($ignored -and -not $noteShown) { $problems += 'the sign-in option was ignored without the printed note' }
        if ($noteShown -and -not $ignored) { $problems += 'the ignored-sign-in note printed for a case it does not apply to' }

        if ($includesSignIn) {
            $problems += @(Get-SignInPresenceProblems -AppRoot $appRoot -AppName $appName -Module $case.Module)
        } else {
            $problems += @(Get-SignInAbsenceProblems -AppRoot $appRoot -AppName $appName -Module $case.Module)
        }

        if ($problems) {
            throw "Sign-in check failed for ${appName}:`n  $($problems -join "`n  ")"
        }
        if ($includesSignIn) {
            Write-Host "  the Identity module's eight projects listed, its first migration shipped, both hosts and the AppHost wired, no marker left"
        } else {
            Write-Host "  no Identity path, none of the $($signInOnlyNames.Count) sign-in names, an anonymous first module and no gated page$(if ($ignored) { ', and the note' })"
        }
    }

    # N2 to N4 and N6: the tenancy option, both ways round. The case without it holds none of it in
    # any file or path, ships no module migration and deploys with no tenant parameter; every other
    # case still carries it, which is what makes the absence non-vacuous.
    $engine = switch ($case.Database) { 'sqlite' { 'Sqlite' } 'postgresql' { 'PostgreSQL' } default { 'SqlServer' } }
    Invoke-Step "Tenancy $appName ($(if ($case.NoTenancy) { 'without tenancy' } else { 'tenant-aware' }))" {
        if ($case.NoTenancy) {
            $problems = @(Get-TenancyAbsenceProblems -AppRoot $appRoot)
            $problems += @(Get-UnshippedMigrationProblems -AppRoot $appRoot -AppName $appName -Engine $engine -Modules @($case.Module))
            if ($shipsDeployRecipe) { $problems += @(Get-TenancyRecipeProblems -AppRoot $appRoot -SkipCompile:$SkipBicep) }
        } else {
            $problems = @(Get-TenancyPresenceProblems -AppRoot $appRoot -AppName $appName -Module $case.Module -Aggregate $case.Aggregate)
        }
        if ($problems) {
            throw "Tenancy check failed for ${appName}:`n  $($problems -join "`n  ")"
        }
        if ($case.NoTenancy) {
            Write-Host "  no tenancy in any file or path, no shipped migration, the README names the first one$(if ($shipsDeployRecipe) { ', and a recipe with no tenant parameter that still offers a custom domain' })$(if ($SkipBicep) { ' (compiled half skipped: -SkipBicep)' })"
        } else {
            Write-Host "  $($case.Aggregate) implements ITenantEntity and the API host calls AddMultiTenancy"
        }
    }

    # B1 to B3: the broker option, both ways round. The case that gets it holds every subject of the
    # option's five seed tests; every other case holds none of it, and a case that asked for it on a
    # shape it does not apply to gets the note.
    Invoke-Step "Broker $appName ($(if ($includesBroker) { 'with the broker' } elseif ($case.Broker) { 'asked for, ignored on this shape' } else { 'without the broker' }))" {
        $problems = @()
        $noteShown = $generateOutput -match $brokerNotePattern
        $ignored = $case.Broker -and -not $includesBroker
        if ($ignored -and -not $noteShown) { $problems += 'the broker option was ignored without the printed note' }
        if ($noteShown -and -not $ignored) { $problems += 'the ignored-broker note printed for a case it does not apply to' }

        if ($includesBroker) {
            $problems += @(Get-BrokerPresenceProblems -AppRoot $appRoot -AppName $appName)
        } else {
            $problems += @(Get-BrokerAbsenceProblems -AppRoot $appRoot -AppName $appName)
        }

        if ($problems) {
            throw "Broker check failed for ${appName}:`n  $($problems -join "`n  ")"
        }
        if ($includesBroker) {
            Write-Host "  the local stack's selected broker on the API host, the transport before the broker call, a consumer per handled event, no provider in the host's settings, the namespace supplied, and the five tests"
        } else {
            Write-Host "  no Broker path, none of the $($brokerOnlyNames.Count) broker names, AddBrokerMessaging still called$(if ($ignored) { ', and the note' })"
        }
    }

    # L2 to L4: the notifications option, both ways round, before any module is added. The case that gets
    # it holds the wiring and, with a status and an owner, the worked example; every other case holds none
    # of it, and a case that asked for it on a shape it does not apply to gets the note.
    Invoke-Step "Notifications $appName ($(if ($includesNotificationsExample) { 'with live messages and the worked example' } elseif ($includesNotifications) { 'with live messages, no worked example' } elseif ($case.Notifications) { 'asked for, ignored on this shape' } else { 'without live messages' }))" {
        $problems = @()
        $noteShown = $generateOutput -match $notificationsNotePattern
        $ignored = $case.Notifications -and -not $includesNotifications
        if ($ignored -and -not $noteShown) { $problems += 'the notifications option was ignored without the printed note' }
        if ($noteShown -and -not $ignored) { $problems += 'the ignored-notifications note printed for a case it does not apply to' }

        if ($includesNotifications) {
            $problems += @(Get-NotificationsPresenceProblems -AppRoot $appRoot -AppName $appName -Tenancy (-not $case.NoTenancy))
        } else {
            $problems += @(Get-NotificationsAbsenceProblems -AppRoot $appRoot -AppName $appName)
        }
        $problems += @(Get-NotificationsExampleProblems -AppRoot $appRoot -AppName $appName -Module $case.Module -Aggregate $case.Aggregate -Expected $includesNotificationsExample)

        if ($problems) {
            throw "Notifications check failed for ${appName}:`n  $($problems -join "`n  ")"
        }
        if ($includesNotifications) {
            Write-Host "  the hub served and mapped in order, the setting on, the listener for a signed-in person only, the wiring tests$(if ($includesNotificationsExample) { ", and the worked example for $($case.Aggregate)" } else { ', no worked example, and AGENTS.md says how to send one' })"
        } else {
            Write-Host "  no Notification path, none of the $($notificationsOnlyNames.Count) names, no address resolution, $($case.Aggregate)Changed as it was$(if ($ignored) { ', and the note' })"
        }
    }

    # C4 in a sign-in app: one module through build/add-module.ps1 and all five of its pages through
    # mmca-page, BEFORE the case's own build, so its one build and test run covers them too. All five, not
    # one: together they print every client method of a module and fill the shared page folders, and the
    # app's own SourceFileLengthTests and FolderWidthTests must still pass with two whole modules in place. The script is told
    # nothing about sign-in: detecting it in the tree is the thing under test. mmca-page cannot read
    # the tree, so it is given --sign-in the way it is given --no-spanish.
    if ($includesSignIn) {
        $signedModule = 'Vessels'
        $signedAggregate = 'Vessel'
        $signedPages = [ordered]@{ list = $signedModule; detail = "${signedAggregate}Detail"; edit = "${signedAggregate}Edit"; report = "${signedAggregate}History"; task = "${signedAggregate}StatusChange" }

        Invoke-Step "Add module $signedModule to $appName via build/add-module.ps1 (sign-in detected, not passed)" {
            $signedAddModule = Join-Path $appRoot 'build/add-module.ps1'
            if (-not (Test-Path $signedAddModule)) { throw "The generated app ships no build/add-module.ps1." }
            Push-Location $appRoot
            try {
                pwsh -NoProfile -File $signedAddModule -Name $signedModule -Aggregate $signedAggregate
                if ($LASTEXITCODE -ne 0) { throw "build/add-module.ps1 failed with exit code $LASTEXITCODE" }
            } finally {
                Pop-Location
            }
        }

        Invoke-Step "Generate every mmca-page pattern into $signedModule (--sign-in) and apply what each prints" {
            foreach ($pattern in $signedPages.Keys) {
                Write-Host "  -- $pattern"
                $printed = Invoke-PageTemplate -AppRoot $appRoot -Pattern $pattern -TemplateArgs @('--app', $appName, '--module', $signedModule, '--aggregate', $signedAggregate, '--sign-in')
                Add-PrintedPageWireUp -AppRoot $appRoot -AppName $appName -Printed $printed
            }
        }

        Invoke-Step "Later module and page follow sign-in in $appName" {
            $problems = @(Get-LaterModuleAuthorizationProblems -AppRoot $appRoot -AppName $appName -Module $signedModule -Pages @($signedPages.Values) -SignedIn $true)
            $problems += @(Get-FirstModuleProblems -AppRoot $appRoot -AppName $appName -FirstModule $case.Module -NewModule $signedModule)
            if (-not $SkipBicep) {
                try {
                    Invoke-BicepCompile -AppRoot $appRoot -Relative 'infra/main.bicepparam'
                } catch {
                    $problems += "infra/main.bicepparam no longer compiles after add-module.ps1: $($_.Exception.Message)"
                }
            }
            if ($problems) {
                throw "A module or page added to the sign-in app $appName does not follow it:`n  $($problems -join "`n  ")"
            }
            Write-Host "  $signedModule behind [Authorize], its $($signedPages.Count) pages gated, $($case.Module) still the first module (outbox, data sources, recipe)"
        }

        # N5 in a tenant-aware app: the later module is tenant-aware too, with no flag passed.
        Invoke-Step "Later module follows tenancy in $appName ($(if ($case.NoTenancy) { 'without tenancy' } else { 'tenant-aware' }))" {
            $problems = @(Get-ModuleTenancyProblems -AppRoot $appRoot -AppName $appName -Module $signedModule -Aggregate $signedAggregate -Tenancy (-not $case.NoTenancy))
            if ($problems) {
                throw "The module added to $appName does not follow its tenancy:`n  $($problems -join "`n  ")"
            }
            Write-Host "  $signedAggregate $(if ($case.NoTenancy) { 'names no tenancy' } else { 'implements ITenantEntity and declares TenantId' })"
        }
    }

    # B4: in a broker app, the module build/add-module.ps1 added above (told nothing about the broker)
    # has its integration events declared in Hosting/BrokerConsumers.cs. Read here so a failure names
    # the cause; the generated app's own coverage test proves it again after the build, further down.
    if ($includesBroker) {
        if (-not $includesSignIn) {
            throw "$appName takes the broker without sign-in, so no module is added before its build and a later module's consumer would go unchecked. Keep the broker on the case that adds a module before its build."
        }
        Invoke-Step "Later module $signedModule is consumed over the broker in $appName" {
            $problems = @(Get-LaterModuleBrokerProblems -AppRoot $appRoot -AppName $appName -Module $signedModule)
            if ($problems) {
                throw "The module added to the broker app $appName is not consumed over the broker:`n  $($problems -join "`n  ")"
            }
            Write-Host "  every integration event $signedModule handles is declared in Hosting/BrokerConsumers.cs"
        }
    }

    # L4 on a later module: mmca-module and build/add-module.ps1 gain nothing from the option, so the
    # module added above (in an app with live messages) holds no worked example and its event is as it was.
    if ($includesNotifications) {
        Invoke-Step "Later module $signedModule holds no worked example in $appName" {
            $problems = @(Get-NotificationsExampleProblems -AppRoot $appRoot -AppName $appName -Module $signedModule -Aggregate $signedAggregate -Expected $false)
            if ($problems) {
                throw "The module added to $appName through build/add-module.ps1 carries the notifications option:`n  $($problems -join "`n  ")"
            }
            Write-Host "  $signedModule sends no live message and ${signedAggregate}Changed carries the state and the id only"
        }
    }

    Invoke-Step "Framework pin $appName" {
        $pins = @(Get-MmcaPins (Join-Path $appRoot 'Directory.Packages.props'))
        $wrong = @($pins | Where-Object { $_ -ne $seedVersion } | Sort-Object -Unique)
        if ($wrong) {
            throw "Generated app pins MMCA.Common.* at $($wrong -join ', '), expected the seed's $seedVersion."
        }
        Write-Host "  $($pins.Count) MMCA.Common.* packages pinned at $seedVersion"
    }

    # A conditional region the template engine mishandles leaves its directive line in the generated
    # file (seen with a false block whose end directive was the last line of a file). In a razor file
    # that is rendered text, in a settings file a stray note, and none of the per-option checks looks
    # for it, so every generated file of every case is read for a directive line of any marker style,
    # after the later module and page of the case exist.
    Invoke-Step "No template directive survives in $appName" {
        $directive = '^\s*//#(if|else|elif|endif)\b|<!--#(if|else|elif|endif)\b|@\*#(if|else|elif|endif)\b|##(else|elif|endif)\*@'
        $lineDirective = '^\s*#(if|else|elif|endif)\b'
        $read = 0
        $leftovers = @(Get-ChildItem -Path $appRoot -Recurse -File -Force |
            Where-Object { $_.FullName -notmatch '[\\/](bin|obj|\.git)[\\/]' } |
            ForEach-Object {
                $read++
                $pattern = if (@('.yml', '.yaml', '.ps1', '.sh') -contains $_.Extension) { "$directive|$lineDirective" } else { $directive }
                $hit = Select-String -Path $_.FullName -Pattern $pattern -CaseSensitive -List
                if ($hit) { "$($_.FullName.Substring($appRoot.Length)) line $($hit.LineNumber): $($hit.Line.Trim())" }
            })

        if ($read -lt 50) {
            throw "The directive sweep read only $read file(s) under $appRoot, so it would pass having compared almost nothing."
        }
        if ($leftovers) {
            throw "A template directive survived generation in $($leftovers.Count) file(s):`n  $($leftovers -join "`n  ")"
        }
        Write-Host "  no directive line in $read generated file(s)"
    }

    Invoke-Step "Build $appName (package mode)" {
        dotnet build $slnx -c Release
    }

    if (-not $SkipTests) {
        Invoke-Step "Test $appName" {
            dotnet test --solution $slnx -c Release --no-build --minimum-expected-tests 1
        }

        # B4: the solution run above passes just as happily if the option's coverage test was never
        # discovered, so in a broker app it runs again on its own with a floor, after the later module.
        if ($includesBroker) {
            Invoke-Step "Broker consumer coverage of $appName (its own fitness test, with the later module)" {
                $architectureTests = Join-Path $appRoot "Tests/Architecture/$appName.Architecture.Tests/$appName.Architecture.Tests.csproj"
                dotnet test --project $architectureTests -c Release --no-build -- --filter-class '*.BrokerConsumerCoverageTests' --minimum-expected-tests 1
            }
        }

        # L3: the address resolution is proved by the seed's own HubAddressTests, so in an app with live
        # messages they run again on their own with a floor: a solution run passes just as happily when
        # the class was never discovered.
        if ($includesNotifications) {
            Invoke-Step "Hub address of $appName (its own HubAddressTests)" {
                $uiTests = Join-Path $appRoot "Tests/Hosts/UI/$appName.UI.Web.Tests/$appName.UI.Web.Tests.csproj"
                dotnet test --project $uiTests -c Release --no-build -- --filter-class '*.HubAddressTests' --minimum-expected-tests 1
            }
        }
    }

    # Built, never run: it needs a SQL Server, which the generated app's own integration.yml provides
    # in CI and this smoke run does not have.
    if ($includesIntegration) {
        Invoke-Step "Build $appName integration tier (not run: it needs SQL Server)" {
            dotnet build (Join-Path $appRoot "$appName.Integration.slnx") -c Release
        }
    }

    # ---- the sqlite case adds its second module, and only checks that it is a SQLITE one ---------
    # Everything about HOW add-module.ps1 wires a module up is proved on the first case below. What
    # cannot be proved there is that the engine survives the hop into mmca-module: the app template
    # and the module template declare --database separately, and a module generated for the wrong
    # engine still generates, still gets added to the solution, and then fails to compile on a
    # configuration base and a provider package this solution does not have.
    if ($case.Database -eq 'sqlite') {
        $secondModule = 'Journals'
        $secondAggregate = 'Journal'
        $bookShort = $appName.Split('.')[-1]
        $bookShortLower = $bookShort.ToLowerInvariant()
        $secondModuleLower = $secondModule.ToLowerInvariant()

        $sqliteAddModule = Join-Path $appRoot 'build/add-module.ps1'
        if (-not (Test-Path $sqliteAddModule)) {
            throw "The generated app ships no build/add-module.ps1. The overlay file did not reach the package; check build/templates/stage.ps1 and the Content glob in MMCA.Templates.csproj."
        }

        dotnet ef --version 2>&1 | Out-Null
        $sqliteHasDotnetEf = $LASTEXITCODE -eq 0
        $global:LASTEXITCODE = 0

        Invoke-Step "Add module $secondModule to $appName via build/add-module.ps1 (engine detected, not passed; child $($case.Child))" {
            Push-Location $appRoot
            try {
                # No -Database on purpose: detection is the thing under test. Passing it would prove
                # only that the script honors a flag it was handed. The child is the first module's,
                # so the solution holds the same two-word child in two modules.
                pwsh -NoProfile -File $sqliteAddModule -Name $secondModule -Aggregate $secondAggregate -Child $case.Child
                if ($LASTEXITCODE -ne 0) { throw "build/add-module.ps1 failed with exit code $LASTEXITCODE" }
            } finally {
                Pop-Location
            }
        }

        Invoke-Step "Child backing field $secondModule (child $($case.Child))" {
            Assert-CamelChildField -ModuleRoot (Join-Path $appRoot "Source/Modules/$secondModule") `
                -AggregateFile (Join-Path $appRoot "Source/Modules/$secondModule/$appName.$secondModule.Domain/$secondModule/$secondAggregate.cs") `
                -ChildPlural $case.ChildPlural
        }

        Invoke-Step "Second module $secondModule is sqlite-shaped" {
            $sqliteMigrations = Join-Path $appRoot "Source/Hosting/$appName.Migrations.Sqlite.$secondModule"
            if (-not (Test-Path $sqliteMigrations)) {
                throw "add-module.ps1 produced no $appName.Migrations.Sqlite.$secondModule. The engine did not reach mmca-module."
            }
            if (Test-Path (Join-Path $appRoot "Source/Hosting/$appName.Migrations.SqlServer.$secondModule")) {
                throw "add-module.ps1 produced a SQL Server migrations project inside a sqlite solution."
            }
            # The design-time factory is renamed by the OTHER engine symbol, so its file name is what
            # tells a half-applied rename from a clean one.
            if (-not (Test-Path (Join-Path $sqliteMigrations 'DesignTimeSqliteDbContextFactory.cs'))) {
                throw "No DesignTimeSqliteDbContextFactory.cs under ${sqliteMigrations}: engineNameUpper did not rename the design-time factory."
            }

            # The migrations project is swept file by file rather than as a tree, because by this
            # point add-module.ps1 has run `dotnet ef migrations add` in it and EF's own output
            # carries a SqlServer:Include annotation from a framework index. That is generated code
            # from the provider, not template output, and the two files below are the whole of what
            # the template actually wrote there.
            $offenders = @(Find-TokenResidue -Roots @(
                Join-Path $appRoot "Source/Modules/$secondModule"
                Join-Path $appRoot "Tests/Modules/$secondModule"
                Join-Path $sqliteMigrations "$appName.Migrations.Sqlite.$secondModule.csproj"
                Join-Path $sqliteMigrations 'DesignTimeSqliteDbContextFactory.cs'
            ) -Patterns @('SqlServer', 'SQLServer') -Base $appRoot)

            if ($offenders) {
                throw @"
$secondModule was added to a sqlite solution but $($offenders.Count) of its file(s) still name SQL Server:
  $($offenders -join "`n  ")
"@
            }

            Write-Host "  .Migrations.Sqlite.$secondModule, a Sqlite design-time factory, no engine residue"
        }

        Invoke-Step "appsettings.json routes $secondModule to its own database file" {
            $settingsPath = Join-Path $appRoot "Source/Hosts/$appName.Web/appsettings.json"
            $settings = Get-Content $settingsPath -Raw | ConvertFrom-Json

            if (-not $settings.Modules.PSObject.Properties[$secondModule]) { throw "Modules has no $secondModule entry." }

            # The sqlite scaffold already ships a DataSources section (its single module is routed
            # there from the start), so this is the append branch rather than the normalization one.
            foreach ($module in @($case.Module, $secondModule)) {
                $entry = $settings.DataSources.PSObject.Properties[$module]
                if (-not $entry) { throw "DataSources has no $module entry." }
                if ($entry.Value.PSObject.Properties['SQLServerConnectionString']) {
                    throw "DataSources.$module carries a SQL Server connection string in a sqlite solution."
                }
                if ($entry.Value.SqliteMigrationsAssembly -ne "$appName.Migrations.Sqlite.$module") {
                    throw "DataSources.$module pins '$($entry.Value.SqliteMigrationsAssembly)', expected $appName.Migrations.Sqlite.$module."
                }
            }

            # One file per module: two modules sharing one file collide on their outbox tables.
            $secondConnection = $settings.DataSources.$secondModule.SqliteConnectionString
            if ($secondConnection -notmatch [regex]::Escape("Data Source=${bookShortLower}_$secondModuleLower.db")) {
                throw "DataSources.$secondModule points at '$secondConnection', expected its own ${bookShortLower}_$secondModuleLower.db file."
            }
            if ($secondConnection -eq $settings.DataSources.$($case.Module).SqliteConnectionString) {
                throw "Both modules point at the same SQLite file, so their outbox tables would collide."
            }

            if (-not $settings.PSObject.Properties['Outbox']) { throw "No top-level Outbox section." }
            if ($settings.Outbox.DatabaseName -ne $case.Module) {
                throw "Outbox is pinned to '$($settings.Outbox.DatabaseName)', expected the first module $($case.Module)."
            }

            Write-Host "  2 sqlite DataSources entries on separate files, outbox pinned to $($case.Module)"
        }

        Invoke-Step "First migration for $secondModule" {
            $created = @(Get-ChildItem -Path (Join-Path $appRoot "Source/Hosting/$appName.Migrations.Sqlite.$secondModule/Migrations") -File -Filter '*.cs' -ErrorAction SilentlyContinue)
            if ($sqliteHasDotnetEf) {
                if ($created.Count -eq 0) {
                    throw "dotnet-ef is installed but add-module.ps1 created no migration for $secondModule. Its --context has to name the sqlite DbContext."
                }
                Write-Host "  $($created.Count) file(s) created against SqliteDbContext"
            } else {
                Write-Host "  skipped: dotnet-ef is not installed, and the script printed the command instead"
            }
        }

        # mmca-page in the BILINGUAL shape, which the first case (English only) cannot prove: the
        # Spanish resources arrive and the app's translation-completeness and accent tests read
        # them. Both modules here share one child name, so the detail pattern also proves the
        # printed child methods carry the aggregate in their names and do not collide with the first
        # module's (one Add<Child>Async on both would not compile, or would call the wrong route).
        Invoke-Step "Generate the list, detail and task pages into $secondModule (bilingual)" {
            $journalFlags = @('--app', $appName, '--module', $secondModule, '--aggregate', $secondAggregate, '--child', $case.Child)
            foreach ($pattern in @('list', 'detail', 'task')) {
                Write-Host "  -- $pattern"
                $printed = Invoke-PageTemplate -AppRoot $appRoot -Pattern $pattern -TemplateArgs $journalFlags
                Add-PrintedPageWireUp -AppRoot $appRoot -AppName $appName -Printed $printed
            }

            $journalPages = Join-Path $appRoot "Source/Hosts/UI/$appName.UI.Web/Components/Pages/${secondAggregate}Pages"
            foreach ($page in @($secondModule, "${secondAggregate}Detail", "${secondAggregate}StatusChange")) {
                foreach ($leaf in @("$page.razor", "$page.resx", "$page.es.resx")) {
                    if (-not (Test-Path (Join-Path $journalPages $leaf))) { throw "No $leaf in the bilingual app." }
                }
            }
            foreach ($owner in @(@{ Module = $case.Module; Aggregate = $case.Aggregate }, @{ Module = $secondModule; Aggregate = $secondAggregate })) {
                $client = Get-Content (Join-Path $appRoot "Source/Hosts/UI/$appName.UI.Web/Services/${bookShort}ApiClient.$($owner.Module).cs") -Raw
                if ($client -notmatch "public Task<Result> Add$($owner.Aggregate)$($case.Child)Async\(") { throw "The client file of $($owner.Module) has no Add$($owner.Aggregate)$($case.Child)Async." }
            }
            Write-Host "  3 pages with Spanish resources; both modules' child methods side by side"
        }

        if ($sqliteHasDotnetEf) {
            Invoke-Step "First migration for $($case.Module)" {
                Push-Location $appRoot
                try {
                    $firstMigrations = "Source/Hosting/$appName.Migrations.Sqlite.$($case.Module)"
                    dotnet ef migrations add InitialCreate --project $firstMigrations --startup-project $firstMigrations --context SqliteDbContext
                    if ($LASTEXITCODE -ne 0) { throw "dotnet ef failed with exit code $LASTEXITCODE" }
                } finally {
                    Pop-Location
                }
            }
        }

        Invoke-Step "Rebuild $appName with two sqlite modules" { dotnet build $slnx -c Release }

        # The one generated app that needs no server, so the one this script can start. A start proves
        # what no build does: the migrations just created match the model the host runs (a mismatch
        # stops it), the tables exist, and a protected endpoint of an app without sign-in refuses a
        # visitor instead of failing.
        if ($sqliteHasDotnetEf) {
            Invoke-Step "Start $appName and call it" {
                Test-SqliteHostStarts -AppRoot $appRoot -AppName $appName -Modules @($case.Module, $secondModule)
            }
        }

        if (-not $SkipTests) {
            Invoke-Step "Test $appName with two sqlite modules" {
                dotnet test --solution $slnx -c Release --no-build --minimum-expected-tests 1
            }
        }
    }

    # Slices only need proving once; running them for every app case would double the smoke's
    # wall-clock for no extra coverage.
    if ($appName -ne $cases[0].Name) { continue }

    $useCases = Join-Path $appRoot "Source/Modules/$($case.Module)/$appName.$($case.Module).Application/$($case.Module)/UseCases"
    if (-not (Test-Path $useCases)) { throw "No UseCases folder at $useCases" }

    # The FALSE branch of the eager-load conditional, proved against an aggregate that genuinely owns
    # no collection. That is the whole point of the conditional, and --flat is the shape that makes
    # this app's aggregate that way, so a slice naming a navigation here does not merely look wrong,
    # it does not compile. The TRUE branch is proved further down, inside the module added below,
    # whose aggregate does own children.
    Invoke-Step "Generate slices into $appName" {
        Push-Location $useCases
        try {
            # --domain-method Delete: the command slice calls a guarded method on the aggregate, and
            # the scaffold cannot invent one. Pointing it at a method the generated aggregate
            # already has is what makes this step a compile check rather than a rename check.
            dotnet new mmca-command -n "Archive$($case.Aggregate)" --app $appName --module $case.Module --aggregate $case.Aggregate --domain-method Delete
            if ($LASTEXITCODE -ne 0) { throw "mmca-command failed with exit code $LASTEXITCODE" }

            dotnet new mmca-query -n "Get$($case.Aggregate)ByNumber" --app $appName --module $case.Module --aggregate $case.Aggregate
            if ($LASTEXITCODE -ne 0) { throw "mmca-query failed with exit code $LASTEXITCODE" }
        } finally {
            Pop-Location
        }
    }

    # Asserted on the generated text rather than only on the build. Without --child-collection the
    # eager-load must be EMPTY, not renamed.
    Invoke-Step "Eager-load conditional $appName" {
        $bare = @(
            Join-Path $useCases "Archive$($case.Aggregate)/Archive$($case.Aggregate)Handler.cs"
            Join-Path $useCases "Get$($case.Aggregate)ByNumber/Get$($case.Aggregate)ByNumberHandler.cs"
        )

        foreach ($handler in $bare) {
            if (-not (Test-Path $handler)) { throw "No generated handler at $handler" }
            $text = Get-Content $handler -Raw
            if ($text -match '//#if|//#else|//#endif') {
                throw "Conditional directives survived into $handler. The templating engine did not process them, so the file ships disabled scaffolding."
            }
            if ($text -match 'includes: \[nameof') {
                throw "Generated without --child-collection but $handler still names a navigation. It must fall back to an empty include list."
            }
            # Not merely absent: GetByIdAsync declares includes as a REQUIRED parameter, so omitting
            # the argument trades the missing-navigation error for CS7036.
            if ($text -notmatch 'includes: \[\],') {
                throw "Generated without --child-collection but $handler passes no includes argument at all. GetByIdAsync requires one."
            }
        }

        # A cached query's key names the query, or two queries over one id share a cache entry.
        $query = Get-Content (Join-Path $useCases "Get$($case.Aggregate)ByNumber/Get$($case.Aggregate)ByNumberQuery.cs") -Raw
        if ($query -notmatch "nameof\(Get$($case.Aggregate)ByNumberQuery\)") {
            throw "The generated query's cache key does not carry its own name, so it would be served another query's cached answer."
        }

        Write-Host "  empty include list without --child-collection (command and query), and a cache key that names the query"
    }

    Invoke-Step "Token sweep $appName slices" {
        $sliceFiles = @(Get-ChildItem -Path $useCases -Recurse -File |
            Where-Object { $_.DirectoryName -match 'Archive|ByNumber' })
        # 3 for the command slice (command, its validator, handler) and 2 for the query slice.
        if ($sliceFiles.Count -ne 5) { throw "Expected 5 slice files, found $($sliceFiles.Count)" }

        $offenders = $sliceFiles | ForEach-Object {
            $hit = Select-String -Path $_.FullName -Pattern 'helpdesk|ticket' -CaseSensitive:$false -List
            if ($hit) { "$($_.Name): $($hit.Line.Trim())" }
        }
        if ($offenders) {
            throw "Residual seed tokens in generated slices:`n  $($offenders -join "`n  ")"
        }
        Write-Host "  $($sliceFiles.Count) slice files, no residual tokens"
    }

    Invoke-Step "Rebuild $appName with slices" { dotnet build $slnx -c Release }

    # ---- mmca-module, added the way an adopter adds one ----------------------------------------
    # Through the generated app's OWN build/add-module.ps1, not through dotnet new plus a wire-up
    # this script hand-rolls. That is the point of the step: mmca-module's manualInstructions are
    # the template's most fragile deliverable, and the script is what performs them, so exercising
    # the script IS the coverage. A step missing from it (project references were, at first) shows
    # up as a compile error nowhere else.
    $newModule = 'Shipping'
    $newAggregate = 'Shipment'
    $newChild = 'LineItem'
    $newChildPluralLower = "${newChild}s".ToLowerInvariant()
    # The two axes no app case above carries, put on the module so they cost one template
    # instantiation instead of a third full restore-build-test app. --no-description is the second
    # whole-axis removal (the first, --no-owner, is on the app case) and --event-verb is the second
    # free-text rename (the first, --title, is likewise). --no-owner and --title ride along too,
    # deliberately: mmca-app and mmca-module declare those symbols SEPARATELY, in two template.json
    # files, so proving them in one says nothing about the other.
    $newTitle = 'Subject'
    $newEventVerb = 'Dispatched'
    $short = $appName.Split('.')[-1]
    $shortLower = $short.ToLowerInvariant()
    $newModuleLower = $newModule.ToLowerInvariant()

    $addModule = Join-Path $appRoot 'build/add-module.ps1'
    if (-not (Test-Path $addModule)) {
        throw "The generated app ships no build/add-module.ps1. The overlay file did not reach the package; check build/templates/stage.ps1 and the Content glob in MMCA.Templates.csproj."
    }

    # dotnet-ef is a global tool, not part of the SDK, so it is present on a dev box and usually
    # absent on a CI runner. The script degrades to printing the command when it is missing; the
    # assertion below follows the same branch rather than pretending the migration must exist.
    dotnet ef --version 2>&1 | Out-Null
    $hasDotnetEf = $LASTEXITCODE -eq 0
    $global:LASTEXITCODE = 0
    Write-Host "dotnet-ef $(if ($hasDotnetEf) { 'present: the first migration will be created' } else { 'absent: the migration step will print its command instead' })"

    # --child LineItem, deliberately, and into an app generated --flat: one solution then holds a module
    # with no children beside a module whose child is named something the seed never used. The child
    # rename is a three-way substitution (type, plural navigation, lower-case route), and the only
    # thing that catches a half-applied one is asserting on the generated names. Two words, because
    # only a two-word child tells the camel-case backing field from the all-lower-case route.
    Invoke-Step "Add module $newModule to $appName via build/add-module.ps1 (child $newChild, no owner, no description, title $newTitle, event verb $newEventVerb)" {
        Push-Location $appRoot
        try {
            # In a child pwsh so the run proves what an adopter actually types, exit code included:
            # dot-sourcing it would share this script's own preferences and hide a failure mode.
            # Every shape and vocabulary switch the script declares is passed here except -Flat and
            # -NoStatus, which this module deliberately keeps (its aggregate is the one in the run
            # that owns a collection, and the TRUE branch of the eager-load conditional below needs
            # it), and -SkipMigration, whose absence is what makes the migration step real.
            pwsh -NoProfile -File $addModule `
                -Name $newModule -Aggregate $newAggregate -Child $newChild `
                -NoOwner -NoDescription -Title $newTitle -EventVerb $newEventVerb
            if ($LASTEXITCODE -ne 0) { throw "build/add-module.ps1 failed with exit code $LASTEXITCODE" }
        } finally {
            Pop-Location
        }
    }

    $newModuleRoot = Join-Path $appRoot "Source/Modules/$newModule"

    # add-module.ps1 reads the language set from the tree, so a module added to an English-only app
    # must bring no Spanish resource of its own, and one added to a bilingual app must bring them.
    Invoke-Step "Language set of $newModule follows $appName" {
        $moduleSpanish = @(Get-ChildItem -Path $newModuleRoot -Recurse -File -Filter '*.es.resx' | Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' })
        if ($case.NoSpanish -and $moduleSpanish) {
            throw "$newModule brought $($moduleSpanish.Count) Spanish resource file(s) into an English-only app. build/add-module.ps1 did not pass the no-spanish option."
        }
        if (-not $case.NoSpanish -and -not $moduleSpanish) {
            throw "$newModule brought no Spanish resource file into a bilingual app."
        }
        Write-Host "  $($moduleSpanish.Count) Spanish resource file(s), as the app's language set says"
    }

    Invoke-Step "Child rename $newAggregate$newChild" {
        $expectedFiles = @(
            "$appName.$newModule.Domain/$newModule/$newAggregate$newChild.cs"
            "$appName.$newModule.Shared/$newModule/$newAggregate${newChild}DTO.cs"
            "$appName.$newModule.Shared/$newModule/Add${newChild}Request.cs"
            "$appName.$newModule.Shared/$newModule/Edit${newChild}Request.cs"
            "$appName.$newModule.Application/$newModule/UseCases/Add$newChild/Add${newChild}Handler.cs"
            "$appName.$newModule.Application/$newModule/UseCases/Edit$newChild/Edit${newChild}Handler.cs"
            "$appName.$newModule.Application/$newModule/UseCases/Remove$newChild/Remove${newChild}Handler.cs"
        )
        foreach ($relative in $expectedFiles) {
            $full = Join-Path $newModuleRoot $relative
            if (-not (Test-Path $full)) { throw "--child $newChild produced no $relative" }
        }

        $entity = Get-Content (Join-Path $newModuleRoot "$appName.$newModule.Domain/$newModule/$newAggregate$newChild.cs") -Raw
        if ($entity -notmatch "public sealed class $newAggregate$newChild\b") {
            throw "The generated child entity is not named $newAggregate$newChild."
        }

        $controller = Get-Content (Join-Path $newModuleRoot "$appName.$newModule.API/Controllers/${newModule}Controller.cs") -Raw
        if ($controller -cnotmatch [regex]::Escape("`"{id}/$newChildPluralLower`"")) {
            throw "The generated controller has no /$newChildPluralLower route, so --child did not reach the lower-case plural form."
        }
        if ($controller -match 'Comment') {
            throw "The generated controller still names Comment, so --child only half applied."
        }

        Write-Host "  $newAggregate$newChild, Add/Edit/Remove$newChild slices, /$newChildPluralLower routes"
    }

    Invoke-Step "Child backing field $newModule (child $newChild)" {
        Assert-CamelChildField -ModuleRoot $newModuleRoot `
            -AggregateFile (Join-Path $newModuleRoot "$appName.$newModule.Domain/$newModule/$newAggregate.cs") `
            -ChildPlural "${newChild}s"
    }

    # mmca-module's own copy of the shape and rename sweeps. It declares --no-owner, --no-description,
    # --title and --event-verb in its OWN template.json, with its own marker regions converted by its
    # own staging pass, so nothing the app cases above prove carries over. Scoped to the three trees
    # the template writes rather than to the whole solution, because the first module still has every
    # axis this one dropped.
    Invoke-Step "Shape sweep module $newModule (no owner, no description, title $newTitle, event verb $newEventVerb)" {
        $moduleTrees = @(
            Join-Path $appRoot "Source/Modules/$newModule"
            Join-Path $appRoot "Tests/Modules/$newModule"
            Join-Path $appRoot "Source/Hosting/$appName.Migrations.SqlServer.$newModule"
        )
        $modulePatterns = @('Requester', 'requester', 'Description', 'description', 'Title', 'title', 'Opened', 'opened')

        $offenders = @(Find-TokenResidue -Roots $moduleTrees -Patterns $modulePatterns -Base $appRoot)
        if ($offenders) {
            throw @"
$newModule was generated with --no-owner --no-description --title $newTitle --event-verb $newEventVerb
but $($offenders.Count) file(s) still carry a removed axis or an un-renamed word:
  $($offenders -join "`n  ")
"@
        }

        # And the other half, for the same reason the app cases assert their retained tokens: a rename
        # that produced NOTHING sweeps just as clean as one that produced the right thing. Asserted on
        # the two names that only exist if both free-text symbols landed, one of which is a fileRename.
        $renamed = @(
            Join-Path $appRoot "Source/Modules/$newModule/$appName.$newModule.Shared/$newModule/IntegrationEvents/$newAggregate${newEventVerb}IntegrationEvent.cs"
            Join-Path $appRoot "Source/Modules/$newModule/$appName.$newModule.Application/$newModule/IntegrationEventHandlers/$newAggregate${newEventVerb}Handler.cs"
        )
        foreach ($file in $renamed) {
            if (-not (Test-Path $file)) {
                throw "--event-verb $newEventVerb produced no $(Split-Path $file -Leaf). The symbol's fileRename no longer matches the seed's file names."
            }
        }

        $aggregate = Join-Path $appRoot "Source/Modules/$newModule/$appName.$newModule.Domain/$newModule/$newAggregate.cs"
        if ((Get-Content $aggregate -Raw) -notmatch "public string $newTitle\b") {
            throw "--title $newTitle did not reach the aggregate's main text property in $aggregate."
        }

        Write-Host "  no owner / description / Title / Opened tokens, and $newAggregate$newEventVerb* + $newTitle landed"
    }

    # N5 here: add-module.ps1 is told nothing about tenancy; the module it adds follows the solution.
    # In an app without tenancy neither of the module's own trees names it.
    Invoke-Step "Later module follows tenancy in $appName ($(if ($case.NoTenancy) { 'without tenancy' } else { 'tenant-aware' }))" {
        $problems = @(Get-ModuleTenancyProblems -AppRoot $appRoot -AppName $appName -Module $newModule -Aggregate $newAggregate -Tenancy (-not $case.NoTenancy))
        if ($problems) {
            throw "$newModule, added to $appName through build/add-module.ps1, does not follow the solution's tenancy:`n  $($problems -join "`n  ")"
        }
        Write-Host "  $newModule $(if ($case.NoTenancy) { 'names no tenancy in its own trees' } else { 'is tenant-aware' })"
    }

    # Every edit the script claims to make, asserted on the FILES rather than on its own output. A
    # wire-up that silently did nothing still lets the solution build (the module is simply invisible
    # to the host and to the fitness rules), which is exactly the failure the printed instructions
    # existed to prevent and exactly what a build-only check would miss.
    Invoke-Step "Wire-up state after add-module.ps1" {
        function Assert-Match {
            param([string] $Relative, [string] $Pattern, [string] $What, [int] $Expected = 1)

            $full = Join-Path $appRoot $Relative
            if (-not (Test-Path $full)) { throw "$What : no $Relative in the generated app." }
            $hits = ([regex]::Matches((Get-Content $full -Raw), $Pattern)).Count
            if ($hits -ne $Expected) {
                throw "$What : expected $Expected match(es) of /$Pattern/ in $Relative, found $hits."
            }
        }

        # 1. solution: the eight new projects, no more and no fewer.
        Assert-Match "$appName.slnx" ('<Project Path="[^"]*' + $newModule + '[^"]*"') 'solution entries' 8

        # 2. web host: the module API (controllers and error resources) and its migrations assembly.
        $webCsproj = "Source/Hosts/$appName.Web/$appName.Web.csproj"
        Assert-Match $webCsproj ([regex]::Escape("$appName.$newModule.API.csproj")) 'web host API reference'
        Assert-Match $webCsproj ([regex]::Escape("$appName.Migrations.SqlServer.$newModule.csproj")) 'web host migrations reference'

        # 3. architecture tests: all five layers, because the map names a type from each.
        $archCsproj = "Tests/Architecture/$appName.Architecture.Tests/$appName.Architecture.Tests.csproj"
        foreach ($layer in @('Domain', 'Application', 'Infrastructure', 'Shared', 'API')) {
            Assert-Match $archCsproj ([regex]::Escape("$appName.$newModule.$layer.csproj")) "architecture-test $layer reference"
        }

        # 4. identifier alias, linked into every project but its own.
        $alias = "$appName.$newModule.GlobalUsings.IdentifierType.cs"
        Assert-Match 'Directory.Build.props' ([regex]::Escape($alias)) 'alias Compile + Link' 2
        Assert-Match 'Directory.Build.props' ([regex]::Escape("!= '$appName.$newModule.Shared'")) 'alias self-exclusion condition'

        # 5. architecture map: five lines, one per layer. A module missing from the map is not a
        # failing test, it is a silently unchecked one.
        $map = "Tests/Architecture/$appName.Architecture.Tests/${short}ArchitectureMap.cs"
        Assert-Match $map ([regex]::Escape("Module(`"$newModule`",")) 'architecture map lines' 5
        Assert-Match $map ([regex]::Escape("typeof($appName.$newModule.API.Controllers.${newModule}Controller)")) 'architecture map API type'

        # 5b. the design-time factory check: the module's migrations project is compared with the host's
        # settings, and built first. Left out, its framework-table flags drift with every test green.
        Assert-Match $archCsproj ([regex]::Escape("$appName.Migrations.SqlServer.$newModule.csproj`" ReferenceOutputAssembly=`"false`"")) 'architecture-test build order of the migrations project'
        Assert-Match "Tests/Architecture/$appName.Architecture.Tests/DesignTimeFactoryHostSettingsTests.cs" ([regex]::Escape("(`"Source/Hosting/$appName.Migrations.SqlServer.$newModule`", ApiHost),")) 'design-time factory pair'

        # 6. host error resources: the one registration ModuleLoader does not do for you.
        $program = "Source/Hosts/$appName.Web/Program.cs"
        Assert-Match $program ([regex]::Escape("using $appName.$newModule.API.Resources;")) 'error-resources using'
        Assert-Match $program ([regex]::Escape("services.AddErrorResources<${newModule}ErrorResources>();")) 'AddErrorResources call'

        # 7. AppHost: the module's own database plus its data-source routing. One database per module
        # because each carries its own outbox and inbox tables.
        $appHost = "Source/Hosting/$appName.AppHost/Program.cs"
        Assert-Match $appHost ([regex]::Escape("var ${newModuleLower}Db = sql.AddDatabase(`"$shortLower-$newModuleLower`", `"${short}_$newModule`");")) 'AppHost database resource'
        Assert-Match $appHost ([regex]::Escape(".WithSQLServerDataSource(${newModuleLower}Db, `"$newModule`")")) 'AppHost data-source routing'

        # 8. the frozen wire contract. The new module ships an integration event, and the solution's
        # contract test compares the LIVE set of events against a committed literal, so a module
        # added without this line turns the adopter's next test run red in a file they did not
        # write. Asserted on the member list too: the module is added --no-owner, so the owning-user
        # member must NOT be in it.
        $contract = "Tests/Architecture/$appName.Architecture.Tests/ArchitectureTests.cs"
        Assert-Match $contract ([regex]::Escape("$newModule.$newAggregate$newEventVerb.v1 { ${newAggregate}Id:Int32 }")) 'frozen wire-contract entry'

        Write-Host "  solution, both csproj files, the alias link, the map, the design-time factory check, Program.cs, the AppHost and the wire contract"
    }

    # The AppHost gave the new module its own database two assertions up; the deploy recipe has to
    # do the same or the module that works locally has nowhere to live in Azure. The first module's
    # entry must survive the edit, and the file must still compile against the template.
    Invoke-Step "Deploy recipe lists $newModule after add-module.ps1" {
        $paramFile = Get-Content (Join-Path $appRoot 'infra/main.bicepparam') -Raw
        foreach ($module in @($case.Module, $newModule)) {
            $entries = ([regex]::Matches($paramFile, "'" + [regex]::Escape($module) + "'")).Count
            if ($entries -ne 1) {
                throw "infra/main.bicepparam names module '$module' $entries time(s) after add-module.ps1; expected exactly 1."
            }
        }

        if ($SkipBicep) {
            Write-Host "  skipped: -SkipBicep was passed, so the edited parameter file was not compiled"
        } else {
            Invoke-BicepCompile -AppRoot $appRoot -Relative 'infra/main.bicepparam'
            Write-Host "  both modules listed once, and the parameter file still compiles"
        }
    }

    # appsettings.json gets its own step because the script does not merely ADD to it: this is the
    # first-run normalization, where a single-module scaffold (no DataSources section at all, a
    # migrations-assembly pin at top level) becomes a multi-module one. Parsing the result is half
    # the assertion: the edits are anchored text, so valid JSON coming out is not free.
    Invoke-Step "appsettings.json normalized for two modules" {
        $appSettingsPath = Join-Path $appRoot "Source/Hosts/$appName.Web/appsettings.json"
        $settings = Get-Content $appSettingsPath -Raw | ConvertFrom-Json

        if (-not $settings.Modules.PSObject.Properties[$newModule]) {
            throw "Modules has no $newModule entry."
        }
        if (-not $settings.Modules.$newModule.Enabled) {
            throw "Modules.$newModule is present but not enabled."
        }

        # The top-level connection string STAYS (it is the Default fallback used by startup
        # validation and the health checks); its assembly pin must not. Every module, the first
        # included, now names its assembly on its own DataSources entry, and the entry that collapses
        # onto Default contributes it, so a top-level pin is a second declaration that fails startup
        # with a conflicting-value error the day the top-level connection names another module.
        if (-not $settings.ConnectionStrings.PSObject.Properties['SQLServerConnectionString']) {
            throw "The top-level SQLServerConnectionString was removed. Only its assembly pin should have been."
        }
        if ($settings.ConnectionStrings.PSObject.Properties['SQLServerMigrationsAssembly']) {
            throw "The top-level SQLServerMigrationsAssembly pin survived. It duplicates the first module's DataSources entry and fails startup with a conflicting-value error once the top-level connection names another module's database."
        }

        if (-not $settings.PSObject.Properties['DataSources']) {
            throw "No DataSources section. A single-module scaffold has none, and creating it for EVERY module is the normalization this step exists to prove."
        }
        foreach ($module in @($case.Module, $newModule)) {
            $entry = $settings.DataSources.PSObject.Properties[$module]
            if (-not $entry) { throw "DataSources has no $module entry." }
            if ($entry.Value.SQLServerMigrationsAssembly -ne "$appName.Migrations.SqlServer.$module") {
                throw "DataSources.$module pins '$($entry.Value.SQLServerMigrationsAssembly)', expected $appName.Migrations.SqlServer.$module."
            }
            if ($entry.Value.SQLServerConnectionString -notmatch [regex]::Escape("Database=${short}_$module")) {
                throw "DataSources.$module does not target the ${short}_$module database: $($entry.Value.SQLServerConnectionString)"
            }
        }

        # IEventBus writes handler-published integration events to ONE outbox source per host, and it
        # defaults to whichever database the top-level connection string names. Naming it is what
        # stops the outbox moving to another module's database the day that connection changes.
        if (-not $settings.PSObject.Properties['Outbox']) { throw "No top-level Outbox section." }
        if ($settings.Outbox.DatabaseName -ne $case.Module) {
            throw "Outbox is pinned to '$($settings.Outbox.DatabaseName)', expected the first module $($case.Module)."
        }

        Write-Host "  $newModule enabled, 2 DataSources entries, outbox pinned to $($case.Module), top-level assembly pin gone"
    }

    Invoke-Step "First migration for $newModule" {
        $migrations = Join-Path $appRoot "Source/Hosting/$appName.Migrations.SqlServer.$newModule/Migrations"
        $created = @(Get-ChildItem -Path $migrations -File -Filter '*.cs' -ErrorAction SilentlyContinue)

        if ($hasDotnetEf) {
            if ($created.Count -eq 0) {
                throw "dotnet-ef is installed but add-module.ps1 created no migration under $migrations."
            }
            if (-not ($created.Name -match 'InitialCreate')) {
                throw "Migrations exist under $migrations but none is named InitialCreate: $($created.Name -join ', ')"
            }
            Write-Host "  $($created.Count) file(s), InitialCreate present"
        } else {
            if ($created.Count -ne 0) {
                throw "dotnet-ef is absent yet $($created.Count) migration file(s) appeared under $migrations."
            }
            Write-Host "  skipped: dotnet-ef is not installed, and the script printed the command instead"
        }
    }

    # Rerunning with a name that is already here must fail at the preflight, before it generates or
    # patches anything. Half-applying a second copy of eight projects and six edits is the one
    # outcome worse than refusing.
    Invoke-Step "Rerunning add-module.ps1 for $newModule fails fast" {
        Push-Location $appRoot
        try {
            $before = (Get-Content (Join-Path $appRoot "Source/Hosts/$appName.Web/Program.cs") -Raw)
            $rerun = (pwsh -NoProfile -File $addModule -Name $newModule -Aggregate $newAggregate 2>&1 | Out-String)
            if ($LASTEXITCODE -eq 0) {
                throw "add-module.ps1 reran for an existing module and reported success."
            }
            if ($rerun -notmatch 'already exists') {
                throw "add-module.ps1 failed on the rerun, but not with the preflight's already-exists message:`n$rerun"
            }
            # The refusal is also where an adopter whose run died part-way learns how to finish it.
            if ($rerun -cnotmatch '-Resume\b') {
                throw "add-module.ps1 refused the rerun without naming -Resume, the switch that finishes a module whose folder already exists:`n$rerun"
            }
            $after = (Get-Content (Join-Path $appRoot "Source/Hosts/$appName.Web/Program.cs") -Raw)
            if ($after -ne $before) {
                throw "The refused rerun still modified Program.cs. Preflight must run before any edit."
            }
        } finally {
            $global:LASTEXITCODE = 0
            Pop-Location
        }
        Write-Host "  refused at preflight, nothing written"
    }

    # The migrations project must arrive with Migrations/.editorconfig even though it ships no
    # migrations: `dotnet ef migrations add` never creates one, and without it the adopter's first
    # generated migration fails the build on analyzer errors inside code they did not write.
    Invoke-Step "Migrations .editorconfig shipped with $newModule" {
        $migrationsEditorConfig = Join-Path $appRoot "Source/Hosting/$appName.Migrations.SqlServer.$newModule/Migrations/.editorconfig"
        if (-not (Test-Path $migrationsEditorConfig)) {
            throw "mmca-module shipped no Migrations/.editorconfig at $migrationsEditorConfig."
        }
        if ((Get-Content $migrationsEditorConfig -Raw) -notmatch 'generated_code = true') {
            throw "The shipped Migrations/.editorconfig does not mark migration output as generated code."
        }
        Write-Host "  Migrations/.editorconfig present and marks output as generated code"
    }

    # The TRUE branch of the eager-load conditional, and the one place in the run where an aggregate
    # actually owns a collection. It is also named LineItems rather than Comments, which is what proves
    # --child-collection is a free-text symbol and not a second spelling of the seed's navigation.
    $newUseCases = Join-Path $newModuleRoot "$appName.$newModule.Application/$newModule/UseCases"

    Invoke-Step "Generate --child-collection slices into $newModule" {
        Push-Location $newUseCases
        try {
            dotnet new mmca-command -n "Restore$newAggregate" --app $appName --module $newModule --aggregate $newAggregate --domain-method Delete --child-collection "${newChild}s"
            if ($LASTEXITCODE -ne 0) { throw "mmca-command --child-collection failed with exit code $LASTEXITCODE" }

            dotnet new mmca-query -n "Find${newAggregate}ByCode" --app $appName --module $newModule --aggregate $newAggregate --child-collection "${newChild}s"
            if ($LASTEXITCODE -ne 0) { throw "mmca-query --child-collection failed with exit code $LASTEXITCODE" }
        } finally {
            Pop-Location
        }

        $withChild = @(
            Join-Path $newUseCases "Restore$newAggregate/Restore${newAggregate}Handler.cs"
            Join-Path $newUseCases "Find${newAggregate}ByCode/Find${newAggregate}ByCodeHandler.cs"
        )
        foreach ($handler in $withChild) {
            if (-not (Test-Path $handler)) { throw "No generated handler at $handler" }
            $text = Get-Content $handler -Raw
            if ($text -match '//#if|//#else|//#endif') {
                throw "Conditional directives survived into $handler. The templating engine did not process them, so the file ships disabled scaffolding."
            }
            if ($text -notmatch "includes: \[nameof\($newAggregate\.${newChild}s\)\]") {
                throw "Generated with --child-collection ${newChild}s but $handler has no matching eager-load."
            }
        }

        Write-Host "  named navigation with --child-collection (command and query)"
    }

    # ---- mmca-page: all five patterns, into the module added above --------------------------------
    # The renamed module with the richest shape in the run: a child named LineItem, a status, a renamed
    # main text property and creation verb, and no owner or description, inside an English-only app
    # whose first module is flat and has no status. Every pattern is generated with the flags the
    # module was added with, every printed wire-up is applied as printed, and the rebuild and test
    # run below are what prove the pages, their component tests and the printed client methods
    # compile and pass together. The first module's own pages are left as mmca-app wrote them.
    $pageFlags = @('--app', $appName, '--module', $newModule, '--aggregate', $newAggregate, '--child', $newChild,
        '--title', $newTitle, '--event-verb', $newEventVerb, '--no-owner', '--no-description')
    if ($case.NoSpanish) { $pageFlags += '--no-spanish' }
    $allPagesDir = Join-Path $appRoot "Source/Hosts/UI/$appName.UI.Web/Components/Pages"
    $allPageTestsDir = Join-Path $appRoot "Tests/Hosts/UI/$appName.UI.Web.Tests/Pages"
    $pagesDir = Join-Path $allPagesDir "${newAggregate}Pages"
    $pageTestsDir = Join-Path $allPageTestsDir "${newAggregate}Pages"
    $pageNames = [ordered]@{
        list = $newModule; detail = "${newAggregate}Detail"; edit = "${newAggregate}Edit"
        report = "${newAggregate}History"; task = "${newAggregate}StatusChange"
    }

    Invoke-Step "Generate every mmca-page pattern into $newModule and apply what each prints" {
        foreach ($pattern in $pageNames.Keys) {
            Write-Host "  -- $pattern"
            $printed = Invoke-PageTemplate -AppRoot $appRoot -Pattern $pattern -TemplateArgs $pageFlags
            Add-PrintedPageWireUp -AppRoot $appRoot -AppName $appName -Printed $printed
        }
    }

    Invoke-Step "mmca-page output in $newModule" {
        $generated = @()
        foreach ($pattern in $pageNames.Keys) {
            $page = $pageNames[$pattern]
            $expected = @((Join-Path $pagesDir "$page.razor"), (Join-Path $pagesDir "$page.resx"), (Join-Path $pageTestsDir "${page}PageTests.cs"))
            $leaving = Join-Path $pageTestsDir "${page}LeavingTests.cs"
            $hasLeaving = @('detail', 'edit') -contains $pattern
            if ($hasLeaving) { $expected += $leaving }
            foreach ($file in $expected) {
                if (-not (Test-Path $file)) { throw "--pattern $pattern produced no $(Split-Path $file -Leaf)." }
            }
            $spanish = Join-Path $pagesDir "$page.es.resx"
            if ($case.NoSpanish -and (Test-Path $spanish)) { throw "--pattern $pattern --no-spanish still wrote $page.es.resx." }
            if (-not $case.NoSpanish -and -not (Test-Path $spanish)) { throw "--pattern $pattern wrote no $page.es.resx in a bilingual app." }
            $generated += @(Get-ChildItem -Path $pagesDir, $pageTestsDir -File | Where-Object { $_.Name -like "$page.*" -or $_.Name -eq "${page}PageTests.cs" })
            if ($hasLeaving) { $generated += Get-Item $leaving }
        }

        # The same two sweeps the app and the module get: no seed token anywhere (resources
        # included), and no word of an axis the module dropped or renamed.
        $seed = @($generated | Where-Object { Select-String -Path $_.FullName -Pattern 'helpdesk|ticket' -Quiet })
        if ($seed) { throw "Residual seed tokens in generated pages: $($seed.Name -join ', ')" }
        $offenders = @(Find-TokenResidue -Roots @($generated.FullName) -Patterns @('Requester', 'requester', 'Description', 'description', 'Title', 'title', 'Opened', 'opened', 'Comment', 'comment', '#if', '#endif') -Base $appRoot)
        if ($offenders) { throw "Generated pages still carry a dropped axis, an un-renamed word or a directive:`n  $($offenders -join "`n  ")" }

        # A later module's list page must not claim the root route the first module's list page has.
        if (Select-String -Path (Join-Path $pagesDir "$newModule.razor") -Pattern '^@page "/"\s*$' -Quiet) {
            throw "The generated list page claims '/', which the first module's list page already answers."
        }

        Write-Host "  $($generated.Count) file(s) for 5 patterns, no seed token, no dropped axis, no root route"
    }

    # C4 in an app without sign-in: the module added above and its five pages stay anonymous, as they
    # were before sign-in existed. Harbor.Freight asserts the other half.
    if (-not $includesSignIn) {
        Invoke-Step "Later module and pages follow no sign-in in $appName" {
            $problems = @(Get-LaterModuleAuthorizationProblems -AppRoot $appRoot -AppName $appName -Module $newModule -Pages @($pageNames.Values) -SignedIn $false)
            if ($problems) {
                throw "A module or page added to $appName, which has no sign-in, requires a signed-in caller:`n  $($problems -join "`n  ")"
            }
            Write-Host "  ${newModule}Controller is [AllowAnonymous] with no [Authorize], and none of its $($pageNames.Count) pages is gated"
        }
    }

    # Two refusals, neither of which may write anything. The task pattern is the status change, so a
    # module without a status gets no page and a note; and a page that already exists (the first
    # module's history page, which mmca-app wrote) is never overwritten: dotnet new refuses first.
    Invoke-Step "mmca-page refusals in $appName" {
        $before = @(Get-ChildItem -Path $allPagesDir, $allPageTestsDir -Recurse -File).Count

        $noStatusArgs = @('--app', $appName, '--module', $case.Module, '--aggregate', $case.Aggregate, '--no-status', '--flat', '--no-owner')
        if ($case.Title) { $noStatusArgs += @('--title', $case.Title) }
        if ($case.NoSpanish) { $noStatusArgs += '--no-spanish' }
        $note = Invoke-PageTemplate -AppRoot $appRoot -Pattern 'task' -TemplateArgs $noStatusArgs
        if ($note -notmatch 'no page was written') { throw "--pattern task --no-status printed no note saying why nothing was generated." }

        $history = Join-Path $allPagesDir "$($case.Aggregate)Pages/$($case.Aggregate)History.razor"
        $historyBefore = Get-Content $history -Raw
        Push-Location $appRoot
        try {
            $refused = @(dotnet new create mmca-page --pattern report @noStatusArgs 2>&1 | ForEach-Object { "$_" })
            $refusedExit = $LASTEXITCODE
        } finally {
            $global:LASTEXITCODE = 0
            Pop-Location
        }
        if ($refusedExit -eq 0) { throw "mmca-page overwrote the first module's existing history page:`n  $($refused -join "`n  ")" }
        if ((Get-Content $history -Raw) -ne $historyBefore) { throw "The refused run still changed $history." }

        $after = @(Get-ChildItem -Path $allPagesDir, $allPageTestsDir -Recurse -File).Count
        if ($after -ne $before) { throw "A refused mmca-page run wrote $($after - $before) file(s)." }
        Write-Host "  task without a status: no file and the note; an existing page: refused, unchanged"
    }

    Invoke-Step "Rebuild $appName with two modules" { dotnet build $slnx -c Release }

    if (-not $SkipTests) {
        Invoke-Step "Test $appName with two modules" {
            dotnet test --solution $slnx -c Release --no-build --minimum-expected-tests 1
        }

        # The solution run above passes just as happily if the generated component tests were never
        # discovered, so they are run again on their own with a floor: at least one test per pattern.
        Invoke-Step "Component tests of the generated $newModule pages" {
            $uiTests = Join-Path $appRoot "Tests/Hosts/UI/$appName.UI.Web.Tests/$appName.UI.Web.Tests.csproj"
            $filters = @($pageNames.Values | ForEach-Object { @('--filter-class', "*.${_}PageTests") })
            dotnet test --project $uiTests -c Release --no-build -- --minimum-expected-tests $pageNames.Count @filters
            dotnet test --project $uiTests -c Release --no-build -- --minimum-expected-tests 2 --filter-class "*.$($pageNames.detail)LeavingTests" "*.$($pageNames.edit)LeavingTests"
        }
    }

    # ---- a third module: -SkipMigration, then -Resume ------------------------------------------------
    # Last in the case on purpose: every assertion above counts two modules, and none of them may see
    # a third. Flat, to keep it cheap: these steps prove the script's own control flow (the restore
    # behind a skipped migration, and finishing a module whose folder already exists), not a shape.
    $thirdModule = 'Carriers'
    $thirdAggregate = 'Carrier'
    $thirdModuleRoot = Join-Path $appRoot "Source/Modules/$thirdModule"
    $thirdTestsRoot = Join-Path $appRoot "Tests/Modules/$thirdModule"
    $thirdMigrations = Join-Path $appRoot "Source/Hosting/$appName.Migrations.SqlServer.$thirdModule"

    # A module that exists as its messages alone (one .Shared project, in the solution, the architecture
    # tests and the map), which is what a module has while only its consumers are built. It is here before
    # the third module is added, so that run proves a module without a database gets no data source, and
    # -KeepShared completes it further down, before the case's last rebuild.
    $messageModule = 'Tariffs'
    $messageAggregate = 'Tariff'
    $messageShared = "$appName.$messageModule.Shared"
    $messageSharedRoot = Join-Path $appRoot "Source/Modules/$messageModule/$messageShared"
    $messageFile = Join-Path $messageSharedRoot "$messageModule/IntegrationEvents/${messageAggregate}RaisedIntegrationEvent.cs"
    $archTests = Join-Path $appRoot "Tests/Architecture/$appName.Architecture.Tests"
    $archProject = Join-Path $archTests "$appName.Architecture.Tests.csproj"
    $archMapFile = Join-Path $archTests "${short}ArchitectureMap.cs"

    Invoke-Step "Put $messageModule into $appName as its messages alone" {
        New-Item -ItemType Directory -Path (Split-Path $messageFile) -Force | Out-Null
        Copy-Item -Path (Join-Path $newModuleRoot "$appName.$newModule.Shared/$appName.$newModule.Shared.csproj") -Destination (Join-Path $messageSharedRoot "$messageShared.csproj")
        Set-Content -Path $messageFile -Value @"
using MMCA.Common.Domain.Attributes;
using MMCA.Common.Domain.DomainEvents;

namespace $messageShared.$messageModule.IntegrationEvents;

/// <summary>Raised when a tariff goes up.</summary>
/// <param name="${messageAggregate}Id">The tariff.</param>
[EventName("$messageModule.${messageAggregate}Raised.v1")]
public sealed record class ${messageAggregate}RaisedIntegrationEvent(int ${messageAggregate}Id)
    : BaseIntegrationEvent;
"@
        dotnet sln $slnx add --include-references false (Join-Path $messageSharedRoot "$messageShared.csproj") | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "dotnet sln add failed with exit code $LASTEXITCODE" }

        foreach ($edit in @(
                @{ Path = $archProject; Anchor = '(?m)^([ \t]*)<ProjectReference '; Line = "<ProjectReference Include=`"..\..\..\Source\Modules\$messageModule\$messageShared\$messageShared.csproj`" />" }
                @{ Path = $archMapFile; Anchor = '(?m)^([ \t]*)Module\('; Line = "Module(`"$messageModule`", Layer.Shared, typeof($messageShared.$messageModule.IntegrationEvents.${messageAggregate}RaisedIntegrationEvent).Assembly)," }
            )) {
            $text = Get-Content $edit.Path -Raw
            $first = [regex]::Match($text, $edit.Anchor)
            if (-not $first.Success) { throw "No line matching $($edit.Anchor) in $($edit.Path)." }
            Set-Content -Path $edit.Path -NoNewline -Value $text.Insert($first.Index, "$($first.Groups[1].Value)$($edit.Line)`n")
        }
        Write-Host "  one project, one message, one reference, one map line"
    }

    # -SkipMigration prints the migration command for later, so the project that command names has to
    # be restored already: dotnet ef does not restore, and an unrestored project fails it with
    # NETSDK1004 ("Unable to retrieve project metadata") until the adopter restores by hand.
    Invoke-Step "Add module $thirdModule to $appName with -SkipMigration leaves its migrations project restored" {
        Push-Location $appRoot
        try {
            pwsh -NoProfile -File $addModule -Name $thirdModule -Aggregate $thirdAggregate -Flat -SkipMigration
            if ($LASTEXITCODE -ne 0) { throw "build/add-module.ps1 -SkipMigration failed with exit code $LASTEXITCODE" }
        } finally {
            Pop-Location
        }

        $created = @(Get-ChildItem -Path (Join-Path $thirdMigrations 'Migrations') -File -Filter '*.cs' -ErrorAction SilentlyContinue)
        if ($created.Count -ne 0) {
            throw "-SkipMigration still created $($created.Count) migration file(s) under $thirdMigrations."
        }
        $assets = Join-Path $thirdMigrations 'obj/project.assets.json'
        if (-not (Test-Path $assets)) {
            throw "After -SkipMigration there is no $assets, so the migration command add-module.ps1 printed fails with NETSDK1004 until the solution is restored by hand."
        }
        Write-Host "  no migration created, and the migrations project is restored for the printed command"
    }

    # A run that died part-way (the migration step is the one that usually does) is finished by
    # rerunning with -Resume: generation is skipped, no file of the module is rewritten, every wire-up
    # step runs and detects its own work, and the migration step runs. A marker line written into a
    # generated file is what proves nothing under the module's two trees was generated over.
    Invoke-Step "Rerunning add-module.ps1 -Resume for $thirdModule finishes it" {
        $markerFile = Join-Path $thirdModuleRoot "$appName.$thirdModule.Domain/$thirdModule/$thirdAggregate.cs"
        if (-not (Test-Path $markerFile)) { throw "No $markerFile to write the marker line into." }
        $marker = "// smoke resume marker $([guid]::NewGuid().ToString('N'))"
        Add-Content -Path $markerFile -Value $marker

        $snapshot = {
            @(Get-ChildItem -Path $thirdModuleRoot, $thirdTestsRoot -Recurse -File -Force |
                Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' } |
                Sort-Object FullName |
                ForEach-Object { "$($_.FullName.Substring($appRoot.Length)) $((Get-FileHash -Path $_.FullName -Algorithm SHA256).Hash)" })
        }
        $before = & $snapshot

        Push-Location $appRoot
        try {
            $resumed = (pwsh -NoProfile -File $addModule -Name $thirdModule -Aggregate $thirdAggregate -Flat -Resume 2>&1 | Out-String)
            $resumedExit = $LASTEXITCODE
        } finally {
            $global:LASTEXITCODE = 0
            Pop-Location
        }
        if ($resumedExit -ne 0) {
            throw "add-module.ps1 -Resume for the existing module $thirdModule failed with exit code ${resumedExit}:`n$resumed"
        }

        if (-not (Get-Content $markerFile -Raw).Contains($marker)) {
            throw "-Resume generated over ${markerFile}: the marker line written before the rerun is gone."
        }
        $after = & $snapshot
        $changed = @(Compare-Object -ReferenceObject $before -DifferenceObject $after | ForEach-Object { $_.InputObject })
        if ($changed) {
            throw "-Resume rewrote, added or removed $($changed.Count) file(s) under the module's own trees:`n  $($changed -join "`n  ")"
        }

        $created = @(Get-ChildItem -Path (Join-Path $thirdMigrations 'Migrations') -File -Filter '*.cs' -ErrorAction SilentlyContinue)
        if ($hasDotnetEf) {
            if ($created.Count -eq 0 -or -not ($created.Name -match 'InitialCreate')) {
                throw "dotnet-ef is installed but -Resume created no InitialCreate migration under ${thirdMigrations}:`n$resumed"
            }
            Write-Host "  exit 0, marker kept, no module file rewritten, InitialCreate created"
        } else {
            Write-Host "  exit 0, marker kept, no module file rewritten (dotnet-ef absent: the migration command was printed)"
        }
    }

    # Adding a module writes a data source for every module that owns a database, and for no other: an
    # entry for $messageModule would name a migrations project that does not exist.
    Invoke-Step "$messageModule, which has only messages, got no database from adding $thirdModule" {
        $settings = Get-Content (Join-Path $appRoot "Source/Hosts/$appName.Web/appsettings.json") -Raw | ConvertFrom-Json
        $expected = @($case.Module, $newModule, $thirdModule) | Sort-Object
        $entries = @($settings.DataSources.PSObject.Properties.Name) | Sort-Object
        if (($entries -join ',') -ne ($expected -join ',')) {
            throw "DataSources holds $($entries -join ', '); expected $($expected -join ', ')."
        }
        if ((Get-Content (Join-Path $appRoot 'infra/main.bicepparam') -Raw) -match "'$messageModule'") {
            throw "infra/main.bicepparam lists $messageModule, which owns no database."
        }
        Write-Host "  DataSources: $($entries -join ', ')"
    }

    # -KeepShared completes that module: refused without the switch (and with -Resume), then generated
    # around the existing files, with every wire-up standing once. The rebuild below compiles it.
    Invoke-Step "add-module.ps1 -KeepShared completes $messageModule" {
        $hashes = { @(Get-ChildItem -Path $messageFile, (Join-Path $messageSharedRoot "$messageShared.csproj") | ForEach-Object { (Get-FileHash -Path $_.FullName -Algorithm SHA256).Hash }) -join ' ' }
        $before = & $hashes
        Push-Location $appRoot
        try {
            foreach ($flags in @(@(), @('-Resume'))) {
                $refused = (pwsh -NoProfile -File $addModule -Name $messageModule -Aggregate $messageAggregate -Flat -SkipMigration @flags 2>&1 | Out-String)
                if ($LASTEXITCODE -eq 0 -or $refused -cnotmatch '-KeepShared\b') {
                    throw "add-module.ps1 $flags for $messageModule, which has only its .Shared project, was not refused with a message naming -KeepShared:`n$refused"
                }
            }
            pwsh -NoProfile -File $addModule -Name $messageModule -Aggregate $messageAggregate -Flat -SkipMigration -KeepShared
            if ($LASTEXITCODE -ne 0) { throw "build/add-module.ps1 -KeepShared failed with exit code $LASTEXITCODE" }
        } finally {
            $global:LASTEXITCODE = 0
            Pop-Location
        }

        $problems = @()
        if ((& $hashes) -ne $before) { $problems += "a file of $messageShared changed" }
        $count = { param([string] $Path, [string] $Pattern) ([regex]::Matches((Get-Content $Path -Raw), $Pattern)).Count }
        $projects = & $count $slnx ('<Project Path="[^"]*' + [regex]::Escape($messageModule) + '[^"]*"')
        if ($projects -ne 8) { $problems += "the solution lists $projects project(s) of $messageModule, expected 8" }
        foreach ($layer in @('Domain', 'Application', 'Infrastructure', 'Shared', 'Api')) {
            $references = & $count $archProject ('(?i)' + [regex]::Escape("\$appName.$messageModule.$layer.csproj"))
            if ($references -ne 1) { $problems += "the architecture tests reference the $layer project $references time(s), expected 1" }
            $lines = & $count $archMapFile ([regex]::Escape("Module(`"$messageModule`", Layer.$layer,"))
            if ($lines -ne 1) { $problems += "the architecture map holds the $layer layer $lines time(s), expected 1" }
        }
        if ($problems) { throw "add-module.ps1 -KeepShared for ${messageModule}:`n  $($problems -join "`n  ")" }
        Write-Host "  refused without the switch; with it the message is unchanged and every project, reference and map line stands once"
    }

    Invoke-Step "Rebuild $appName with the resumed and the completed module" { dotnet build $slnx -c Release }

    # The generated code uses these three names in lower case as variables, so a reserved word of C# is
    # refused before anything is written instead of failing the adopter's next build.
    Invoke-Step "add-module.ps1 refuses a reserved word of C#" {
        $reservedModule = 'Festivals'
        foreach ($flags in @(@('-Aggregate', 'Event'), @('-Aggregate', 'Festival', '-Child', 'Case'), @('-Aggregate', 'Festival', '-Title', 'Class'))) {
            Push-Location $appRoot
            try {
                $refused = (pwsh -NoProfile -File $addModule -Name $reservedModule @flags 2>&1 | Out-String)
                $refusedExit = $LASTEXITCODE
            } finally {
                $global:LASTEXITCODE = 0
                Pop-Location
            }
            if ($refusedExit -eq 0 -or $refused -notmatch 'reserved') {
                throw "add-module.ps1 $flags was not refused as a reserved word:`n$refused"
            }
        }
        if (Test-Path (Join-Path $appRoot "Source/Modules/$reservedModule")) { throw "A refused run still generated Source/Modules/$reservedModule." }
        Write-Host "  Event as the aggregate, Case as the child, Class as the main text property: refused, nothing generated"
    }

    # -Resume finishes a module that is there; for one that is not, it has nothing to finish, and
    # quietly generating a fresh module instead would hide a mistyped name.
    Invoke-Step "add-module.ps1 -Resume for a module that does not exist is refused" {
        $ghost = 'Couriers'
        Push-Location $appRoot
        try {
            $refused = (pwsh -NoProfile -File $addModule -Name $ghost -Aggregate 'Courier' -Resume 2>&1 | Out-String)
            $refusedExit = $LASTEXITCODE
        } finally {
            $global:LASTEXITCODE = 0
            Pop-Location
        }
        if ($refusedExit -eq 0) {
            throw "add-module.ps1 -Resume for $ghost, which does not exist, reported success:`n$refused"
        }
        if ($refused -notmatch 'nothing to resume') {
            throw "add-module.ps1 -Resume for $ghost failed, but not with a message saying there is nothing to resume:`n$refused"
        }
        if (Test-Path (Join-Path $appRoot "Source/Modules/$ghost")) {
            throw "The refused -Resume still generated Source/Modules/$ghost."
        }
        Write-Host "  refused with nothing to resume, nothing generated"
    }
}

Write-Host ""
Write-Host "Template smoke passed for: $($cases.Name -join ', ')" -ForegroundColor Green
