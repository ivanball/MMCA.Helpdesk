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
$cases = @(
    @{
        Name = 'Contoso.Support'; Module = 'Billing'; Aggregate = 'Invoice'
        Flat = $true; NoStatus = $true; NoOwner = $true; NoDescription = $false
        Title = 'Name'; EventVerb = ''
        Database = ''; NoAspire = $false
        NoWebhooks = $true; NoSpanish = $true; IntegrationTests = $true
        Child = ''; ChildPlural = ''
    },
    @{
        Name = 'Zeta.Warehouse'; Module = 'Reservations'; Aggregate = 'Reservation'
        Flat = $false; NoStatus = $false; NoOwner = $false; NoDescription = $false
        Title = ''; EventVerb = ''
        Database = ''; NoAspire = $false
        NoWebhooks = $false; NoSpanish = $false; IntegrationTests = $false
        Child = ''; ChildPlural = ''
    },
    @{
        Name = 'Nordic.Books'; Module = 'Ledgers'; Aggregate = 'Ledger'
        Flat = $false; NoStatus = $false; NoOwner = $false; NoDescription = $false
        Title = ''; EventVerb = ''
        Database = 'sqlite'; NoAspire = $true
        NoWebhooks = $false; NoSpanish = $false; IntegrationTests = $true
        Child = 'DeliveryAddress'; ChildPlural = 'DeliveryAddresses'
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
# on purpose, because an orphan localization key costs nothing and conditionalizing six resource
# files to save it would not; and both are already swept for the SEED's own tokens elsewhere.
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
# instructions. The template changes no existing file: it prints the API client methods the page
# calls, the UI host's reference to a later module and the using the client needs, so the proof that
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
    $client = Join-Path $uiRoot "Services/${short}ApiClient.cs"
    $csproj = Join-Path $uiRoot "$AppName.UI.Web.csproj"
    $applied = @()

    # The module reference and the client's using, as printed.
    $reference = [regex]::Match($Printed, '<ProjectReference Include="[^"]+" />')
    $using = [regex]::Match($Printed, '(?m)^\s+(using [\w.]+;)\s*$')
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
    if ($using.Success) {
        $text = Get-Content $client -Raw
        if (-not $text.Contains($using.Groups[1].Value)) {
            $anchor = [regex]::Matches($text, '(?m)^using [^\r\n]*\r?\n')
            $last = $anchor[$anchor.Count - 1]
            $text = $text.Insert($last.Index + $last.Length, $using.Groups[1].Value + "`r`n")
            Set-Content -Path $client -Value $text -NoNewline
            $applied += 'client using'
        }
    }

    # The client methods: each printed method the client does not declare yet goes in above the
    # private helper, which is where the printed text says to put it.
    $block = [regex]::Match($Printed, '(?s)---- client methods ----\r?\n(.*?)\r?\n---- end of client methods ----')
    if ($block.Success) {
        $lines = $block.Groups[1].Value -split "\r?\n"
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
        foreach ($method in $methods) {
            $name = [regex]::Match(($method -join "`n"), 'public Task<.+> (\w+)\(').Groups[1].Value
            if (-not $name) { throw "A printed client method has no recognizable signature:`n$($method -join "`n")" }
            if ($text -match "public Task<.+> $name\(") { continue }

            $helper = [regex]::Match($text, '(?m)^    /// <summary>\r?\n    /// Builds a conditional PUT')
            if (-not $helper.Success) { throw "$client has no private ConditionalPut helper to put the printed methods above." }
            $text = $text.Insert($helper.Index, (($method -join "`r`n") + "`r`n`r`n"))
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
    # The option flags change what ships switched on, not the code shape the Shape sweep reads, so
    # they are kept apart from $shapeFlags and checked by the Options step below.
    $optionFlags = @()
    if ($case.NoWebhooks) { $optionFlags += '--no-webhooks' }
    if ($case.NoSpanish) { $optionFlags += '--no-spanish' }
    if ($case.IntegrationTests) { $optionFlags += '--integration-tests' }
    $includesIntegration = $case.IntegrationTests -and -not $case.Database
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
        $offenders = Get-ChildItem -Path $appRoot -Recurse -File -Force |
            Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' } |
            ForEach-Object {
                $hit = Select-String -Path $_.FullName -Pattern 'helpdesk|ticket' -SimpleMatch:$false -CaseSensitive:$false -List
                if ($hit) { "$($_.FullName.Substring($appRoot.Length)): $($hit.Line.Trim())" }
            }

        if ($offenders) {
            throw @"
Residual seed tokens survived the rename in $($offenders.Count) file(s):
  $($offenders -join "`n  ")
"@
        }
        Write-Host "  no residual 'helpdesk' or 'ticket' tokens"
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

    Invoke-Step "Framework pin $appName" {
        $pins = @(Get-MmcaPins (Join-Path $appRoot 'Directory.Packages.props'))
        $wrong = @($pins | Where-Object { $_ -ne $seedVersion } | Sort-Object -Unique)
        if ($wrong) {
            throw "Generated app pins MMCA.Common.* at $($wrong -join ', '), expected the seed's $seedVersion."
        }
        Write-Host "  $($pins.Count) MMCA.Common.* packages pinned at $seedVersion"
    }

    Invoke-Step "Build $appName (package mode)" {
        dotnet build $slnx -c Release
    }

    if (-not $SkipTests) {
        Invoke-Step "Test $appName" {
            dotnet test --solution $slnx -c Release --no-build --minimum-expected-tests 1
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

            $journalPages = Join-Path $appRoot "Source/Hosts/UI/$appName.UI.Web/Components/Pages"
            foreach ($page in @($secondModule, "${secondAggregate}Detail", "${secondAggregate}StatusChange")) {
                foreach ($leaf in @("$page.razor", "$page.resx", "$page.es.resx")) {
                    if (-not (Test-Path (Join-Path $journalPages $leaf))) { throw "No $leaf in the bilingual app." }
                }
            }
            $client = Get-Content (Join-Path $appRoot "Source/Hosts/UI/$appName.UI.Web/Services/${bookShort}ApiClient.cs") -Raw
            foreach ($aggregate in @($case.Aggregate, $secondAggregate)) {
                if ($client -notmatch "public Task<Result> Add${aggregate}$($case.Child)Async\(") { throw "The client has no Add${aggregate}$($case.Child)Async." }
            }
            Write-Host "  3 pages with Spanish resources; both modules' child methods side by side"
        }

        Invoke-Step "Rebuild $appName with two sqlite modules" { dotnet build $slnx -c Release }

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

        Write-Host "  empty include list without --child-collection (command and query)"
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

        Write-Host "  solution, both csproj files, the alias link, the map, Program.cs, the AppHost and the wire contract"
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
    $pagesDir = Join-Path $appRoot "Source/Hosts/UI/$appName.UI.Web/Components/Pages"
    $pageTestsDir = Join-Path $appRoot "Tests/Hosts/UI/$appName.UI.Web.Tests/Pages"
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
            foreach ($file in $expected) {
                if (-not (Test-Path $file)) { throw "--pattern $pattern produced no $(Split-Path $file -Leaf)." }
            }
            $spanish = Join-Path $pagesDir "$page.es.resx"
            if ($case.NoSpanish -and (Test-Path $spanish)) { throw "--pattern $pattern --no-spanish still wrote $page.es.resx." }
            if (-not $case.NoSpanish -and -not (Test-Path $spanish)) { throw "--pattern $pattern wrote no $page.es.resx in a bilingual app." }
            $generated += @(Get-ChildItem -Path $pagesDir, $pageTestsDir -File | Where-Object { $_.Name -like "$page.*" -or $_.Name -eq "${page}PageTests.cs" })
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

    # Two refusals, neither of which may write anything. The task pattern is the status change, so a
    # module without a status gets no page and a note; and a page that already exists (the first
    # module's history page, which mmca-app wrote) is never overwritten: dotnet new refuses first.
    Invoke-Step "mmca-page refusals in $appName" {
        $before = @(Get-ChildItem -Path $pagesDir, $pageTestsDir -File).Count

        $noStatusArgs = @('--app', $appName, '--module', $case.Module, '--aggregate', $case.Aggregate, '--no-status', '--flat', '--no-owner')
        if ($case.Title) { $noStatusArgs += @('--title', $case.Title) }
        if ($case.NoSpanish) { $noStatusArgs += '--no-spanish' }
        $note = Invoke-PageTemplate -AppRoot $appRoot -Pattern 'task' -TemplateArgs $noStatusArgs
        if ($note -notmatch 'no page was written') { throw "--pattern task --no-status printed no note saying why nothing was generated." }

        $history = Join-Path $pagesDir "$($case.Aggregate)History.razor"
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

        $after = @(Get-ChildItem -Path $pagesDir, $pageTestsDir -File).Count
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

    Invoke-Step "Rebuild $appName with the resumed module" { dotnet build $slnx -c Release }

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
