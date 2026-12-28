<#
.SYNOPSIS
Adds a business module to this solution and performs every wire-up dotnet new cannot.

.DESCRIPTION
`dotnet new mmca-module` lays down eight projects and then PRINTS seven edits it cannot make,
because a template has no way to reach into files it did not generate. This script makes them.

    pwsh build/add-module.ps1 -Name Orders -Aggregate Order

Everything it needs it discovers at run time from the tree it is standing in: the solution file,
the app's root namespace, the module that is already here, the relational engine this solution
runs on, and the host / test projects it has to patch. Nothing about this app is baked into it,
which is why it is shipped verbatim (the scaffold copies it with no token replacement at all) and
why it starts by refusing to run from anywhere but the solution root.

HOW THE ENGINE IS DETECTED. A module is not engine-neutral: its EF configurations inherit an
engine-specific configuration base and its migrations project references an engine-specific
provider package, so a module built for the wrong engine does not merely look wrong, it does not
compile in the solution it was added to. The engine is read from the API host's own
appsettings.json, from the key spelling inside its top-level ConnectionStrings section
(SQLServerConnectionString, SqliteConnectionString or PostgreSQLConnectionString). That file was
picked over the alternatives because it is the file this script also WRITES: detecting from the
same place the new data source
is written into is what makes the two impossible to disagree. The existing migrations project
folder (<App>.Migrations.<Engine>.<Module>) is then cross-checked against it, and a disagreement
stops the run rather than adding a project half the solution cannot use. Pass -Database to
override both, which is the answer for a solution that has since grown a second engine.

What it does, in order. Every step is anchored on something the scaffold generated, and a missing
anchor stops the run with the manual edit to make instead, so a half-wired solution is never the
outcome of a silent skip:

  0. preflight: one solution file here, the engine, the module name is free, the SDK is on PATH
  1. dotnet new mmca-module, with the engine, the language set and the shape flags passed through
  2. add the eight new projects to the solution
  3. web host project references (the module API and its migrations project)
  4. architecture-test project references (all five layers)
  5. Directory.Build.props: the identifier-alias link
  6. the architecture map: five lines, one per layer; and where the architecture tests compare the
     design-time factories with the host's settings, the module's migrations project joins that list
  7. the web host: the module assembly discovery scans, and its AddErrorResources call
  8. the frozen wire contract: the new module's integration event joins ExpectedContract
     and, where the web host declares its broker consumers (Hosting/BrokerConsumers.cs), each
     event a handler of the module handles joins those declarations
  9. the orchestration host, when the solution has one: the module's own database and its
     data-source routing (a server database resource, or a second file for SQLite)
 10. the web host's appsettings.json: enable the module, one data source per module, pin the outbox
 11. the deploy recipe, when the solution has one: the module joins infra/main.bicepparam
 12. the module's first migration (skip with -SkipMigration)

Every step from 2 on detects work it already did and skips it with a note. Step 1 does not: it
generates, and generating over a module that is already under Source/Modules is refused at step 0
rather than half applied. So a run that died part-way (step 12 is the usual one: no dotnet-ef, or a
model the first migration cannot build yet) is finished with -Resume, which keeps the module as it
is on disk and runs steps 2 to 12 again.

A module of which only the messages exist (Source/Modules/<Name> holds nothing but its .Shared project,
because another module already consumes them) is completed with -KeepShared: it generates the rest and
keeps every file that is there. Until then such a module owns no database, so adding another module
beside it gives it no data source.

.PARAMETER Name
The module, plural PascalCase (Orders, Billing, Reservations). Names the folder, the eight
projects, and the namespaces. Passed to the template as -n.

The generated code uses -Aggregate, -Child and -Title in lower case as variable names, so none of
those three may be a reserved word of C# in lower case (Event, Case, Operator). The script refuses such
a name before it writes anything.

.PARAMETER Aggregate
The module's aggregate root, singular PascalCase (Order, Invoice, Reservation). Passed as
--aggregate.

.PARAMETER Child
Renames the aggregate's child entity, singular PascalCase. The generated type is
<Aggregate><Child>, so -Aggregate Order -Child Item produces OrderItem with Add / Edit / Remove
slices and /items routes. Passed as --child. Ignored under -Flat.

.PARAMETER Flat
Generate no child collection at all. Passed as --flat.

.PARAMETER NoStatus
Generate no status axis. Passed as --no-status.

.PARAMETER NoOwner
Generate no owning-user property. Passed as --no-owner.

.PARAMETER NoDescription
Generate no long-text property. Passed as --no-description.

.PARAMETER Title
Renames the aggregate's main text property (Name, Subject, CustomerName). Passed straight through
as --title, and named the same way here so the mapping is one to one.

.PARAMETER EventVerb
Names the creation integration event's verb, past tense PascalCase (Created, Placed, Booked).
Passed as --event-verb.

.PARAMETER Database
Overrides the engine this solution is read to be running on: sqlserver, sqlite or postgresql. Leave it off and
the engine is detected (see HOW THE ENGINE IS DETECTED above), which is right for every solution
the scaffold produced. Pass it when a solution has grown a second engine and the detection can no
longer answer for the module you are adding. Passed to the template as --database.

.PARAMETER SkipMigration
Do not run `dotnet ef migrations add`. The command is printed instead. The script also degrades to
printing it on its own when the dotnet-ef tool is not installed, so pass this only when you want to
create the migration later on purpose. On SQLite that is a decision worth making deliberately: a
SQLite data source that names a migrations assembly is MIGRATED at startup rather than created
outright, so until the migration exists the host starts against an empty database.

.PARAMETER Resume
Finish a module an earlier run generated: keep it as it is on disk and run every step after the
generation again.

.PARAMETER KeepShared
Complete a module of which only the .Shared project exists. The rest is generated beside it, no file
of it is changed, and what the solution, the architecture tests and their map already say about it is
left as it is. Refused for any other existing folder.

.EXAMPLE
pwsh build/add-module.ps1 -Name Orders -Aggregate Order -Child Item

.EXAMPLE
pwsh build/add-module.ps1 -Name Products -Aggregate Product -Flat -NoStatus -NoOwner -Title Name

.EXAMPLE
pwsh build/add-module.ps1 -Name Orders -Aggregate Order -EventVerb Placed -SkipMigration

.EXAMPLE
pwsh build/add-module.ps1 -Name Payments -Aggregate Payment -KeepShared

.NOTES
Run with -? for the full option list. Two things this deliberately does not do are listed in the
summary it prints when it finishes.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
    [string] $Name,

    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
    [string] $Aggregate,

    [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
    [string] $Child,

    [switch] $Flat,
    [switch] $NoStatus,
    [switch] $NoOwner,
    [switch] $NoDescription,

    [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
    [string] $Title,

    [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
    [string] $EventVerb,

    [ValidateSet('sqlserver', 'sqlite', 'postgresql')]
    [string] $Database,

    [switch] $SkipMigration,

    [switch] $Resume,

    [switch] $KeepShared
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# PowerShell 7.4 made a native command's non-zero exit honor $ErrorActionPreference. That would turn
# the three deliberate PROBES below (is the template installed, is dotnet-ef here, is this a git
# working tree) into terminating errors, and a probe whose whole job is to answer "no" gracefully
# must not stop the run. Every call that does matter is checked through Invoke-Native instead.
$PSNativeCommandUseErrorActionPreference = $false

$script:Applied = [System.Collections.Generic.List[string]]::new()
$script:Skipped = [System.Collections.Generic.List[string]]::new()

function Write-Step {
    param([string] $Text)
    Write-Host ""
    Write-Host "=== $Text ===" -ForegroundColor Cyan
}

function Write-Applied {
    param([string] $Text)
    Write-Host "  $Text" -ForegroundColor Green
    $script:Applied.Add($Text)
}

function Write-Skipped {
    param([string] $Text)
    Write-Host "  already done: $Text" -ForegroundColor DarkGray
    $script:Skipped.Add($Text)
}

# Native commands do not raise, they set an exit code, and $ErrorActionPreference does not see it.
# Every dotnet call in this script matters, so none of them may fail quietly.
function Invoke-Native {
    param([string] $What, [scriptblock] $Body)

    & $Body
    if ($LASTEXITCODE -ne 0) {
        throw "$What failed with exit code $LASTEXITCODE."
    }
}

# ---- file editing -------------------------------------------------------------------------------
# Anchored text edits throughout, never a parse-and-reserialize round trip. Every file touched here
# was written by the scaffold and is still formatted the way the scaffold wrote it, and an adopter
# reading `git diff` after this run should see the lines that were added and nothing else. A
# round trip through an object model reflows the whole file and buries the four lines that matter.

function Get-TextDocument {
    param([string] $Path)

    $text = Get-Content -Path $Path -Raw
    # Whatever the file already uses. Mixing terminators inside one file is an analyzer error in
    # this solution (IDE0055), so an edit must never introduce a second style.
    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }

    return @{
        Path    = $Path
        Newline = $newline
        Lines   = [System.Collections.Generic.List[string]] ($text -split "`r?`n")
    }
}

function Save-TextDocument {
    param([hashtable] $Document)

    Set-Content -Path $Document.Path -Value ($Document.Lines -join $Document.Newline) -NoNewline
}

# The workhorse for steps 3 to 8. Finds the LAST line matching $Anchor and inserts after it, giving
# every inserted line the anchor's own indentation plus whatever relative indentation it carries.
# Last rather than first so that adding a third module lands beside the second rather than between
# the first and the second, which is where a reader looks for it.
function Add-AfterAnchor {
    param(
        [string] $Path,
        [string] $Anchor,
        [string[]] $Insert,
        [string] $AlreadyApplied,
        [string] $Description,
        [string] $Manual,
        # Overrides the anchor line's own indentation. Needed wherever the anchor is a CONTINUATION
        # line of a multi-line element (Directory.Build.props anchors on the third line of a three
        # line Compile item), where copying its indentation would indent the new element to match
        # the middle of the old one.
        [string] $Indent
    )

    if (-not (Test-Path $Path)) {
        throw "$Description : no file at $Path. Do this by hand instead:`n$Manual"
    }

    $document = Get-TextDocument $Path

    # Idempotence before anchoring: a rerun after a mid-way failure must not double the lines, and
    # the check has to come first because the anchor is still there on a second pass.
    if ($AlreadyApplied -and (($document.Lines -join "`n") -match $AlreadyApplied)) {
        Write-Skipped $Description
        return
    }

    $at = -1
    for ($i = 0; $i -lt $document.Lines.Count; $i++) {
        if ($document.Lines[$i] -match $Anchor) { $at = $i }
    }

    if ($at -lt 0) {
        throw @"
$Description : no line matching /$Anchor/ in $Path.
The scaffold's shape moved, or this file was already reworked by hand, so the edit cannot be placed
safely. Nothing was written. Make it yourself:

$Manual
"@
    }

    # ContainsKey rather than a null test: an unbound [string] parameter arrives as an EMPTY string,
    # not as $null, and empty is a legitimate override (column zero).
    $base = if ($PSBoundParameters.ContainsKey('Indent')) { $Indent } else { [regex]::Match($document.Lines[$at], '^[ \t]*').Value }
    # A blank separator line stays blank: trailing whitespace is an analyzer error here.
    $indented = @($Insert | ForEach-Object { if ($_) { $base + $_ } else { '' } })

    $document.Lines.InsertRange($at + 1, [string[]] $indented)
    Save-TextDocument $document
    Write-Applied $Description
}

# The mirror of Add-AfterAnchor, and it exists for exactly one step: the orchestration host's
# data-source routing. The order of those chained calls is cosmetic, because a data-source call sets
# only its own module's DataSources entry and never the top-level connection string. What decides the
# solution's Default source is the explicit ConnectionStrings__ override the scaffolded AppHost chains
# right after the FIRST module's call, and that has to stay the first module: the outbox is pinned to
# it, and its migrations are the ones scaffolded with the Default-source-only framework tables in them
# (EF refuses to migrate a database whose model has pending changes). Inserting every later module
# ABOVE the existing call keeps the first module's call and that override together at the end of the
# chain, so the Default source's wiring reads as one block.
function Add-BeforeAnchor {
    param(
        [string] $Path,
        [string] $Anchor,
        [string[]] $Insert,
        [string] $AlreadyApplied,
        [string] $Description,
        [string] $Manual
    )

    if (-not (Test-Path $Path)) {
        throw "$Description : no file at $Path. Do this by hand instead:`n$Manual"
    }

    $document = Get-TextDocument $Path

    if ($AlreadyApplied -and (($document.Lines -join "`n") -match $AlreadyApplied)) {
        Write-Skipped $Description
        return
    }

    # FIRST match, not last: inserting above the earliest call is what leaves every earlier module's
    # call after this one, and the very first module's call last of all.
    $at = -1
    for ($i = 0; $i -lt $document.Lines.Count; $i++) {
        if ($document.Lines[$i] -match $Anchor) { $at = $i; break }
    }

    if ($at -lt 0) {
        throw @"
$Description : no line matching /$Anchor/ in $Path.
The scaffold's shape moved, or this file was already reworked by hand, so the edit cannot be placed
safely. Nothing was written. Make it yourself:

$Manual
"@
    }

    $base = [regex]::Match($document.Lines[$at], '^[ \t]*').Value
    $indented = @($Insert | ForEach-Object { if ($_) { $base + $_ } else { '' } })

    $document.Lines.InsertRange($at, [string[]] $indented)
    Save-TextDocument $document
    Write-Applied $Description
}

# ---- appsettings.json ---------------------------------------------------------------------------
# Brace counting rather than a JSON parse. It is safe HERE and only here: this file is generated,
# two levels deep, and none of its string values contain a brace. It is what lets the edits land as
# added lines in an otherwise untouched file.

function Get-JsonObjectRange {
    param([hashtable] $Document, [string] $Key, [switch] $Optional)

# template:begin tenancy
    # TOP-LEVEL keys only. A nested object can carry the same name as a root one, and a per-tenant
    # "DataSources" override under the tenancy section is exactly that case. Rewriting the nested
# template:end tenancy
# template:begin noTenancy
    # TOP-LEVEL keys only. A nested object can carry the same name as a root one (a section that
    # overrides "DataSources" or "ConnectionStrings" for part of the app). Rewriting the nested
# template:end noTenancy
    # object instead of the root one produces a file that is still valid JSON and silently wrong, so
    # the search tracks brace depth and only accepts a match sitting directly in the root object.
    $openPattern = '^\s*"' + [regex]::Escape($Key) + '"\s*:\s*\{'
    $open = -1
    $depth = 0
    for ($i = 0; $i -lt $Document.Lines.Count; $i++) {
        if ($depth -eq 1 -and $Document.Lines[$i] -match $openPattern) { $open = $i; break }
        $depth += ([regex]::Matches($Document.Lines[$i], '\{')).Count
        $depth -= ([regex]::Matches($Document.Lines[$i], '\}')).Count
    }

    if ($open -lt 0) {
        if ($Optional) { return $null }
        throw "appsettings.json has no top-level `"$Key`" section. Add it by hand (see the printed instructions from dotnet new mmca-module)."
    }

    $depth = 0
    for ($i = $open; $i -lt $Document.Lines.Count; $i++) {
        $depth += ([regex]::Matches($Document.Lines[$i], '\{')).Count
        $depth -= ([regex]::Matches($Document.Lines[$i], '\}')).Count
        if ($depth -eq 0) { return @{ Open = $open; Close = $i } }
    }

    throw "appsettings.json's `"$Key`" section is never closed. Fix the file before rerunning."
}

function Get-RootObjectRange {
    param([hashtable] $Document)

    $open = -1
    $close = -1
    for ($i = 0; $i -lt $Document.Lines.Count; $i++) {
        if ($open -lt 0 -and $Document.Lines[$i].Trim() -eq '{') { $open = $i }
        if ($Document.Lines[$i].Trim() -eq '}') { $close = $i }
    }
    if ($open -lt 0 -or $close -le $open) {
        throw "appsettings.json is not a single JSON object. Fix the file before rerunning."
    }
    return @{ Open = $open; Close = $close }
}

# Inserts a member as the LAST one of an object, giving the member that used to be last the comma
# it now needs. JSON has no trailing comma, so an append is always two edits, not one.
function Add-JsonMember {
    param([hashtable] $Document, [hashtable] $Range, [string[]] $Member)

    $previous = $Range.Close - 1
    while ($previous -gt $Range.Open -and -not $Document.Lines[$previous].Trim()) { $previous-- }

    if ($previous -gt $Range.Open) {
        $trimmed = $Document.Lines[$previous].TrimEnd()
        if (-not $trimmed.EndsWith(',')) { $Document.Lines[$previous] = $trimmed + ',' }
    }

    $Document.Lines.InsertRange($Range.Close, [string[]] $Member)
}

function Get-IndentOf {
    param([hashtable] $Document, [int] $Line)
    return [regex]::Match($Document.Lines[$Line], '^[ \t]*').Value
}

# ---- 0. preflight -------------------------------------------------------------------------------
Write-Step 'Preflight'

if ($Resume -and $KeepShared) {
    throw "-Resume and -KeepShared exclude each other: -Resume never generates, and -KeepShared does. Nothing was written."
}

# The template writes the aggregate, the child and the main text property in lower case as variable and
# parameter names, so a name that is a reserved word there gives code that does not compile
# (var event = ...). All reserved words of C#, plus await, which is one inside an async method.
$reservedWords = @(
    'abstract', 'as', 'await', 'base', 'bool', 'break', 'byte', 'case', 'catch', 'char', 'checked', 'class', 'const',
    'continue', 'decimal', 'default', 'delegate', 'do', 'double', 'else', 'enum', 'event', 'explicit', 'extern',
    'false', 'finally', 'fixed', 'float', 'for', 'foreach', 'goto', 'if', 'implicit', 'in', 'int', 'interface',
    'internal', 'is', 'lock', 'long', 'namespace', 'new', 'null', 'object', 'operator', 'out', 'override', 'params',
    'private', 'protected', 'public', 'readonly', 'ref', 'return', 'sbyte', 'sealed', 'short', 'sizeof', 'stackalloc',
    'static', 'string', 'struct', 'switch', 'this', 'throw', 'true', 'try', 'typeof', 'uint', 'ulong', 'unchecked',
    'unsafe', 'ushort', 'using', 'virtual', 'void', 'volatile', 'while')

$variableNames = [ordered]@{ '-Aggregate' = $Aggregate; '-Title' = $Title }
if (-not $Flat) { $variableNames['-Child'] = $Child }
foreach ($parameter in $variableNames.Keys) {
    $value = $variableNames[$parameter]
    if ($value -and $reservedWords -contains $value) {
        throw @"
$parameter $value cannot be generated: the module's code uses that name in lower case as a variable,
and '$($value.ToLowerInvariant())' is a reserved word of C#. Nothing was written. Take another name, for example
$parameter $value$(if ($parameter -eq '-Title') { 'Name' } else { 'Entry' })
"@
    }
}
# The module's own name is a namespace segment, written as typed, and its lower-case form is only ever
# part of a longer name. So only a name typed exactly as the reserved word is a problem.
if ($reservedWords -ccontains $Name) {
    throw "-Name $Name cannot be generated: it becomes a namespace, and '$Name' is a reserved word of C#. Nothing was written. Take another name (module names are plural PascalCase), for example -Name $($Name.Substring(0, 1).ToUpperInvariant() + $Name.Substring(1))Entries"
}

$root = (Get-Location).Path

# The one thing that cannot be discovered from anywhere else. Every path below is relative to the
# solution root, so running from a subfolder would scatter eight projects into it and wire nothing.
# A solution generated with the integration-tests option also holds <App>.Integration.slnx, the
# integration tier kept apart from the main solution. It is not the app's solution: a new module
# reaches it through the API host's own references, so it is never edited here and not counted.
$solutions = @(Get-ChildItem -Path $root -Filter '*.slnx' -File | Where-Object { $_.Name -notlike '*.Integration.slnx' })
if ($solutions.Count -ne 1) {
    throw @"
Found $($solutions.Count) *.slnx files in $root, expected exactly one.
Run this from your solution root:

    cd <the folder holding YourApp.slnx>
    pwsh build/add-module.ps1 -Name $Name -Aggregate $Aggregate
"@
}

$solution = $solutions[0]
# The app's root namespace IS the solution file's name: the scaffold names them together, and every
# project, namespace and assembly below is built from it.
$app = [IO.Path]::GetFileNameWithoutExtension($solution.Name)
$appShort = $app.Split('.')[-1]
$appShortLower = $appShort.ToLowerInvariant()
$nameLower = $Name.ToLowerInvariant()

$modulesRoot = Join-Path $root 'Source/Modules'
if (-not (Test-Path $modulesRoot)) {
    throw "No Source/Modules folder under $root. This does not look like a solution generated by mmca-app."
}

$moduleFolders = @(Get-ChildItem -Path $modulesRoot -Directory | ForEach-Object { $_.Name })

# A solution generated with sign-in (dotnet new mmca-app --sign-in) carries the Identity module. It is
# a module folder like any other, but not one of the app's business modules: it is never the first
# module, and its presence is what says the solution signs people in, so the new module's controller
# requires a signed-in caller (mmca-module --sign-in) instead of being anonymous.
$signInController = Join-Path $modulesRoot "Identity/$app.Identity.API/Controllers/AuthController.cs"
$signIn = ($moduleFolders -contains 'Identity') -and (Test-Path $signInController)
$existingModules = @($moduleFolders | Where-Object { -not $signIn -or $_ -ne 'Identity' })
# A module can exist as its messages alone (only <App>.<Module>.Shared, written because another module
# consumes them). It stores nothing, so it gets no data source and is never taken for the first module.
$databaseModules = @($existingModules | Where-Object {
        (Test-Path (Join-Path $modulesRoot "$_/$app.$_.Infrastructure")) -or
        (Test-Path (Join-Path $root "Source/Hosting/$app.Migrations.*.$_"))
    })
if ($databaseModules.Count -eq 0) {
    throw "Source/Modules holds no business module, so there is no existing module to anchor the wire-up edits on. Add the first module with the mmca-app scaffold, not with this script."
}

# The module that was here first (the one the app was generated with). It owns every anchor this
# script edits beside, and it is the one the outbox gets pinned to in step 10. Folder order cannot
# tell which one it is, so this is a first guess; it is settled from appsettings.json below.
$firstModule = $databaseModules[0]

$hostsRoot = Join-Path $root 'Source/Hosts'
$hostingRoot = Join-Path $root 'Source/Hosting'
$archRoot = Join-Path $root 'Tests/Architecture'

function Find-SingleDirectory {
    param(
        [string] $Parent,
        [string] $Pattern,
        [string] $What,
        # Zero hits is a legitimate answer for a project the solution may simply not have. Only the
        # orchestration project is optional today: a solution scaffolded without one has no
        # orchestrator directory at all, and refusing to run there would make this script useless in
        # exactly the shape it is most useful in.
        [switch] $Optional
    )

    if (-not (Test-Path $Parent)) {
        if ($Optional) { return $null }
        throw "No $Parent folder. Cannot locate the $What project; wire the module up by hand (see the instructions dotnet new mmca-module prints)."
    }
    # Depth one on purpose: the UI host lives one level further down under Hosts/UI, and matching it
    # here would make the web host ambiguous.
    $hits = @(Get-ChildItem -Path $Parent -Directory | Where-Object { $_.Name -like $Pattern })
    if ($Optional -and $hits.Count -eq 0) { return $null }
    if ($hits.Count -ne 1) {
        throw "Found $($hits.Count) directories matching '$Pattern' under $Parent, expected exactly one ($What). Wire the module up by hand."
    }
    return $hits[0].FullName
}

$webHostDir = Find-SingleDirectory -Parent $hostsRoot -Pattern '*.Web' -What 'web API host'
$appHostDir = Find-SingleDirectory -Parent $hostingRoot -Pattern '*AppHost*' -What 'orchestration host' -Optional
$archTestsDir = Find-SingleDirectory -Parent $archRoot -Pattern '*.Architecture.Tests' -What 'architecture-fitness test'

$webHostName = [IO.Path]::GetFileName($webHostDir)
$archTestsName = [IO.Path]::GetFileName($archTestsDir)

$webCsproj = Join-Path $webHostDir "$webHostName.csproj"
$webProgram = Join-Path $webHostDir 'Program.cs'
$webSettings = Join-Path $webHostDir 'appsettings.json'
$appHostProgram = if ($appHostDir) { Join-Path $appHostDir 'Program.cs' } else { $null }
$archCsproj = Join-Path $archTestsDir "$archTestsName.csproj"
$buildProps = Join-Path $root 'Directory.Build.props'

$requiredFiles = @($webCsproj, $webProgram, $webSettings, $archCsproj, $buildProps)
if ($appHostProgram) { $requiredFiles += $appHostProgram }

foreach ($required in $requiredFiles) {
    if (-not (Test-Path $required)) {
        throw "Expected $required. The scaffold's layout moved; wire the module up by hand (dotnet new mmca-module prints every step)."
    }
}

# The map may be its own file or a type inside the test file, depending on how the solution was
# scaffolded and on what the adopter has done since. Look for the file first, then for the type.
$mapCandidates = @(Get-ChildItem -Path $archTestsDir -Recurse -File -Filter '*ArchitectureMap.cs')
if ($mapCandidates.Count -eq 0) {
    $mapCandidates = @(Get-ChildItem -Path $archTestsDir -Recurse -File -Filter '*.cs' |
        Where-Object { (Get-Content $_.FullName -Raw) -match 'ArchitectureMapBase' })
}
if ($mapCandidates.Count -ne 1) {
    throw "Found $($mapCandidates.Count) architecture-map files under $archTestsDir, expected exactly one. Add the five Module(...) lines by hand."
}
$archMap = $mapCandidates[0].FullName

# ---- which engine this solution runs on ----------------------------------------------------------
# Two spellings, because the framework uses two and both are real. The first names the migrations
# project (its folder, its assembly, its namespace) and the provider package; the second names the
# DbContext, the entity-configuration base and every settings key. SQLite and PostgreSQL happen to
# spell them the same, which is precisely why they are carried as two values rather than derived from
# one another: SQL Server does not.
$engineSpellings = @{
    'sqlserver'  = @{ Name = 'SqlServer';  Upper = 'SQLServer' }
    'sqlite'     = @{ Name = 'Sqlite';     Upper = 'Sqlite' }
    'postgresql' = @{ Name = 'PostgreSQL'; Upper = 'PostgreSQL' }
}

# template:begin tenancy
# Read from the top-level ConnectionStrings section rather than from anywhere in the file: a
# per-tenant override further up carries the same key spelling, and a nested hit would answer for a
# template:end tenancy
# template:begin noTenancy
# Read from the top-level ConnectionStrings section rather than from anywhere in the file: a nested
# override can carry the same key spelling, and a nested hit would answer for a
# template:end noTenancy
# section this script does not route. Ordinal comparison, so the shorter key cannot match inside the
# longer one.
$settingsProbe = Get-TextDocument $webSettings
$probeRange = Get-JsonObjectRange -Document $settingsProbe -Key 'ConnectionStrings'
$probeLines = $settingsProbe.Lines[$probeRange.Open..$probeRange.Close]

# The first module, settled from what the solution already says rather than from folder order (any
# module, Identity included, may sort ahead of it): the outbox pin an earlier run of this script
# wrote, else the first module's migrations-assembly pin under ConnectionStrings, which a
# single-module solution still has.
$settledFirst = $null
$outboxProbe = Get-JsonObjectRange -Document $settingsProbe -Key 'Outbox' -Optional
if ($null -ne $outboxProbe) {
    foreach ($line in $settingsProbe.Lines[$outboxProbe.Open..$outboxProbe.Close]) {
        if ($line -match '"DatabaseName"\s*:\s*"([^"]+)"') { $settledFirst = $Matches[1] }
    }
}
if (-not $settledFirst) {
    foreach ($line in $probeLines) {
        if ($line -match '"\w+MigrationsAssembly"\s*:\s*"[^"]*\.([^".]+)"') { $settledFirst = $Matches[1] }
    }
}
if ($settledFirst -and $databaseModules -contains $settledFirst) { $firstModule = $settledFirst }

$detectedEngines = @($engineSpellings.Keys | Sort-Object | Where-Object {
    $key = '"' + $engineSpellings[$_].Upper + 'ConnectionString"'
    @($probeLines | Where-Object { $_.Contains($key) }).Count -gt 0
})

if ($Database) {
    $engineChoice = $Database
} elseif ($detectedEngines.Count -eq 1) {
    $engineChoice = $detectedEngines[0]
} else {
    throw @"
Could not tell which relational engine this solution runs on. The top-level ConnectionStrings
section of $webHostName/appsettings.json names $($detectedEngines.Count) engine connection string
$(if ($detectedEngines) { "($($detectedEngines -join ', '))" } else { '(none)' }), and exactly one is
needed to decide which configuration base the new module's EF configurations inherit and which
provider its migrations project references. Nothing was written.

Say it explicitly and rerun:

    pwsh build/add-module.ps1 -Name $Name -Aggregate $Aggregate -Database sqlserver
    pwsh build/add-module.ps1 -Name $Name -Aggregate $Aggregate -Database sqlite
    pwsh build/add-module.ps1 -Name $Name -Aggregate $Aggregate -Database postgresql
"@
}

$engineName = $engineSpellings[$engineChoice].Name
$engineUpper = $engineSpellings[$engineChoice].Upper
$dbContextName = "${engineUpper}DbContext"
$connectionKey = "${engineUpper}ConnectionString"
$migrationsAssemblyKey = "${engineUpper}MigrationsAssembly"

# Cross-check against what is on disk. The settings file and the migrations projects have to agree:
# adding a Sqlite-shaped module to a solution whose every other migrations project is SQL Server
# leaves a project referencing a provider package the solution does not pin, and an aggregate whose
# configuration inherits a base its host never registered. Neither is a build this script should
# start. An explicit -Database is the adopter saying they know; it warns instead.
$existingMigrationDirs = @(
    if (Test-Path $hostingRoot) {
        Get-ChildItem -Path $hostingRoot -Directory | Where-Object { $_.Name -like "$app.Migrations.*" }
    })
$agreeingMigrationDirs = @($existingMigrationDirs | Where-Object { $_.Name -like "$app.Migrations.$engineName.*" })

if ($existingMigrationDirs.Count -gt 0 -and $agreeingMigrationDirs.Count -eq 0) {
    $mismatch = @"
This solution's settings say $engineChoice, but none of its $($existingMigrationDirs.Count) migrations project(s) is
named for that engine:
  $(($existingMigrationDirs | ForEach-Object { $_.Name }) -join "`n  ")
A module generated for the wrong engine inherits a configuration base and references a provider
package the rest of the solution does not use, so it will not build here.
"@
    if ($Database) {
        Write-Warning $mismatch
    } else {
        throw "$mismatch`nFix the settings file, or say which engine you meant with -Database sqlserver / -Database sqlite / -Database postgresql. Nothing was written."
    }
}

$migrationsProject = "Source/Hosting/$app.Migrations.$engineName.$Name"

if ($Resume -and $existingModules -notcontains $Name) {
    throw @"
There is no Source/Modules/$Name, so there is nothing to resume. Nothing was written.
-Resume finishes a module an earlier run generated; it never generates one. Check the name, or run
without -Resume to add $Name as a new module.
"@
}

$moduleRoot = Join-Path $modulesRoot $Name
$moduleTestsRoot = Join-Path $root "Tests/Modules/$Name"

# Only the messages: the .Shared project is all there is under the module, and it has neither tests nor
# migrations.
$sharedName = "$app.$Name.Shared"
$moduleEntries = @(Get-ChildItem -Path $moduleRoot -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
$onlyShared = $moduleEntries.Count -eq 1 -and
    (Test-Path (Join-Path $moduleRoot "$sharedName/$sharedName.csproj")) -and
    -not (Test-Path $moduleTestsRoot) -and
    -not (Test-Path (Join-Path $root $migrationsProject))

if ($KeepShared -and $moduleFolders -notcontains $Name) {
    throw @"
There is no Source/Modules/$Name, so there is no .Shared project to keep. Nothing was written.
Check the name, or run without -KeepShared to add $Name as a new module.
"@
}

if ($onlyShared -and -not $KeepShared) {
    throw @"
Source/Modules/$Name already exists, and holds only its .Shared project. Nothing was written.
To generate the rest of the module and keep every file that is there, rerun with -KeepShared
(and without -Resume, which never generates).
"@
}

if (-not $Resume -and -not $onlyShared -and $moduleFolders -contains $Name) {
    throw @"
Source/Modules/$Name already exists. Nothing was written.$(if ($KeepShared) { "`n-KeepShared does not apply: there is more than the .Shared project (another folder under it, tests or migrations)." })
Generating over files you may have edited is not a decision this script gets to make for you.

To finish a run that stopped part-way, rerun the same command with -Resume: it keeps the module as
it is on disk, skips the generation, and runs every later step again. Each of those detects its own
work and skips it, so the rerun picks up exactly where the earlier one stopped.

Otherwise pick another name, or, to start this module over, delete these three trees and rerun:
    Source/Modules/$Name
    Tests/Modules/$Name
    $migrationsProject
"@
}

if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw "The dotnet SDK is not on PATH. Install .NET 10 and rerun; every step below shells out to it."
}
Invoke-Native 'dotnet --version' { dotnet --version | Out-Null }

# A dirty tree is not an error: an adopter may well be adding a module on top of other work. It is
# worth saying out loud, because `git diff` right after this run is the fastest way to review (or
# revert) the existing files it is about to touch. Not every generated solution is a git
# repository, and one that is not is not a problem either.
if (Get-Command git -ErrorAction SilentlyContinue) {
    $gitStatus = & git status --porcelain 2>$null
    if ($LASTEXITCODE -eq 0 -and $gitStatus) {
        Write-Warning "Your working tree has uncommitted changes. This script edits existing files; commit or stash first if you want its diff on its own."
    }
}

# An English-only solution (dotnet new mmca-app with the no-spanish option) has no Spanish resource
# anywhere, and a module that brought its own would be the one file in the solution no test checks.
# Detected rather than asked for, like the engine: the tree already says which languages it ships.
$englishOnly = -not (Get-ChildItem -Path (Join-Path $root 'Source') -Recurse -File -Filter '*.es.resx' -ErrorAction SilentlyContinue |
    Select-Object -First 1)

Write-Host "  solution      $($solution.Name)"
Write-Host "  app namespace $app (short name $appShort)"
Write-Host "  engine        $engineChoice $(if ($Database) { '(you passed -Database)' } else { "(read from $webHostName/appsettings.json)" })"
Write-Host "  existing      $($existingModules -join ', ')"
Write-Host "  first module  $firstModule (the Default source; the outbox is pinned to it)"
Write-Host "  $(if ($Resume) { 'resuming     ' } else { 'adding       ' }) $Name (aggregate $Aggregate)"
Write-Host "  languages     $(if ($englishOnly) { 'English only (no Spanish resource under Source/)' } else { 'English and Spanish' })"
# template:begin noTenancy
Write-Host "  tenancy       none: the solution was generated with --no-tenancy, and so is this module"
# template:end noTenancy
Write-Host "  sign-in       $(if ($signIn) { 'yes (Source/Modules/Identity): the controller requires a signed-in caller' } else { 'no: the controller is anonymous' })"
Write-Host "  web host      $webHostName"
Write-Host "  app host      $(if ($appHostDir) { [IO.Path]::GetFileName($appHostDir) } else { 'none (this solution has no orchestration project)' })"
Write-Host "  arch tests    $archTestsName"
Write-Host "  arch map      $([IO.Path]::GetFileName($archMap))"

# ---- 1. generate --------------------------------------------------------------------------------
Write-Step "Generate module $Name"

# Nothing is generated under -Resume, so the pack is not needed for it.
$templateList = if ($Resume) { 'mmca-module' } else { & dotnet new list mmca-module 2>&1 | Out-String }
if ($templateList -notmatch 'mmca-module') {
    throw @"
The mmca-module template is not installed, so there is nothing to generate. Install the pack:

    dotnet new install MMCA.Templates
"@
}

# The engine goes first and always, not only when it is the non-default one: this script's whole
# claim is that the module it generates matches the solution it lands in, and a flag that is only
# sometimes passed makes that claim depend on the template's default staying what it is today.
$templateArgs = @('-n', $Name, '--app', $app, '--aggregate', $Aggregate, '--database', $engineChoice)
if ($Child) { $templateArgs += @('--child', $Child) }
if ($Title) { $templateArgs += @('--title', $Title) }
if ($EventVerb) { $templateArgs += @('--event-verb', $EventVerb) }
if ($Flat) { $templateArgs += '--flat' }
if ($NoStatus) { $templateArgs += '--no-status' }
if ($NoOwner) { $templateArgs += '--no-owner' }
if ($NoDescription) { $templateArgs += '--no-description' }
if ($englishOnly) { $templateArgs += '--no-spanish' }
if ($signIn) { $templateArgs += '--sign-in' }
# template:begin noTenancy
# This solution was generated without tenancy, and this copy of the script exists only in such a
# solution, so every module it adds is generated the same way: no tenancy marker on its entities.
$templateArgs += '--no-tenancy'
# template:end noTenancy

if ($Resume) {
    # The module on disk is the adopter's by now: nothing under it is generated again, and the shape
    # flags of this run are not applied to it. Every step below reads what is there.
    Write-Skipped "Source/Modules/$Name is kept as it is on disk (-Resume)"
} elseif ($KeepShared) {
    # dotnet new refuses to run over an existing file, or replaces it, so the module is generated into a
    # folder of its own and only the files this solution does not have are copied over.
    $generatedRoot = Join-Path ([IO.Path]::GetTempPath()) "add-module-$([guid]::NewGuid().ToString('N'))"
    $different = @()
    try {
        Write-Host "  dotnet new mmca-module $($templateArgs -join ' ') (beside the kept $sharedName)"
        Invoke-Native 'dotnet new mmca-module' { dotnet new mmca-module @templateArgs --output $generatedRoot | Out-Null }

        foreach ($file in @(Get-ChildItem -Path $generatedRoot -Recurse -File -Force)) {
            $relative = [IO.Path]::GetRelativePath($generatedRoot, $file.FullName)
            $target = Join-Path $root $relative
            if (-not (Test-Path $target)) {
                New-Item -ItemType Directory -Path (Split-Path $target) -Force | Out-Null
                Copy-Item -Path $file.FullName -Destination $target
                continue
            }

            # The kept file wins. What the generated one says beyond it is named below, because the rest
            # of the module was written against it (a package reference, an identifier alias).
            $keptLines = @(Get-Content $target | ForEach-Object { $_.Trim() })
            $missing = @(Get-Content $file.FullName | ForEach-Object { $_.Trim() } |
                    Where-Object { $_ -and $_ -notmatch '^(//|<!--)' -and $keptLines -cnotcontains $_ })
            if ($missing) { $different += "$relative does not hold:`n      $($missing -join "`n      ")" }
        }
    } finally {
        if (Test-Path $generatedRoot) { Remove-Item -Path $generatedRoot -Recurse -Force }
    }
    Write-Applied "generated the rest of Source/Modules/$Name, Tests/Modules/$Name and $migrationsProject; every file of $sharedName is kept"
    if ($different) {
        Write-Warning "Kept as they are, though the template writes more into them. Add what the build asks for:`n  $($different -join "`n  ")"
    }
} else {
    Write-Host "  dotnet new mmca-module $($templateArgs -join ' ')"
    Write-Host "  (the template prints the wire-up steps it cannot perform; this script performs them, so that list is FYI)" -ForegroundColor DarkGray
    Invoke-Native 'dotnet new mmca-module' { dotnet new mmca-module @templateArgs }

    if (-not (Test-Path $moduleRoot)) {
        throw "dotnet new mmca-module reported success but produced no Source/Modules/$Name. Nothing was wired."
    }
    Write-Applied "generated Source/Modules/$Name, Tests/Modules/$Name and $migrationsProject"
}

# ---- 2. solution --------------------------------------------------------------------------------
Write-Step 'Add the projects to the solution'

# Get-ChildItem rather than a shell glob: PowerShell hands an unexpanded '*' straight to dotnet,
# which then reports "the file does not exist" for a path that plainly does.
$newProjects = @(
    Get-ChildItem -Path $moduleRoot -Recurse -File -Filter '*.csproj'
    Get-ChildItem -Path $moduleTestsRoot -Recurse -File -Filter '*.csproj'
    Get-ChildItem -Path (Join-Path $root $migrationsProject) -Recurse -File -Filter '*.csproj'
) | ForEach-Object { $_.FullName }

# Five layers, two test projects, one migrations project. A different count means the template
# generated a shape this script does not know how to wire, and adding a partial set to the solution
# is worse than stopping.
if ($newProjects.Count -ne 8) {
    throw "Expected 8 generated projects for $Name, found $($newProjects.Count):`n  $($newProjects -join "`n  ")"
}

# Project by project, because a kept .Shared project is usually listed already.
$solutionText = Get-Content $solution.FullName -Raw
$missingProjects = @($newProjects | Where-Object { $solutionText -notmatch ('[\\/]' + [regex]::Escape([IO.Path]::GetFileName($_)) + '"') })
if ($missingProjects.Count -eq 0) {
    Write-Skipped "$($solution.Name) already lists the $Name projects"
} else {
    # --include-references false: since the .NET 10 SDK, `dotnet sln add` also adds every project
    # the named ones reference, and that is on by default. All eight projects are named here, so
    # there is nothing for it to find inside the app, and in an app that builds the framework from
    # source (local.props) the references lead out to ../MMCA.Common: the framework's own projects
    # would be pulled into this solution, and the add then fails on a filename it already placed.
    Invoke-Native 'dotnet sln add' { dotnet sln $solution.FullName add --include-references false @missingProjects | Out-Null }
    Write-Applied "added $($missingProjects.Count) projects to $($solution.Name)"
}

# ---- 3. web host project references -------------------------------------------------------------
Write-Step 'Web host project references'

# Both are needed and for different reasons: the API reference is what makes the module's
# controllers and its error resources resolve in the host, and the migrations reference is what puts
# the module's migrations assembly in the host's output so EF can find it at startup.
Add-AfterAnchor `
    -Path $webCsproj `
    -Anchor '<ProjectReference\s+Include="[^"]*[\\/]Modules[\\/][^"]*\.API\.csproj"' `
    -Insert @(
        "<ProjectReference Include=`"..\..\Hosting\$app.Migrations.$engineName.$Name\$app.Migrations.$engineName.$Name.csproj`" />"
        "<ProjectReference Include=`"..\..\Modules\$Name\$app.$Name.API\$app.$Name.API.csproj`" />"
    ) `
    -AlreadyApplied ([regex]::Escape("$app.$Name.API.csproj")) `
    -Description "$webHostName.csproj references $app.$Name.API and its migrations project" `
    -Manual "Add to $webHostName.csproj, in the ItemGroup that already holds the ProjectReference elements:`n    <ProjectReference Include=`"..\..\Hosting\$app.Migrations.$engineName.$Name\$app.Migrations.$engineName.$Name.csproj`" />`n    <ProjectReference Include=`"..\..\Modules\$Name\$app.$Name.API\$app.$Name.API.csproj`" />"

# ---- 4. architecture-test project references ----------------------------------------------------
Write-Step 'Architecture-test project references'

# All five layers, because the map added in step 6 names a type from each one and a type reference
# needs the assembly on the compile line. A layer already referenced (a kept .Shared project) is left out.
$archCsprojText = Get-Content $archCsproj -Raw
$layerRefs = @('Domain', 'Application', 'Infrastructure', 'Shared', 'API' |
        Where-Object { $archCsprojText -notmatch ('[\\/]' + [regex]::Escape("$app.$Name.$_.csproj") + '"') } |
        ForEach-Object { "<ProjectReference Include=`"..\..\..\Source\Modules\$Name\$app.$Name.$_\$app.$Name.$_.csproj`" />" })

Add-AfterAnchor `
    -Path $archCsproj `
    -Anchor '<ProjectReference\s+Include="[^"]*[\\/]Modules[\\/]' `
    -Insert $layerRefs `
    -AlreadyApplied ([regex]::Escape("$app.$Name.Domain.csproj")) `
    -Description "$archTestsName.csproj references all five $Name layers" `
    -Manual "Add to $archTestsName.csproj:`n    $($layerRefs -join "`n    ")"

# ---- 5. identifier alias ------------------------------------------------------------------------
Write-Step 'Identifier-alias link'

# The alias file declares `global using <Aggregate>IdentifierType = int;`. It lives in the module's
# Shared project and is LINKED into every other project in the solution, which is what makes the
# alias mean the same thing in the domain, the handlers and the controller. Without this block the
# alias is visible only inside the project that declares it, and the module does not compile.
# Because the file reaches every project, including the OTHER modules' ones, it aliases primitives
# only: the strongly typed child identifier gets no alias, and the generated code names the wrapper
# type directly. An alias to a module's own type would break the first module's build here.
$aliasFile = "$app.$Name.GlobalUsings.IdentifierType.cs"
$aliasPath = Join-Path $moduleRoot "$app.$Name.Shared/$aliasFile"

if (-not (Test-Path $aliasPath)) {
    Write-Skipped "no $aliasFile in the generated module, so there is no alias to link"
} else {
    # The anchor is the LAST line of a three line element, so its indentation is the continuation
    # indentation. The new element needs the indentation of the FIRST line instead.
    $aliasIndent = ([regex]::Match((Get-Content $buildProps -Raw), '(?m)^([ \t]*)<Compile Include="\$\(MSBuildThisFileDirectory\)')).Groups[1].Value
    if (-not $aliasIndent) { $aliasIndent = '    ' }

    Add-AfterAnchor `
        -Path $buildProps `
        -Indent $aliasIndent `
        -Anchor "Condition=`"'\`$\(MSBuildProjectName\)' != '[^']*\.Shared'`"\s*/>" `
        -Insert @(
            "<Compile Include=`"`$(MSBuildThisFileDirectory)Source\Modules\$Name\$app.$Name.Shared\$aliasFile`""
            "         Link=`"GlobalUsings\$aliasFile`""
            "         Condition=`"'`$(MSBuildProjectName)' != '$app.$Name.Shared'`" />"
        ) `
        -AlreadyApplied ([regex]::Escape($aliasFile)) `
        -Description "Directory.Build.props links $aliasFile into every project" `
        -Manual "Add to Directory.Build.props, beside the existing <Compile Include ... Link ...> block and inside the same ItemGroup (its condition keeps the aliases out of the orchestration project and the template pack, which use none):`n    <Compile Include=`"`$(MSBuildThisFileDirectory)Source\Modules\$Name\$app.$Name.Shared\$aliasFile`"`n             Link=`"GlobalUsings\$aliasFile`"`n             Condition=`"'`$(MSBuildProjectName)' != '$app.$Name.Shared'`" />"
}

# ---- 6. architecture map ------------------------------------------------------------------------
Write-Step 'Architecture map'

# A module missing from the map is not a failing test, it is a SILENTLY unenforced one: the layering
# and module-isolation rules iterate the map, so an unregistered assembly is simply never checked.
$mapLines = @(
    ''
    "// $Name module"
    "Module(`"$Name`", Layer.Domain, typeof($app.$Name.Domain.$Name.$Aggregate).Assembly),"
    "Module(`"$Name`", Layer.Application, typeof($app.$Name.Application.ClassReference).Assembly),"
    "Module(`"$Name`", Layer.Infrastructure, typeof($app.$Name.Infrastructure.AssemblyReference).Assembly),"
    "Module(`"$Name`", Layer.Shared, typeof($app.$Name.Shared.$Name.${Aggregate}DTO).Assembly),"
    "Module(`"$Name`", Layer.Api, typeof($app.$Name.API.Controllers.${Name}Controller).Assembly),"
)

# A module that existed as its messages alone is in the map with its Shared layer, named by a type of its
# own. That line stays, and the four others join the map.
if ((Get-Content $archMap -Raw) -match "Module\(\s*`"$Name`",\s*Layer\.Shared,") {
    $mapLines = @($mapLines | Where-Object { $_ -notmatch 'Layer\.Shared,' })
    $mapLines[1] = "// $Name module, beside its Shared layer registered on its own"
}

Add-AfterAnchor `
    -Path $archMap `
    -Anchor 'Module\("[^"]+",\s*Layer\.Api,' `
    -Insert $mapLines `
    -AlreadyApplied "Module\(\s*`"$Name`",\s*Layer\.Domain," `
    -Description "$([IO.Path]::GetFileName($archMap)) registers the five $Name layer assemblies" `
    -Manual "Add to $([IO.Path]::GetFileName($archMap)), inside the layer list:`n        $(($mapLines | Where-Object { $_ }) -join "`n        ")"

# ---- 6b. the design-time factories compared with the host's settings -------------------------------
Write-Step 'Design-time factory check'

# The module's design-time factory sets the same framework-table flags by hand as every other one, and
# the solution's test compares only the migrations projects it is told about: one left out drifts from
# the host's settings unnoticed until its database is migrated. The test loads the project's build
# output, so the project joins the build order too. Skipped rather than fatal when the class is not
# there: an older scaffold has the check written out for its first module, with no list to join.
$factoryTests = @(Get-ChildItem -Path $archTestsDir -Recurse -File -Filter '*.cs' |
    Where-Object { (Get-Content $_.FullName -Raw) -match ':\s*DesignTimeFactoryHostSettingsTestsBase\b' })

if ($factoryTests.Count -ne 1) {
    Write-Skipped "no single class under $archTestsName derives DesignTimeFactoryHostSettingsTestsBase (found $($factoryTests.Count)); no list to join"
} else {
    $migrationsName = "$app.Migrations.$engineName.$Name"
    $migrationsRef = "<ProjectReference Include=`"..\..\..\Source\Hosting\$migrationsName\$migrationsName.csproj`" ReferenceOutputAssembly=`"false`" />"
    $migrationsPair = "(`"$migrationsProject`", ApiHost),"

    Add-AfterAnchor `
        -Path $archCsproj `
        -Anchor '<ProjectReference\s+Include="[^"]*[\\/]Hosting[\\/][^"]*\.Migrations\.[^"]*"\s+ReferenceOutputAssembly="false"' `
        -Insert @($migrationsRef) `
        -AlreadyApplied ([regex]::Escape("$migrationsName.csproj")) `
        -Description "$archTestsName.csproj builds $migrationsName first" `
        -Manual "Add to $archTestsName.csproj:`n    $migrationsRef"

    Add-AfterAnchor `
        -Path $factoryTests[0].FullName `
        -Anchor '^\s*\("Source/Hosting/[^"]+",\s*ApiHost\),' `
        -Insert @($migrationsPair) `
        -AlreadyApplied ([regex]::Escape("`"$migrationsProject`"")) `
        -Description "$($factoryTests[0].Name) compares $migrationsName with the web host's settings" `
        -Manual "Add to MigrationsProjects in $($factoryTests[0].Name), with the web host's folder as the second value:`n        $migrationsPair"
}

# ---- 7. host registrations ----------------------------------------------------------------------
Write-Step 'Host registrations'

# The host names the assemblies discovery scans, so a new module's assembly has to join that list:
# an assembly no code path has touched yet is not loaded, and would be silently absent from any
# ambient scan. Without this line the module compiles, ships, and registers nothing.
Add-AfterAnchor `
    -Path $webProgram `
    -Anchor '^\s*using\s+[^;]*\.API;' `
    -Insert @("using $app.$Name.API;") `
    -AlreadyApplied ([regex]::Escape("using $app.$Name.API;")) `
    -Description "Program.cs imports $app.$Name.API" `
    -Manual "Add `"using $app.$Name.API;`" to the top of $webHostName/Program.cs."

Add-AfterAnchor `
    -Path $webProgram `
    -Anchor '^\s*typeof\([A-Za-z0-9_.]+Module\)\.Assembly,' `
    -Insert @("typeof(${Name}Module).Assembly,") `
    -AlreadyApplied ([regex]::Escape("typeof(${Name}Module).Assembly,")) `
    -Description "Program.cs adds ${Name}Module's assembly to module discovery" `
    -Manual "Add `"typeof(${Name}Module).Assembly,`" to the assembly list passed to AddModuleHost in $webHostName/Program.cs."

# The second registration the host owns: the module's error-code translations reach the edge
# localizer, which is what turns a domain error code into a localized ProblemDetails message.
Add-AfterAnchor `
    -Path $webProgram `
    -Anchor '^using\s+[^;]*\.API\.Resources;' `
    -Insert @("using $app.$Name.API.Resources;") `
    -AlreadyApplied ([regex]::Escape("using $app.$Name.API.Resources;")) `
    -Description "Program.cs imports $app.$Name.API.Resources" `
    -Manual "Add `"using $app.$Name.API.Resources;`" to the top of $webHostName/Program.cs."

Add-AfterAnchor `
    -Path $webProgram `
    -Anchor '^\s*services\.AddErrorResources<' `
    -Insert @("services.AddErrorResources<${Name}ErrorResources>();") `
    -AlreadyApplied ([regex]::Escape("AddErrorResources<${Name}ErrorResources>")) `
    -Description "Program.cs calls AddErrorResources<${Name}ErrorResources>()" `
    -Manual "Add `"services.AddErrorResources<${Name}ErrorResources>();`" beside the existing AddErrorResources call in $webHostName/Program.cs."

# The third: the module's Shared assembly joins the strongly typed identifier list (ADR-115). The
# generated child identifier is a wrapper struct, and without its assembly in that list EF has no
# converter for the wrapped key and MVC cannot bind it from a route. A module generated with -Flat
# declares no wrapper, and the line is harmless then.
$identifierLine = "typeof($app.$Name.Shared.$Name.${Aggregate}DTO).Assembly,"

Add-AfterAnchor `
    -Path $webProgram `
    -Anchor '^\s*typeof\([A-Za-z0-9_.]+DTO\)\.Assembly,' `
    -Insert @($identifierLine) `
    -AlreadyApplied ('typeof\(' + [regex]::Escape("$app.$Name.Shared.") + '[A-Za-z0-9_.]+\)\.Assembly,') `
    -Description "Program.cs adds the $Name Shared assembly to AddStronglyTypedIds" `
    -Manual "Add `"$identifierLine`" to the assembly list passed to AddStronglyTypedIds in $webHostName/Program.cs."

# ---- 8. the frozen integration-event wire contract -----------------------------------------------
Write-Step 'Integration-event wire contract'

# The new module ships a creation integration event, and the solution's contract test compares the
# LIVE set of events against a committed literal. A new event that is not in that literal is a
# failing test in a file the adopter did not write, on their next test run, so the literal moves with
# the module. Skipped rather than fatal when the class is not there: an adopter is free to delete it.
$contractFiles = @(Get-ChildItem -Path $archTestsDir -Recurse -File -Filter '*.cs' |
    Where-Object { (Get-Content $_.FullName -Raw) -match 'IntegrationEventContractTestsBase' })

if ($contractFiles.Count -ne 1) {
    Write-Skipped "no single IntegrationEventContractTests class under $archTestsName (found $($contractFiles.Count)); nothing to freeze"
} else {
    # The event's own members, in the shape the base prints them. The identifier is always there; the
    # owning user is the one member a shape flag removes, and the base compares members as a set, so
    # the order here only has to be readable.
    $contractMembers = @()
    if (-not $NoOwner) { $contractMembers += 'RequesterUserId:Int32' }
    $contractMembers += "${Aggregate}Id:Int32"

    # Entries are keyed on the event's [EventName] wire identity (<Module>.<Aggregate><Verb>.v1),
    # the same value the module's event declares, not on its CLR type name.
    $verb = if ($EventVerb) { $EventVerb } else { 'Opened' }
    $eventKey = "$Name.$Aggregate$verb.v1"
    $contractLine = "`"$eventKey { $($contractMembers -join ', ') }`","

    Add-AfterAnchor `
        -Path $contractFiles[0].FullName `
        -Anchor '\.v[0-9]+ \{[^}]*\}",$' `
        -Insert @($contractLine) `
        -AlreadyApplied ([regex]::Escape("`"$eventKey {")) `
        -Description "$($contractFiles[0].Name) freezes $Aggregate${verb}IntegrationEvent" `
        -Manual "Add to ExpectedContract in $($contractFiles[0].Name):`n        $contractLine"
}

# ---- 8b. the broker's consumer declarations ------------------------------------------------------
Write-Step 'Broker consumer declarations'

# In a solution generated with the broker option the web host declares, in Hosting/BrokerConsumers.cs,
# every integration event it consumes, and over a broker it receives ONLY those: an event a handler of
# the new module handles but the file leaves out is published to a topic nobody reads, with no error.
# So each event a handler of the module handles joins the file, with the using for its namespace (the
# event may be another module's). A solution without that file runs its events in-process and has
# nothing to declare. Each line is skipped when it is already there, so a rerun adds nothing twice.
$brokerConsumers = Join-Path $webHostDir 'Hosting/BrokerConsumers.cs'

if (-not (Test-Path $brokerConsumers)) {
    Write-Skipped "this solution runs its integration events in-process (no Hosting/BrokerConsumers.cs in $webHostName); nothing to declare"
} else {
    $consumerFile = [IO.Path]::GetFileName($brokerConsumers)
    $moduleCode = @(Get-ChildItem -Path $moduleRoot -Recurse -File -Filter '*.cs' | Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' })
    $handledEvents = @($moduleCode | ForEach-Object {
            foreach ($match in [regex]::Matches((Get-Content $_.FullName -Raw), 'IIntegrationEventHandler<\s*(?:\w+\.)*(\w+)\s*>')) { $match.Groups[1].Value }
        } | Sort-Object -Unique)

    $receiver = [regex]::Match((Get-Content $brokerConsumers -Raw), 'static\s+void\s+Register\(\s*IBrokerConsumerBuilder\s+(\w+)\s*\)')
    if ($handledEvents -and -not $receiver.Success) {
        throw @"
$consumerFile declares no static void Register(IBrokerConsumerBuilder ...), so the consumers of module $Name cannot be placed.
Declare one line per event in the method the web host hands to AddBrokerMessaging:
        $(($handledEvents | ForEach-Object { "consumers.RegisterIntegrationEventConsumer<$_>();" }) -join "`n        ")
"@
    }
    if (-not $handledEvents) {
        Write-Skipped "module $Name handles no integration event; nothing to declare in $consumerFile"
    }

    $allModuleCode = @(Get-ChildItem -Path $modulesRoot -Recurse -File -Filter '*.cs' | Where-Object { $_.FullName -notmatch '[\\/](bin|obj)[\\/]' })
    foreach ($event in $handledEvents) {
        $registration = "$($receiver.Groups[1].Value).RegisterIntegrationEventConsumer<$event>();"
        $manual = "Add to $consumerFile, in Register:`n        $registration`nand a using for the namespace that declares $event."

        # The namespace that declares the event, read from its declaring file under Source/Modules.
        $declaring = @($allModuleCode | Where-Object { (Get-Content $_.FullName -Raw) -match "\b(class|record|struct)\s+(class\s+|struct\s+)?$([regex]::Escape($event))\b" })
        if ($declaring.Count -ne 1) {
            throw "$consumerFile : found $($declaring.Count) declaration(s) of $event under Source/Modules, expected 1. Nothing was written for it. $manual"
        }
        $namespace = [regex]::Match((Get-Content $declaring[0].FullName -Raw), '(?m)^namespace\s+([\w.]+)\s*;')
        if (-not $namespace.Success) {
            throw "$consumerFile : $($declaring[0].Name) declares $event in no file-scoped namespace. Nothing was written for it. $manual"
        }

        # The using, in the place alphabetical order gives it (SA1210 is an error here): before the
        # first using that sorts after it, System ones aside, or after the last one.
        $document = Get-TextDocument $brokerConsumers
        $using = "using $($namespace.Groups[1].Value);"
        if (($document.Lines -join "`n") -match "(?m)^$([regex]::Escape($using))$") {
            Write-Skipped "$consumerFile imports $($namespace.Groups[1].Value)"
        } else {
            $usings = @(for ($i = 0; $i -lt $document.Lines.Count; $i++) { if ($document.Lines[$i] -match '^using\s+([\w.]+);$') { @{ Line = $i; Name = $Matches[1] } } })
            if (-not $usings) { throw "$consumerFile has no using directive to place the new one beside. $manual" }
            $after = @($usings | Where-Object { $_.Name -notmatch '^System(\.|$)' -and [string]::Compare($_.Name, $namespace.Groups[1].Value, [StringComparison]::OrdinalIgnoreCase) -gt 0 })
            $at = if ($after) { $after[0].Line } else { $usings[-1].Line + 1 }
            $document.Lines.Insert($at, $using)
            Save-TextDocument $document
            Write-Applied "$consumerFile imports $($namespace.Groups[1].Value)"
        }

        Add-AfterAnchor `
            -Path $brokerConsumers `
            -Anchor '^\s*\w+\.RegisterIntegrationEventConsumer<' `
            -Insert @($registration) `
            -AlreadyApplied ('RegisterIntegrationEventConsumer<\s*(\w+\.)*' + [regex]::Escape($event) + '\s*>') `
            -Description "$consumerFile declares the consumer of $event" `
            -Manual $manual
    }
}

# ---- 9. the orchestration host: the module's own database ----------------------------------------
Write-Step 'Orchestration host database resource'

# One database per module, not one per solution. Each module database carries its own outbox and
# inbox tables, so two modules migrated into one database collide on them, and per-module databases
# are what keeps extracting a module into its own service a hosting change rather than a rewrite.
#
# The shape of that declaration is where the two engines genuinely differ rather than merely spell
# things differently. A server database is a RESOURCE the orchestrator creates and the host waits
# for, so it takes two edits: declare it, then route it. A SQLite database is a file the provider
# opens in process, so there is no resource, nothing to wait for, and one edit: the routing call
# carries the path itself.
$moduleDbFile = "${appShortLower}_$nameLower.db"

if (-not $appHostProgram) {
    Write-Skipped 'this solution has no orchestration project, so there is nothing to declare here (the DataSources entry below is what routes the module)'
} elseif ($engineChoice -eq 'sqlite') {
    Add-BeforeAnchor `
        -Path $appHostProgram `
        -Anchor '\.WithSqliteDataSource\(' `
        -Insert @(".WithSqliteDataSource(`"$Name`", Path.Combine(builder.AppHostDirectory, `"$moduleDbFile`"))") `
        -AlreadyApplied ([regex]::Escape("WithSqliteDataSource(`"$Name`"")) `
        -Description "the orchestration host routes the $Name data source to its own database file" `
        -Manual "Chain onto the web project in the orchestration host's Program.cs, above the existing call (the order is cosmetic; leave the top-level ConnectionStrings__ override on the first module, which has to stay the Default source):`n    .WithSqliteDataSource(`"$Name`", Path.Combine(builder.AppHostDirectory, `"$moduleDbFile`"))"
} else {
    # Which variable the server resource is held in is the scaffold's choice, not this script's, and
    # it differs per engine (sql for SQL Server, postgres for PostgreSQL). Read it off the existing
    # AddDatabase call rather than assuming either spelling, so a solution whose AppHost was renamed
    # by hand still gets a line that compiles. No match falls back to the SQL Server spelling, which
    # is what the -Manual text below then tells the adopter to fix.
    $serverVar = 'sql'
    $serverVarMatch = [regex]::Match(
        (Get-Content $appHostProgram -Raw),
        '(?m)^\s*var\s+\w+\s*=\s*(?<server>\w+)\.AddDatabase\(')
    if ($serverVarMatch.Success) { $serverVar = $serverVarMatch.Groups['server'].Value }

    $dataSourceCall = "With${engineUpper}DataSource"

    Add-AfterAnchor `
        -Path $appHostProgram `
        -Anchor '^\s*var\s+\w+\s*=\s*\w+\.AddDatabase\(' `
        -Insert @("var ${nameLower}Db = $serverVar.AddDatabase(`"$appShortLower-$nameLower`", `"${appShort}_$Name`");") `
        -AlreadyApplied ([regex]::Escape("${nameLower}Db = $serverVar.AddDatabase(")) `
        -Description "the orchestration host declares the $Name database" `
        -Manual "Add to the orchestration host's Program.cs, beside the existing AddDatabase call:`n    var ${nameLower}Db = $serverVar.AddDatabase(`"$appShortLower-$nameLower`", `"${appShort}_$Name`");"

    # Chained onto the web project builder, so it is inserted WITHOUT a terminator: the statement it
    # joins ends further down the chain. Above the existing call rather than below it, so the first
    # module's call and its top-level override stay together at the end (see Add-BeforeAnchor).
    Add-BeforeAnchor `
        -Path $appHostProgram `
        -Anchor ([regex]::Escape(".$dataSourceCall(")) `
        -Insert @(".$dataSourceCall(${nameLower}Db, `"$Name`")") `
        -AlreadyApplied ([regex]::Escape("$dataSourceCall(${nameLower}Db")) `
        -Description "the orchestration host routes the $Name data source to the web host" `
        -Manual "Chain onto the web project in the orchestration host's Program.cs, above the existing call (the order is cosmetic; leave the top-level ConnectionStrings__ override on the first module, which has to stay the Default source):`n    .$dataSourceCall(${nameLower}Db, `"$Name`")"
}

# ---- 10. web host configuration ------------------------------------------------------------------
Write-Step 'Web host appsettings.json'

# The first-run normalization. A single-module solution needs no DataSources section at all: one
# module means one database and the top-level connection string is it. The second module is what
# makes routing real, so this section adds an entry for EVERY module, the one that was already here
# included, and pins the outbox explicitly.
$settings = Get-TextDocument $webSettings

$modulesRange = Get-JsonObjectRange -Document $settings -Key 'Modules'
$moduleIndent = (Get-IndentOf -Document $settings -Line $modulesRange.Open) + '  '

if (($settings.Lines -join "`n") -match ('"' + [regex]::Escape($Name) + '"\s*:\s*\{\s*"Enabled"')) {
    Write-Skipped "appsettings.json already enables $Name"
} else {
    Add-JsonMember -Document $settings -Range $modulesRange -Member @("$moduleIndent`"$Name`": { `"Enabled`": true }")
    Write-Applied "appsettings.json enables $Name under Modules"
}

# The top-level connection string stays (it is the Default fallback that startup validation and the
# health checks use) but its migrations-assembly pin must GO. From here on every module, the first
# included, names its migrations assembly on its own DataSources entry, and an entry whose connection
# equals the top-level one collapses onto the Default source and contributes that assembly. A second
# declaration at top level then has to agree with whichever entry collapses there: today that is the
# first module (the AppHost pins the top-level connection to it), but the day the top-level connection
# names another module's database, startup fails with a conflicting-value error. One declaration per
# module, on its own entry, cannot drift that way. That holds for both engines alike.
$connectionRange = Get-JsonObjectRange -Document $settings -Key 'ConnectionStrings'
$connectionLine = $null
$pinLine = -1
for ($i = $connectionRange.Open + 1; $i -lt $connectionRange.Close; $i++) {
    if ($settings.Lines[$i] -match ('"' + $migrationsAssemblyKey + '"')) { $pinLine = $i }
    if ($settings.Lines[$i] -match ('"' + $connectionKey + '"\s*:\s*"([^"]*)"')) {
        $connectionLine = $Matches[1]
    }
}

if (-not $connectionLine) {
    throw "appsettings.json has no top-level $connectionKey, which is the $engineChoice connection this solution was detected as running on. Add the DataSources section by hand (dotnet new mmca-module prints the shape)."
}

if ($pinLine -lt 0) {
    Write-Skipped "appsettings.json has no top-level $migrationsAssemblyKey pin"
} else {
    $settings.Lines.RemoveAt($pinLine)
    # Whatever is now last in ConnectionStrings must lose the comma it carried as a non-last member.
    $last = $connectionRange.Close - 2
    while ($last -gt $connectionRange.Open -and -not $settings.Lines[$last].Trim()) { $last-- }
    $settings.Lines[$last] = $settings.Lines[$last].TrimEnd().TrimEnd(',')
    Write-Applied "appsettings.json drops the top-level $migrationsAssemblyKey pin"
}

# Each module's connection string is the existing one with only its database NAMED differently, so an
# adopter who already pointed the default at a real server (or at a directory of their own) keeps
# every other part of it for every module. Which part names the database is the engine's one real
# difference here: a server connection carries Database=, a file connection carries Data Source=.
function New-DataSourceLines {
    param([string] $Module, [string] $Indent)

    $connection = if ($engineChoice -eq 'sqlite') {
        [regex]::Replace($connectionLine, '(?i)(Data Source=)[^;]*', "`${1}${appShortLower}_$($Module.ToLowerInvariant()).db")
    } else {
        [regex]::Replace($connectionLine, '(?i)(Database=)[^;]*', "`${1}${appShort}_$Module")
    }

    return @(
        "$Indent`"$Module`": {"
        "$Indent  `"$connectionKey`": `"$connection`","
        "$Indent  `"$migrationsAssemblyKey`": `"$app.Migrations.$engineName.$Module`""
        "$Indent}"
    )
}

$rootRange = Get-RootObjectRange -Document $settings
$rootIndent = (Get-IndentOf -Document $settings -Line ($rootRange.Open + 1))
$dataSources = Get-JsonObjectRange -Document $settings -Key 'DataSources' -Optional

if ($null -eq $dataSources) {
    $entries = [System.Collections.Generic.List[string]]::new()
    $entries.Add("$rootIndent`"DataSources`": {")
    $allModules = @(@($databaseModules) + @($Name) | Select-Object -Unique)
    for ($m = 0; $m -lt $allModules.Count; $m++) {
        $lines = New-DataSourceLines -Module $allModules[$m] -Indent ($rootIndent + '  ')
        if ($m -lt $allModules.Count - 1) { $lines[-1] = $lines[-1] + ',' }
        $entries.AddRange([string[]] $lines)
    }
    $entries.Add("$rootIndent}")

    Add-JsonMember -Document $settings -Range (Get-RootObjectRange -Document $settings) -Member $entries.ToArray()
    Write-Applied "appsettings.json routes $($allModules.Count) module(s) through DataSources"
} else {
    # The section can already exist before the second business module does: a solution with sign-in
    # routes the Identity module through it from the start. So every business module missing an entry
    # gets one here, the first module included, not only the new one.
    $missingEntries = @(@($databaseModules) + @($Name) | Select-Object -Unique | Where-Object {
            ($settings.Lines[$dataSources.Open..$dataSources.Close] -join "`n") -notmatch ('"' + [regex]::Escape($_) + '"\s*:')
        })
    if ($missingEntries.Count -eq 0) {
        Write-Skipped "appsettings.json already has a DataSources entry for $Name"
    }
    foreach ($module in $missingEntries) {
        $dataSources = Get-JsonObjectRange -Document $settings -Key 'DataSources'
        Add-JsonMember -Document $settings -Range $dataSources `
            -Member (New-DataSourceLines -Module $module -Indent ((Get-IndentOf -Document $settings -Line $dataSources.Open) + '  '))
        Write-Applied "appsettings.json adds a DataSources entry for $module"
    }
}

# A publish that names its owner (PublishForAsync<TOwner>, which is what the generated create handler
# calls) writes its outbox row to the owner's own database, so this pin does not route it. The pin
# is for the owner-less PublishAsync, which writes to ONE configured source per host. That source
# defaults to Default, which is whichever database the top-level connection string names. The
# AppHost pins that to the first module, but appsettings, a deployment or a hand edit can name
# another, so leaving it implicit means those rows silently move with it. (Rows are written only
# while the outbox is on: it is off on the in-process bus unless MessageBus:EnableOutbox says so.)
if ($null -ne (Get-JsonObjectRange -Document $settings -Key 'Outbox' -Optional)) {
    Write-Skipped 'appsettings.json already pins the outbox source'
} else {
    Add-JsonMember -Document $settings -Range (Get-RootObjectRange -Document $settings) -Member @(
        "$rootIndent`"Outbox`": {"
        "$rootIndent  `"DatabaseName`": `"$firstModule`""
        "$rootIndent}"
    )
    Write-Applied "appsettings.json pins the outbox to the $firstModule database"
}

Save-TextDocument $settings

# ---- 11. the deploy recipe ----------------------------------------------------------------------
Write-Step 'Deploy recipe parameter file'

# A SQL Server solution ships infra/, whose main.bicep creates one database per entry in the
# parameter file's modules array and routes each module's data source to it. Listing the module there
# is what gives it a database in Azure the way step 9 gives it one locally. The order matters (the
# first entry is the Default source), so the new module goes last. Other engines ship no infra/.
$recipeParameters = Join-Path $root 'infra/main.bicepparam'

if (-not (Test-Path $recipeParameters)) {
    Write-Skipped 'this solution has no infra/main.bicepparam, so there is no deploy recipe to list the module in'
} else {
    $recipe = Get-TextDocument $recipeParameters
    $arrayOpen = -1
    $arrayClose = -1
    for ($i = 0; $i -lt $recipe.Lines.Count; $i++) {
        if ($arrayOpen -lt 0) {
            if ($recipe.Lines[$i] -match '^\s*param\s+modules\s*=\s*\[\s*$') { $arrayOpen = $i }
        } elseif ($recipe.Lines[$i] -match '^\s*\]') {
            $arrayClose = $i
            break
        }
    }

    $recipeManual = "Add '$Name' as the last entry of the modules array in infra/main.bicepparam, one entry per line."
    if ($arrayOpen -lt 0 -or $arrayClose -lt 0) {
        throw "infra/main.bicepparam has no multi-line 'param modules = [' array, so the module cannot be listed safely. Nothing was written there. $recipeManual"
    }

    # Guarded: an empty array has no line between its brackets, and a reversed range would read them.
    # The outer @() matters: assigning from an if statement unrolls a one-element array to a string,
    # and -match on a string answers a boolean instead of the matching entries.
    $entries = @(if ($arrayClose -gt $arrayOpen + 1) {
            $recipe.Lines[($arrayOpen + 1)..($arrayClose - 1)] | Where-Object { $_.Trim() }
        })
    if (@($entries | Where-Object { $_ -match ("^\s*'" + [regex]::Escape($Name) + "'\s*$") }).Count -gt 0) {
        Write-Skipped "infra/main.bicepparam already lists $Name"
    } else {
        $entryIndent = if ($entries) { [regex]::Match($entries[-1], '^[ \t]*').Value } else { '  ' }
        $recipe.Lines.Insert($arrayClose, "$entryIndent'$Name'")
        Save-TextDocument $recipe
        Write-Applied "infra/main.bicepparam lists $Name (deploy it in the order infra/DEPLOYMENT.md gives for a new module)"
    }
}

# ---- 12. first migration ------------------------------------------------------------------------
Write-Step 'First migration'

$migrationCommand = "dotnet ef migrations add InitialCreate --project $migrationsProject --startup-project $migrationsProject --context $dbContextName"

# The first migration cannot wait, on any engine. A data source that names a migrations assembly is
# MIGRATED at startup, and an empty migrations assembly migrates nothing, so the host comes up against
# a database without this module's tables and the first query is what reports the problem. Said out
# loud wherever this step does not actually run.
$migrationIsRequired = @"
The migration above is required BEFORE the next run of the API host, not something to get to later:
the host only applies migrations, and an empty migrations assembly leaves the module's database
without its tables.
"@

$existingMigrations = @(Get-ChildItem -Path (Join-Path $root "$migrationsProject/Migrations") -File -Filter '*.cs' -ErrorAction SilentlyContinue)

if ($existingMigrations.Count -gt 0) {
    Write-Skipped "$migrationsProject already has $($existingMigrations.Count) migration file(s)"
} elseif ($SkipMigration) {
    # The command printed below runs as printed only against a restored project: dotnet ef does not
    # restore, and without an assets file it fails with NETSDK1004. The migrations project alone,
    # which restores the module projects it references and nothing else.
    Write-Host "  restoring $migrationsProject (so the command below runs as printed)"
    Invoke-Native 'dotnet restore' { dotnet restore (Join-Path $root $migrationsProject) | Out-Null }
    Write-Host "  -SkipMigration: create it yourself with" -ForegroundColor Yellow
    Write-Host "    $migrationCommand"
    Write-Warning $migrationIsRequired
} else {
    # The design-time factory opens no connection for `migrations add`, so this needs no database.
    # It DOES need the dotnet-ef tool, which is not part of the SDK. Missing it is not a reason to
    # fail a run whose other ten steps landed: print the command and let the adopter install it.
    & dotnet ef --version 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        # Restored for the same reason as under -SkipMigration: the command is run later, as printed.
        Invoke-Native 'dotnet restore' { dotnet restore (Join-Path $root $migrationsProject) | Out-Null }
        Write-Warning "The dotnet-ef tool is not installed, so the first migration was not created. Install it and run the command below (or rerun this script with -Resume):"
        Write-Host "    dotnet tool install --global dotnet-ef"
        Write-Host "    $migrationCommand"
        Write-Warning $migrationIsRequired
    } else {
        # Restore first. The eight projects added above have never been restored, and dotnet ef does
        # not restore: it reads the project's MSBuild metadata, which without an assets file fails
        # with NETSDK1004 and the unhelpful "Unable to retrieve project metadata".
        Write-Host "  restoring the solution (the new projects have no assets file yet)"
        Invoke-Native 'dotnet restore' { dotnet restore $solution.FullName | Out-Null }

        Invoke-Native 'dotnet ef migrations add InitialCreate' {
            dotnet ef migrations add InitialCreate --project $migrationsProject --startup-project $migrationsProject --context $dbContextName
        }
        Write-Applied "created the InitialCreate migration in $migrationsProject"
    }
}

# ---- 13. summary --------------------------------------------------------------------------------
Write-Host ""
Write-Host "=== $Name is wired in ===" -ForegroundColor Green

foreach ($item in $script:Applied) { Write-Host "  + $item" }
foreach ($item in $script:Skipped) { Write-Host "  = $item (already done)" -ForegroundColor DarkGray }

Write-Host ""
Write-Host "Next:"
Write-Host "  dotnet build $($solution.Name)"
Write-Host "  dotnet test --solution $($solution.Name)"
Write-Host "  git diff        # the existing files edited above; this is the review"
if ($engineChoice -eq 'sqlite') {
    Write-Host "  the module's database is its own file, $moduleDbFile, created by the migration above"
    Write-Host "  the next run of the API host applies it; every later migration applies the same way"
}
Write-Host ""
Write-Host "Two things this deliberately did NOT do:"
Write-Host "  1. UI pages. The scaffold's Blazor host still shows only the first module. Generate"
Write-Host "     one with 'dotnet new mmca-page' when you want it (README.md has the commands)."
Write-Host "  2. Localization resources for those pages, for the same reason."
