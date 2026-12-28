<#
.SYNOPSIS
Stages the MMCA.Helpdesk tree as dotnet-new template content.

.DESCRIPTION
The reference seed IS the template: there is no second copy of the solution anywhere, so the
template cannot drift from the app whose CI proves it builds. This script is the only mechanical
step. It copies the repo tree into artifacts/template-staging/, drops the files that belong to the
seed's own repo rather than to a generated app, and lays the overlay/ files on top.

Everything else (renaming MMCA.Helpdesk -> the adopter's name, Tickets -> their module, Ticket ->
their aggregate) is done by dotnet new at instantiation time from .template.config/template.json.

Run it before packing, or to refresh a local install:

    pwsh build/templates/stage.ps1
    dotnet pack build/templates/MMCA.Templates.csproj -o ./artifacts
    dotnet new uninstall MMCA.Templates
    dotnet new install ./artifacts/MMCA.Templates.<version>.nupkg

Uninstall first, and repeat it until dotnet new reports the pack is not installed. Installing over
an installed pack (with or without --force) can leave it registered twice, and the next
instantiation then fails with "Sequence contains more than one matching element". smoke.ps1 does
the same in its Install step.

.PARAMETER OutputPath
Staging root. Defaults to artifacts/template-staging/ (gitignored).

.PARAMETER Clean
Delete the staging root before copying.
#>
[CmdletBinding()]
param(
    [string] $OutputPath,
    [switch] $Clean
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$overlayRoot = Join-Path $PSScriptRoot 'overlay'

if (-not $OutputPath) {
    $OutputPath = Join-Path $repoRoot 'artifacts/template-staging'
}

if ($Clean -and (Test-Path $OutputPath)) {
    Remove-Item -Recurse -Force $OutputPath
}

# Directories never copied into any template. Matched against path segments.
$excludedDirs = @(
    '.git', '.vs', '.idea', '.vscode',
    'bin', 'obj', 'out', 'artifacts', 'nupkgs', 'logs',
    'build', 'templates',
    # Any agent configuration in the seed belongs to whoever maintains the seed. The generated app's
    # agent files (AGENTS.md, CLAUDE.md, the slice skill) come from the overlay alone.
    '.claude'
)

# Files that belong to THIS repo rather than to a generated app. The overlay supplies replacements
# for README.md, .gitignore, local.props, and the CI workflow.
$excludedFiles = @(
    'local.props',       # the seed's ACTIVE local-source override; overlay ships an opt-in one
    'README.md',         # describes the reference app, not the adopter's app
    'AGENTS.md',         # agent guidance for this repo (vendor-neutral instruction file)
    'CLAUDE.md',         # the Claude Code pointer that imports AGENTS.md
    'CONTRIBUTING.md',   # this repo's PR rules
    'LICENSE',           # the seed's license is not the adopter's license
    '.gitignore'         # seed-specific: it deliberately does NOT ignore local.props
)

function Test-Excluded {
    param([string] $RelativePath)

    $segments = $RelativePath -split '[\\/]'
    foreach ($segment in $segments[0..($segments.Length - 2)]) {
        if ($excludedDirs -contains $segment) { return $true }
    }

    $leaf = $segments[-1]
    if ($excludedFiles -contains $leaf) { return $true }
    if ($leaf -like '*.user' -or $leaf -like '*.suo') { return $true }

    # .github/ here is THIS repo's governance (CI against MMCA.Common source, CODEOWNERS, the PR
    # template, the Claude review workflows), not app content. The overlay ships a generated-app CI
    # workflow in its place.
    if (($RelativePath -replace '\\', '/') -like '.github/*') { return $true }

    return $false
}

function Copy-Tree {
    param(
        [string] $Source,
        [string] $Destination,
        [string[]] $Include
    )

    $roots = if ($Include) { $Include | ForEach-Object { Join-Path $Source $_ } } else { @($Source) }

    foreach ($root in $roots) {
        if (-not (Test-Path $root)) { continue }

        $items = if ((Get-Item $root).PSIsContainer) {
            Get-ChildItem -Path $root -Recurse -File -Force
        } else {
            @(Get-Item $root)
        }

        foreach ($item in $items) {
            $relative = $item.FullName.Substring($Source.Length).TrimStart('\', '/')
            if (Test-Excluded $relative) { continue }

            $target = Join-Path $Destination $relative
            $targetDir = Split-Path $target -Parent
            if (-not (Test-Path $targetDir)) {
                New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
            }
            Copy-Item -Path $item.FullName -Destination $target -Force
        }
    }
}

# ---- template markers -> dotnet-new conditional directives --------------------------------------
# The seed carries the optional axes as ORDINARY COMMENTS:
#
#     // template:begin child          <!-- template:begin child -->     @* template:begin child *@
#     ...                              ...                              ...
#     // template:end child            <!-- template:end child -->       @* template:end child *@
#
# so the reference app still compiles warning-free under all five analyzers and its tests still run:
# the markers are comments and nothing else. They become conditional directives HERE, in the staged
# copies only, which is the same rule the eager-load injection below follows and the same reason:
# directives in the seed would be real syntax in a solution whose CI has to stay green.
#
# Whole FILES are not handled here. Those are listed in each template.json's sources.modifiers, where
# an excluded file needs no content surgery at all.
#
# Combination labels exist for the regions that only make sense while SEVERAL axes are present, and
# they come in both polarities: 'childStatus' and 'statusOwner' need BOTH of their axes, while
# 'statusOrOwner' needs EITHER (it wraps a UI block that would otherwise render empty once both of
# the values inside it are gone).
#
# The last six are the SOLUTION axes rather than the module's: --database sqlserver|sqlite|postgresql
# and --no-aspire. They come in both polarities for the same reason the module axes do, and 'sqlite'
# and 'postgresql' exist even though NO seed file carries either marker: the seed cannot hold three
# engines' code at once, so those branches are INJECTED at staging time by Add-EngineAlternative
# below, which writes them as ordinary marker regions for this same pass to convert.
#
# 'sqlserverOrSqlite' is the one label that is about a PACKAGE ID rather than about code. The EF
# provider id carries the engine as a substring and is renamed by the engineName symbol
# (Microsoft.EntityFrameworkCore.SqlServer), which lands sqlite on a real package and postgresql on
# one that does not exist: its provider is Npgsql.EntityFrameworkCore.PostgreSQL. So those lines are
# conditioned on NOT being postgresql, and the postgresql branch is injected beside them like any
# other engine alternative. The readiness checks need no swap: MMCA.Common.Aspire ships them for
# every engine, so no host carries a per-engine health-check package. Aspire.Hosting.SqlServer is deliberately NOT in that set:
# the rename produces Aspire.Hosting.PostgreSQL, which is the real id at the same version.
$markerConditions = @{
    'child'             = '!flat'
    # The text of a page that names what is removed along with the aggregate, injected beside its
    # 'child' region for a shape that owns nothing.
    'childless'         = 'flat'
    'status'            = '!noStatus'
    'childStatus'       = '!(flat || noStatus)'
    'description'       = '!noDescription'
    'owner'             = '!noOwner'
    'statusOwner'       = '!(noStatus || noOwner)'
    'statusOrOwner'     = '!(noStatus && noOwner)'
    'childOrOwner'      = '!(flat && noOwner)'
    'sqlserver'         = '!(useSqlite || usePostgreSQL)'
    'sqlite'            = 'useSqlite'
    'postgresql'        = 'usePostgreSQL'
    'sqlserverOrSqlite' = '!usePostgreSQL'
    'aspire'            = '!noAspire'
    'aspireSqlServer'   = '!(noAspire || useSqlite)'
    # What the app ships switched on (mmca-app's alone). --no-webhooks and the request culture of
    # --no-spanish are SWAPS rather than removals, so each has a second label for the branch
    # $optionAlternatives injects beside it; 'requestCulture' is its own label, not 'spanish', because
    # an injection anchors on the one end marker of its label in the file.
    'webhooks'          = '!noWebhooks'
    'noWebhooks'        = 'noWebhooks'
    'spanish'           = '!noSpanish'
    'requestCulture'    = '!noSpanish'
    'englishCulture'    = 'noSpanish'
    # A method or lambda body that the description axis would cut to ONE statement, which IDE0022 /
    # IDE0053 then want as an expression body. Removal cannot reach that form, so the seed's
    # two-statement body sits in a 'descriptionPair' region and $optionAlternatives injects the
    # one-line form beside it.
    'descriptionPair'   = '!noDescription'
    'singleField'       = 'noDescription'
    # A statement that names the owning user where the app signs people in, injected by
    # $optionAlternatives beside its 'owner' region without the owner word (a shape with sign-in and
    # --no-owner, which --notifications reaches through the sign-in it implies).
    'ownerless'         = 'noOwner'
    # The same for a statement that counts the status page where the app signs people in.
    'statusless'        = 'noStatus'
    # Sign-in (--sign-in): one effective symbol, includeSignIn, which mmca-app computes from the option,
    # the engine and the orchestration project, and mmca-module and mmca-page take straight from the
    # option. 'signIn' is a plain removal and may repeat in a file. Where the two shapes differ the
    # seed holds the signed-in text in a 'signInSwap' (or, for a second one in the same file,
    # 'signInSwapAlso') region and $signInAlternatives injects the text without sign-in beside it as a
    # 'noSignIn' region; the two anchor labels exist because an injection anchors on the one end
    # marker of its label in the file.
    'signIn'            = 'includeSignIn'
    # The signed-in person a page reads only to name the requester, so it goes with the owner axis too.
    'signInOwner'       = '(includeSignIn && !noOwner)'
    # What the API reads only to name the author of a child, so it goes with the child axis too.
    'signInChild'       = '(includeSignIn && !flat)'
    'signInSwap'        = 'includeSignIn'
    'signInSwapAlso'    = 'includeSignIn'
    'noSignIn'          = '!includeSignIn'
    # Tenancy (--no-tenancy), a shape option every template declares as noTenancy. The seed keeps the
    # tenant-aware branch: 'tenancy' is a plain removal and may repeat in a file. Where a statement must
    # exist in both shapes and differ, the seed's text sits in a 'tenancySwap' region (it too may
    # repeat) and $tenancyAlternatives injects the same statement without its tenant part beside EACH
    # of them as a 'noTenancy' region, one snippet block per region in file order. The 'signIn...'
    # forms are the combination labels for lines that exist only with sign-in AND differ by tenancy
    # (the first administrator's tenant), so neither axis nests inside the other there.
    'tenancy'           = '!noTenancy'
    'tenancySwap'       = '!noTenancy'
    'noTenancy'         = 'noTenancy'
    'signInTenancy'     = '(includeSignIn && !noTenancy)'
    'signInTenancySwap' = '(includeSignIn && !noTenancy)'
    'signInNoTenancy'   = '(includeSignIn && noTenancy)'
    # The broker (--broker), mmca-app's alone: one effective symbol, includeBroker, which the template
    # computes from the option, the engine and the orchestration project. 'broker' is a plain removal
    # and may repeat in a file; where a passage must exist in both shapes and differ, the seed holds the
    # broker text in a 'brokerSwap' region and $brokerAlternatives injects the text without it beside
    # it as a 'noBroker' region.
    'broker'            = 'includeBroker'
    'brokerSwap'        = 'includeBroker'
    'noBroker'          = '!includeBroker'
    # Live messages (--notifications), mmca-app's alone: includeNotifications, computed from the option,
    # the engine and the orchestration project, and includeNotificationsExample, which adds a status
    # and an owner. 'notifications' and 'notificationsExample' are plain removals and may repeat in a
    # file. Where a passage must exist in both shapes and differ, the seed holds the text with the
    # option in a 'notificationsSwap' region (the worked example's in 'notificationsExampleSwap', the
    # broker's composition hook of a wiring test in 'notificationsBrokerSwap') and
    # $notificationsAlternatives injects the other text beside each as a 'noNotifications'
    # ('notificationsNoExample', 'notificationsNoBroker') region. mmca-module resolves all of them to
    # the shape without the option at staging time (Resolve-ModuleNotifications).
    'notifications'            = 'includeNotifications'
    'notificationsExample'     = 'includeNotificationsExample'
    'notificationsSwap'        = 'includeNotifications'
    'noNotifications'          = '!includeNotifications'
    'notificationsExampleSwap' = 'includeNotificationsExample'
    'notificationsNoExample'   = '!includeNotificationsExample'
    'notificationsBrokerSwap'  = 'includeBroker'
    'notificationsNoBroker'    = '!includeBroker'
}

# The two solution axes reach different templates, so the strip lists are not one list.
#
# The HOST axis (aspire / aspireSqlServer) is mmca-app's alone: only the app owns an orchestration
# project and the pins that go with it. mmca-module and the slices declare no noAspire symbol, and a
# condition on an undeclared symbol is silently false, so there those markers are STRIPPED (the
# content stays, the two marker lines go).
#
# The ENGINE axis is mmca-app's AND mmca-module's. A module's EF configurations inherit an
# engine-specific base and its migrations project references an engine-specific provider, so a
# SQL-Server-shaped module dropped into a sqlite app does not merely look wrong: it names a
# configuration base and a package that app does not have. mmca-module therefore declares --database
# with the same two derived symbols, and its 'sqlserver' / 'sqlite' markers are CONVERTED rather than
# stripped. The slices carry neither axis (one use case is engine-neutral) and drop every marker they
# meet through Remove-TemplateMarkers rather than through this list.
$moduleStripLabels = @('aspire', 'aspireSqlServer')

# dotnet new picks the conditional syntax from the file extension, and it is not one syntax. C files
# take line comments, XML/resx take comment elements, and .razor takes a razor-comment form whose
# else/endif are '##' rather than '//' (verified against the SDK's own BlazorWeb template). Emitting
# the wrong one is silent: the directives survive as text into the generated app.
$markerStyles = @{
    '.cs'      = @{ If = '//#if ({0})';      EndIf = '//#endif' }
    '.razor'   = @{ If = '@*#if ({0})';      EndIf = '##endif*@' }
    '.cshtml'  = @{ If = '@*#if ({0})';      EndIf = '##endif*@' }
    '.resx'    = @{ If = '<!--#if ({0})-->'; EndIf = '<!--#endif-->' }
    '.xml'     = @{ If = '<!--#if ({0})-->'; EndIf = '<!--#endif-->' }
    '.csproj'  = @{ If = '<!--#if ({0})-->'; EndIf = '<!--#endif-->' }
    '.props'   = @{ If = '<!--#if ({0})-->'; EndIf = '<!--#endif-->' }
    '.targets' = @{ If = '<!--#if ({0})-->'; EndIf = '<!--#endif-->' }
    '.config'  = @{ If = '<!--#if ({0})-->'; EndIf = '<!--#endif-->' }
    # .slnx is XML and the solution parsers keep comments, which is what lets --no-aspire drop the
    # AppHost's <Project> line the same way every other XML file drops a region. Verified by building
    # the seed's own .slnx with the marker comments in it.
    '.slnx'    = @{ If = '<!--#if ({0})-->'; EndIf = '<!--#endif-->' }
    # The host settings files. JSON takes C-style line comments in the engine, and ASP.NET Core's
    # JSON configuration provider reads comments too, so the seed's markers are harmless at run time
    # and the generated file keeps no directive line.
    '.json'    = @{ If = '//#if ({0})';      EndIf = '//#endif' }
    # The deploy recipe and the overlay's prose, for the parts only a sign-in app carries. Each syntax
    # below is the one dotnet new reads for that extension (checked by generating a probe template):
    # line comments in Bicep and its parameter file, HTML comments in Markdown, and a hash comment in
    # a workflow, whose markers are '# template:begin <label>' so the YAML stays valid in the seed.
    '.bicep'      = @{ If = '//#if ({0})';      EndIf = '//#endif' }
    '.bicepparam' = @{ If = '//#if ({0})';      EndIf = '//#endif' }
    '.md'         = @{ If = '<!--#if ({0})-->'; EndIf = '<!--#endif-->' }
    '.yml'        = @{ If = '#if ({0})';        EndIf = '#endif' }
    # The deploy recipe's bootstrap script, for the broker's role grant: dotnet new reads a hash
    # comment in a PowerShell file, as in a workflow (checked by generating a probe template).
    '.ps1'        = @{ If = '#if ({0})';        EndIf = '#endif' }
}

# One pattern, four comment shapes. .NET allows the same group name on alternate branches, so 'kind'
# and 'label' read back whichever branch matched. '//+' also picks up a marker written as '///', which
# is how a region inside an XML doc block is expressed without splitting the block in the seed. The
# hash shape is the workflow's ('# template:begin <label>'), the one comment YAML has.
$markerPattern = '^(?<indent>[ \t]*)(?://+\s*template:(?<kind>begin|end)\s+(?<label>\w+)|<!--\s*template:(?<kind>begin|end)\s+(?<label>\w+)\s*-->|@\*\s*template:(?<kind>begin|end)\s+(?<label>\w+)\s*\*@|#\s*template:(?<kind>begin|end)\s+(?<label>\w+))[ \t]*$'

function Convert-TemplateMarkers {
    param(
        [string] $Root,
        [string] $TemplateName,
        [string[]] $StripLabels = @()
    )

    $perAxis = @{}
    $regions = 0
    $touched = 0
    $stripped = 0

    foreach ($file in Get-ChildItem -Path $Root -Recurse -File -Force) {
        $text = Get-Content $file.FullName -Raw
        if (-not $text -or $text -notmatch 'template:(begin|end)') { continue }

        $ext = $file.Extension.ToLowerInvariant()
        if (-not $markerStyles.ContainsKey($ext)) {
            throw "${TemplateName}: $($file.FullName) carries template markers but '$ext' has no conditional syntax mapped in stage.ps1. dotnet new would ship the marker text verbatim into the generated app. Add the extension to `$markerStyles or drop the markers."
        }
        $style = $markerStyles[$ext]
        $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
        $lines = $text -split "`r?`n"
        $stack = [System.Collections.Generic.Stack[string]]::new()
        $dropped = [System.Collections.Generic.HashSet[int]]::new()

        for ($i = 0; $i -lt $lines.Count; $i++) {
            $match = [regex]::Match($lines[$i], $markerPattern)
            if (-not $match.Success) {
                if ($lines[$i] -match 'template:(begin|end)') {
                    throw "${TemplateName}: $($file.FullName) line $($i + 1) looks like a template marker but does not parse: '$($lines[$i].Trim())'. Expected exactly '<comment> template:begin|end <label>'."
                }
                continue
            }

            $label = $match.Groups['label'].Value
            if (-not $markerConditions.ContainsKey($label)) {
                throw "${TemplateName}: $($file.FullName) line $($i + 1) uses the unknown marker axis '$label'. Known axes: $($markerConditions.Keys -join ', ')."
            }

            # A stripped axis keeps its CONTENT and loses only the two marker lines, so the balance
            # check above still runs over it: an unbalanced region is a seed bug in every template,
            # not only in the ones that declare the symbol.
            $strip = $StripLabels -contains $label

            if ($match.Groups['kind'].Value -eq 'begin') {
                $stack.Push($label)
                if ($strip) {
                    [void] $dropped.Add($i)
                    $stripped++
                } else {
                    $lines[$i] = $match.Groups['indent'].Value + ($style.If -f $markerConditions[$label])
                    $regions++
                    if (-not $perAxis.ContainsKey($label)) { $perAxis[$label] = 0 }
                    $perAxis[$label]++
                }
            } else {
                if ($stack.Count -eq 0) {
                    throw "${TemplateName}: $($file.FullName) line $($i + 1) closes a '$label' region that was never opened."
                }
                $open = $stack.Pop()
                if ($open -ne $label) {
                    throw "${TemplateName}: $($file.FullName) line $($i + 1) closes '$label' while '$open' is still open. Marker regions must nest."
                }
                if ($strip) {
                    [void] $dropped.Add($i)
                    $stripped++
                } else {
                    $lines[$i] = $match.Groups['indent'].Value + $style.EndIf
                }
            }
        }

        if ($stack.Count -gt 0) {
            throw "${TemplateName}: $($file.FullName) ends with $($stack.Count) unclosed marker region(s): $($stack -join ', ')."
        }

        $kept = @(for ($i = 0; $i -lt $lines.Count; $i++) { if (-not $dropped.Contains($i)) { $lines[$i] } })
        Set-Content -Path $file.FullName -Value ($kept -join $newline) -NoNewline
        $touched++
    }

    $breakdown = ($perAxis.Keys | Sort-Object | ForEach-Object { "$_=$($perAxis[$_])" }) -join ', '
    Write-Host "$TemplateName marker regions converted: $regions across $touched file(s) ($breakdown)"
    if ($stripped -gt 0) {
        Write-Host "${TemplateName}: $stripped marker line(s) stripped for axes this template does not declare ($($StripLabels -join ', '))"
    }
}

# ---- the second branch of an either/or axis ------------------------------------------------------
# --database is the first axis that is not a REMOVAL. Every other one takes code away, which a marker
# region expresses directly; this one swaps one spelling for another, and the seed can only hold one
# of the two: it is a real solution whose CI has to build, and a commented-out second branch would
# both fail S125 (commented-out code) and rot unread.
#
# So the seed keeps the SQL Server branch as ordinary code inside a 'sqlserver' (or, for the package
# ids the rename cannot reach, 'sqlserverOrSqlite') marker region, and the SQLite and PostgreSQL
# branches live HERE, in the staging script, injected as sibling regions right after the region they
# alternate with. Convert-TemplateMarkers then converts all of them in the same pass, and the
# generated app gets exactly one. Several alternatives may anchor on the SAME region: each injection
# adds a region with its OWN label, so the anchor it looked for is still unique for the next one.
# dotnet new's symbol replacement runs over the injected lines like any other staged text, so they
# may (and do) name the seed's own tokens.
#
# The anchor is the region's END marker rather than a line of code: a body that gets reflowed does not
# move it, while removing or renaming the region does, and that is precisely when this table is wrong.
function Add-EngineAlternative {
    param(
        [string] $Path,
        [string] $Marker,
        [string] $Alternative,
        [string[]] $Lines,
        [string] $TemplateName
    )

    $text = Get-Content $Path -Raw
    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $sourceLines = $text -split "`r?`n"

    $endPattern = "^[ \t]*(?://+|<!--|@\*)\s*template:end\s+$([regex]::Escape($Marker))\b"
    $anchors = @(0..($sourceLines.Count - 1) | Where-Object { $sourceLines[$_] -match $endPattern })

    if ($anchors.Count -ne 1) {
        throw "${TemplateName}: expected exactly one 'template:end $Marker' line in $Path, found $($anchors.Count). The region this $Alternative alternative attaches to moved or was renamed; update `$engineAlternatives, `$optionAlternatives or `$signInAlternatives in stage.ps1 rather than shipping a template whose $Alternative shape still emits the default branch."
    }

    $at = $anchors[0]
    # The injected markers take the anchor's own comment shape: XML, razor or a line comment.
    $comment = if ($sourceLines[$at] -match '<!--') { '<!--{0}-->' } elseif ($sourceLines[$at] -match '^[ \t]*@\*') { '@* {0} *@' } else { '// {0}' }
    $indent = [regex]::Match($sourceLines[$at], '^[ \t]*').Value

    $injected = @($indent + ($comment -f "template:begin $Alternative")) + $Lines + @($indent + ($comment -f "template:end $Alternative"))
    $out = @($sourceLines[0..$at]) + $injected + @($sourceLines[($at + 1)..($sourceLines.Count - 1)])

    Set-Content -Path $Path -Value ($out -join $newline) -NoNewline
}

# Scope is which templates stage the file, exactly as in $optionalAxisLines below. The AppHost block
# is a host file only mmca-app carries; the design-time factory appears under both scopes, because
# mmca-module stages the migrations project too and a generated module has to be able to land in a
# sqlite app.
$engineAlternatives = @(
    # The same file, staged by both templates, with a different default file name in each. mmca-app
    # generates the FIRST module, whose database file is the one the app's own appsettings names
    # (<app-short>.db); mmca-module generates a LATER one, and every module owns its own database, so
    # its file has to be the per-module one build/add-module.ps1 writes into DataSources
    # (<app-short>_<module>.db). One shared entry would hand every added module the first module's
    # file and collide their outbox tables on the first migration.
    @{
        Scope = 'app'
        Path = 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets/DesignTimeSQLServerDbContextFactory.cs'
        Marker = 'sqlserver'
        Alternative = 'sqlite'
        Lines = @(
            '            var connectionString = Environment.GetEnvironmentVariable("HELPDESK_TICKETS_SQL")'
            '                ?? "Data Source=helpdesk.db";'
            ''
        )
    },
    @{
        Scope = 'module'
        Path = 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets/DesignTimeSQLServerDbContextFactory.cs'
        Marker = 'sqlserver'
        Alternative = 'sqlite'
        Lines = @(
            '            var connectionString = Environment.GetEnvironmentVariable("HELPDESK_TICKETS_SQL")'
            '                ?? "Data Source=helpdesk_tickets.db";'
            ''
        )
    },
    @{
        Scope = 'app'
        Path = 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets/DesignTimeSQLServerDbContextFactory.cs'
        Marker = 'sqlserver'
        Alternative = 'postgresql'
        Lines = @(
            '            var connectionString = Environment.GetEnvironmentVariable("HELPDESK_TICKETS_SQL")'
            '                ?? "Host=localhost;Port=5432;Database=Helpdesk;Username=postgres;Password=postgres";'
            ''
        )
    },
    @{
        Scope = 'module'
        Path = 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets/DesignTimeSQLServerDbContextFactory.cs'
        Marker = 'sqlserver'
        Alternative = 'postgresql'
        Lines = @(
            '            var connectionString = Environment.GetEnvironmentVariable("HELPDESK_TICKETS_SQL")'
            '                ?? "Host=localhost;Port=5432;Database=Helpdesk_Tickets;Username=postgres;Password=postgres";'
            ''
        )
    },
    @{
        Scope = 'app'
        Path = 'Source/Hosting/MMCA.Helpdesk.AppHost/Program.cs'
        Marker = 'sqlserver'
        Alternative = 'sqlite'
        Lines = @(
            '// SQLite is an in-process file: there is no container to declare and nothing to wait for, so'
            '// WithSqliteDataSource only injects the connection string the API host opens at startup.'
            '// template:begin tenancy'
            '// One file, one tenant: routing a second tenant onto its own database needs a second file and its'
            '// own per-tenant override, which this shape leaves to you.'
            '// template:end tenancy'
            '// WithSqliteDataSource sets only the'
            '// routing key, so the top-level ConnectionStrings__SqliteConnectionString is overridden with the'
            '// same file: appsettings.json names a relative helpdesk.db, which resolves against the web'
            '// project folder and would put the Default source (the framework''s own tables) in a second'
            '// file. Equal values are what make the two names collapse onto one database.'
            'var helpdeskDbPath = Path.Combine(builder.AppHostDirectory, "helpdesk.db");'
            ''
            'var web = builder.AddDotnetProject("web", "../../Hosts/MMCA.Helpdesk.Web/MMCA.Helpdesk.Web.csproj")'
            '    .WithSqliteDataSource("Tickets", helpdeskDbPath)'
            '    .WithEnvironment("ConnectionStrings__SqliteConnectionString", $"Data Source={helpdeskDbPath}")'
            '    // Declares the readiness probe as this resource''s health check, which is what makes the'
            '    // WaitFor(web) below mean "wait until the API is HEALTHY" instead of "wait until its'
            '    // process started". MapDefaultEndpoints() serves /health/ready from the same'
            '    // MMCA.Common.Aspire pipeline the deployed readiness probe uses.'
            '    .WithHttpHealthCheck("/health/ready")'
            '    .WithExternalHttpEndpoints();'
            ''
        )
    },
    # PostgreSQL is a server engine, so this branch is the SQL Server block with its resource type
    # and its two spellings swapped, tenants and all: a container, two databases, and the same
    # per-tenant override the SQL Server shape demonstrates. Aspire spells the resource AddPostgres
    # while the framework spells the routing call WithPostgreSQLDataSource, which is why this is an
    # injected branch rather than a substring rename of the SQL Server one.
    @{
        Scope = 'app'
        Path = 'Source/Hosting/MMCA.Helpdesk.AppHost/Program.cs'
        Marker = 'sqlserver'
        Alternative = 'postgresql'
        Lines = @(
            '// A PostgreSQL container plus its databases. WithPostgreSQLDataSource injects only the routing'
            '// key (DataSources__Tickets__PostgreSQLConnectionString), so the web resource below also'
            '// overrides the top-level ConnectionStrings__PostgreSQLConnectionString with the same value.'
            '// Without that, the appsettings.json localhost value survives: the readiness check and the'
            '// Default source would target a server on the workstation instead of this container, and web'
            '// would never report healthy. Equal values are what make the two names collapse.'
            'var postgres = builder.AddPostgres("postgres")'
            '    .WithLifetime(ContainerLifetime.Persistent);'
            ''
            'var helpdeskDb = postgres.AddDatabase("helpdesk", "Helpdesk");'
            ''
            '// template:begin tenancy'
            '// Multi-tenancy demo. Two tenants show the two isolation modes the framework supports at once:'
            '// "acme" is any tenant WITHOUT an override and shares the pooled database above (shared schema,'
            '// rows separated by the TenantId query filter), while "globex" is routed onto its own database'
            '// by the per-tenant DataSources override below. The override is keyed by PHYSICAL source name,'
            '// and the single "Tickets" logical source collapses onto Default, so the key is "Default".'
            'var globexDb = postgres.AddDatabase("helpdesk-globex", "Helpdesk_Globex");'
            ''
            '// template:end tenancy'
            '// The web host waits for the server and for its databases: WithPostgreSQLDataSource adds a wait'
            '// on the database resource, which Aspire creates as soon as the server accepts connections. The'
            '// host''s EF Migrate then creates the tables in it, so nothing here waits on the app itself.'
            'var web = builder.AddDotnetProject("web", "../../Hosts/MMCA.Helpdesk.Web/MMCA.Helpdesk.Web.csproj")'
            '    .WithPostgreSQLDataSource(helpdeskDb, "Tickets")'
            '    .WithEnvironment("ConnectionStrings__PostgreSQLConnectionString", helpdeskDb.Resource.ConnectionStringExpression)'
            '    // template:begin tenancy'
            '    .WithEnvironment('
            '        "Tenancy__Tenants__globex__DataSources__Default__PostgreSQLConnectionString",'
            '        globexDb.Resource.ConnectionStringExpression)'
            '    // template:end tenancy'
            '    .WaitFor(postgres)'
            '    // Declares the readiness probe as this resource''s health check, which is what makes the'
            '    // WaitFor(web) below mean "wait until the API is HEALTHY" instead of "wait until its'
            '    // process started". MapDefaultEndpoints() serves /health/ready from the same'
            '    // MMCA.Common.Aspire pipeline the deployed readiness probe uses.'
            '    .WithHttpHealthCheck("/health/ready")'
            '    .WithExternalHttpEndpoints();'
            ''
        )
    },
    # The Aspire hosting integration. Aspire.Hosting.SqlServer renames cleanly to
    # Aspire.Hosting.PostgreSQL, so the PackageVersion pin in Directory.Packages.props needs no
    # branch at all; the PackageReference does, because its whole region is dropped on any engine
    # that is not SQL Server (sqlite declares no container resource and needs no integration).
    @{
        Scope = 'app'
        Path = 'Source/Hosting/MMCA.Helpdesk.AppHost/MMCA.Helpdesk.AppHost.csproj'
        Marker = 'sqlserver'
        Alternative = 'postgresql'
        Lines = @(
            '    <PackageReference Include="Aspire.Hosting.PostgreSQL" />'
        )
    },
    # The two package-id swaps the engineName rename cannot make (the pin and the reference).
    # Everywhere else the EF provider id is the SQL Server id with one substring rewritten, which is
    # true for sqlite and false for PostgreSQL: its EF provider is Npgsql.EntityFrameworkCore.PostgreSQL.
    # The version is the one MMCA.Common itself resolves for net10.0 (ADR-113; its MmcaNpgsqlVersion).
    @{
        Scope = 'app'
        Path = 'Directory.Packages.props'
        Marker = 'sqlserverOrSqlite'
        Alternative = 'postgresql'
        Lines = @(
            '    <PackageVersion Include="Npgsql.EntityFrameworkCore.PostgreSQL" Version="10.0.4" />'
        )
    },
    @{
        Scope = 'both'
        Path = 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets/MMCA.Helpdesk.Migrations.SqlServer.Tickets.csproj'
        Marker = 'sqlserverOrSqlite'
        Alternative = 'postgresql'
        Lines = @(
            '    <PackageReference Include="Npgsql.EntityFrameworkCore.PostgreSQL" />'
        )
    },
    # The UI host's local addresses name exactly the tenants the API declares, and that set is an
    # engine fact: the sqlite API (overlay appsettings.sqlite.json) declares acme alone, because the
    # sqlite app has one tenant (a tenant's own database needs a second, server-backed one), while
    # the SQL Server API and the postgresql overlay declare both acme and globex. An address for a tenant the API does not
    # know would be refused on every call, so the sqlite list carries localhost alone and the
    # postgresql branch repeats the seed's two entries.
    @{
        Scope = 'app'
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/appsettings.Development.json'
        Marker = 'sqlserver'
        Alternative = 'sqlite'
        Lines = @(
            '      { "Host": "localhost", "Tenant": "acme" }'
        )
    },
    @{
        Scope = 'app'
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/appsettings.Development.json'
        Marker = 'sqlserver'
        Alternative = 'postgresql'
        Lines = @(
            '      { "Host": "localhost", "Tenant": "acme" },'
            '      { "Host": "globex.localhost", "Tenant": "globex" }'
        )
    },
    # The test that pins that list address by address follows it: a postgresql scaffold keeps the
    # second address, a sqlite scaffold (one tenant) drops the region and is left with localhost.
    @{
        Scope = 'app'
        Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Tenancy/BrowserHostTenantSettingsTests.cs'
        Marker = 'sqlserver'
        Alternative = 'postgresql'
        Lines = @(
            '        "globex.localhost",'
        )
    }
)

function Add-EngineAlternatives {
    param(
        [string] $Root,
        [string] $TemplateName
    )

    $scope = if ($TemplateName -eq 'mmca-app') { 'app' } else { 'module' }
    $injected = 0

    foreach ($alternative in $engineAlternatives) {
        if ($alternative.Scope -ne 'both' -and $alternative.Scope -ne $scope) { continue }

        $full = Join-Path $Root $alternative.Path
        if (-not (Test-Path $full)) {
            throw "${TemplateName}: stage.ps1 declares an engine alternative for $($alternative.Path), which is not in staging. Either the file moved (update `$engineAlternatives) or its Scope is wrong."
        }

        Add-EngineAlternative -Path $full -Marker $alternative.Marker -Alternative $alternative.Alternative -Lines $alternative.Lines -TemplateName $TemplateName
        $injected++
    }

    if ($injected -eq 0) {
        throw "${TemplateName}: no engine alternative is scoped to this template, so its non-default engine shapes would emit SQL Server code. Check the Scope values in `$engineAlternatives."
    }

    # Both non-default engines have to be represented, or the shape that lost its branch generates
    # cleanly and then fails to compile on a configuration base and a provider package it does not
    # have. A count is enough: the per-file anchor check above already proves each one landed.
    foreach ($expected in @('sqlite', 'postgresql')) {
        $scoped = @($engineAlternatives | Where-Object {
            ($_.Scope -eq 'both' -or $_.Scope -eq $scope) -and $_.Alternative -eq $expected
        })
        if ($scoped.Count -eq 0) {
            throw "${TemplateName}: no '$expected' engine alternative is scoped to this template, so its $expected shape would emit SQL Server code. Check the Scope and Alternative values in `$engineAlternatives."
        }
    }

    Write-Host "${TemplateName}: $injected engine alternative(s) injected beside their SQL Server regions"
}

# ---- the second branch of the what-ships-switched-on options -------------------------------------
# --no-webhooks and the request culture of --no-spanish are swaps for the same reason --database is:
# the seed has to keep webhooks on (it is the framework's worked example) and has to keep switching
# languages (it ships Spanish), so it cannot also hold the off and English-only branches. Each one is
# injected here, beside the region it replaces, by the same Add-EngineAlternative the engines use;
# every other part of those two options is a plain removal (marker regions and sources.modifiers).
#
# The webhook branch is a SETTING, not a removal: the wiring stays, so the generated app can switch
# webhooks on later without a rebuild. Hence one injected "Enabled": false per API host settings file
# (the default one and the two engine variants the overlay renames into place) and the settings test
# that pins it, which in that shape pins it off.
$optionAlternatives = @(
    @{
        Path = 'Tests/Hosts/UI/MMCA.Helpdesk.UI.Web.Tests/SignIn/SignInPagesTests.cs'
        Marker = 'status'
        Alternative = 'statusless'
        Lines = @(
            '        pages.Should().HaveCountGreaterThanOrEqualTo(4, "the scan must read the host''s own pages (list, detail, edit, history)");'
            ''
        )
    },
    @{
        Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Tickets/TicketsSignInRequiredTests.cs'
        Marker = 'owner'
        Alternative = 'ownerless'
        Lines = @(
            '            .Should().BeTrue("the ticket endpoints serve a signed-in caller only, so a visitor cannot reach them");'
            ''
        )
    },
    @{
        Path = 'Source/Hosts/MMCA.Helpdesk.Web/appsettings.json'
        Marker = 'webhooks'
        Alternative = 'noWebhooks'
        Lines = @('    "Enabled": false')
    },
    @{
        Path = 'Source/Hosts/MMCA.Helpdesk.Web/appsettings.sqlite.json'
        Marker = 'webhooks'
        Alternative = 'noWebhooks'
        Lines = @('    "Enabled": false')
    },
    @{
        Path = 'Source/Hosts/MMCA.Helpdesk.Web/appsettings.postgresql.json'
        Marker = 'webhooks'
        Alternative = 'noWebhooks'
        Lines = @('    "Enabled": false')
    },
    @{
        Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Tickets/WebhookHostSettingsTests.cs'
        Marker = 'webhooks'
        Alternative = 'noWebhooks'
        Lines = @(
            '    [Fact]'
            '    public void Webhooks_AreDisabled_InEveryEnvironment()'
            '    {'
            '        var on = HostConfigurations()'
            '            .Where(layering => layering.Configuration.GetValue<bool>(EnabledKey))'
            '            .Select(layering => layering.Files)'
            '            .ToList();'
            ''
            '        on.Should().BeEmpty('
            '            "this app ships outbound webhooks wired but off, so {0} is false everywhere until it is switched on in every environment at once; it is on in: {1}",'
            '            EnabledKey,'
            '            string.Join("; ", on));'
            '    }'
            ''
        )
    },
    # English only: no switch, so every request is pinned to the framework's default culture. Without
    # a request-localization step the culture would be whatever the server process runs under (the
    # invariant culture in a globalization-invariant container), which is what the page's language
    # attribute and every date and number would then follow.
    @{
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Program.cs'
        Marker = 'requestCulture'
        Alternative = 'englishCulture'
        Lines = @(
            '// English only: every request runs under the framework''s default culture whatever the browser'
            '// asks for, so dates, numbers and the page''s language attribute match the English resources.'
            '// A second language is a resource file beside each English one plus the switching wiring (the'
            '// language switcher in the layout, ICultureApplier, the framework''s request-localization'
            '// helper over its supported cultures, and the culture endpoint; ADR-027).'
            'app.UseRequestLocalization(MMCA.Common.Shared.Globalization.SupportedCultures.Default);'
            ''
        )
    },
    # Without a description the edit page clears one field error and the list page's test asserts
    # one required-field message, and a one-statement block body fails the Release build on IDE0022
    # (a method) or IDE0053 (a lambda). mmca-page stages both files and applies these entries too.
    @{
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/TicketEdit.razor.cs'
        Marker = 'descriptionPair'
        Alternative = 'singleField'
        Lines = @(
            '    private void ClearFieldErrors() => _titleError = null;'
        )
    },
    @{
        Path = 'Tests/Hosts/UI/MMCA.Helpdesk.UI.Web.Tests/Pages/TicketPages/TicketsPageTests.cs'
        Marker = 'descriptionPair'
        Alternative = 'singleField'
        Lines = @(
            '        cut.WaitForAssertion(() => cut.Markup.Should().Contain(L["Validation.TitleRequired"].Value));'
        )
    },
    # The delete confirmation says what goes with the aggregate, and a flat one owns nothing. The
    # two characters outside ASCII are written by code so this script stays plain ASCII.
    @{
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/Tickets.resx'
        Marker = 'child'
        Alternative = 'childless'
        Lines = @(
            '  <data name="Dialog.Delete.Message" xml:space="preserve">'
            '    <value>Delete ticket #{0}?</value>'
            '  </data>'
        )
    },
    @{
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/Tickets.es.resx'
        Marker = 'child'
        Alternative = 'childless'
        Lines = @(
            '  <data name="Dialog.Delete.Message" xml:space="preserve">'
            "    <value>$([char]0xBF)Eliminar el ticket n.$([char]0xBA) {0}?</value>"
            '  </data>'
        )
    },
    @{
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/TicketDetail.resx'
        Marker = 'child'
        Alternative = 'childless'
        Lines = @(
            '  <data name="Dialog.Delete.Message" xml:space="preserve">'
            '    <value>Delete ticket #{0}?</value>'
            '  </data>'
        )
    },
    @{
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/TicketDetail.es.resx'
        Marker = 'child'
        Alternative = 'childless'
        Lines = @(
            '  <data name="Dialog.Delete.Message" xml:space="preserve">'
            "    <value>$([char]0xBF)Eliminar el ticket n.$([char]0xBA) {0}?</value>"
            '  </data>'
        )
    }
)

function Add-OptionAlternatives {
    param([string] $Root)

    foreach ($alternative in $optionAlternatives) {
        $full = Join-Path $Root $alternative.Path
        if (-not (Test-Path $full)) {
            throw "mmca-app: stage.ps1 declares an option alternative for $($alternative.Path), which is not in staging. The file moved; update `$optionAlternatives."
        }

        Add-EngineAlternative -Path $full -Marker $alternative.Marker -Alternative $alternative.Alternative -Lines $alternative.Lines -TemplateName 'mmca-app'
    }

    Write-Host "mmca-app: $($optionAlternatives.Count) option alternative(s) injected (webhooks off, English-only request culture, single-field page forms, the delete question of a flat aggregate, the sign-in tests without an owner or a status)"
}

# ---- the app without sign-in ---------------------------------------------------------------------
# The seed signs people in (the Identity module, both hosts wired, the first module behind
# [Authorize]), so it holds the signed-in branch of --sign-in. Everything that exists only for sign-in
# is a 'signIn' marker region or a whole file template.json drops; where the two shapes differ, the
# seed's text sits in a 'signInSwap' or 'signInSwapAlso' region and the text WITHOUT sign-in is
# injected beside it here as a 'noSignIn' region. That text is the seed's own from before it gained
# sign-in, kept verbatim in build/templates/without-sign-in/ (one file per swap point; build/ never
# ships), so the app without sign-in is the one the seed was and its tests are the ones it ran.
#
# Scope is which templates stage the file: 'app' (mmca-app), 'module' (mmca-module, which stages the
# first module's controller) and 'page' (mmca-page, which stages the pages). A file that is missing
# from a scope that names it, or a snippet that is missing or empty, throws.
$signInSnippets = Join-Path $PSScriptRoot 'without-sign-in'
$signInAlternatives = @(
    @{ Scope = @('app'); Path = 'Source/Hosts/MMCA.Helpdesk.Web/Program.cs'; Marker = 'signInSwap'; Snippet = 'web-program-authentication.txt' }
    @{ Scope = @('app'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Program.cs'; Marker = 'signInSwap'; Snippet = 'ui-program-api-client.txt' }
    @{ Scope = @('app'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/MMCA.Helpdesk.UI.Web.csproj'; Marker = 'signInSwap'; Snippet = 'ui-project-note.txt' }
    @{ Scope = @('app'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Routes.razor'; Marker = 'signInSwap'; Snippet = 'ui-routes.txt' }
    @{ Scope = @('app', 'page'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/Tickets.razor'; Marker = 'signInSwap'; Snippet = 'ui-list-requester.txt' }
    @{ Scope = @('app', 'page'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/TicketEdit.razor.cs'; Marker = 'signInSwap'; Snippet = 'ui-edit-requester.txt' }
    @{ Scope = @('app', 'module'); Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.API/Controllers/TicketsController.cs'; Marker = 'signInSwap'; Snippet = 'module-controller-attribute.txt' }
    # The author of a new child: the signed-in caller, decided by the API, or without sign-in the number
    # the page sends. $clientMethodSignInSnippets prints the client method's two forms for mmca-page.
    @{ Scope = @('app', 'module'); Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.API/Controllers/TicketsController.cs'; Marker = 'signInSwapAlso'; Snippet = 'module-controller-add-child.txt' }
    @{ Scope = @('app', 'module'); Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Shared/Tickets/AddCommentRequest.cs'; Marker = 'signInSwap'; Snippet = 'module-add-child-request.txt' }
    @{ Scope = @('app'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Services/HelpdeskApiClient.Tickets.cs'; Marker = 'signInSwap'; Snippet = 'ui-client-add-child.txt' }
    @{ Scope = @('app', 'page'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/TicketDetail.razor'; Marker = 'signInSwap'; Snippet = 'ui-detail-author.txt' }
    @{ Scope = @('app'); Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.API/Controllers/AuditHistoryController.cs'; Marker = 'signInSwapAlso'; Snippet = 'audit-history-usings.txt' }
    @{ Scope = @('app'); Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.API/Controllers/AuditHistoryController.cs'; Marker = 'signInSwap'; Snippet = 'audit-history-attribute.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/AnonymousEndpointTests.cs'; Marker = 'signInSwapAlso'; Snippet = 'test-anonymous-endpoints-summary.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/AnonymousEndpointTests.cs'; Marker = 'signInSwap'; Snippet = 'test-anonymous-endpoints.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/ArchitectureTests.cs'; Marker = 'signInSwap'; Snippet = 'test-pii-convention.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/ArchitectureTests.cs'; Marker = 'signInSwapAlso'; Snippet = 'test-pii-inventory-note.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Tickets/AuditHistoryControllerTests.cs'; Marker = 'signInSwap'; Snippet = 'test-audit-history-summary.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Tickets/AuditHistoryControllerTests.cs'; Marker = 'signInSwapAlso'; Snippet = 'test-audit-history-anonymous.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Tickets/TicketsControllerCommentAuthorTests.cs'; Marker = 'signInSwap'; Snippet = 'test-controller-child-author.txt' }
    @{ Scope = @('app', 'page'); Path = 'Tests/Hosts/UI/MMCA.Helpdesk.UI.Web.Tests/Pages/TicketPages/TicketDetailPageTests.cs'; Marker = 'signInSwap'; Snippet = 'test-ui-detail-author.txt' }
    @{ Scope = @('app'); Path = 'Tests/Integration/MMCA.Helpdesk.Integration.Tests/Infrastructure/HelpdeskIntegrationTestFixture.cs'; Marker = 'signInSwap'; Snippet = 'test-integration-data-sources.txt' }
    @{ Scope = @('app'); Path = 'Tests/Integration/MMCA.Helpdesk.Integration.Tests/Tenancy/TenantSeparationTests.cs'; Marker = 'signInSwap'; Snippet = 'test-tenant-separation.txt' }
    # Not a restored text: the round trip was written after sign-in, so its anonymous request helpers
    # are new, and they keep their tenant header in 'tenancy' regions for the shape without either.
    @{ Scope = @('app'); Path = 'Tests/Integration/MMCA.Helpdesk.Integration.Tests/Tickets/TicketRoundTripTests.cs'; Marker = 'signInSwap'; Snippet = 'test-integration-round-trip.txt' }
)

function Add-SignInAlternatives {
    param(
        [string] $Root,
        [string] $TemplateName,
        [ValidateSet('app', 'module', 'page')] [string] $Scope
    )

    $injected = 0
    foreach ($alternative in $signInAlternatives) {
        if (@($alternative.Scope) -notcontains $Scope) { continue }

        $full = Join-Path $Root $alternative.Path
        if (-not (Test-Path $full)) {
            throw "${TemplateName}: stage.ps1 declares a sign-in alternative for $($alternative.Path), which is not in staging. The file moved; update `$signInAlternatives."
        }
        $snippet = Join-Path $signInSnippets $alternative.Snippet
        $lines = @(if (Test-Path $snippet) { Get-Content $snippet })
        if ($lines.Count -eq 0) {
            throw "${TemplateName}: the text without sign-in for $($alternative.Path) ($snippet) is missing or empty, so that shape would keep the signed-in branch."
        }

        Add-EngineAlternative -Path $full -Marker $alternative.Marker -Alternative 'noSignIn' -Lines $lines -TemplateName $TemplateName
        $injected++
    }

    if ($injected -eq 0) {
        throw "${TemplateName}: no sign-in alternative is scoped to '$Scope', so an app without sign-in would get the signed-in branch of every swap point. Check the Scope values in `$signInAlternatives."
    }
    Write-Host "${TemplateName}: $injected sign-in alternative(s) injected (the text without sign-in beside each swap point)"
}

# ---- the app without tenancy ---------------------------------------------------------------------
# The seed is multi-tenant, so it holds the tenant-aware branch of --no-tenancy. The tenant-free shape
# is the SUBTRACTION of it: lines that exist only for tenancy are 'tenancy' regions, whole files leave
# through one (noTenancy) modifier in template.json, and only where a statement has to exist in both
# shapes and differ does the seed hold it in a 'tenancySwap' (or 'signInTenancySwap') region. The
# tenant-free text of each is the same statement with its tenant part taken out, kept in
# build/templates/without-tenancy/ (build/ never ships): one snippet file per file and marker, one
# block per region of that marker in file order, blocks separated by a line reading exactly
# '==== next swap ===='. Each block is injected beside its region as a 'noTenancy' (or
# 'signInNoTenancy') region, by the same Add-EngineAlternative every other swap uses.
#
# Scope is which templates stage the file, as in $signInAlternatives. A file missing from a scope that
# names it, a snippet that is missing or empty, an empty block, or a block count that differs from the
# file's region count throws: each is a shape that would keep the tenant-aware text.
$tenancySnippets = Join-Path $PSScriptRoot 'without-tenancy'
$tenancySwapSeparator = '==== next swap ===='
$tenancyAlternativeLabels = @{ 'tenancySwap' = 'noTenancy'; 'signInTenancySwap' = 'signInNoTenancy' }
$tenancyAlternatives = @(
    # Production code: the swap points decision 2 names (the account's email index, the first
    # administrator's seeding and settings) and the notes whose one sentence names the tenant.
    @{ Scope = @('app'); Path = 'Source/Hosting/MMCA.Helpdesk.AppHost/Program.cs'; Marker = 'tenancySwap'; Snippet = 'apphost-program.txt' }
    @{ Scope = @('app'); Path = 'Source/Hosting/MMCA.Helpdesk.AppHost/Program.cs'; Marker = 'signInTenancySwap'; Snippet = 'apphost-first-administrator.txt' }
    @{ Scope = @('app'); Path = 'Source/Hosts/MMCA.Helpdesk.Web/appsettings.json'; Marker = 'signInTenancySwap'; Snippet = 'web-appsettings.txt' }
    @{ Scope = @('app'); Path = 'Source/Hosts/MMCA.Helpdesk.Web/Program.cs'; Marker = 'tenancySwap'; Snippet = 'web-program.txt' }
    @{ Scope = @('app'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Program.cs'; Marker = 'tenancySwap'; Snippet = 'ui-program.txt' }
    @{ Scope = @('app'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Hosting/SignInHosting.cs'; Marker = 'tenancySwap'; Snippet = 'ui-sign-in-hosting.txt' }
    @{ Scope = @('app'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Services/HelpdeskApiClient.cs'; Marker = 'tenancySwap'; Snippet = 'ui-api-client.txt' }
    @{ Scope = @('app', 'module'); Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain/Tickets/Ticket.cs'; Marker = 'tenancySwap'; Snippet = 'tickets-ticket.txt' }
    @{ Scope = @('app', 'module'); Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain/Tickets/TicketComment.cs'; Marker = 'tenancySwap'; Snippet = 'tickets-ticket-comment.txt' }
    @{ Scope = @('app'); Path = 'Source/Modules/Identity/MMCA.Helpdesk.Identity.Domain/Users/User.cs'; Marker = 'tenancySwap'; Snippet = 'identity-user.txt' }
    @{ Scope = @('app'); Path = 'Source/Modules/Identity/MMCA.Helpdesk.Identity.Infrastructure/Persistence/EntityConfiguration/UserConfiguration.cs'; Marker = 'tenancySwap'; Snippet = 'identity-user-configuration.txt' }
    @{ Scope = @('app'); Path = 'Source/Modules/Identity/MMCA.Helpdesk.Identity.Infrastructure/Persistence/Seeding/FirstAdministratorSeeder.cs'; Marker = 'tenancySwap'; Snippet = 'identity-first-administrator-seeder.txt' }
    @{ Scope = @('app'); Path = 'Source/Modules/Identity/MMCA.Helpdesk.Identity.Infrastructure/Persistence/Seeding/FirstAdministratorSettings.cs'; Marker = 'tenancySwap'; Snippet = 'identity-first-administrator-settings.txt' }
    @{ Scope = @('app'); Path = 'Source/Modules/Identity/MMCA.Helpdesk.Identity.API/Seeding/IdentityModuleSeeder.cs'; Marker = 'tenancySwap'; Snippet = 'identity-module-seeder.txt' }
    @{ Scope = @('app'); Path = 'Source/Modules/Identity/MMCA.Helpdesk.Identity.Application/Users/Authentication/IdentityAuthenticationService.cs'; Marker = 'tenancySwap'; Snippet = 'identity-authentication-service.txt' }
    @{ Scope = @('app'); Path = 'README.md'; Marker = 'tenancySwap'; Snippet = 'readme.txt' }
    @{ Scope = @('app'); Path = 'README.md'; Marker = 'signInTenancySwap'; Snippet = 'readme-sign-in.txt' }
    @{ Scope = @('app'); Path = 'README.standalone.md'; Marker = 'tenancySwap'; Snippet = 'readme-standalone.txt' }
    # The deploy recipe: the custom domain becomes a list of host names, and the first administrator
    # is created for the whole app.
    @{ Scope = @('app'); Path = 'infra/main.bicep'; Marker = 'tenancySwap'; Snippet = 'bicep-main.txt' }
    @{ Scope = @('app'); Path = 'infra/main.bicep'; Marker = 'signInTenancySwap'; Snippet = 'bicep-main-sign-in.txt' }
    @{ Scope = @('app'); Path = 'infra/main.bicepparam'; Marker = 'tenancySwap'; Snippet = 'bicepparam.txt' }
    @{ Scope = @('app'); Path = 'infra/main.bicepparam'; Marker = 'signInTenancySwap'; Snippet = 'bicepparam-sign-in.txt' }
    @{ Scope = @('app'); Path = 'infra/DEPLOYMENT.md'; Marker = 'tenancySwap'; Snippet = 'deployment-md.txt' }
    @{ Scope = @('app'); Path = 'infra/DEPLOYMENT.md'; Marker = 'signInTenancySwap'; Snippet = 'deployment-md-sign-in.txt' }
    # Tests: the same statement with its tenant argument, tenant assertion or tenant word taken out.
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/ArchitectureTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-architecture.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Hosting/AppHostOriginSigningTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-apphost-origin-signing.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Hosting/AppHostSignInSecretsTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-apphost-sign-in-secrets.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/MiddlewarePipelineOrderTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-middleware-pipeline-order.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Notifications/NotificationHostWiringTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-notification-host-wiring.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Security/EntityReadScopeDeclarationTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-entity-read-scope.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/TicketsExportScopeTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-tickets-export-scope.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Identity/UserEmailIndexTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-user-email-index.txt' }
    @{ Scope = @('app'); Path = 'Tests/Hosts/UI/MMCA.Helpdesk.UI.Web.Tests/SignIn/SameOriginProxyTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-ui-same-origin-proxy.txt' }
    @{ Scope = @('app'); Path = 'Tests/Hosts/UI/MMCA.Helpdesk.UI.Web.Tests/SignIn/SignInPagesTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-ui-sign-in-pages.txt' }
    @{ Scope = @('app'); Path = 'Tests/Modules/Identity/MMCA.Helpdesk.Identity.Application.Tests/Support/InMemoryAccountStore.cs'; Marker = 'tenancySwap'; Snippet = 'test-identity-account-store.txt' }
    @{ Scope = @('app'); Path = 'Tests/Modules/Identity/MMCA.Helpdesk.Identity.Application.Tests/Support/IdentityApplicationHarness.cs'; Marker = 'tenancySwap'; Snippet = 'test-identity-harness.txt' }
    @{ Scope = @('app'); Path = 'Tests/Modules/Identity/MMCA.Helpdesk.Identity.Application.Tests/Seeding/FirstAdministratorSeederTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-identity-seeder.txt' }
    @{ Scope = @('app'); Path = 'Tests/Modules/Identity/MMCA.Helpdesk.Identity.Application.Tests/Users/Authentication/IdentityAuthenticationServiceTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-identity-authentication.txt' }
    @{ Scope = @('app'); Path = 'Tests/Integration/MMCA.Helpdesk.Integration.Tests/Infrastructure/ApiCallers.cs'; Marker = 'tenancySwap'; Snippet = 'test-integration-api-callers.txt' }
    @{ Scope = @('app'); Path = 'Tests/Integration/MMCA.Helpdesk.Integration.Tests/Identity/SignInEndToEndTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-integration-sign-in.txt' }
    @{ Scope = @('app'); Path = 'Tests/Integration/MMCA.Helpdesk.Integration.Tests/Tickets/TicketsSignInEndToEndTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-integration-tickets-sign-in.txt' }
    @{ Scope = @('app'); Path = 'Tests/Integration/MMCA.Helpdesk.Integration.Tests/Tickets/TicketRoundTripTests.cs'; Marker = 'tenancySwap'; Snippet = 'test-integration-round-trip.txt' }
)

function Add-TenancyAlternatives {
    param(
        [string] $Root,
        [string] $TemplateName,
        [ValidateSet('app', 'module', 'page')] [string] $Scope
    )

    $injected = 0
    foreach ($alternative in $tenancyAlternatives) {
        if (@($alternative.Scope) -notcontains $Scope) { continue }

        $full = Join-Path $Root $alternative.Path
        if (-not (Test-Path $full)) {
            throw "${TemplateName}: stage.ps1 declares a tenancy alternative for $($alternative.Path), which is not in staging. The file moved; update `$tenancyAlternatives."
        }
        if (-not $tenancyAlternativeLabels.ContainsKey($alternative.Marker)) {
            throw "${TemplateName}: the tenancy alternative for $($alternative.Path) anchors on '$($alternative.Marker)', which is not a tenancy swap label ($($tenancyAlternativeLabels.Keys -join ', '))."
        }
        $snippet = Join-Path $tenancySnippets $alternative.Snippet
        $snippetLines = @(if (Test-Path $snippet) { Get-Content $snippet })
        if ($snippetLines.Count -eq 0) {
            throw "${TemplateName}: the text without tenancy for $($alternative.Path) ($snippet) is missing or empty, so that shape would keep the tenant-aware branch."
        }

        $blocks = [System.Collections.Generic.List[object]]::new()
        $current = [System.Collections.Generic.List[string]]::new()
        foreach ($line in $snippetLines) {
            if ($line -eq $tenancySwapSeparator) {
                $blocks.Add(@($current))
                $current = [System.Collections.Generic.List[string]]::new()
            } else {
                $current.Add($line)
            }
        }
        $blocks.Add(@($current))
        foreach ($block in $blocks) {
            if (@($block | Where-Object { $_.Trim() }).Count -eq 0) {
                throw "${TemplateName}: $snippet holds an empty block. A swap with nothing on its tenant-free side is a removal: mark it 'tenancy' in the seed instead."
            }
        }

        # One block per region, in file order. Each injection is found and placed by its END marker,
        # and Add-EngineAlternative wants that marker to be unique, so every region but the one being
        # injected beside is renamed out of the way first and restored after.
        $text = Get-Content $full -Raw
        $endPattern = "(?m)^([ \t]*(?://+|<!--|@\*|#)\s*template:end\s+)$([regex]::Escape($alternative.Marker))\b"
        $regionCount = ([regex]::Matches($text, $endPattern)).Count
        if ($regionCount -ne $blocks.Count) {
            throw "${TemplateName}: $($alternative.Path) has $regionCount '$($alternative.Marker)' region(s) but $snippet holds $($blocks.Count) block(s). A region was added, removed or moved; keep the two in step, one block per region in file order."
        }

        $parked = "$($alternative.Marker)Parked"
        for ($index = $blocks.Count - 1; $index -ge 0; $index--) {
            $text = Get-Content $full -Raw
            $ends = @([regex]::Matches($text, $endPattern))
            $builder = [System.Text.StringBuilder]::new($text)
            for ($other = $ends.Count - 1; $other -ge 0; $other--) {
                if ($other -eq $index) { continue }
                $at = $ends[$other].Index + $ends[$other].Groups[1].Length
                [void] $builder.Remove($at, $alternative.Marker.Length).Insert($at, $parked)
            }
            Set-Content -Path $full -Value $builder.ToString() -NoNewline

            Add-EngineAlternative -Path $full -Marker $alternative.Marker -Alternative $tenancyAlternativeLabels[$alternative.Marker] -Lines $blocks[$index] -TemplateName $TemplateName

            $restored = [regex]::Replace((Get-Content $full -Raw), "(?m)^([ \t]*(?://+|<!--|@\*|#)\s*template:end\s+)$([regex]::Escape($parked))\b", "`${1}$($alternative.Marker)")
            Set-Content -Path $full -Value $restored -NoNewline
        }
        $injected += $blocks.Count
    }

    if ($Scope -eq 'app' -and $injected -eq 0) {
        throw "${TemplateName}: no tenancy alternative is scoped to '$Scope', so an app without tenancy would get the tenant-aware branch of every swap point. Check the Scope values in `$tenancyAlternatives."
    }
    Write-Host "${TemplateName}: $injected tenancy alternative(s) injected (the text without tenancy beside each swap point)"
}

# ---- the app without a broker --------------------------------------------------------------------
# The seed runs over a message broker (the AppHost starts one and attaches it to the API host, the API
# host registers the Azure Service Bus transport and declares its consumers), so it holds the broker
# branch of --broker. Everything that exists only for the broker is a 'broker' marker region or a
# whole file template.json drops under (!includeBroker); where the two shapes differ, the seed's text
# sits in a 'brokerSwap' region and the text WITHOUT a broker is injected beside it here as a
# 'noBroker' region. That text is the seed's own from before it gained the broker, kept verbatim in
# build/templates/without-broker/ (one file per swap point; build/ never ships). mmca-app's alone:
# neither mmca-module nor mmca-page stages a file that names the broker.
$brokerSnippets = Join-Path $PSScriptRoot 'without-broker'
$brokerAlternatives = @(
    @{ Path = 'Source/Hosts/MMCA.Helpdesk.Web/Program.cs'; Snippet = 'web-program-broker-call.txt' }
    @{ Path = 'infra/DEPLOYMENT.md'; Snippet = 'deployment-md-not-included.txt' }
)

function Add-BrokerAlternatives {
    param([string] $Root)

    foreach ($alternative in $brokerAlternatives) {
        $full = Join-Path $Root $alternative.Path
        if (-not (Test-Path $full)) {
            throw "mmca-app: stage.ps1 declares a broker alternative for $($alternative.Path), which is not in staging. The file moved; update `$brokerAlternatives."
        }
        $snippet = Join-Path $brokerSnippets $alternative.Snippet
        $lines = @(if (Test-Path $snippet) { Get-Content $snippet })
        if ($lines.Count -eq 0) {
            throw "mmca-app: the text without a broker for $($alternative.Path) ($snippet) is missing or empty, so that shape would keep the broker branch."
        }

        Add-EngineAlternative -Path $full -Marker 'brokerSwap' -Alternative 'noBroker' -Lines $lines -TemplateName 'mmca-app'
    }

    Write-Host "mmca-app: $($brokerAlternatives.Count) broker alternative(s) injected (the text without a broker beside each swap point)"
}

# ---- the app without live messages, and without the worked example ------------------------------
# The seed sends live messages (the API host serves the framework's SignalR hub, the UI host renders
# the listener) and carries the worked example (a status change tells the requester), so it holds the
# branch of --notifications with a status and an owner. Everything that exists only for live messages
# is a 'notifications' region, only for the example a 'notificationsExample' region, or a whole file
# template.json drops under (!includeNotifications) or (!includeNotificationsExample). Where a
# passage must exist in both shapes and differ, the seed's text sits in a swap region and the other
# text is injected beside it here:
#   notificationsSwap        -> noNotifications         the text without the option
#   notificationsExampleSwap -> notificationsNoExample  the text without the example; for the changed
#                                                       event and its raise, the seed's text at commit
#                                                       d0a9431, verbatim
#   notificationsBrokerSwap  -> notificationsNoBroker   a wiring test's host composition without the
#                                                       broker's shared helper, which leaves with it
# The texts live in build/templates/without-notifications/ (build/ never ships): one snippet file per
# file and marker, one block per region of that marker in file order, blocks separated by the
# tenancy separator line. Scope is which templates stage the file, as in $tenancyAlternatives; a
# missing file, a missing or empty snippet, an empty block or a block count that differs from the
# file's region count throws.
$notificationsSnippets = Join-Path $PSScriptRoot 'without-notifications'
$notificationsAlternativeLabels = @{
    'notificationsSwap'        = 'noNotifications'
    'notificationsExampleSwap' = 'notificationsNoExample'
    'notificationsBrokerSwap'  = 'notificationsNoBroker'
}
$notificationsAlternatives = @(
    @{ Scope = @('app'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Program.cs'; Marker = 'notificationsSwap'; Snippet = 'ui-program.txt' }
    @{ Scope = @('app'); Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Program.cs'; Marker = 'notificationsExampleSwap'; Snippet = 'ui-program-example.txt' }
    @{ Scope = @('app', 'module'); Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain/Tickets/DomainEvents/TicketChanged.cs'; Marker = 'notificationsExampleSwap'; Snippet = 'tickets-ticket-changed.txt' }
    @{ Scope = @('app', 'module'); Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain/Tickets/Ticket.cs'; Marker = 'notificationsExampleSwap'; Snippet = 'tickets-ticket.txt' }
    @{ Scope = @('app'); Path = 'infra/main.bicep'; Marker = 'notificationsSwap'; Snippet = 'bicep-main.txt' }
    # Tests: the same statement with the requester taken out, and the host composition without the
    # broker's helper.
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Notifications/NotificationHostSettingsTests.cs'; Marker = 'notificationsExampleSwap'; Snippet = 'test-notification-host-settings.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Notifications/NotificationHostWiringTests.cs'; Marker = 'notificationsExampleSwap'; Snippet = 'test-notification-host-wiring.txt' }
    @{ Scope = @('app'); Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Notifications/NotificationHostWiringTests.cs'; Marker = 'notificationsBrokerSwap'; Snippet = 'test-notification-host-wiring-composition.txt' }
)

function Add-NotificationsAlternatives {
    param(
        [string] $Root,
        [string] $TemplateName,
        [ValidateSet('app', 'module')] [string] $Scope
    )

    $injected = 0
    foreach ($alternative in $notificationsAlternatives) {
        if (@($alternative.Scope) -notcontains $Scope) { continue }

        $full = Join-Path $Root $alternative.Path
        if (-not (Test-Path $full)) {
            throw "${TemplateName}: stage.ps1 declares a live-message alternative for $($alternative.Path), which is not in staging. The file moved; update `$notificationsAlternatives."
        }
        if (-not $notificationsAlternativeLabels.ContainsKey($alternative.Marker)) {
            throw "${TemplateName}: the live-message alternative for $($alternative.Path) anchors on '$($alternative.Marker)', which is not a live-message swap label ($($notificationsAlternativeLabels.Keys -join ', '))."
        }
        $snippet = Join-Path $notificationsSnippets $alternative.Snippet
        $snippetLines = @(if (Test-Path $snippet) { Get-Content $snippet })
        if ($snippetLines.Count -eq 0) {
            throw "${TemplateName}: the other text for $($alternative.Path) ($snippet) is missing or empty, so that shape would keep the seed's branch."
        }

        $blocks = [System.Collections.Generic.List[object]]::new()
        $current = [System.Collections.Generic.List[string]]::new()
        foreach ($line in $snippetLines) {
            if ($line -eq $tenancySwapSeparator) {
                $blocks.Add(@($current))
                $current = [System.Collections.Generic.List[string]]::new()
            } else {
                $current.Add($line)
            }
        }
        $blocks.Add(@($current))
        foreach ($block in $blocks) {
            if (@($block | Where-Object { $_.Trim() }).Count -eq 0) {
                throw "${TemplateName}: $snippet holds an empty block. A swap with nothing on its other side is a removal: mark it 'notifications' or 'notificationsExample' in the seed instead."
            }
        }

        # One block per region, in file order, each anchored on a unique END marker: every region but
        # the one being injected beside is parked under another label first and restored after.
        $text = Get-Content $full -Raw
        $endPattern = "(?m)^([ \t]*(?://+|<!--|@\*|#)\s*template:end\s+)$([regex]::Escape($alternative.Marker))\b"
        $regionCount = ([regex]::Matches($text, $endPattern)).Count
        if ($regionCount -ne $blocks.Count) {
            throw "${TemplateName}: $($alternative.Path) has $regionCount '$($alternative.Marker)' region(s) but $snippet holds $($blocks.Count) block(s). A region was added, removed or moved; keep the two in step, one block per region in file order."
        }

        $parked = "$($alternative.Marker)Parked"
        for ($index = $blocks.Count - 1; $index -ge 0; $index--) {
            $text = Get-Content $full -Raw
            $ends = @([regex]::Matches($text, $endPattern))
            $builder = [System.Text.StringBuilder]::new($text)
            for ($other = $ends.Count - 1; $other -ge 0; $other--) {
                if ($other -eq $index) { continue }
                $at = $ends[$other].Index + $ends[$other].Groups[1].Length
                [void] $builder.Remove($at, $alternative.Marker.Length).Insert($at, $parked)
            }
            Set-Content -Path $full -Value $builder.ToString() -NoNewline

            Add-EngineAlternative -Path $full -Marker $alternative.Marker -Alternative $notificationsAlternativeLabels[$alternative.Marker] -Lines $blocks[$index] -TemplateName $TemplateName

            $restored = [regex]::Replace((Get-Content $full -Raw), "(?m)^([ \t]*(?://+|<!--|@\*|#)\s*template:end\s+)$([regex]::Escape($parked))\b", "`${1}$($alternative.Marker)")
            Set-Content -Path $full -Value $restored -NoNewline
        }
        $injected += $blocks.Count
    }

    if ($injected -eq 0) {
        throw "${TemplateName}: no live-message alternative is scoped to '$Scope', so the shape without the option would keep the seed's branch of every swap point. Check the Scope values in `$notificationsAlternatives."
    }
    Write-Host "${TemplateName}: $injected live-message alternative(s) injected (the text without the option or its example beside each swap point)"
}

# mmca-module generates a LATER module, which never carries the worked example (it is the first
# module's, and the option is mmca-app's), and declares no symbol for the option: a condition on an
# undeclared symbol is silently false, which would keep the swap points' seed branch. So its staging
# resolves the option to OFF here, after Add-NotificationsAlternatives has injected the other text:
# the example's files leave, every positive region leaves with its content, and every negative region
# keeps its content and loses its two marker lines. A label the module staging does not expect, or a
# file the example should have taken with it, throws.
$notificationsModuleOff = @('notifications', 'notificationsExample', 'notificationsSwap', 'notificationsExampleSwap', 'notificationsBrokerSwap')
$notificationsModuleOn = @('noNotifications', 'notificationsNoExample', 'notificationsNoBroker')
$notificationsModuleFiles = @(
    'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Application/Tickets/DomainEventHandlers/NotifyRequesterOfStatusChangeHandler.cs'
    'Tests/Modules/Tickets/MMCA.Helpdesk.Tickets.Application.Tests/Notifications'
)

function Resolve-ModuleNotifications {
    param([string] $Root, [string] $TemplateName)

    foreach ($relative in $notificationsModuleFiles) {
        $full = Join-Path $Root $relative
        if (-not (Test-Path $full)) {
            throw "${TemplateName}: $relative is not in staging, so the module template's removal of the worked example has nothing to remove. The file moved; update `$notificationsModuleFiles."
        }
        Remove-Item -Path $full -Recurse -Force
    }

    $resolved = 0
    foreach ($file in Get-ChildItem -Path $Root -Recurse -File -Force) {
        $text = Get-Content $file.FullName -Raw
        if (-not $text -or $text -notmatch 'template:(begin|end)\s+(notifications|noNotifications)') { continue }

        $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
        $lines = $text -split "`r?`n"
        $kept = [System.Collections.Generic.List[string]]::new()
        $dropping = $null
        $depth = 0
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $match = [regex]::Match($lines[$i], $markerPattern)
            $label = if ($match.Success) { $match.Groups['label'].Value } else { $null }
            if ($dropping) {
                if ($label -eq $dropping) { $depth += if ($match.Groups['kind'].Value -eq 'begin') { 1 } else { -1 } }
                if ($depth -eq 0) { $dropping = $null }
                continue
            }
            if ($label -and $notificationsModuleOff -contains $label) {
                if ($match.Groups['kind'].Value -ne 'begin') { throw "${TemplateName}: $($file.FullName) line $($i + 1) closes '$label' that was never opened." }
                $dropping = $label
                $depth = 1
                $resolved++
                continue
            }
            if ($label -and $notificationsModuleOn -contains $label) { continue }
            if ($label -and $label -like 'notifications*') {
                throw "${TemplateName}: $($file.FullName) line $($i + 1) carries the live-message label '$label', which the module staging does not resolve. Add it to `$notificationsModuleOff or `$notificationsModuleOn."
            }
            $kept.Add($lines[$i])
        }
        if ($dropping) { throw "${TemplateName}: $($file.FullName) ends inside an unclosed '$dropping' region." }

        Set-Content -Path $file.FullName -Value ($kept -join $newline) -NoNewline
    }

    Write-Host "${TemplateName}: the live-message option resolved to off ($resolved region(s) and the worked example's files removed; a later module carries no example)"
}

# The copy-only documents (the agent guidance, the slice skill) and the copy-only wire-up script ship
# unprocessed, so no marker region can reach them through dotnet new. Each keeps ONE source in the
# overlay with 'tenancy' and 'noTenancy' regions written as comments of its own kind ('<!-- -->' in
# Markdown, '#' in PowerShell), and this derives both shapes from it: the tenant-aware copy in place
# (the 'noTenancy' text dropped), the tenant-free copy beside it as <name>.notenancy<ext> (the 'tenancy'
# text dropped), each with every marker line removed. template.json renames the variant into place
# under (noTenancy) and drops it otherwise. A file that has lost its regions, an unbalanced region or
# any other label throws, because both copies would then say the same thing.
$tenancyVariantFiles = @('AGENTS.md', '.claude/skills/slice/SKILL.md', 'build/add-module.ps1')

function Get-TenancyVariantPath {
    param([string] $Relative)

    $directory = [IO.Path]::GetDirectoryName($Relative)
    $leaf = [IO.Path]::GetFileNameWithoutExtension($Relative) + '.notenancy' + [IO.Path]::GetExtension($Relative)
    if ($directory) { (Join-Path $directory $leaf) -replace '\\', '/' } else { $leaf }
}

function Split-TenancyVariants {
    param([string] $Root)

    foreach ($relative in $tenancyVariantFiles) {
        $full = Join-Path $Root $relative
        if (-not (Test-Path $full)) {
            throw "mmca-app: $relative did not reach staging, so its tenant-free copy cannot be derived. Check build/templates/overlay/mmca-app/."
        }

        $text = Get-Content $full -Raw
        $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
        $lines = $text -split "`r?`n"
        $aware = [System.Collections.Generic.List[string]]::new()
        $free = [System.Collections.Generic.List[string]]::new()
        $open = $null
        $counts = @{ 'tenancy' = 0; 'noTenancy' = 0 }
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $match = [regex]::Match($lines[$i], $markerPattern)
            if (-not $match.Success) {
                if ($lines[$i] -match 'template:(begin|end)') {
                    throw "mmca-app: $relative line $($i + 1) looks like a template marker but does not parse: '$($lines[$i].Trim())'."
                }
                if ($open -ne 'noTenancy') { $aware.Add($lines[$i]) }
                if ($open -ne 'tenancy') { $free.Add($lines[$i]) }
                continue
            }

            $label = $match.Groups['label'].Value
            # The broker's regions pass through to both copies untouched: Split-BrokerVariants derives
            # the broker shape from each of them afterwards, and Split-NotificationsVariants the
            # live-message shape after that. They may not sit inside a tenancy region, or one copy
            # would keep a begin line whose end line it lost.
            if (($brokerVariantFiles -contains $relative -and $brokerVariantLabels -contains $label) -or
                ($notificationsVariantFiles -contains $relative -and $notificationsVariantLabels -contains $label)) {
                if ($open) { throw "mmca-app: $relative line $($i + 1) opens or closes '$label' inside '$open'. Copy-only regions do not nest." }
                $aware.Add($lines[$i])
                $free.Add($lines[$i])
                continue
            }
            if (-not $counts.ContainsKey($label)) {
                throw "mmca-app: $relative line $($i + 1) uses the marker label '$label'. A copy-only file carries only 'tenancy' and 'noTenancy' regions (and the agent guidance 'broker' and 'noBroker' ones): nothing else converts them."
            }
            if ($match.Groups['kind'].Value -eq 'begin') {
                if ($open) { throw "mmca-app: $relative line $($i + 1) opens '$label' inside '$open'. Copy-only regions do not nest." }
                $open = $label
                $counts[$label]++
            } else {
                if ($open -ne $label) { throw "mmca-app: $relative line $($i + 1) closes '$label' while '$open' is open." }
                $open = $null
            }
        }
        if ($open) { throw "mmca-app: $relative ends inside an unclosed '$open' region." }
        if ($counts['tenancy'] -eq 0) {
            throw "mmca-app: $relative carries no 'tenancy' region, so its tenant-free copy would say what the tenant-aware one says. Restore the regions in build/templates/overlay/mmca-app/$relative, or drop it from `$tenancyVariantFiles and template.json together."
        }

        Set-Content -Path $full -Value ($aware -join $newline) -NoNewline
        Set-Content -Path (Join-Path $Root (Get-TenancyVariantPath $relative)) -Value ($free -join $newline) -NoNewline
    }

    Write-Host "mmca-app: tenant-free copies derived for $($tenancyVariantFiles.Count) copy-only file(s) ($($tenancyVariantFiles -join ', '))"
}

# The agent guidance also reads differently over a broker (the outbox is always on there, and the
# host declares the events it consumes). Its one overlay source keeps 'broker' and 'noBroker' regions
# beside its tenancy ones; Split-TenancyVariants passes them through to both tenancy copies, and this
# derives the broker shape of each: the copy without a broker in place (the 'broker' text dropped)
# and <name>.broker<ext> beside it (the 'noBroker' text dropped), each with every marker line removed.
# template.json renames the right one into place under includeBroker and drops the broker copies
# otherwise. A file that has lost its regions, an unbalanced or nested region or any other label throws.
$brokerVariantFiles = @('AGENTS.md')
$brokerVariantLabels = @('broker', 'noBroker')

function Get-BrokerVariantPath {
    param([string] $Relative)

    $directory = [IO.Path]::GetDirectoryName($Relative)
    $leaf = [IO.Path]::GetFileNameWithoutExtension($Relative) + '.broker' + [IO.Path]::GetExtension($Relative)
    if ($directory) { (Join-Path $directory $leaf) -replace '\\', '/' } else { $leaf }
}

function Split-BrokerVariants {
    param([string] $Root)

    $derived = 0
    foreach ($relative in $brokerVariantFiles) {
        foreach ($shape in @($relative, (Get-TenancyVariantPath $relative))) {
            $full = Join-Path $Root $shape
            if (-not (Test-Path $full)) {
                throw "mmca-app: $shape did not reach staging, so its broker copy cannot be derived. Check build/templates/overlay/mmca-app/."
            }

            $text = Get-Content $full -Raw
            $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
            $lines = $text -split "`r?`n"
            $without = [System.Collections.Generic.List[string]]::new()
            $with = [System.Collections.Generic.List[string]]::new()
            $open = $null
            $counts = @{ 'broker' = 0; 'noBroker' = 0 }
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $match = [regex]::Match($lines[$i], $markerPattern)
                if (-not $match.Success) {
                    if ($lines[$i] -match 'template:(begin|end)') {
                        throw "mmca-app: $shape line $($i + 1) looks like a template marker but does not parse: '$($lines[$i].Trim())'."
                    }
                    if ($open -ne 'broker') { $without.Add($lines[$i]) }
                    if ($open -ne 'noBroker') { $with.Add($lines[$i]) }
                    continue
                }

                $label = $match.Groups['label'].Value
                # The live-message regions pass through to both broker copies untouched, for
                # Split-NotificationsVariants; they may not sit inside a broker region.
                if ($notificationsVariantFiles -contains $relative -and $notificationsVariantLabels -contains $label) {
                    if ($open) { throw "mmca-app: $shape line $($i + 1) opens or closes '$label' inside '$open'. Copy-only regions do not nest." }
                    $without.Add($lines[$i])
                    $with.Add($lines[$i])
                    continue
                }
                if (-not $counts.ContainsKey($label)) {
                    throw "mmca-app: $shape line $($i + 1) still carries the marker label '$label' after the tenancy split."
                }
                if ($match.Groups['kind'].Value -eq 'begin') {
                    if ($open) { throw "mmca-app: $shape line $($i + 1) opens '$label' inside '$open'. Copy-only regions do not nest." }
                    $open = $label
                    $counts[$label]++
                } else {
                    if ($open -ne $label) { throw "mmca-app: $shape line $($i + 1) closes '$label' while '$open' is open." }
                    $open = $null
                }
            }
            if ($open) { throw "mmca-app: $shape ends inside an unclosed '$open' region." }
            if ($counts['broker'] -eq 0 -or $counts['noBroker'] -eq 0) {
                throw "mmca-app: $shape carries no 'broker' or no 'noBroker' region, so its broker copy would say what the other says. Restore the regions in build/templates/overlay/mmca-app/$relative, or drop it from `$brokerVariantFiles and template.json together."
            }

            Set-Content -Path $full -Value ($without -join $newline) -NoNewline
            Set-Content -Path (Join-Path $Root (Get-BrokerVariantPath $shape)) -Value ($with -join $newline) -NoNewline
            $derived++
        }
    }

    Write-Host "mmca-app: broker copies derived for $derived copy-only file(s) ($($brokerVariantFiles -join ', ') and its tenant-free copy)"
}

# The agent guidance reads differently with live messages too (how a handler sends one, and why the
# deployed API runs one replica). Its one overlay source keeps 'notifications' and 'noNotifications'
# regions (the second optional) beside its tenancy and broker ones; both earlier splits pass them
# through, and this derives
# the live-message shape of each of the four copies: the copy without the option in place (the
# 'notifications' text dropped) and <name>.notifications<ext> beside it (the 'noNotifications' text
# dropped), each with every marker line removed. template.json renames the right one of the eight
# into place under includeNotifications and drops the live-message copies otherwise. Markers cannot
# reach a copy-only file through dotnet new, which is why the guidance is eight files rather than
# four with regions. A file that has lost its regions, an unbalanced or nested region or any other
# label throws.
$notificationsVariantFiles = @('AGENTS.md')
$notificationsVariantLabels = @('notifications', 'noNotifications')

function Get-NotificationsVariantPath {
    param([string] $Relative)

    $directory = [IO.Path]::GetDirectoryName($Relative)
    $leaf = [IO.Path]::GetFileNameWithoutExtension($Relative) + '.notifications' + [IO.Path]::GetExtension($Relative)
    if ($directory) { (Join-Path $directory $leaf) -replace '\\', '/' } else { $leaf }
}

function Split-NotificationsVariants {
    param([string] $Root)

    $derived = 0
    foreach ($relative in $notificationsVariantFiles) {
        $tenancyShapes = @($relative, (Get-TenancyVariantPath $relative))
        $shapes = @($tenancyShapes) + @($tenancyShapes | ForEach-Object { Get-BrokerVariantPath $_ })
        foreach ($shape in $shapes) {
            $full = Join-Path $Root $shape
            if (-not (Test-Path $full)) {
                throw "mmca-app: $shape did not reach staging, so its live-message copy cannot be derived. Check build/templates/overlay/mmca-app/ and the two earlier splits."
            }

            $text = Get-Content $full -Raw
            $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
            $lines = $text -split "`r?`n"
            $without = [System.Collections.Generic.List[string]]::new()
            $with = [System.Collections.Generic.List[string]]::new()
            $open = $null
            $counts = @{ 'notifications' = 0; 'noNotifications' = 0 }
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $match = [regex]::Match($lines[$i], $markerPattern)
                if (-not $match.Success) {
                    if ($lines[$i] -match 'template:(begin|end)') {
                        throw "mmca-app: $shape line $($i + 1) looks like a template marker but does not parse: '$($lines[$i].Trim())'."
                    }
                    if ($open -ne 'notifications') { $without.Add($lines[$i]) }
                    if ($open -ne 'noNotifications') { $with.Add($lines[$i]) }
                    continue
                }

                $label = $match.Groups['label'].Value
                if (-not $counts.ContainsKey($label)) {
                    throw "mmca-app: $shape line $($i + 1) still carries the marker label '$label' after the tenancy and broker splits."
                }
                if ($match.Groups['kind'].Value -eq 'begin') {
                    if ($open) { throw "mmca-app: $shape line $($i + 1) opens '$label' inside '$open'. Copy-only regions do not nest." }
                    $open = $label
                    $counts[$label]++
                } else {
                    if ($open -ne $label) { throw "mmca-app: $shape line $($i + 1) closes '$label' while '$open' is open." }
                    $open = $null
                }
            }
            if ($open) { throw "mmca-app: $shape ends inside an unclosed '$open' region." }
            # A 'noNotifications' region is allowed but not required: the guidance without the option
            # says nothing about it (smoke.ps1 sweeps those copies for the option's names).
            if ($counts['notifications'] -eq 0) {
                throw "mmca-app: $shape carries no 'notifications' region, so its live-message copy would say what the other says. Restore the region in build/templates/overlay/mmca-app/$relative, or drop it from `$notificationsVariantFiles and template.json together."
            }

            Set-Content -Path $full -Value ($without -join $newline) -NoNewline
            Set-Content -Path (Join-Path $Root (Get-NotificationsVariantPath $shape)) -Value ($with -join $newline) -NoNewline
            $derived++
        }
    }

    Write-Host "mmca-app: live-message copies derived for $derived copy-only file(s) ($($notificationsVariantFiles -join ', ') and its tenancy and broker copies)"
}

# ---- rewrites that apply to mmca-module only -----------------------------------------------------
# mmca-app generates the FIRST module of a solution and mmca-module generates a LATER one, and on one
# point those are not the same thing at all: the first module is the solution's Default data source
# and a later one never is. Default is decided by the host's top-level connection string, which names
# the first module's database, and under an orchestrator by whichever data-source call runs last,
# which build/add-module.ps1 keeps as the first module's for exactly this reason.
#
# It matters because the framework puts its Default-source-only tables (ScheduledJobs) in the model of
# whichever source IS Default. The seed's design-time factory names the same connection twice, top
# level and under its own logical name, so the resolver collapses it onto Default and the scaffolded
# model carries those tables: correct for the first module, and wrong for every later one. EF refuses
# to migrate a database whose model has pending changes, so a second module scaffolded that way does
# not produce a subtly different schema, it stops the host from starting.
#
# The seed cannot hold both shapes (it IS a one-module app, and its factory has to stay right), so the
# module-only shape is applied HERE, to the staged copy, the same way the engine alternatives are. An
# anchor that no longer matches exactly once throws rather than shipping a module template whose first
# migration is unusable.
$moduleOnlyRewrites = @(
    @{
        Path = 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets/DesignTimeSQLServerDbContextFactory.cs'
        Description = 'the design-time remark about collapsing onto the Default source'
        From = @'
/// The top-level connection string and the <c>Tickets</c> entry carry the SAME value on purpose. That
/// is exactly what the host injects for the <c>Tickets</c> data source at run time, and the resolver
/// collapses a logical name onto <c>Default</c> when the two connections match.
/// The scaffolded model therefore matches the running one, which matters for the framework tables that
/// are Default-source-only (<c>ScheduledJobs</c>). Point <c>HELPDESK_TICKETS_SQL</c> at a real database
/// to apply.
'@
        To = @'
/// This declares the <c>Tickets</c> data source plus a PLACEHOLDER top-level connection whose
/// identity matches no real database. A module added to an existing solution is never that
/// solution's <c>Default</c> source: the first module keeps that role. The placeholder matters
/// because the resolver seeds <c>Default</c> from a factory's single named entry when no top-level
/// connection exists (the same collapse a matching top-level value causes), which would scaffold the
/// Default-source-only framework tables (<c>ScheduledJobs</c>) into this module's migrations. They
/// are not in the running model, and EF refuses to migrate a database whose model has pending
/// changes, so the host would stop at startup rather than merely drift. The placeholder is never
/// used to connect. Point <c>HELPDESK_TICKETS_SQL</c> at a real database to apply.
'@
    },
    @{
        Path = 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets/DesignTimeSQLServerDbContextFactory.cs'
        Description = 'the top-level connection string a later module must not claim'
        From = @'
            options.DataSourceName = "Tickets";
            options.ConnectionStrings = new ConnectionStringSettings { SQLServerConnectionString = connectionString };
'@
        To = @'
            options.DataSourceName = "Tickets";

            // A deliberately unmatchable placeholder: with NO top-level connection the resolver seeds
            // Default from this factory's single named entry, which would pull the Default-source-only
            // framework tables (ScheduledJobs) into this module's migrations. Never used to connect.
            options.ConnectionStrings = new ConnectionStringSettings { SQLServerConnectionString = "Server=localhost;Database=__AppDefaultPlaceholder" };
'@
    },
    @{
        # The webhook subscription table is mapped only into the source Webhooks:DataSourceName names
        # (Default), so the running model of a later module never has it. The design-time switch maps
        # it into whichever source the factory builds, so a later module that kept the flag would
        # scaffold a table its runtime model lacks, and EF refuses to migrate a database whose model
        # has pending changes.
        Path = 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets/DesignTimeSQLServerDbContextFactory.cs'
        Description = 'the design-time webhook switch a later module must not carry'
        From = @'
            // Framework tables that only exist when the host opts in. Keep these in step with the host's
            // AuditTrail:Enabled / Scheduler:Enabled / Webhooks:Enabled, or the scaffolded model drifts
            // from the running one.
            // template:begin tenancy
            // Tenancy needs no flag here: the TenantId column follows from ITenantEntity on the entities.
            // template:end tenancy
            options.EnableAuditTrail = true;
            options.EnableScheduler = true;
            options.EnableWebhooks = true;
'@
        To = @'
            // Framework tables that only exist when the host opts in. Keep these in step with the host's
            // AuditTrail:Enabled / Scheduler:Enabled, or the scaffolded model drifts from the running one.
            // template:begin tenancy
            // Tenancy needs no flag here: the TenantId column follows from ITenantEntity on the entities.
            // template:end tenancy
            // No EnableWebhooks: the webhook subscription table lives in the solution's Default source
            // only, and a module added to an existing solution is never that source.
            options.EnableAuditTrail = true;
            options.EnableScheduler = true;
'@
    }
)

function Convert-ModuleOnlyShapes {
    param(
        [string] $Root,
        [string] $TemplateName
    )

    foreach ($rewrite in $moduleOnlyRewrites) {
        $full = Join-Path $Root $rewrite.Path
        if (-not (Test-Path $full)) {
            throw "${TemplateName}: stage.ps1 declares a module-only rewrite for $($rewrite.Path), which is not in staging. The file moved; update `$moduleOnlyRewrites."
        }

        $text = Get-Content $full -Raw
        # Line endings are the staged file's, whatever they are, so the here-strings above (which the
        # PowerShell parser normalises) cannot introduce a second style into one file.
        $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
        $from = ($rewrite.From -split "`r?`n") -join $newline
        $to = ($rewrite.To -split "`r?`n") -join $newline

        $occurrences = ([regex]::Matches($text, [regex]::Escape($from))).Count
        if ($occurrences -ne 1) {
            throw "${TemplateName}: expected exactly one occurrence of $($rewrite.Description) in $($rewrite.Path), found $occurrences. The seed's design-time factory was reworded; update `$moduleOnlyRewrites in stage.ps1 rather than shipping a module template whose first migration scaffolds the Default source's tables."
        }

        Set-Content -Path $full -Value $text.Replace($from, $to) -NoNewline
    }

    Write-Host "${TemplateName}: $($moduleOnlyRewrites.Count) later-module rewrite(s) applied (this module is not the solution's Default data source)"
}

function Remove-TemplateMarkers {
    param([string] $Path)

    $text = Get-Content $Path -Raw
    if (-not $text -or $text -notmatch 'template:(begin|end)') { return 0 }

    $lines = $text -split "`r?`n"
    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $kept = @($lines | Where-Object { $_ -notmatch $markerPattern })
    Set-Content -Path $Path -Value ($kept -join $newline) -NoNewline

    return $lines.Count - $kept.Count
}

# The eager-load argument names a navigation the adopter's aggregate may not have. In mmca-app and
# mmca-module that is the --flat axis; in the slice templates it is --child-collection. Same edit,
# two symbols. The false branch passes an EMPTY list rather than omitting the argument:
# IEntityReader.GetByIdAsync declares includes as a required parameter, so dropping the line trades
# one compile error (missing navigation) for another (CS7036).
function Convert-EagerLoad {
    param(
        [string] $Path,
        [string] $Condition
    )

    $source = Get-Content $Path -Raw
    $includeLine = '(?m)^([ \t]*)(includes: \[nameof\(Ticket\.Comments\)\],)(\r?\n)'
    $hits = ([regex]::Matches($source, $includeLine)).Count
    if ($hits -eq 0) { return 0 }

    # Directives at column 0, reusing the line's own terminator so the staged file does not acquire
    # mixed line endings. The engine strips whole directive lines in both branches, so the emitted C#
    # keeps the argument's own indentation and no comment survives into generated code.
    $conditional = "//#if ($Condition)`$3`$1`$2`$3//#else`$3`$1includes: [],`$3//#endif`$3"
    Set-Content -Path $Path -Value ([regex]::Replace($source, $includeLine, $conditional)) -NoNewline

    return $hits
}

# ---- per-shape rewrites of a single line ---------------------------------------------------------
# --no-description and --no-owner drop a property that also sits inside comma-separated LISTS: the
# domain factory and the private constructor, two positional records, a handful of call sites, a
# LoggerMessage template, the typed API client's signatures and its anonymous request bodies. C#
# forbids a trailing comma in an invocation, a parameter list and a positional record (it allows one
# in an object initializer and in a collection expression), so a whole-line marker region cannot drop
# a MIDDLE or LAST element of one: it would leave a dangling comma or eat the closing parenthesis.
#
# Wherever reshaping the seed was possible it was preferred, and it is what covers most of the two
# axes: object initializers grew a trailing comma on every member so plain markers work, and the two
# UI pages compose their required-field check one accumulator line at a time. What is left is the
# lists themselves. Those the SEED keeps on one line, deliberately, and this rewrites that line into
# one conditional block per combination of the axes it carries.
#
# The variants are DERIVED, never hand-written: each axis contributes a regex naming its own segment
# of the line (its separator included), and removing that segment IS the variant. Nothing here knows
# what a line means, which is why the same helper covers signatures, records, calls, log templates
# and anonymous objects. A segment that fails to match throws rather than silently emitting a branch
# identical to the full line, which would ship the dropped axis into a shape that asked for it gone.
#
# Emitted as INDEPENDENT #if blocks rather than one #if/#elseif/#else chain: .razor's conditional
# form is a pseudo-comment pair (@*#if ... ##endif*@) and independent blocks need only the two tokens
# that the marker conversion above already proves the engine honors in every staged file type.
function Convert-OptionalAxisLine {
    param(
        [string] $Path,
        [string] $Anchor,
        [string] $DropDescription,
        [string] $DropOwner,
        [int] $ExpectedHits,
        [string] $TemplateName
    )

    $ext = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    if (-not $markerStyles.ContainsKey($ext)) {
        throw "${TemplateName}: $Path needs a per-shape line rewrite but '$ext' has no conditional syntax mapped in stage.ps1."
    }
    $style = $markerStyles[$ext]

    # Order matters only in that both segments must still match after the other one is removed, which
    # is why each pattern carries its own separator rather than relying on what is left around it.
    $axes = @()
    if ($DropDescription) { $axes += @{ Symbol = 'noDescription'; Pattern = $DropDescription } }
    if ($DropOwner) { $axes += @{ Symbol = 'noOwner'; Pattern = $DropOwner } }
    if ($axes.Count -eq 0) {
        throw "${TemplateName}: $Path declares a per-shape rewrite with no axis segment. Give it a description or an owner segment, or drop the entry."
    }

    $text = Get-Content $Path -Raw
    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = $text -split "`r?`n"

    $out = [System.Collections.Generic.List[string]]::new()
    $hits = 0
    $emitted = 0

    foreach ($line in $lines) {
        if ($line -notmatch $Anchor) {
            $out.Add($line)
            continue
        }

        $hits++
        $indent = [regex]::Match($line, '^[ \t]*').Value

        for ($combination = 0; $combination -lt (1 -shl $axes.Count); $combination++) {
            $variant = $line
            $terms = @()

            for ($a = 0; $a -lt $axes.Count; $a++) {
                if (($combination -band (1 -shl $a)) -ne 0) {
                    $shrunk = [regex]::Replace($variant, $axes[$a].Pattern, '')
                    if ($shrunk -eq $variant) {
                        throw @"
${TemplateName}: in $Path the per-shape segment /$($axes[$a].Pattern)/ does not match the anchored line
  $($line.Trim())
so the '$($axes[$a].Symbol)' branch would be identical to the full line and would ship the dropped
axis into a shape that asked for it gone. Fix the segment pattern in stage.ps1, or the seed's line.
"@
                    }
                    $variant = $shrunk
                    $terms += $axes[$a].Symbol
                } else {
                    $terms += "!$($axes[$a].Symbol)"
                }
            }

            $out.Add($indent + ($style.If -f ($terms -join ' && ')))
            $out.Add($variant)
            $out.Add($indent + $style.EndIf)
            $emitted++
        }
    }

    if ($hits -ne $ExpectedHits) {
        throw "${TemplateName}: expected $ExpectedHits line(s) matching /$Anchor/ in $Path, found $hits. The seed's line moved or was reflowed; update the anchor in stage.ps1 rather than shipping a template that still names the dropped axis."
    }

    Set-Content -Path $Path -Value ($out -join $newline) -NoNewline

    return $emitted
}

# Scope is which templates stage the file: mmca-module carries only Source/Modules/Tickets,
# Tests/Modules/Tickets and the migrations project, so the UI host's entries are not its own. 'both'
# is mmca-app and mmca-module, 'app' is mmca-app alone (the typed API client, whose methods mmca-page
# PRINTS from the seed copy rather than staging the file), and 'ui' is mmca-app and mmca-page (the
# pages, which mmca-page stages one pattern at a time). A
# declared file that is missing from a scope throws, which is what turns a moved file into a loud
# staging failure rather than a template that quietly keeps the axis it was told to drop.
$optionalAxisLines = @(
    @{
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain/Tickets/Ticket.cs'
        Anchor = 'private Ticket\(string title, string description, int requesterUserId\)'
        Description = 'string description, '
        Owner = ', int requesterUserId'
        Hits = 1
    },
    @{
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain/Tickets/Ticket.cs'
        Anchor = 'public static Result<Ticket> Create\(TicketIdentifierType\? id, string title, string description, int requesterUserId\)'
        Description = 'string description, '
        Owner = ', int requesterUserId'
        Hits = 1
    },
    @{
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain/Tickets/Ticket.cs'
        Anchor = 'Result\.Combine\(TicketInvariants\.EnsureTitleIsValid\(title, nameof\(\w+\)\), TicketInvariants\.EnsureDescriptionIsValid\(description, nameof\(\w+\)\)\);'
        Description = ', TicketInvariants\.EnsureDescriptionIsValid\(description, nameof\(\w+\)\)'
        Owner = ''
        Hits = 2
    },
    @{
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain/Tickets/Ticket.cs'
        Anchor = 'var ticket = new Ticket\(title, description, requesterUserId\)'
        Description = 'description, '
        Owner = ', requesterUserId'
        Hits = 1
    },
    @{
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain/Tickets/Ticket.cs'
        Anchor = 'public Result UpdateDetails\(string title, string description\)'
        Description = ', string description'
        Owner = ''
        Hits = 1
    },
    @{
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Application/Tickets/UseCases/Create/TicketCreateRequestMapper.cs'
        Anchor = 'Ticket\.Create\(id: null, title: request\.Title, description: request\.Description, requesterUserId: request\.RequesterUserId\)'
        Description = 'description: request\.Description, '
        Owner = ', requesterUserId: request\.RequesterUserId'
        Hits = 1
    },
    @{
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Application/Tickets/UseCases/Create/CreateTicketHandler.cs'
        Anchor = 'new TicketOpenedIntegrationEvent\(entity\.Id, entity\.RequesterUserId\),'
        Description = ''
        Owner = ', entity\.RequesterUserId'
        Hits = 1
    },
    @{
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Shared/Tickets/IntegrationEvents/TicketOpenedIntegrationEvent.cs'
        Anchor = 'public sealed record class TicketOpenedIntegrationEvent\(TicketIdentifierType TicketId, int RequesterUserId\)'
        Description = ''
        Owner = ', int RequesterUserId'
        Hits = 1
    },
    @{
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Application/Tickets/IntegrationEventHandlers/TicketOpenedHandler.cs'
        Anchor = 'LogTicketOpened\(logger, integrationEvent\.TicketId, integrationEvent\.RequesterUserId, integrationEvent\.SchemaVersion\);'
        Description = ''
        Owner = ', integrationEvent\.RequesterUserId'
        Hits = 1
    },
    @{
        # The LoggerMessage template and the partial method below it have to move together: the source
        # generator matches placeholders to parameter names, so dropping one without the other fails
        # the generated app's build rather than merely logging a stale field.
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Application/Tickets/IntegrationEventHandlers/TicketOpenedHandler.cs'
        Anchor = 'Message = "Integration event: ticket \{TicketId\} opened by user \{RequesterUserId\} \(schema v\{SchemaVersion\}\)\."\)\]'
        Description = ''
        Owner = ' by user \{RequesterUserId\}'
        Hits = 1
    },
    @{
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Application/Tickets/IntegrationEventHandlers/TicketOpenedHandler.cs'
        Anchor = 'private static partial void LogTicketOpened\(ILogger logger, int ticketId, int requesterUserId, int schemaVersion\);'
        Description = ''
        Owner = ', int requesterUserId'
        Hits = 1
    },
    @{
        # The update slice is the framework's generic write side: the applier is the only file left
        # that names a ticket field, because the command carries the request whole and the controller
        # hands it over untouched.
        Scope = 'both'
        Path = 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Application/Tickets/UseCases/Update/TicketUpdateApplier.cs'
        Anchor = 'return Task\.FromResult\(entity\.UpdateDetails\(request\.Title, request\.Description\)\);'
        Description = ', request\.Description'
        Owner = ''
        Hits = 1
    },
    @{
        Scope = 'both'
        Path = 'Tests/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain.Tests/Tickets/TicketTests.cs'
        Anchor = 'Ticket\.Create\(id: null, "Cannot log in", "The login page returns a 500\.", requesterUserId: 42\);'
        Description = ', "The login page returns a 500\."'
        Owner = ', requesterUserId: 42'
        Hits = 1
    },
    @{
        Scope = 'both'
        Path = 'Tests/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain.Tests/Tickets/TicketTests.cs'
        Anchor = 'Ticket\.Create\(id: null, "[^"]*", "Description", requesterUserId: 1\)'
        Description = ', "Description"'
        Owner = ', requesterUserId: 1'
        Hits = 3
    },
    @{
        Scope = 'both'
        Path = 'Tests/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain.Tests/Tickets/TicketTests.cs'
        Anchor = 'ticket\.UpdateDetails\("[^"]*", "New description"\);'
        Description = ', "New description"'
        Owner = ''
        Hits = 2
    },
    @{
        # The worked example's tests (--notifications with a status and an owner): an edit that is not a
        # status change. 'app' because mmca-module resolves the option off and drops the folder.
        Scope = 'app'
        Path = 'Tests/Modules/Tickets/MMCA.Helpdesk.Tickets.Application.Tests/Notifications/RequesterStatusNotificationTests.cs'
        Anchor = 'ticket\.UpdateDetails\((?:"Printer on the fourth floor is jammed"|newTitle), "It shows error 42\."\)'
        Description = ', "It shows error 42\."'
        Owner = ''
        Hits = 2
    },
    @{
        Scope = 'both'
        Path = 'Tests/Modules/Tickets/MMCA.Helpdesk.Tickets.Application.Tests/Concurrency/TicketConcurrencyTokenTests.cs'
        Anchor = 'Ticket\.Create\(id: null, "Cannot log in", "The login page returns a 500\.", requesterUserId: 42\)'
        Description = ', "The login page returns a 500\."'
        Owner = ', requesterUserId: 42'
        Hits = 1
    },
    @{
        Scope = 'both'
        Path = 'Tests/Modules/Tickets/MMCA.Helpdesk.Tickets.Application.Tests/Projections/TicketDTOProjectorTests.cs'
        Anchor = 'Ticket\.Create\(id: null, "Cannot log in", "The login page returns a 500\.", requesterUserId: 42\)'
        Description = ', "The login page returns a 500\."'
        Owner = ', requesterUserId: 42'
        Hits = 1
    },
    @{
        # The frozen wire contract. Everything else in the literal is an ordinary symbol
        # substitution, and the base compares members as an unordered set, so this one member is the
        # only part of it any flag can change. Scope 'app' because mmca-module ships no
        # ArchitectureTests.cs: a generated module's event joins the app's existing literal, which is
        # what build/add-module.ps1 appends to.
        Scope = 'app'
        Path = 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/ArchitectureTests.cs'
        Anchor = '"Tickets\.TicketOpened\.v1 \{ RequesterUserId:Int32, TicketId:Int32 \}",'
        Description = ''
        Owner = 'RequesterUserId:Int32, '
        Hits = 1
    },
    @{
        Scope = 'app'
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Services/HelpdeskApiClient.Tickets.cs'
        Anchor = 'public Task<Result<TicketDTO>> CreateTicketAsync\(string title, string description, int requesterUserId, CancellationToken cancellationToken = default\)'
        Description = 'string description, '
        Owner = 'int requesterUserId, '
        Hits = 1
    },
    @{
        Scope = 'app'
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Services/HelpdeskApiClient.Tickets.cs'
        Anchor = '\.PostAsJsonAsync\("/Tickets", new \{ Title = title, Description = description, RequesterUserId = requesterUserId \}, cancellationToken\)'
        Description = ', Description = description'
        Owner = ', RequesterUserId = requesterUserId'
        Hits = 1
    },
    @{
        Scope = 'app'
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Services/HelpdeskApiClient.Tickets.cs'
        Anchor = 'public Task<Result> UpdateTicketAsync\(int id, string title, string description, byte\[\] rowVersion, CancellationToken cancellationToken = default\)'
        Description = 'string description, '
        Owner = ''
        Hits = 1
    },
    @{
        Scope = 'app'
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Services/HelpdeskApiClient.Tickets.cs'
        # Anchored on the whole PUT call, not on the anonymous object alone: the POST rewritten above
        # leaves a branch whose body IS "new { Title = title, Description = description }", so the
        # shorter pattern would match a line this pass had just emitted.
        Anchor = 'ConditionalPut\(string\.Create\(CultureInfo\.InvariantCulture, \$"/Tickets/\{id\}"\), new \{ Title = title, Description = description \}, rowVersion\)'
        Description = ', Description = description'
        Owner = ''
        Hits = 1
    },
    @{
        Scope = 'ui'
        # Two lines once the sign-in alternative is injected: the seed's (the signed-in person) and
        # the one without sign-in (the placeholder user 1), each in its own region.
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/Tickets.razor'
        Anchor = 'await Api\.CreateTicketAsync\(_title, _description, requesterUserId: (?:1|await SignedInAccount\.IdAsync\(AuthenticationState\))\);'
        Description = ', _description'
        Owner = ', requesterUserId: (?:1|await SignedInAccount\.IdAsync\(AuthenticationState\))'
        Hits = 2
    },
    @{
        Scope = 'ui'
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/TicketDetail.razor'
        Anchor = 'await Api\.UpdateTicketAsync\(Id, _title, _description, ticket\.RowVersion\);'
        Description = ', _description'
        Owner = ''
        Hits = 1
    },
    @{
        # The create-and-edit page makes the same two calls as the list and detail pages, from its
        # code-behind.
        Scope = 'ui'
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/TicketEdit.razor.cs'
        Anchor = 'await Api\.CreateTicketAsync\(_title, _description, requesterUserId: (?:1|await SignedInAccount\.IdAsync\(AuthenticationState\))\);'
        Description = ', _description'
        Owner = ', requesterUserId: (?:1|await SignedInAccount\.IdAsync\(AuthenticationState\))'
        Hits = 2
    },
    @{
        Scope = 'ui'
        Path = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages/TicketEdit.razor.cs'
        Anchor = 'await Api\.UpdateTicketAsync\(id, _title, _description, ticket\.RowVersion\);'
        Description = ', _description'
        Owner = ''
        Hits = 1
    }
)

function Convert-OptionalAxisLines {
    param(
        [string] $Root,
        [string] $TemplateName
    )

    $rewritten = 0
    $blocks = 0

    foreach ($edit in $optionalAxisLines) {
        $inScope = switch ($edit.Scope) {
            'both' { $TemplateName -in @('mmca-app', 'mmca-module') }
            'app' { $TemplateName -eq 'mmca-app' }
            'ui' { $TemplateName -in @('mmca-app', 'mmca-page') }
            default { throw "${TemplateName}: unknown per-shape rewrite scope '$($edit.Scope)' for $($edit.Path)." }
        }
        if (-not $inScope) { continue }

        $full = Join-Path $Root $edit.Path
        if (-not (Test-Path $full)) {
            throw "${TemplateName}: stage.ps1 declares a per-shape line rewrite for $($edit.Path), which is not in staging. Either the file moved (update `$optionalAxisLines) or its Scope is wrong."
        }

        $blocks += Convert-OptionalAxisLine `
            -Path $full `
            -Anchor $edit.Anchor `
            -DropDescription $edit.Description `
            -DropOwner $edit.Owner `
            -ExpectedHits $edit.Hits `
            -TemplateName $TemplateName

        $rewritten += $edit.Hits
    }

    Write-Host "${TemplateName}: $rewritten line(s) rewritten into $blocks --no-description / --no-owner conditional block(s)"
}

# Every .resx carries the standard ResX schema block, and inside it sits
#
#     <xsd:element name="comment" type="xsd:string" minOccurs="0" msdata:Ordinal="2" />
#
# which is boilerplate, not the child concept. --child replaces "comment" by dumb substring match, so
# an adopter passing --child Item would get name="item" in the schema of every resource file: not an
# error, not a warning, just quietly wrong XML that nobody reads until it matters. The attribute is
# rewritten with an XML character reference, which every parser resolves back to exactly "comment"
# while carrying no substring for the engine to match. Staged copies only; the seed keeps plain text.
function Protect-ResxSchemaToken {
    param(
        [string] $Root,
        [string] $TemplateName
    )

    $hazard = 'name="comment"'
    $safe = 'name="&#99;omment"'
    $patched = 0

    foreach ($file in Get-ChildItem -Path $Root -Recurse -File -Force -Filter '*.resx') {
        $text = Get-Content $file.FullName -Raw
        if (-not $text.Contains($hazard)) { continue }
        Set-Content -Path $file.FullName -Value $text.Replace($hazard, $safe) -NoNewline
        $patched++
    }

    if ($patched -eq 0) {
        throw "${TemplateName}: no staged .resx carries the '$hazard' schema attribute. Either the resource files moved or the ResX schema changed; confirm before dropping this guard, because without it --child mangles the schema of every .resx."
    }

    Write-Host "${TemplateName}: ResX schema 'comment' attribute protected in $patched file(s)"
}

# ---- mmca-app: the whole solution -------------------------------------------------------------
$appStaging = Join-Path $OutputPath 'mmca-app'
if (Test-Path $appStaging) { Remove-Item -Recurse -Force $appStaging }
New-Item -ItemType Directory -Path $appStaging -Force | Out-Null

Copy-Tree -Source $repoRoot -Destination $appStaging

# The overlay ships as 'gitignore', renamed to '.gitignore' on the way in. Kept dotless in the repo
# because a real .gitignore sitting in the overlay directory ignores its own siblings: it lists
# local.props, so the file that --local-mmca is supposed to emit would never be committed, and the
# template would silently produce nothing for that flag from a fresh clone.
$overlayRenames = @{ 'gitignore' = '.gitignore' }

$appOverlay = Join-Path $overlayRoot 'mmca-app'
if (-not (Test-Path $appOverlay)) { throw "No overlay at $appOverlay" }

Get-ChildItem -Path $appOverlay -Recurse -File -Force | ForEach-Object {
    $relative = $_.FullName.Substring($appOverlay.Length).TrimStart('\', '/')
    foreach ($from in $overlayRenames.Keys) {
        if ([IO.Path]::GetFileName($relative) -eq $from) {
            # Split-Path returns '' for a file at the overlay root, and Join-Path rejects that.
            $parent = Split-Path $relative -Parent
            $relative = if ($parent) { Join-Path $parent $overlayRenames[$from] } else { $overlayRenames[$from] }
        }
    }

    $target = Join-Path $appStaging $relative
    $targetDir = Split-Path $target -Parent
    if (-not (Test-Path $targetDir)) {
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    }
    Copy-Item -Path $_.FullName -Destination $target -Force
}

# Every overlay file must land, or a generated app quietly loses a capability rather than failing.
$overlayExpectations = @(
    'README.md'
    '.gitignore'
    'local.props'
    '.github/workflows/ci.yml'
    'build/add-module.ps1'
    # The adopter's agent guidance: the framework rules a coding agent needs, the Claude Code pointer
    # that imports them, and the one skill that drives the slice templates. The seed's own AGENTS.md
    # and CLAUDE.md are excluded above, so without these the generated app ships no agent file at all.
    'AGENTS.md'
    'CLAUDE.md'
    '.claude/skills/slice/SKILL.md'
    # The three whole-file variants. Neither .json nor .md carries marker regions in this seed (the
    # sqlite appsettings differs structurally rather than by a line, and prose has no conditional
    # form), so each ships beside its default and template.json renames it into place under the flag
    # that asks for it. A variant that fails to land is silent: the default file stays and the
    # generated app is quietly wired for the shape the adopter did not ask for.
    'README.standalone.md'
    'Source/Hosts/MMCA.Helpdesk.Web/appsettings.sqlite.json'
    'Source/Hosts/MMCA.Helpdesk.Web/appsettings.postgresql.json'
    'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/appsettings.standalone.json'
    # The deploy recipe: infrastructure as code, the one-time bootstrap a person runs, the steps in
    # order, and the workflow. They provision Azure SQL, so template.json drops all six from a
    # scaffold on another engine (asserted further down); smoke.ps1 compiles the generated copies.
    'infra/foundation.bicep'
    'infra/main.bicep'
    'infra/main.bicepparam'
    'infra/bootstrap.ps1'
    'infra/DEPLOYMENT.md'
    '.github/workflows/deploy.yml'
    # The integration tier's workflow. template.json drops it (with the project and its solution)
    # unless the integration-tests option is given on a SQL Server scaffold; asserted further down.
    '.github/workflows/integration.yml'
)

foreach ($expected in $overlayExpectations) {
    if (-not (Test-Path (Join-Path $appStaging $expected))) {
        throw "Overlay file '$expected' did not reach staging. Check build/templates/overlay/mmca-app/ and whether a .gitignore is hiding it from the repo."
    }
}

# The copy-only files that read differently without tenancy, each derived into its two shapes from
# its one overlay source before anything else reads them.
Split-TenancyVariants -Root $appStaging
# ...and the agent guidance, which also reads differently over a broker, into its broker shapes,
# and then with live messages, into the live-message shape of each.
Split-BrokerVariants -Root $appStaging
Split-NotificationsVariants -Root $appStaging

# The deploy recipe provisions Azure SQL, so it must leave with either non-default engine. One
# modifier has to exclude the whole infra folder and the workflow under BOTH engine symbols:
# smoke.ps1 generates a sqlite app and would catch that half, but no smoke case generates a
# postgresql one, so a condition that named only useSqlite would ship a SQL Server recipe into
# every postgresql scaffold with a green run. Asserted on the declaration for that reason.
$appTemplateJson = Get-Content (Join-Path $appStaging '.template.config/template.json') -Raw | ConvertFrom-Json
$recipeExclusion = @($appTemplateJson.sources | ForEach-Object { if ($_.PSObject.Properties['modifiers']) { $_.modifiers } } | Where-Object {
    $_.PSObject.Properties['condition'] -and $_.PSObject.Properties['exclude'] -and
    $_.condition -match 'useSqlite' -and $_.condition -match 'usePostgreSQL' -and $_.condition -notmatch '!' -and
    @($_.exclude) -contains 'infra/**' -and @($_.exclude) -contains '.github/workflows/deploy.yml'
})
if ($recipeExclusion.Count -ne 1) {
    throw "mmca-app's template.json has $($recipeExclusion.Count) modifier(s) excluding 'infra/**' and '.github/workflows/deploy.yml' under (useSqlite || usePostgreSQL); expected exactly 1. Without it a sqlite or postgresql scaffold ships a deploy recipe for a database engine its code does not use."
}

# The three what-ships-switched-on options. A condition on an undeclared symbol is silently false, so
# a lost declaration would not fail anything: --no-webhooks would generate webhooks on, --no-spanish
# would ship Spanish, and every scaffold would silently lose (or keep) the integration tier. So each
# declaration, the computed symbol that limits the integration tier to SQL Server, and every path the
# whole-file exclusions name are asserted here rather than trusted. A path that moved in the seed
# would leave its exclusion matching nothing, which is the same silence.
$appModifiers = @($appTemplateJson.sources | ForEach-Object { if ($_.PSObject.Properties['modifiers']) { $_.modifiers } })
foreach ($symbol in @('noWebhooks', 'noSpanish', 'integrationTests')) {
    $declared = $appTemplateJson.symbols.PSObject.Properties[$symbol]
    if (-not $declared -or $declared.Value.type -ne 'parameter' -or $declared.Value.datatype -ne 'bool') {
        throw "mmca-app's template.json no longer declares the bool parameter '$symbol'. Every marker and modifier conditioned on it would evaluate to false and the option would be accepted and ignored."
    }
}
$includeIntegration = $appTemplateJson.symbols.PSObject.Properties['includeIntegrationTests']
if (-not $includeIntegration -or $includeIntegration.Value.type -ne 'computed' -or
    $includeIntegration.Value.value -notmatch 'integrationTests' -or $includeIntegration.Value.value -notmatch 'database == "sqlserver"') {
    throw "mmca-app's template.json no longer computes includeIntegrationTests from integrationTests AND database == `"sqlserver`". Without it the integration tier, whose fixture creates a SQL Server database, would ship into a sqlite or postgresql scaffold."
}

foreach ($exclusion in @(
    @{ Condition = '(noSpanish)'; Paths = @('**/*.es.resx', 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Governance/SpanishAccentTests.cs') }
    @{ Condition = '(!includeIntegrationTests)'; Paths = @('Tests/Integration/**', 'MMCA.Helpdesk.Integration.slnx', '.github/workflows/integration.yml') }
)) {
    $modifier = @($appModifiers | Where-Object {
        $_.PSObject.Properties['condition'] -and $_.condition -eq $exclusion.Condition -and $_.PSObject.Properties['exclude']
    })
    if ($modifier.Count -ne 1) {
        throw "mmca-app's template.json has $($modifier.Count) exclusion modifier(s) under $($exclusion.Condition); expected exactly 1."
    }
    foreach ($path in $exclusion.Paths) {
        if (@($modifier[0].exclude) -notcontains $path) {
            throw "mmca-app's template.json no longer excludes '$path' under $($exclusion.Condition), so that shape would ship it."
        }
        $probe = if ($path.StartsWith('**/', [StringComparison]::Ordinal)) { @(Get-ChildItem -Path $appStaging -Recurse -File -Force -Filter ($path -replace '^\*\*/', '')) } else { @(Get-Item -Path (Join-Path $appStaging ($path -replace '/\*\*$', '')) -ErrorAction SilentlyContinue) }
        if (-not $probe) {
            throw "mmca-app's template.json excludes '$path' under $($exclusion.Condition), but nothing in staging matches it. The seed moved or renamed it, so the exclusion is a no-op; update both together."
        }
    }
}

$ignoredNote = @($appTemplateJson.postActions | Where-Object { $_.PSObject.Properties['condition'] -and $_.condition -eq '(integrationTests && !includeIntegrationTests)' })
if ($ignoredNote.Count -ne 1) {
    throw "mmca-app's template.json no longer prints the note for an integration-tests option given on a non-SQL Server scaffold, so the option would be dropped there without a word."
}

# Sign-in, the same three declarations: the option, the one effective symbol every marker and the
# whole-file exclusion condition on (SQL Server with the orchestration project), and the note for a
# shape that ignores it. Every excluded path must still match a staged file, or that path ships into
# every app without sign-in.
$signInDeclared = $appTemplateJson.symbols.PSObject.Properties['signIn']
if (-not $signInDeclared -or $signInDeclared.Value.type -ne 'parameter' -or $signInDeclared.Value.datatype -ne 'bool') {
    throw "mmca-app's template.json no longer declares the bool parameter 'signIn'. --sign-in would be accepted and ignored."
}
$includeSignIn = $appTemplateJson.symbols.PSObject.Properties['includeSignIn']
if (-not $includeSignIn -or $includeSignIn.Value.type -ne 'computed' -or $includeSignIn.Value.value -notmatch 'signIn' -or
    $includeSignIn.Value.value -notmatch 'database == "sqlserver"' -or $includeSignIn.Value.value -notmatch '!noAspire') {
    throw "mmca-app's template.json no longer computes includeSignIn from signIn AND database == `"sqlserver`" AND !noAspire. Without it the Identity module, whose migrations and local secrets are SQL Server's and the AppHost's, would ship into a shape that cannot run it."
}
$signInExclusion = @($appModifiers | Where-Object {
    $_.PSObject.Properties['condition'] -and $_.condition -eq '(!includeSignIn)' -and $_.PSObject.Properties['exclude']
})
if ($signInExclusion.Count -ne 1) {
    throw "mmca-app's template.json has $($signInExclusion.Count) exclusion modifier(s) under (!includeSignIn); expected exactly 1."
}
foreach ($path in @('Source/Modules/Identity/**', 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Identity/**', 'Tests/Modules/Identity/**')) {
    if (@($signInExclusion[0].exclude) -notcontains $path) {
        throw "mmca-app's template.json no longer excludes '$path' under (!includeSignIn), so an app without sign-in would ship it."
    }
}
foreach ($path in @($signInExclusion[0].exclude)) {
    if (-not (Test-Path (Join-Path $appStaging ($path -replace '/\*\*$', '')))) {
        throw "mmca-app's template.json excludes '$path' under (!includeSignIn), but nothing in staging matches it. The seed moved or renamed it, so the exclusion is a no-op; update both together."
    }
}
$signInNote = @($appTemplateJson.postActions | Where-Object { $_.PSObject.Properties['condition'] -and $_.condition -eq '(signIn && !includeSignIn)' })
if ($signInNote.Count -ne 1 -or (($signInNote[0].manualInstructions | ForEach-Object { $_.text }) -join ' ') -notmatch 'sign-in option') {
    throw "mmca-app's template.json no longer prints the note for a sign-in option given on a shape it does not apply to, so the option would be dropped there without a word."
}

# The broker, the same three declarations as sign-in: the option, the one effective symbol every
# marker and the whole-file exclusion condition on (SQL Server with the orchestration project, which
# starts the broker and whose SQL Server keeps the Service Bus emulator's state), and the note for a
# shape that ignores it. Every excluded path must still match a staged file, or it ships into every
# app without a broker.
$brokerDeclared = $appTemplateJson.symbols.PSObject.Properties['broker']
if (-not $brokerDeclared -or $brokerDeclared.Value.type -ne 'parameter' -or $brokerDeclared.Value.datatype -ne 'bool' -or
    $brokerDeclared.Value.defaultValue -ne 'false') {
    throw "mmca-app's template.json no longer declares the bool parameter 'broker' (default false). --broker would be refused or ignored."
}
$includeBroker = $appTemplateJson.symbols.PSObject.Properties['includeBroker']
if (-not $includeBroker -or $includeBroker.Value.type -ne 'computed' -or $includeBroker.Value.value -notmatch '\bbroker\b' -or
    $includeBroker.Value.value -notmatch 'database == "sqlserver"' -or $includeBroker.Value.value -notmatch '!noAspire') {
    throw "mmca-app's template.json no longer computes includeBroker from broker AND database == `"sqlserver`" AND !noAspire. Without it the broker wiring would ship into a shape with no orchestration project to start a broker."
}
$brokerExclusion = @($appModifiers | Where-Object {
    $_.PSObject.Properties['condition'] -and $_.condition -eq '(!includeBroker)' -and $_.PSObject.Properties['exclude']
})
if ($brokerExclusion.Count -ne 1) {
    throw "mmca-app's template.json has $($brokerExclusion.Count) exclusion modifier(s) under (!includeBroker); expected exactly 1."
}
foreach ($path in @('Source/Hosts/MMCA.Helpdesk.Web/Hosting/BrokerConsumers.cs', 'AGENTS.broker.md', 'AGENTS.notenancy.broker.md')) {
    if (@($brokerExclusion[0].exclude) -notcontains $path) {
        throw "mmca-app's template.json no longer excludes '$path' under (!includeBroker), so an app without a broker would ship it."
    }
}
foreach ($path in @($brokerExclusion[0].exclude)) {
    if (-not (Test-Path (Join-Path $appStaging $path))) {
        throw "mmca-app's template.json excludes '$path' under (!includeBroker), but nothing in staging matches it. The seed moved or renamed it, so the exclusion is a no-op; update both together."
    }
}
$brokerTests = @(Get-ChildItem -Path (Join-Path $appStaging 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Messaging') -File -Filter 'Broker*.cs' -ErrorAction SilentlyContinue |
    ForEach-Object { "Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Messaging/$($_.Name)" } |
    Where-Object { @($brokerExclusion[0].exclude) -notcontains $_ })
if ($brokerTests) {
    throw "mmca-app's template.json does not exclude $($brokerTests -join ', ') under (!includeBroker), so an app without a broker would ship a test of the broker wiring it does not have."
}
$brokerNote = @($appTemplateJson.postActions | Where-Object { $_.PSObject.Properties['condition'] -and $_.condition -eq '(broker && !includeBroker)' })
if ($brokerNote.Count -ne 1 -or (($brokerNote[0].manualInstructions | ForEach-Object { $_.text }) -join ' ') -notmatch 'broker option') {
    throw "mmca-app's template.json no longer prints the note for a broker option given on a shape it does not apply to, so the option would be dropped there without a word."
}

# Live messages, the same three declarations plus two: the option, its effective symbol (SQL Server
# with the orchestration project, like the sign-in it implies), sign-in computed from it too, the
# worked example's symbol (a status and an owner), and the note for a shape that ignores it. Every
# excluded path of either exclusion must still match a staged file, or it ships into every app
# without the option or without its example.
$notificationsDeclared = $appTemplateJson.symbols.PSObject.Properties['notifications']
if (-not $notificationsDeclared -or $notificationsDeclared.Value.type -ne 'parameter' -or $notificationsDeclared.Value.datatype -ne 'bool' -or
    $notificationsDeclared.Value.defaultValue -ne 'false') {
    throw "mmca-app's template.json no longer declares the bool parameter 'notifications' (default false). --notifications would be refused or ignored."
}
$includeNotifications = $appTemplateJson.symbols.PSObject.Properties['includeNotifications']
if (-not $includeNotifications -or $includeNotifications.Value.type -ne 'computed' -or $includeNotifications.Value.value -notmatch '\bnotifications\b' -or
    $includeNotifications.Value.value -notmatch 'database == "sqlserver"' -or $includeNotifications.Value.value -notmatch '!noAspire') {
    throw "mmca-app's template.json no longer computes includeNotifications from notifications AND database == `"sqlserver`" AND !noAspire. Without it the hub would ship into a shape with no sign-in to admit a connection."
}
if ($includeSignIn.Value.value -notmatch '\bnotifications\b') {
    throw "mmca-app's template.json no longer computes includeSignIn from notifications too. --notifications implies sign-in: the hub admits only a signed-in person."
}
$includeNotificationsExample = $appTemplateJson.symbols.PSObject.Properties['includeNotificationsExample']
if (-not $includeNotificationsExample -or $includeNotificationsExample.Value.type -ne 'computed' -or
    $includeNotificationsExample.Value.value -notmatch '\bincludeNotifications\b' -or $includeNotificationsExample.Value.value -notmatch '!noStatus' -or
    $includeNotificationsExample.Value.value -notmatch '!noOwner') {
    throw "mmca-app's template.json no longer computes includeNotificationsExample from includeNotifications AND !noStatus AND !noOwner. The worked example tells the owner of a status change, so it cannot ship without either."
}
foreach ($exclusion in @(
    @{ Condition = '(!includeNotifications)'; Paths = @('Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Hosting/ApiAddress.cs', 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/Notifications/**', 'Tests/Hosts/UI/MMCA.Helpdesk.UI.Web.Tests/Notifications/**') + @($notificationsVariantFiles | ForEach-Object { $_, (Get-TenancyVariantPath $_) } | ForEach-Object { $_, (Get-BrokerVariantPath $_) } | ForEach-Object { Get-NotificationsVariantPath $_ }) }
    @{ Condition = '(!includeNotificationsExample)'; Paths = @($notificationsModuleFiles[0], "$($notificationsModuleFiles[1])/**", 'Tests/Integration/MMCA.Helpdesk.Integration.Tests/Notifications/**') }
)) {
    $modifier = @($appModifiers | Where-Object {
        $_.PSObject.Properties['condition'] -and $_.condition -eq $exclusion.Condition -and $_.PSObject.Properties['exclude']
    })
    if ($modifier.Count -ne 1) {
        throw "mmca-app's template.json has $($modifier.Count) exclusion modifier(s) under $($exclusion.Condition); expected exactly 1."
    }
    foreach ($path in $exclusion.Paths) {
        if (@($modifier[0].exclude) -notcontains $path) {
            throw "mmca-app's template.json no longer excludes '$path' under $($exclusion.Condition), so that shape would ship it."
        }
    }
    foreach ($path in @($modifier[0].exclude)) {
        if (-not (Test-Path (Join-Path $appStaging ($path -replace '/\*\*$', '')))) {
            throw "mmca-app's template.json excludes '$path' under $($exclusion.Condition), but nothing in staging matches it. The seed moved or renamed it, so the exclusion is a no-op; update both together."
        }
    }
}
$notificationsNote = @($appTemplateJson.postActions | Where-Object { $_.PSObject.Properties['condition'] -and $_.condition -eq '(notifications && !includeNotifications)' })
if ($notificationsNote.Count -ne 1 -or (($notificationsNote[0].manualInstructions | ForEach-Object { $_.text }) -join ' ') -notmatch 'notifications option') {
    throw "mmca-app's template.json no longer prints the note for a notifications option given on a shape it does not apply to, so the option would be dropped there without a word."
}

# Tenancy: the switch itself, the ONE whole-file exclusion every tenancy-only file leaves through, and
# the shipped migrations it drops like every other shape option (each module's, the Identity module's
# included). Every excluded path must still match a staged file, or it ships into every tenant-free app.
$noTenancyDeclared = $appTemplateJson.symbols.PSObject.Properties['noTenancy']
if (-not $noTenancyDeclared -or $noTenancyDeclared.Value.type -ne 'parameter' -or $noTenancyDeclared.Value.datatype -ne 'bool' -or
    $noTenancyDeclared.Value.defaultValue -ne 'false') {
    throw "mmca-app's template.json no longer declares the bool parameter 'noTenancy' (default false). --no-tenancy would be refused or ignored, and every tenancy marker would evaluate to false."
}
$tenancyExclusion = @($appModifiers | Where-Object {
    $_.PSObject.Properties['condition'] -and $_.condition -eq '(noTenancy)' -and $_.PSObject.Properties['exclude']
})
if ($tenancyExclusion.Count -ne 1) {
    throw "mmca-app's template.json has $($tenancyExclusion.Count) exclusion modifier(s) under (noTenancy); expected exactly 1."
}
foreach ($path in @($tenancyExclusion[0].exclude)) {
    $probe = if ($path -like '*/`*.cs') { @(Get-ChildItem -Path (Join-Path $appStaging ($path -replace '/\*\.cs$', '')) -File -Filter '*.cs' -ErrorAction SilentlyContinue) } else { @(Get-Item -Path (Join-Path $appStaging ($path -replace '/\*\*$', '')) -ErrorAction SilentlyContinue) }
    if (-not $probe) {
        throw "mmca-app's template.json excludes '$path' under (noTenancy), but nothing in staging matches it. The seed moved or renamed it, so the exclusion is a no-op; update both together."
    }
}
$shippedMigrations = @($appModifiers | Where-Object {
    $_.PSObject.Properties['condition'] -and $_.PSObject.Properties['exclude'] -and
    @($_.exclude) -contains 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets/Migrations/*.cs'
})
if ($shippedMigrations.Count -ne 1 -or $shippedMigrations[0].condition -notmatch '\bnoTenancy\b') {
    throw "mmca-app's template.json no longer drops the first module's shipped migrations under noTenancy. They describe a schema with a tenant column, which an app without tenancy does not have."
}
if (@($tenancyExclusion[0].exclude) -notcontains 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Identity/Migrations/*.cs') {
    throw "mmca-app's template.json no longer drops the Identity module's shipped migrations under (noTenancy). They give the account table a tenant column and an email index that includes it."
}

# ---- derived: pin the template's framework version to the seed's own ----------------------------
# The template does not carry its own MMCA.Common version. Directory.Packages.props is copied from
# the seed, so what a generated app pins is whatever the seed pins, and --framework-version works by
# replacing that literal. That makes the version in template.json a DERIVED value, and one that had
# silently died: it still read 1.135.0 after the seed moved on, so the replace token matched nothing,
# --framework-version was accepted and ignored, and every generated app got the seed's pin whatever
# the adopter asked for. Deriving it here is what keeps the flag alive across future bumps: a
# `Bump MMCA.Common to vX.Y.Z` PR touches only Directory.Packages.props, as it should.
$packagesProps = Join-Path $appStaging 'Directory.Packages.props'
if (-not (Test-Path $packagesProps)) {
    throw "No Directory.Packages.props in staging. Generated apps would have no package versions at all."
}

$propsText = Get-Content $packagesProps -Raw
$pinPattern = '<PackageVersion\s+Include="([^"]+)"\s+Version="([^"]+)"\s*/>'
$allPins = [regex]::Matches($propsText, $pinPattern)

$mmcaPins = @($allPins | Where-Object { $_.Groups[1].Value -like 'MMCA.Common*' })
if (-not $mmcaPins) {
    throw "No MMCA.Common.* PackageVersion entries in $packagesProps. The framework pins moved; update stage.ps1."
}

# ADR-016: every MMCA.Common.* package moves together, no phased rollout and no skew across the set.
# A split here would make "the version" ambiguous and ship a template that pins two of them.
# @() throughout: Set-StrictMode -Version Latest is on, and a one-element pipeline is a scalar.
$distinctVersions = @($mmcaPins | ForEach-Object { $_.Groups[2].Value } | Sort-Object -Unique)
if ($distinctVersions.Count -ne 1) {
    throw "The seed's MMCA.Common.* pins are not in lockstep (ADR-016): $($distinctVersions -join ', '). Bring them to one version before staging."
}

$frameworkVersion = $distinctVersions[0]

# --framework-version substitutes a bare version literal, so any OTHER package sitting on that same
# version would be rewritten with it. Harmless today and silently wrong the day it is not.
$collisions = @($allPins |
    Where-Object { $_.Groups[1].Value -notlike 'MMCA.Common*' -and $_.Groups[2].Value -eq $frameworkVersion } |
    ForEach-Object { $_.Groups[1].Value })

if ($collisions) {
    throw @"
Non-MMCA packages also pin $frameworkVersion, and --framework-version replaces that literal wherever
it appears, so generating with a different version would silently retarget them too:
  $($collisions -join "`n  ")
Make the replace token in .template.config/template.json more specific before staging.
"@
}

$templateJsonPath = Join-Path $appStaging '.template.config/template.json'
$hostJsonPath = Join-Path $appStaging '.template.config/dotnetcli.host.json'
$templateJson = Get-Content $templateJsonPath -Raw

$declared = [regex]::Match($templateJson, '(?s)"frameworkVersion"\s*:\s*\{.*?"defaultValue"\s*:\s*"([^"]+)"')
if (-not $declared.Success) {
    throw "No frameworkVersion.defaultValue in $templateJsonPath. The symbol was renamed or removed; update stage.ps1."
}

$declaredVersion = $declared.Groups[1].Value
if ($declaredVersion -ne $frameworkVersion) {
    foreach ($config in @($templateJsonPath, $hostJsonPath)) {
        $text = Get-Content $config -Raw
        Set-Content -Path $config -Value $text.Replace($declaredVersion, $frameworkVersion) -NoNewline
    }
    Write-Host "frameworkVersion re-stamped: $declaredVersion -> $frameworkVersion (from Directory.Packages.props)"
} else {
    Write-Host "frameworkVersion: $frameworkVersion (matches Directory.Packages.props)"
}

# ---- derived .editorconfig delta ---------------------------------------------------------------
# Scaffolding renames every namespace, which moves where the app's OWN usings sort relative to
# MMCA.Common.* and third-party ones. "using Contoso.Support.Billing.Shared;" belongs above
# "using MMCA.Common...;" but "using Zeta.App...;" belongs below it, so no single checked-in order
# is correct for every generated name and SA1210 fails the first build. (SA1210 has no notion of
# blank-line-separated groups, so spacing them apart does not help.)
#
# SA1211 (alias order) is NOT relaxed. Each module's identifier-alias file declares exactly one alias,
# the primitive one for its root entity: a strongly typed child identifier gets no alias, because
# that file is linked into EVERY project, including the other modules' ones, which cannot reference
# the module's own types. With one alias per file there is no order for a rename to break.
#
# IDE0021 is the same shape of problem on the shape flags rather than the renames. The aggregate's
# private constructor assigns one property per axis, so --no-status --no-description --no-owner
# together leave it with a single statement, and the baseline requires an expression body for that.
# No checked-in form is right for every shape: a block body is correct for every combination but
# that one, and an expression body compiles for no other. The seed keeps the block and its full
# strictness; only generated apps see this relaxed, and the note below says how to put it back.
#
# There is deliberately no post-action that runs `dotnet format` for the adopter. dotnet new's
# run-script post action (actionId 3A7C4B45-1F5D-4A30-959A-51B88E82B5D2) is gated on --allow-scripts,
# whose DEFAULT is Prompt: declaring one would make every non-interactive `dotnet new mmca-app` stop
# and ask, including this pack's own smoke run and any adopter's scripted scaffold. It would also run
# before the app has ever been restored or built, which is not a state `dotnet format analyzers` can
# work from. The delta below plus the command in the generated README is the supported answer.
#
# This is appended to the STAGED copy, never to the seed's own .editorconfig: that file stays the
# single source of the shared analyzer baseline that compare-analyzer-config.ps1 enforces across the
# four repos. Two rules are relaxed (the delta ADDS entries; neither appears among the seed's own
# explicit severities, which are all untouched), and the generated app carries the one command that
# restores SA1210 plus the by-hand note for IDE0021.
$editorConfig = Join-Path $appStaging '.editorconfig'
if (-not (Test-Path $editorConfig)) {
    throw "No .editorconfig in staging. Generated apps would build without the five analyzers."
}

$delta = @'

# ---------------------------------------------------------------------------------------------
# SCAFFOLD DELTA (added by dotnet new mmca-app)
#
# Scaffolding renamed every namespace in this solution. That changes where your own usings sort
# against MMCA.Common.* and the third-party ones, so the using directives you were handed are not
# in alphabetical order and SA1210 would fail your first build.
#
# Sort them with:
#
#     dotnet format analyzers <YourApp>.slnx --diagnostics SA1210 --severity info
#
# Every dotnet new mmca-command / mmca-query slice arrives with the same skew, so either re-run
# that command after scaffolding, or leave this block in place until you have stopped scaffolding
# and then delete it to get the full baseline back.
#
# IDE0021 is here for the shape flags rather than the renames: the aggregate's private constructor
# assigns one property per optional axis, so turning several of them off can leave it with a single
# statement, which the baseline would then require you to write as an expression body. Fold it to
# an expression body by hand (or add your own second property) and you can delete this line.
#
# Only these two rules are relaxed. Every other analyzer stays at error severity.
# ---------------------------------------------------------------------------------------------
[*.cs]
dotnet_diagnostic.SA1210.severity = suggestion
dotnet_diagnostic.IDE0021.severity = suggestion
'@

# Idempotent: staging may be re-run over an existing tree.
if ((Get-Content $editorConfig -Raw) -notmatch 'SCAFFOLD DELTA') {
    Add-Content -Path $editorConfig -Value $delta -NoNewline
}

# The .editorconfig is the one staged file declared copyOnly in template.json, so NO symbol
# replacement runs over it. That is deliberate: its rule descriptions contain the very words this
# template renames ("comment" appears in nine analyzer descriptions), and substring replacement would
# turn "XML comment analysis disabled" into "XML item analysis disabled" for anyone passing --child.
# The price is that any seed token left in the file would leak into the generated app verbatim, and
# there is exactly one: the header describing the four-repo shared baseline. Rewrite it, then prove
# nothing else is left.
$editorConfigText = Get-Content $editorConfig -Raw
$sharedHeaderPattern = '(?m)^# SHARED ANALYZER BASELINE\r?\n(?:^#[^\r\n]*\r?\n)+?^# ={10,}\r?\n'
$sharedHeaderHits = ([regex]::Matches($editorConfigText, $sharedHeaderPattern)).Count

if ($sharedHeaderHits -eq 1) {
    $scaffoldHeader = @(
        '# ANALYZER BASELINE'
        '# Scaffolded by dotnet new mmca-app. In the reference seed this block is kept'
        '# byte-identical across the framework repos; here it is yours, edit it freely.'
        '# The SCAFFOLD DELTA at the bottom of this file holds the only two rules the'
        '# scaffold relaxes, and it says how to put them back.'
        '# ============================================================================='
    )
    $newline = if ($editorConfigText.Contains("`r`n")) { "`r`n" } else { "`n" }
    $replacement = ($scaffoldHeader -join $newline) + $newline
    Set-Content -Path $editorConfig -NoNewline `
        -Value ([regex]::Replace($editorConfigText, $sharedHeaderPattern, $replacement))
} elseif ($sharedHeaderHits -ne 0) {
    throw "Found $sharedHeaderHits SHARED ANALYZER BASELINE headers in the staged .editorconfig; expected one. Update the pattern in stage.ps1."
}

$editorConfigLeaks = @(Select-String -Path $editorConfig -Pattern 'MMCA\.Helpdesk|Helpdesk|Ticket' -CaseSensitive |
    ForEach-Object { "line $($_.LineNumber): $($_.Line.Trim())" })
if ($editorConfigLeaks) {
    throw @"
The staged .editorconfig still names the seed, and it is copyOnly so no rename will reach it:
  $($editorConfigLeaks -join "`n  ")
Either rewrite those lines here or drop the copyOnly modifier from .template.config/template.json.
"@
}

# ---- the wire-contract freeze SHIPS, and is guarded rather than deleted -------------------------
# It used to be deleted here, on the grounds that no single frozen literal is right for every name
# the scaffold can be given. Two things changed. IntegrationEventContractTestsBase now compares each
# event's members as a SET rather than a sequence, so the aggregate's own Id moving position is no
# longer a difference; and every other part of the literal (the [EventName] key it is keyed by, which
# spells the module and event names, and the Id member's name) is an ordinary symbol substitution
# that the template already performs everywhere else. What is left
# is the one member the shape flags can remove, RequesterUserId, and that is a comma-separated list
# like any other: $optionalAxisLines rewrites it.
#
# So the generated app arrives with its OWN contract already frozen, under its own names, green on
# the first test run. The guard below is what keeps that true: a class the staging pass cannot find
# is a template about to ship an unfrozen wire contract with a README that says it is frozen.
$archTests = Join-Path $appStaging 'Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/ArchitectureTests.cs'
if (-not (Test-Path $archTests)) {
    throw "Expected $archTests in staging. The architecture-fitness map moved; update stage.ps1."
}

$archSource = Get-Content $archTests -Raw
$contractClass = '(?ms)public sealed class IntegrationEventContractTests\s*:\s*IntegrationEventContractTestsBase\r?\n\{.*?\r?\n\}\r?\n\r?\n'
$matchCount = ([regex]::Matches($archSource, $contractClass)).Count

if ($matchCount -ne 1) {
    throw "Expected exactly one IntegrationEventContractTests class in ArchitectureTests.cs, found $matchCount. The generated app's README promises a wire contract that is frozen on arrival; update the pattern in stage.ps1 rather than shipping one that is not."
}

# ---- derived: the shape marker regions, the per-shape lines, and the eager-load fallback --------
Add-EngineAlternatives -Root $appStaging -TemplateName 'mmca-app'
Add-OptionAlternatives -Root $appStaging
Add-SignInAlternatives -Root $appStaging -TemplateName 'mmca-app' -Scope 'app'
Add-BrokerAlternatives -Root $appStaging
Add-NotificationsAlternatives -Root $appStaging -TemplateName 'mmca-app' -Scope 'app'
Add-TenancyAlternatives -Root $appStaging -TemplateName 'mmca-app' -Scope 'app'
Convert-TemplateMarkers -Root $appStaging -TemplateName 'mmca-app'
Convert-OptionalAxisLines -Root $appStaging -TemplateName 'mmca-app'
Protect-ResxSchemaToken -Root $appStaging -TemplateName 'mmca-app'

$appEagerLoads = 0
foreach ($handler in Get-ChildItem -Path $appStaging -Recurse -File -Force -Filter '*.cs') {
    $appEagerLoads += Convert-EagerLoad -Path $handler.FullName -Condition '!flat'
}
if ($appEagerLoads -eq 0) {
    throw "mmca-app: no staged handler eager-loads the aggregate's child collection, so --flat would either be a no-op there or ship code naming a navigation it just removed. The 'includes: [nameof(Ticket.Comments)]' anchor moved; update Convert-EagerLoad in stage.ps1."
}
Write-Host "mmca-app: $appEagerLoads eager-load argument(s) made conditional on --flat"

$appFileCount = (Get-ChildItem -Path $appStaging -Recurse -File -Force).Count
Write-Host "mmca-app staged: $appFileCount files -> $appStaging"

if (-not (Test-Path (Join-Path $appStaging '.template.config/template.json'))) {
    throw "Staging produced no .template.config/template.json. The template would pack empty."
}

# ---- slice templates: staged from the seed's own use-case folders -------------------------------
# Same rule as mmca-app: the seed's files ARE the template. Only the .template.config lives under
# templates/; the .cs comes straight from the module the seed keeps compiling and testing.
$sliceRoot = Join-Path $repoRoot 'templates'
$useCases = Join-Path $repoRoot 'Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Application/Tickets/UseCases'

# The command slice ships its validator alongside the command, and that is load-bearing rather than
# generous. The generated app's CommandValidatorCoverageTests fails any handled, data-carrying command
# with no validator, and the rule's allowlist matches full type names or namespace prefixes only: an
# app cannot pre-allow a slice whose name the adopter has not chosen yet. So a scaffolded command that
# arrived without a validator would turn the adopter's next test run red, in a file they did not write.
# Shipping the seed's identifier-only validator makes the slice green on arrival and leaves the rules
# to grow with the payload. Queries are not in that rule's scope, so mmca-query ships two files.
$slices = @(
    @{ Name = 'mmca-command'; Source = 'Delete';  Files = @('DeleteTicketCommand.cs', 'DeleteTicketCommandValidator.cs', 'DeleteTicketHandler.cs') },
    @{ Name = 'mmca-query';   Source = 'GetById'; Files = @('GetTicketByIdQuery.cs', 'GetTicketByIdHandler.cs') }
)

foreach ($slice in $slices) {
    $target = Join-Path $OutputPath $slice.Name
    if (Test-Path $target) { Remove-Item -Recurse -Force $target }
    New-Item -ItemType Directory -Path $target -Force | Out-Null

    $configSource = Join-Path $sliceRoot "$($slice.Name)/.template.config"
    if (-not (Test-Path $configSource)) {
        throw "No .template.config for $($slice.Name) at $configSource"
    }
    Copy-Item -Path $configSource -Destination (Join-Path $target '.template.config') -Recurse -Force

    foreach ($file in $slice.Files) {
        $from = Join-Path $useCases "$($slice.Source)/$file"
        if (-not (Test-Path $from)) {
            throw "$($slice.Name) sources from $from, which no longer exists. The seed's use-case layout moved; update stage.ps1."
        }
        Copy-Item -Path $from -Destination (Join-Path $target $file) -Force
    }

    # A slice has neither a --flat nor a --no-status axis: it is one use case, and what it needs from
    # the child collection is already covered by --child-collection below. So any marker the seed
    # grows in these two files is STRIPPED here (the content stays, only the marker lines go) rather
    # than converted to a condition on a symbol these templates do not declare.
    $strippedMarkers = 0
    foreach ($file in $slice.Files) {
        $strippedMarkers += Remove-TemplateMarkers -Path (Join-Path $target $file)
    }
    if ($strippedMarkers -gt 0) {
        Write-Host "$($slice.Name): $strippedMarkers template marker line(s) stripped (slices carry no axis symbols)"
    }

    Write-Host "$($slice.Name) staged: $($slice.Files.Count) files -> $target"
}

# The command slice ships no cache-invalidation test file. Its command implements
# ICacheInvalidating<Aggregate> and states no prefix, which the app's shared
# CacheInvalidationConventionTests rule and the module's <Aggregate>CacheInvalidationTests both check
# by reflection, so a scaffolded command is covered on arrival with nothing written beside it.
$commandSource = Join-Path $useCases 'Delete/DeleteTicketCommand.cs'
if (-not (Select-String -Path $commandSource -SimpleMatch -Pattern 'ICacheInvalidating<Ticket>' -Quiet)) {
    throw "mmca-command stages $commandSource, which no longer implements ICacheInvalidating<Ticket>. A scaffolded command would then need a hand-written cache prefix the app's convention rule rejects; update stage.ps1 or the seed command."
}

# ---- derived: make each slice's eager-load optional ----------------------------------------------
# Both slices are staged from use cases whose aggregate owns a Comments collection: the command from
# Delete (loaded tracked so the soft-delete cascades), the query from GetById (loaded to map children
# into the DTO). --aggregate renames the type but nothing renames the navigation, so an adopter whose
# aggregate has no Comments was handed a slice that could not compile: 'Order' does not contain a
# definition for 'Comments'. A dotnet-new conditional lets --child-collection name their own
# navigation instead.
#
# The false branch passes an EMPTY list rather than omitting the argument. IEntityReader.GetByIdAsync
# declares includes as a required parameter, so dropping the line trades one compile error for
# another (CS7036).
#
# Injected into the STAGED copies only, never into the seed's own handlers. Those are real code in a
# module whose tests run, and //#if lines in them would also reach mmca-app and mmca-module, where
# the symbol is not defined: the condition would evaluate false and the eager-load would silently
# degrade to an empty list in generated apps whose aggregate DOES own the collection.
foreach ($slice in $slices) {
    $handler = Join-Path $OutputPath "$($slice.Name)/$($slice.Files | Where-Object { $_ -like '*Handler.cs' })"
    if (-not (Test-Path $handler)) {
        throw "Expected a handler at $handler. The $($slice.Name) slice file list moved; update stage.ps1."
    }

    $includeMatches = Convert-EagerLoad -Path $handler -Condition 'hasChildCollection'
    if ($includeMatches -ne 1) {
        throw "Expected exactly one 'includes: [nameof(Ticket.Comments)]' line in the staged $($slice.Name) handler, found $includeMatches. The seed's $($slice.Source) handler changed shape; update the pattern in stage.ps1 rather than shipping a slice that names a collection the adopter's aggregate may not have."
    }

    Write-Host "$($slice.Name): eager-load made conditional on --child-collection"
}

# ---- mmca-module: the five layer projects, both test projects, the migrations project ----------
# Staged with the repo-relative folder structure intact, so instantiating from an app root drops
# each project exactly where the solution expects it.
$moduleStaging = Join-Path $OutputPath 'mmca-module'
if (Test-Path $moduleStaging) { Remove-Item -Recurse -Force $moduleStaging }
New-Item -ItemType Directory -Path $moduleStaging -Force | Out-Null

Copy-Tree -Source $repoRoot -Destination $moduleStaging -Include @(
    'Source/Modules/Tickets',
    'Tests/Modules/Tickets',
    'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets'
)

# The seed's migrations describe the Ticket schema. A new module starts with none: the adopter runs
# `dotnet ef migrations add InitialCreate` against their own entities. Shipping the seed's would
# produce a first migration for tables the adopter never declared. The folder's .editorconfig is the
# one file that DOES ship: it marks migration output as generated code so the five analyzers skip
# it, and `dotnet ef` never recreates it, so dropping it would fail the adopter's first build after
# `migrations add` with style errors inside code they did not write.
$stagedMigrations = Join-Path $moduleStaging 'Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets/Migrations'
if (-not (Test-Path (Join-Path $stagedMigrations '.editorconfig'))) {
    throw "No .editorconfig under the seed's Migrations folder reached staging. Generated migrations would build under the full analyzer baseline; restore it before staging."
}
Get-ChildItem -Path $stagedMigrations -File -Force |
    Where-Object { $_.Name -ne '.editorconfig' } |
    Remove-Item -Force

$moduleConfig = Join-Path $sliceRoot 'mmca-module/.template.config'
if (-not (Test-Path $moduleConfig)) { throw "No .template.config for mmca-module at $moduleConfig" }
Copy-Item -Path $moduleConfig -Destination (Join-Path $moduleStaging '.template.config') -Recurse -Force

# The engine axis is DECLARED in two template.json files, once per template, and a condition on a
# symbol a template does not declare is silently false rather than an error. So a mmca-module that
# lost the declaration would keep converting its 'sqlite' markers, evaluate every one of them to
# false, and ship a module that is SQL-Server-shaped whatever --database says: it would generate, it
# would be added to the solution, and it would fail to compile inside a sqlite app on a configuration
# base that app does not reference. Asserted here rather than trusted, the same way mmca-app's
# copyOnly and whole-file-variant declarations are.
$moduleTemplateJson = Get-Content (Join-Path $moduleStaging '.template.config/template.json') -Raw

foreach ($declaration in @(
    @{ Pattern = '(?s)"database"\s*:\s*\{[^}]*"datatype"\s*:\s*"choice"'; What = 'the --database choice parameter' }
    @{ Pattern = '(?s)"useSqlite"\s*:\s*\{[^}]*"value"\s*:\s*"\(database == \\"sqlite\\"\)"'; What = 'the useSqlite computed symbol the markers condition on' }
    @{ Pattern = '"choice"\s*:\s*"postgresql"'; What = 'the postgresql choice of the --database parameter' }
    @{ Pattern = '(?s)"usePostgreSQL"\s*:\s*\{[^}]*"value"\s*:\s*"\(database == \\"postgresql\\"\)"'; What = 'the usePostgreSQL computed symbol the markers condition on' }
    @{ Pattern = '(?s)"engineName"\s*:\s*\{[^}]*"replaces"\s*:\s*"SqlServer"'; What = 'the engineName rename (migrations project, provider package, CreateSqlServer)' }
    @{ Pattern = '(?s)"engineNameUpper"\s*:\s*\{[^}]*"replaces"\s*:\s*"SQLServer"'; What = 'the engineNameUpper rename (design-time factory, DbContext, configuration base, settings keys)' }
    @{ Pattern = '"condition"\s*:\s*"\(useSqlite\)"'; What = 'the sqlite branch of the printed wire-up instructions' }
)) {
    if ($moduleTemplateJson -notmatch $declaration.Pattern) {
        throw "mmca-module's template.json no longer declares $($declaration.What). Without it a module generated for a sqlite app comes out SQL-Server-shaped, which does not compile there. Restore it in templates/mmca-module/.template.config/template.json."
    }
}

# The English-only option reaches a module through its error resources alone: the module's Spanish
# resource files are its only Spanish content. build/add-module.ps1 passes the flag for an English-only
# solution, and an undeclared symbol or a lost exclusion would silently land Spanish files there that
# no test of that solution checks. The staged module must also still HAVE a Spanish resource, or the
# exclusion below is a no-op and this check guards nothing.
$moduleSpanish = @(Get-ChildItem -Path $moduleStaging -Recurse -File -Filter '*.es.resx')
if (-not $moduleSpanish -or
    $moduleTemplateJson -notmatch '(?s)"noSpanish"\s*:\s*\{[^}]*"datatype"\s*:\s*"bool"' -or
    $moduleTemplateJson -notmatch '(?s)"condition"\s*:\s*"\(noSpanish\)"\s*,\s*"exclude"\s*:\s*\[\s*"\*\*/\*\.es\.resx"') {
    throw "mmca-module's template.json no longer declares the noSpanish bool parameter with an exclusion of '**/*.es.resx' (or the staged module carries no Spanish resource to exclude). build/add-module.ps1 passes the flag for an English-only solution; restore both in templates/mmca-module/.template.config/template.json."
}

# Sign-in reaches a later module through its controller's attribute: [Authorize] in a solution that
# signs people in, [AllowAnonymous] in one that does not. build/add-module.ps1 detects the Identity
# module and passes --sign-in; a lost declaration would make every later module anonymous in a
# signed-in solution, which the fallback policy then refuses at run time, or the reverse.
if ($moduleTemplateJson -notmatch '(?s)"signIn"\s*:\s*\{[^}]*"datatype"\s*:\s*"bool"' -or
    $moduleTemplateJson -notmatch '(?s)"includeSignIn"\s*:\s*\{[^}]*"type"\s*:\s*"computed"[^}]*"value"\s*:\s*"\(signIn\)"') {
    throw "mmca-module's template.json no longer declares the signIn bool parameter and the includeSignIn computed symbol (value '(signIn)') its markers condition on. Restore both in templates/mmca-module/.template.config/template.json."
}

# Tenancy reaches a later module through its entities' tenant marker and column. build/add-module.ps1
# in a tenant-free solution passes --no-tenancy; a lost declaration would evaluate every tenancy marker
# to false and hand that solution a tenant-scoped module whose rows no request could read.
if ($moduleTemplateJson -notmatch '(?s)"noTenancy"\s*:\s*\{[^}]*"datatype"\s*:\s*"bool"') {
    throw "mmca-module's template.json no longer declares the noTenancy bool parameter its tenancy markers condition on. Restore it in templates/mmca-module/.template.config/template.json."
}

Add-EngineAlternatives -Root $moduleStaging -TemplateName 'mmca-module'
Add-SignInAlternatives -Root $moduleStaging -TemplateName 'mmca-module' -Scope 'module'
Add-TenancyAlternatives -Root $moduleStaging -TemplateName 'mmca-module' -Scope 'module'
# Live messages are mmca-app's option, so a later module resolves them to off (the shape without the
# worked example) before any marker is converted.
Add-NotificationsAlternatives -Root $moduleStaging -TemplateName 'mmca-module' -Scope 'module'
Resolve-ModuleNotifications -Root $moduleStaging -TemplateName 'mmca-module'
Convert-ModuleOnlyShapes -Root $moduleStaging -TemplateName 'mmca-module'
Convert-TemplateMarkers -Root $moduleStaging -TemplateName 'mmca-module' -StripLabels $moduleStripLabels
Convert-OptionalAxisLines -Root $moduleStaging -TemplateName 'mmca-module'
Protect-ResxSchemaToken -Root $moduleStaging -TemplateName 'mmca-module'

$moduleEagerLoads = 0
foreach ($handler in Get-ChildItem -Path $moduleStaging -Recurse -File -Force -Filter '*.cs') {
    $moduleEagerLoads += Convert-EagerLoad -Path $handler.FullName -Condition '!flat'
}
if ($moduleEagerLoads -eq 0) {
    throw "mmca-module: no staged handler eager-loads the aggregate's child collection. The 'includes: [nameof(Ticket.Comments)]' anchor moved; update Convert-EagerLoad in stage.ps1."
}
Write-Host "mmca-module: $moduleEagerLoads eager-load argument(s) made conditional on --flat"

$moduleFileCount = (Get-ChildItem -Path $moduleStaging -Recurse -File -Force).Count
Write-Host "mmca-module staged: $moduleFileCount files -> $moduleStaging"

# ---- mmca-page: the five page patterns, staged from the seed's own pages ------------------------
# Same rule as every other template here: the seed's pages ARE the template. Each pattern is one real
# page the seed compiles and tests (list = Tickets, detail = TicketDetail, edit = TicketEdit, report =
# TicketHistory, task = TicketStatusChange), staged with its resources and its component test at their
# repo-relative paths, so instantiating from a solution root drops them into the UI host and its test
# project. All five are staged together; mmca-page's sources.modifiers keep the one asked for.
#
# What it never does is edit an existing file, the mmca-command / mmca-query rule: the API client
# methods a page calls, the UI host's reference to a later module and the links into the page are
# PRINTED as post actions. The client methods are printed from the SEED client's own source below, so
# the text an adopter pastes is the code this repository compiles and tests, cut to the module's shape
# by the same per-shape segments mmca-app applies to that file.
# The pages of one aggregate share a folder named after it, in the UI host and in its tests.
$pagesRelative = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components/Pages/TicketPages'
$pageTestsRelative = 'Tests/Hosts/UI/MMCA.Helpdesk.UI.Web.Tests/Pages/TicketPages'
# The app's API client is one partial class: what every module shares in <App>ApiClient.cs, and each
# module's calls in a file of its own beside it. The printed methods come from, and go into, the latter.
$sharedClientRelative = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Services/HelpdeskApiClient.cs'
$clientRelative = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Services/HelpdeskApiClient.Tickets.cs'

# The client calls each pattern's page makes. Checked below against the calls the seed pages really
# make, so the table cannot drift from them. Tests names the test files a pattern ships beside its
# <Page>PageTests.cs, relative to the page tests folder.
$pagePatterns = [ordered]@{
    list   = @{ Page = 'Tickets';            Extra = @();             Tests = @(); Methods = @('GetTicketPageAsync', 'CreateTicketAsync', 'DeleteTicketAsync') }
    detail = @{ Page = 'TicketDetail';       Extra = @('.razor.css'); Tests = @('TicketDetailLeavingTests.cs'); Methods = @('GetTicketAsync', 'UpdateTicketAsync', 'DeleteTicketAsync', 'ChangeTicketStatusAsync', 'AddTicketCommentAsync', 'EditTicketCommentAsync', 'RemoveTicketCommentAsync') }
    edit   = @{ Page = 'TicketEdit';         Extra = @('.razor.cs');  Tests = @('TicketEditLeavingTests.cs'); Methods = @('GetTicketAsync', 'CreateTicketAsync', 'UpdateTicketAsync') }
    report = @{ Page = 'TicketHistory';      Extra = @('.razor.cs');  Tests = @(); Methods = @() }
    task   = @{ Page = 'TicketStatusChange'; Extra = @('.razor.cs');  Tests = @(); Methods = @('GetTicketAsync', 'ChangeTicketStatusAsync') }
}

# A client method that only exists while an axis of the module does. Its printed text is conditioned
# on that axis, the way the seed client keeps it inside a marker region.
$clientMethodAxes = @{
    ChangeTicketStatusAsync  = 'noStatus'
    AddTicketCommentAsync    = 'flat'
    EditTicketCommentAsync   = 'flat'
    RemoveTicketCommentAsync = 'flat'
}

# A client method that differs without sign-in: printed from the seed client with it, and from the
# snippet mmca-app swaps into that client without it.
$clientMethodSignInSnippets = @{
    AddTicketCommentAsync = 'ui-client-add-child.txt'
}

$pageStaging = Join-Path $OutputPath 'mmca-page'
if (Test-Path $pageStaging) { Remove-Item -Recurse -Force $pageStaging }
New-Item -ItemType Directory -Path $pageStaging -Force | Out-Null

$pageFilesByPattern = [ordered]@{}
foreach ($pattern in $pagePatterns.Keys) {
    $entry = $pagePatterns[$pattern]
    $pageFilesByPattern[$pattern] = @(
        foreach ($suffix in @('.razor', '.resx', '.es.resx') + $entry.Extra) { "$pagesRelative/$($entry.Page)$suffix" }
        "$pageTestsRelative/$($entry.Page)PageTests.cs"
        foreach ($test in $entry.Tests) { "$pageTestsRelative/$test" }
    )

    foreach ($relative in $pageFilesByPattern[$pattern]) {
        if (-not (Test-Path (Join-Path $repoRoot $relative))) {
            throw "mmca-page stages its $pattern pattern from $relative, which no longer exists. The seed page or its test moved; update `$pagePatterns in stage.ps1 and the pattern's exclusion in templates/mmca-page/.template.config/template.json together."
        }
    }

    # The calls the page really makes, from its markup and its code-behind. A call missing from the
    # table would be printed nowhere, and the adopter's page would not compile against a client that
    # lacks it; an extra entry would print a method the page never uses.
    $calls = @(@(
        foreach ($suffix in @('.razor', '.razor.cs')) {
            $file = Join-Path $repoRoot "$pagesRelative/$($entry.Page)$suffix"
            if (Test-Path $file) {
                [regex]::Matches((Get-Content $file -Raw), '\bApi\.(\w+)\(') | ForEach-Object { $_.Groups[1].Value }
            }
        }) | Sort-Object -Unique)
    $listed = @($entry.Methods | Sort-Object -Unique)
    if (($listed -join ',') -ne ($calls -join ',')) {
        throw "mmca-page: the $pattern page ($($entry.Page)) calls the API client's $($calls -join ', '), but `$pagePatterns lists $($listed -join ', '). Update the table in stage.ps1 so the printed client methods are exactly the ones the page calls."
    }
}

Copy-Tree -Source $repoRoot -Destination $pageStaging -Include @($pageFilesByPattern.Values | ForEach-Object { $_ })

$pageConfigSource = Join-Path $sliceRoot 'mmca-page/.template.config'
if (-not (Test-Path $pageConfigSource)) { throw "No .template.config for mmca-page at $pageConfigSource" }
Copy-Item -Path $pageConfigSource -Destination (Join-Path $pageStaging '.template.config') -Recurse -Force

# Two page-only rewrites, applied to the staged copies alone because the seed's pages are right for
# the seed. A generated page usually serves a module added AFTER the first one:
# 1. The list page of the first module also answers '/', and only one page may: a second one is an
#    ambiguous route, which the router refuses at run time rather than at build time.
# 2. The UI host's _Imports.razor imports the first module's Shared namespace only, so a page for any
#    other module names its DTOs in a namespace nothing imports. The page brings its own using, which
#    is harmless where _Imports already has it (the razor compiler folds a repeated using).
$listPage = Join-Path $pageStaging "$pagesRelative/Tickets.razor"
$listText = Get-Content $listPage -Raw
$rootRoute = '(?m)^@page "/"\r?\n'
if (([regex]::Matches($listText, $rootRoute)).Count -ne 1) {
    throw "mmca-page: expected exactly one '@page `"/`"' line in the seed's list page. It moved or was reworded; update stage.ps1 rather than shipping a list page that claims the root route a second time."
}
Set-Content -Path $listPage -Value ([regex]::Replace($listText, $rootRoute, '')) -NoNewline

$sharedUsing = '@using MMCA.Helpdesk.Tickets.Shared.Tickets'
$usingsAdded = 0
foreach ($razor in Get-ChildItem -Path $pageStaging -Recurse -File -Filter '*.razor') {
    $text = Get-Content $razor.FullName -Raw
    if ($text -notmatch '\bTicket\w*(DTO|Status|Id)\b' -or $text.Contains($sharedUsing)) { continue }

    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [System.Collections.Generic.List[string]]::new([string[]]($text -split "`r?`n"))
    $lastRoute = -1
    while ($lastRoute + 1 -lt $lines.Count -and $lines[$lastRoute + 1].StartsWith('@page ')) { $lastRoute++ }
    if ($lastRoute -lt 0) {
        throw "mmca-page: $($razor.Name) does not open with its @page directive(s), so there is no place to put the module's using. Update stage.ps1."
    }
    $lines.Insert($lastRoute + 1, $sharedUsing)
    Set-Content -Path $razor.FullName -Value ($lines -join $newline) -NoNewline
    $usingsAdded++
}
if ($usingsAdded -ne 4) {
    throw "mmca-page: the module's Shared using went into $usingsAdded page(s), expected 4 (every pattern but the report names the module's DTOs). A seed page changed what it references; check the pages and update stage.ps1."
}
Write-Host "mmca-page: the list page's root route dropped, the module's Shared using added to $usingsAdded page(s)"

# The option alternatives that land in a page or page-test file (the one-statement forms of a
# description-less shape), injected exactly as mmca-app injects them, so both templates emit the
# same shapes.
$pageAlternatives = @($optionAlternatives | Where-Object { $_.Path -like "$pagesRelative/*" -or $_.Path -like "$pageTestsRelative/*" })
if ($pageAlternatives.Count -ne 6) {
    throw "mmca-page: $($pageAlternatives.Count) option alternative(s) target a page or page test, expected 6 (the singleField entries of the edit page and the list page test, and the childless delete question of two pages in two languages). Without the first two a shape with no description ships a one-statement block body that fails IDE0022 / IDE0053; without the rest a flat one has no delete question; restore them in `$optionAlternatives or update this count."
}
foreach ($alternative in $pageAlternatives) {
    Add-EngineAlternative -Path (Join-Path $pageStaging $alternative.Path) -Marker $alternative.Marker -Alternative $alternative.Alternative -Lines $alternative.Lines -TemplateName 'mmca-page'
}
# The pages without sign-in: the list and edit pages name the placeholder requester, as mmca-app's do.
# A page cannot read the solution, so --sign-in is passed to it the way --no-spanish is.
Add-SignInAlternatives -Root $pageStaging -TemplateName 'mmca-page' -Scope 'page'
Add-TenancyAlternatives -Root $pageStaging -TemplateName 'mmca-page' -Scope 'page'
if ((Get-Content (Join-Path $pageStaging '.template.config/template.json') -Raw) -notmatch '(?s)"noTenancy"\s*:\s*\{[^}]*"datatype"\s*:\s*"bool"') {
    throw "mmca-page's template.json no longer declares the noTenancy bool parameter. A tenancy marker in a page would evaluate to false, and the switch every template of a solution takes would be refused here."
}

Convert-TemplateMarkers -Root $pageStaging -TemplateName 'mmca-page' -StripLabels $moduleStripLabels
Convert-OptionalAxisLines -Root $pageStaging -TemplateName 'mmca-page'
# No Protect-ResxSchemaToken here: the page resources carry no ResX schema block, so there is nothing
# to escape and that pass would throw on finding none. The resx hazard guard below still sweeps this
# tree, so a page resource that grows the schema attribute fails staging there.

# The client methods, printed. One post action per pattern that calls any, one manualInstructions
# entry per combination of the module axes that change its text (the first entry whose condition
# holds is the one dotnet new prints). applyFileRenamesToManualInstructions runs the template's
# fileRename symbols over the text, which is how the printed code arrives under the adopter's names:
# every renaming symbol in mmca-page therefore declares a fileRename, even where no file carries it.
$clientLines = @(Get-Content (Join-Path $repoRoot $clientRelative))
$clientAxisLines = @($optionalAxisLines | Where-Object { $_.Path -eq $clientRelative })
if ($clientAxisLines.Count -eq 0) {
    throw "mmca-page: `$optionalAxisLines has no entry for $clientRelative, so the printed create and update methods would keep the description and owner arguments in every shape. Restore the entries."
}

# The first lines of a module's client file, printed with the methods, so a later module's file can be
# made from the text alone: usings, namespace and the partial class, up to its opening brace.
$clientOpening = [array]::IndexOf([string[]] $clientLines, '{')
if ($clientOpening -lt 1 -or $clientLines[$clientOpening - 1] -cnotmatch '^public sealed partial class HelpdeskApiClient$' -or $clientLines[-1] -cne '}') {
    throw "mmca-page prints the first and last lines of $clientRelative around the client methods, and that file is no longer one 'public sealed partial class HelpdeskApiClient' closed by its last line. Update stage.ps1."
}
$clientHead = @($clientLines[0..$clientOpening])
if (@($clientHead | Where-Object { $_ -match 'template:(begin|end)' })) {
    throw "mmca-page: a template marker sits above the class body in $clientRelative, and printed text has no conditional form."
}
if (-not (Select-String -Path (Join-Path $repoRoot $sharedClientRelative) -Pattern '^public sealed partial class HelpdeskApiClient\(' -CaseSensitive -Quiet)) {
    throw "mmca-page tells the adopter that $sharedClientRelative declares a partial class, and it does not."
}

function Get-ClientMethodLines {
    param([string] $Name)

    $declared = @(for ($i = 0; $i -lt $clientLines.Count; $i++) { if ($clientLines[$i] -match "^    public Task<.+> $Name\(") { $i } })
    if ($declared.Count -ne 1) {
        throw "mmca-page prints $Name from $clientRelative, which declares it $($declared.Count) time(s). A page calls it; restore it or update `$pagePatterns."
    }

    $start = $declared[0]
    while ($start -gt 0 -and $clientLines[$start - 1] -match '^    ///') { $start-- }
    $end = $declared[0]
    while ($end -lt $clientLines.Count -and $clientLines[$end] -ne '            cancellationToken);') { $end++ }
    if ($end -ge $clientLines.Count) {
        throw "mmca-page: $Name in $clientRelative does not end in the 'cancellationToken);' line every expression-bodied client method ends in. Update Get-ClientMethodLines in stage.ps1."
    }

    $block = @($clientLines[$start..$end])
    if (@($block | Where-Object { $_ -match 'template:(begin|end)' })) {
        throw "mmca-page: a template marker sits inside $Name in $clientRelative, and printed text has no conditional form. Keep the markers around whole methods."
    }
    return , $block
}

$clientAxisHits = @{}
function Get-ClientMethodVariant {
    param([string[]] $Lines, [bool] $NoDescription, [bool] $NoOwner, [switch] $Count)

    foreach ($line in $Lines) {
        $variant = $line
        foreach ($edit in $clientAxisLines) {
            if ($line -notmatch $edit.Anchor) { continue }
            if ($Count) { $clientAxisHits[$edit.Anchor] = 1 + ($clientAxisHits[$edit.Anchor] ?? 0) }
            foreach ($drop in @(@{ On = $NoDescription; Pattern = $edit.Description }, @{ On = $NoOwner; Pattern = $edit.Owner })) {
                if (-not $drop.On -or -not $drop.Pattern) { continue }
                $shrunk = [regex]::Replace($variant, $drop.Pattern, '')
                if ($shrunk -eq $variant) {
                    throw "mmca-page: the per-shape segment /$($drop.Pattern)/ does not match the printed client line '$($line.Trim())'."
                }
                $variant = $shrunk
            }
        }
        $variant
    }
}

$methodBlocks = @{}
$unsignedMethodBlocks = @{}
foreach ($name in @($pagePatterns.Values | ForEach-Object { $_.Methods } | Sort-Object -Unique)) {
    $methodBlocks[$name] = Get-ClientMethodLines -Name $name
    Get-ClientMethodVariant -Lines $methodBlocks[$name] -NoDescription $false -NoOwner $false -Count | Out-Null

    if (-not $clientMethodSignInSnippets.ContainsKey($name)) { continue }
    if (-not @($signInAlternatives | Where-Object { $_.Path -eq $clientRelative -and $_.Snippet -eq $clientMethodSignInSnippets[$name] })) {
        throw "mmca-page prints $name without sign-in from $($clientMethodSignInSnippets[$name]), which `$signInAlternatives no longer swaps into $clientRelative. The printed method would not be the one mmca-app generates; update `$clientMethodSignInSnippets."
    }
    $unsignedMethodBlocks[$name] = @(Get-Content (Join-Path $signInSnippets $clientMethodSignInSnippets[$name]))
    if (-not ($unsignedMethodBlocks[$name] -match "^    public Task<.+> $name\(")) {
        throw "mmca-page: $($clientMethodSignInSnippets[$name]) does not declare $name, so a page without sign-in would call a method nothing prints."
    }
}
foreach ($name in $clientMethodSignInSnippets.Keys) {
    if (-not $methodBlocks.ContainsKey($name)) {
        throw "mmca-page: `$clientMethodSignInSnippets names $name, which no page pattern calls. Update the table in stage.ps1."
    }
}
foreach ($edit in $clientAxisLines) {
    if (($clientAxisHits[$edit.Anchor] ?? 0) -ne $edit.Hits) {
        throw "mmca-page: the per-shape client line /$($edit.Anchor)/ matched $($clientAxisHits[$edit.Anchor] ?? 0) time(s) across the printed methods, expected $($edit.Hits). The printed create or update method would keep an argument its shape drops."
    }
}

$generatedPostActions = @(
    foreach ($pattern in $pagePatterns.Keys) {
        $methods = @($pagePatterns[$pattern].Methods)
        if ($methods.Count -eq 0) { continue }

        # The axes that change this pattern's text. The task pattern is the status change, so its
        # post action does not run without a status axis and that axis cannot vary its text.
        $axes = @()
        foreach ($axis in @('noDescription', 'noOwner')) {
            $segment = if ($axis -eq 'noDescription') { 'Description' } else { 'Owner' }
            $touched = $false
            foreach ($method in $methods) {
                foreach ($edit in $clientAxisLines) {
                    if (-not $edit[$segment]) { continue }
                    foreach ($line in $methodBlocks[$method]) {
                        if ($line -match $edit.Anchor) { $touched = $true }
                    }
                }
            }
            if ($touched) { $axes += $axis }
        }
        foreach ($axis in @('noStatus', 'flat')) {
            if ($pattern -eq 'task' -and $axis -eq 'noStatus') { continue }
            if (@($methods | Where-Object { $clientMethodAxes[$_] -eq $axis }).Count -gt 0) { $axes += $axis }
        }
        if (@($methods | Where-Object { $unsignedMethodBlocks.ContainsKey($_) }).Count -gt 0) { $axes += 'includeSignIn' }

        $instructions = @(
            for ($combination = 0; $combination -lt (1 -shl $axes.Count); $combination++) {
                $on = @{}
                $terms = @()
                for ($a = 0; $a -lt $axes.Count; $a++) {
                    $on[$axes[$a]] = ($combination -band (1 -shl $a)) -ne 0
                    if ($on[$axes[$a]]) { $terms += $axes[$a] } else { $terms += "!$($axes[$a])" }
                }

                $blocks = foreach ($method in $methods) {
                    $requires = $clientMethodAxes[$method]
                    if ($requires -and $on[$requires]) { continue }
                    $source = if ($unsignedMethodBlocks.ContainsKey($method) -and -not $on['includeSignIn']) { $unsignedMethodBlocks[$method] } else { $methodBlocks[$method] }
                    (Get-ClientMethodVariant -Lines $source -NoDescription ([bool] $on['noDescription']) -NoOwner ([bool] $on['noOwner'])) -join "`n"
                }

                $text = @(
                    "The calls of this module live in a file of their own, $clientRelative, a part of the application's client class. If that file does not exist yet, create it with everything between the two lines below. If it does, add each method the class does not declare yet, before the closing brace. Skip one that it already declares, in this file or in another one: every name carries the aggregate, so a method that is there already is this module's own."
                    "The class has to be partial. In an application generated before that was so, $sharedClientRelative still says 'public sealed class HelpdeskApiClient': add the word partial before class there."
                    '---- client file ----'
                    ($clientHead -join "`n")
                    ($blocks -join "`n`n")
                    '}'
                    '---- end of client file ----'
                ) -join "`n"

                $item = [ordered]@{}
                if ($terms) { $item.condition = "($($terms -join ' && '))" }
                $item.text = $text
                $item
            })

        $condition = if ($pattern -eq 'task') { "(pattern == `"$pattern`" && !noStatus)" } else { "(pattern == `"$pattern`")" }
        [ordered]@{
            id = "clientMethods-$pattern"
            condition = $condition
            description = 'Add the API client methods this page calls.'
            applyFileRenamesToManualInstructions = $true
            manualInstructions = $instructions
            actionId = 'AC1156F7-BB77-4DB8-B28F-24EEBCCA1E5C'
            continueOnError = $true
        }
    })

$pageTemplateJson = Join-Path $pageStaging '.template.config/template.json'
$pageJsonText = Get-Content $pageTemplateJson -Raw
$postActionsAnchor = '"postActions": ['
if (([regex]::Matches($pageJsonText, [regex]::Escape($postActionsAnchor))).Count -ne 1) {
    throw "mmca-page's template.json has no single '$postActionsAnchor' line to put the printed client methods under."
}
$generatedJson = ($generatedPostActions | ForEach-Object { $_ | ConvertTo-Json -Depth 8 }) -join ",`n"
Set-Content -Path $pageTemplateJson -NoNewline -Value $pageJsonText.Replace($postActionsAnchor, "$postActionsAnchor`n$generatedJson,")

# Asserted on the STAGED declaration, because a condition on an undeclared symbol is silently false:
# a page shipped with a '!noStatus' region and no noStatus symbol would drop its status section in
# every shape, and the generated app would still build.
$pageConfig = Get-Content $pageTemplateJson -Raw | ConvertFrom-Json
$pageSymbols = @($pageConfig.symbols.PSObject.Properties.Name)

foreach ($bool in @('flat', 'noStatus', 'noDescription', 'noOwner', 'noSpanish', 'signIn')) {
    if ($pageSymbols -notcontains $bool -or $pageConfig.symbols.$bool.datatype -ne 'bool') {
        throw "mmca-page's template.json does not declare the bool parameter $bool. Its pages carry regions conditioned on it; restore it in templates/mmca-page/.template.config/template.json."
    }
}

$declaredPatterns = @($pageConfig.symbols.pattern.choices | ForEach-Object { $_.choice })
if ((@($pagePatterns.Keys) -join ',') -ne ($declaredPatterns -join ',')) {
    throw "mmca-page's --pattern choices ($($declaredPatterns -join ', ')) are not the staged patterns ($(@($pagePatterns.Keys) -join ', '))."
}

$pageModifiers = @($pageConfig.sources[0].modifiers)
foreach ($pattern in $pagePatterns.Keys) {
    $own = @($pageModifiers | Where-Object { $_.condition -like "(pattern != `"$pattern`"*" })
    if ($own.Count -ne 1) {
        throw "mmca-page's template.json has $($own.Count) exclusion(s) for every pattern but $pattern, expected 1."
    }
    $missing = @($pageFilesByPattern[$pattern] | Where-Object { @($own[0].exclude) -notcontains $_ })
    if ($missing) {
        throw "mmca-page's exclusion for the $pattern pattern does not name $($missing -join ', '), so those files would be generated for every pattern. Add them to templates/mmca-page/.template.config/template.json."
    }
}

if (-not @($pageModifiers | Where-Object { $_.condition -eq '(pattern != "task" || noStatus)' })) {
    throw "mmca-page's task exclusion no longer applies to a module without a status axis. Without it --pattern task --no-status writes a page around a status that module does not have."
}
if (-not @($pageConfig.postActions | Where-Object { $_.id -eq 'taskNeedsStatus' -and $_.condition -eq '(pattern == "task" && noStatus)' })) {
    throw "mmca-page's template.json lost the taskNeedsStatus note, so --pattern task --no-status would generate nothing and say nothing."
}
if (-not @($pageModifiers | Where-Object { $_.condition -eq '(noSpanish)' -and @($_.exclude) -contains '**/*.es.resx' })) {
    throw "mmca-page's template.json no longer excludes '**/*.es.resx' under noSpanish; an English-only app would receive Spanish resource files."
}

$generatedIds = @($pageConfig.postActions | Where-Object { $_.id -like 'clientMethods-*' })
if ($generatedIds.Count -ne @($pagePatterns.Values | Where-Object { $_.Methods.Count -gt 0 }).Count) {
    throw "mmca-page: the staged template.json carries $($generatedIds.Count) client-method post action(s), expected one per pattern that calls the client."
}

$undeclared = @(
    Get-ChildItem -Path $pageStaging -Recurse -File -Force |
        Where-Object { $_.FullName -notmatch '[\\/]\.template\.config[\\/]' } |
        ForEach-Object { Select-String -Path $_.FullName -Pattern '#if \((.*)\)' -AllMatches } |
        ForEach-Object { $_.Matches } |
        ForEach-Object { [regex]::Matches($_.Groups[1].Value, '[A-Za-z_]\w*') | ForEach-Object { $_.Value } } |
        Sort-Object -Unique |
        Where-Object { $pageSymbols -notcontains $_ })
if ($undeclared) {
    throw "mmca-page's staged pages condition on $($undeclared -join ', '), which its template.json does not declare. An undeclared symbol is silently false; declare it in templates/mmca-page/.template.config/template.json or strip its markers for this template."
}

$pageFileCount = (Get-ChildItem -Path $pageStaging -Recurse -File -Force).Count
Write-Host "mmca-page staged: $pageFileCount files, $($pagePatterns.Count) patterns, $($generatedIds.Count) printed client-method set(s) -> $pageStaging"

# The seed's own local.props must never reach an adopter. It is ACTIVE (UseLocalMMCA=true), so a
# generated app carrying it would fail to build with a confusing MSBuild error the moment
# ../MMCA.Common/Source is not on disk. Only the overlay's opt-in copy may ship.
$stagedLocalProps = Join-Path $appStaging 'local.props'
if ((Test-Path $stagedLocalProps) -and
    ((Get-Content $stagedLocalProps -Raw) -match 'COMMITTED in this reference seed')) {
    throw "The seed's active local.props leaked into staging. Only the overlay's opt-in copy may ship."
}

# NuGet treats a PackagePath with no file extension as a DIRECTORY and appends the item's relative
# path to it, so an extensionless file packs to content/x/y/FILE/x/y/FILE. It is not an error and
# not a warning: the package builds clean and the generated tree is quietly wrong. Fail here
# instead, where the message can say what to do.
$extensionless = Get-ChildItem -Path $appStaging -Recurse -File -Force |
    Where-Object { -not $_.Extension } |
    ForEach-Object { $_.FullName.Substring($appStaging.Length).TrimStart('\', '/') }

if ($extensionless) {
    throw @"
Extensionless files cannot be packed into a template: NuGet would double their path.
Either give them an extension or exclude them in `$excludedFiles / Test-Excluded:
  $($extensionless -join "`n  ")
"@
}

# ---- guards on the two things that fail silently -------------------------------------------------
# 1. A marker that reached staging unconverted is invisible: the template packs, the app generates,
#    and the generated file carries "// template:begin child" as a comment forever. Convert-
#    TemplateMarkers throws on anything it cannot handle, so this only catches a tree it never saw.
$stagedRoots = @($appStaging, $moduleStaging, $pageStaging) + ($slices | ForEach-Object { Join-Path $OutputPath $_.Name })

$survivingMarkers = @(
    foreach ($root in $stagedRoots) {
        Get-ChildItem -Path $root -Recurse -File -Force |
            ForEach-Object {
                $hit = Select-String -Path $_.FullName -Pattern 'template:(begin|end)' -List
                if ($hit) { "$($_.FullName.Substring($OutputPath.Length).TrimStart('\', '/')): $($hit.Line.Trim())" }
            }
    })

if ($survivingMarkers) {
    throw @"
Template markers survived staging in $($survivingMarkers.Count) file(s) and would ship as comments:
  $($survivingMarkers -join "`n  ")
"@
}

# The files declared copyOnly in mmca-app's template.json. No symbol replacement runs over them, so
# the prose hazards below cannot reach them; what they DO carry is guarded on its own terms further
# down, because a copyOnly file leaks any seed token it holds straight into the generated app.
$copyOnlyLeaves = @('.editorconfig', 'PageHeading.razor', 'SectionHeading.razor', 'add-module.ps1', 'AGENTS.md', 'CLAUDE.md', 'SKILL.md') +
    @($tenancyVariantFiles | ForEach-Object { [IO.Path]::GetFileName((Get-TenancyVariantPath $_)) }) +
    @($brokerVariantFiles | ForEach-Object { $_, (Get-TenancyVariantPath $_) } | ForEach-Object { [IO.Path]::GetFileName((Get-BrokerVariantPath $_)) }) +
    @($notificationsVariantFiles | ForEach-Object { $_, (Get-TenancyVariantPath $_) } | ForEach-Object { $_, (Get-BrokerVariantPath $_) } | ForEach-Object { [IO.Path]::GetFileName((Get-NotificationsVariantPath $_)) })

# 2. Three symbols replace an ordinary English word by substring, so every occurrence in the staged
#    trees that is NOT the concept gets mangled for anyone who passes the flag: --child on "comment",
#    --event-verb on "opened", --title on "title". The seed is worded to keep them out ("code notes",
#    "children", "disabled", "heading", "browser tab"), the copyOnly files above are exempt by
#    construction, and the ResX schema attribute is escaped above. These are the English inflections
#    that can only ever be prose, never the concept: an "entitled"/"subtitle"/"retitle" is never the
#    aggregate's text property, and a "reopen" is never the creation event's verb.
$hazardPattern = 'commented|commenting|commenter|commentary|entitled|Entitled|subtitle|Subtitle|retitle|Retitle|reopen|Reopen'
$hazards = @(
    foreach ($root in $stagedRoots) {
        Get-ChildItem -Path $root -Recurse -File -Force |
            Where-Object { $copyOnlyLeaves -notcontains $_.Name } |
            ForEach-Object {
                $hit = Select-String -Path $_.FullName -Pattern $hazardPattern -CaseSensitive -List
                if ($hit) { "$($_.FullName.Substring($OutputPath.Length).TrimStart('\', '/')) line $($hit.LineNumber): $($hit.Line.Trim())" }
            }
    })

if ($hazards) {
    throw @"
Prose using "comment", "title" or "opened" as an English word survived into staging. --child,
--title and --event-verb each replace one of those substrings, so generating with --child Item /
--title Name / --event-verb Created rewrites these into nonsense. Reword them in the SEED (code
notes, disabled, children, heading, browser tab, created):
  $($hazards -join "`n  ")
"@
}

$resxHazards = @(
    foreach ($root in $stagedRoots) {
        Get-ChildItem -Path $root -Recurse -File -Force -Filter '*.resx' |
            ForEach-Object {
                $hit = Select-String -Path $_.FullName -Pattern 'name="comment"' -CaseSensitive -List
                if ($hit) { $_.FullName.Substring($OutputPath.Length).TrimStart('\', '/') }
            }
    })

if ($resxHazards) {
    throw "The ResX schema 'comment' attribute is unescaped in: $($resxHazards -join ', '). Protect-ResxSchemaToken did not reach these files."
}

# 3. The .editorconfig protection is a template.json declaration, not something staging can enforce
#    by copying. Losing it is silent in exactly the same way: the file still ships, just mangled.
$appTemplateJson = Get-Content (Join-Path $appStaging '.template.config/template.json') -Raw
if ($appTemplateJson -notmatch '(?s)"copyOnly"\s*:\s*\[[^\]]*\.editorconfig') {
    throw "mmca-app's template.json no longer declares .editorconfig under a copyOnly modifier. Without it --child rewrites the analyzer rule descriptions in every generated app."
}

# 4. --title replaces "Title" by substring, and the Blazor browser-tab element's tag name ENDS in that
#    word, so any razor file that writes the tag by hand ships <PageCustomerName> to anyone who passes
#    --title CustomerName. That is not a warning and not a mangled string: it is a UI host that does
#    not compile. Razor markup has no per-occurrence escape form (the ResX trick of an XML character
#    reference has no razor equivalent), so the seed keeps exactly ONE file that writes the tag, the
#    copyOnly PageHeading wrapper, and every page goes through it. Anything else carrying the string
#    is the regression this guard exists to name.
$wrapperRelative = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/Components'
$tagWrapperLeaf = 'PageHeading.razor'

$stagedTagWrapper = Join-Path $appStaging "$wrapperRelative/$tagWrapperLeaf"
if (-not (Test-Path $stagedTagWrapper)) {
    throw "$tagWrapperLeaf did not reach mmca-app staging, so the guard below would pass having checked nothing. The UI host's browser-tab wrapper moved; update stage.ps1 and the copyOnly entry in .template.config/template.json together."
}

$tagBearers = @(
    foreach ($root in $stagedRoots) {
        Get-ChildItem -Path $root -Recurse -File -Force |
            Where-Object { $_.Name -ne $tagWrapperLeaf } |
            ForEach-Object {
                $hit = Select-String -Path $_.FullName -Pattern 'PageTitle' -SimpleMatch -CaseSensitive -List
                if ($hit) { "$($_.FullName.Substring($OutputPath.Length).TrimStart('\', '/')) line $($hit.LineNumber): $($hit.Line.Trim())" }
            }
    })

if ($tagBearers) {
    throw @"
The browser-tab element is written outside $tagWrapperLeaf in $($tagBearers.Count) staged file(s). Its
tag name ends in the word --title replaces, so those files stop compiling for anyone who renames the
aggregate's text property. Route them through the copyOnly wrapper instead:
  $($tagBearers -join "`n  ")
"@
}

# 5. Both wrappers are copyOnly, which is exactly what makes them dangerous in the other direction:
#    NO rename reaches them, so a seed token written into one ships verbatim into every generated
#    app. Same failure mode as the .editorconfig leak check above, and the same answer: prove the
#    files hold nothing but the two spellings they exist to isolate. Those two are scrubbed before
#    the check, because they are the point (the tag name legitimately ends in the --title word, and
#    the MudBlazor typography member legitimately begins with "sub" plus that word).
$wrapperLeaves = @($tagWrapperLeaf, 'SectionHeading.razor')
$wrapperTokens = 'MMCA\.Helpdesk|Helpdesk|Ticket|ticket|Comment|comment|Title|title|Opened|opened'

foreach ($leaf in $wrapperLeaves) {
    $wrapper = Join-Path $appStaging "$wrapperRelative/$leaf"
    if (-not (Test-Path $wrapper)) {
        throw "The copyOnly wrapper $leaf did not reach mmca-app staging at $wrapperRelative. Either it moved (update stage.ps1 and template.json together) or the UI host lost it, in which case the pages it replaced are writing the raw spellings again."
    }

    $wrapperLines = @(Get-Content $wrapper)
    $wrapperLeaks = @(
        for ($i = 0; $i -lt $wrapperLines.Count; $i++) {
            $scrubbed = $wrapperLines[$i] -replace 'PageTitle', '' -replace 'subtitle1', ''
            if ($scrubbed -cmatch $wrapperTokens) { "line $($i + 1): $($wrapperLines[$i].Trim())" }
        })

    if ($wrapperLeaks) {
        throw @"
$leaf is copyOnly, so no rename reaches it, and it still names the seed:
  $($wrapperLeaks -join "`n  ")
Reword those lines (the file must read as generic UI plumbing, with no reference to this app, its
module, its aggregate, or its child entity) or drop the copyOnly modifier from
.template.config/template.json and accept that --title mangles it.
"@
    }

    if ($appTemplateJson -notmatch "(?s)`"copyOnly`"\s*:\s*\[[^\]]*$([regex]::Escape($leaf))") {
        throw "mmca-app's template.json no longer declares $leaf under a copyOnly modifier. Without it --title rewrites the one spelling that file exists to hold, and the generated UI host does not compile."
    }
}

# 6. The wire-up script the overlay ships as build/add-module.ps1 in every generated app. It is
#    copyOnly for the same reason as the two razor wrappers and with the opposite consequence, which
#    is why its leak check is INVERTED relative to theirs.
#
#    Why copyOnly: it is a script ABOUT the scaffold, so it names the flags it passes through
#    (--title, --event-verb, --child) and prints prose about what they do. Token replacement would
#    rewrite those flag names per the adopter's own values and hand every generated app a script
#    that calls dotnet new with arguments no template declares. Shipping it verbatim is the only
#    form of it that works.
#
#    What that costs: nothing in it is renamed, so it cannot rely on ANY seed name being fixed up.
#    It discovers the solution file, the app namespace, the existing module and the four host and
#    test project paths at run time, from the tree it is standing in. A seed name written into it
#    would therefore not merely leak, it would name a path that does not exist in the app it runs
#    in. That is what this guard asserts: not "no prose hazards" but "no seed nouns at all".
$wireUpLeaf = 'add-module.ps1'
$stagedWireUp = Join-Path $appStaging "build/$wireUpLeaf"

if (-not (Test-Path $stagedWireUp)) {
    throw "$wireUpLeaf did not reach mmca-app staging at build/. Generated apps would ship no wire-up script, and mmca-module's printed instructions would be the only path to a second module. Check build/templates/overlay/mmca-app/build/."
}

$stagedWireUpVariant = Join-Path $appStaging (Get-TenancyVariantPath "build/$wireUpLeaf")
if (-not (Test-Path $stagedWireUpVariant)) {
    throw "The tenant-free copy of $wireUpLeaf did not reach staging, so an app without tenancy would add tenant-aware modules."
}
$wireUpLeaks = @(Select-String -Path $stagedWireUp, $stagedWireUpVariant -Pattern 'MMCA\.Helpdesk|Helpdesk|Ticket' -CaseSensitive |
    ForEach-Object { "$([IO.Path]::GetFileName($_.Path)) line $($_.LineNumber): $($_.Line.Trim())" })

if ($wireUpLeaks) {
    throw @"
$wireUpLeaf names the seed, and it is copyOnly so no rename reaches it. Worse, it runs INSIDE a
generated app where these names do not exist, so each of these is a path or a type that resolves to
nothing at run time:
  $($wireUpLeaks -join "`n  ")
Discover the real name instead (the solution file's basename, Source/Modules/*, the host globs).
"@
}

if ($appTemplateJson -notmatch "(?s)`"copyOnly`"\s*:\s*\[[^\]]*$([regex]::Escape($wireUpLeaf))") {
    throw "mmca-app's template.json no longer declares $wireUpLeaf under a copyOnly modifier. Without it --title / --event-verb / --child rewrite the very flag names the script passes through to dotnet new, and every generated app ships a wire-up script that cannot run."
}

# 7. The whole-file variants. Each one only reaches a generated app through a rename declared in
#    template.json, and a rename that is missing fails in the quietest way this template has: the
#    variant lands under its own name, the DEFAULT file lands too, and the app is wired for the shape
#    the adopter did not ask for while still building and testing green. So the declarations are
#    asserted here rather than trusted.
$variantRenames = @(
    @{ From = 'Source/Hosts/MMCA.Helpdesk.Web/appsettings.sqlite.json';            To = 'Source/Hosts/MMCA.Helpdesk.Web/appsettings.json' }
    @{ From = 'Source/Hosts/MMCA.Helpdesk.Web/appsettings.postgresql.json';        To = 'Source/Hosts/MMCA.Helpdesk.Web/appsettings.json' }
    @{ From = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/appsettings.standalone.json';  To = 'Source/Hosts/UI/MMCA.Helpdesk.UI.Web/appsettings.json' }
    @{ From = 'README.standalone.md';                                              To = 'README.md' }
) + @($tenancyVariantFiles | ForEach-Object { @{ From = (Get-TenancyVariantPath $_); To = $_ } }) +
    @($brokerVariantFiles | ForEach-Object { @{ From = (Get-BrokerVariantPath $_); To = $_ }; @{ From = (Get-BrokerVariantPath (Get-TenancyVariantPath $_)); To = $_ } }) +
    @($notificationsVariantFiles | ForEach-Object { $to = $_; $_, (Get-TenancyVariantPath $_) } | ForEach-Object { $_, (Get-BrokerVariantPath $_) } | ForEach-Object { @{ From = (Get-NotificationsVariantPath $_); To = $to } })

foreach ($variant in $variantRenames) {
    $declaration = '"' + [regex]::Escape($variant.From) + '"\s*:\s*"' + [regex]::Escape($variant.To) + '"'
    if ($appTemplateJson -notmatch $declaration) {
        throw "mmca-app's template.json declares no rename of $($variant.From) onto $($variant.To). Without it the variant ships beside the file it was meant to replace and the generated app keeps the default shape."
    }

    $excluded = '"' + [regex]::Escape($variant.From) + '"'
    if ($appTemplateJson -notmatch $excluded) {
        throw "mmca-app's template.json never excludes $($variant.From), so the shape that does NOT want it ships it as a stray file."
    }
}

# 8. Every staged XML file has to PARSE. This guard exists because two files in this pack did not,
#    for the same reason and with the same symptom: XML forbids a double hyphen inside a comment, so
#    a comment naming an option ("--no-aspire", "--local-mmca") makes the whole file invalid. MSBuild
#    does not fail on an unparsable optional import, it skips it, so the overlay's local.props sat
#    broken with a green build and generated apps quietly ignored the flag that emitted it. Nothing
#    else in the run can catch that: the template packs, the app generates, and the file is there.
#    Marker conversion is safe under this rule (a condition carries no double hyphen), which is why
#    the check runs on the STAGED trees and covers the seed's own files at the same time.
$xmlExtensions = @('.props', '.targets', '.csproj', '.config', '.slnx', '.xml', '.resx')

$malformedXml = @(
    foreach ($root in $stagedRoots) {
        Get-ChildItem -Path $root -Recurse -File -Force |
            Where-Object { $xmlExtensions -contains $_.Extension.ToLowerInvariant() } |
            ForEach-Object {
                try {
                    [xml] (Get-Content $_.FullName -Raw) | Out-Null
                } catch {
                    "$($_.FullName.Substring($OutputPath.Length).TrimStart('\', '/')): $($_.Exception.InnerException.Message ?? $_.Exception.Message)"
                }
            }
    })

if ($malformedXml) {
    throw @"
$($malformedXml.Count) staged XML file(s) do not parse, so MSBuild will skip or reject them:
  $($malformedXml -join "`n  ")
The usual cause is a double hyphen inside an XML comment (an option name written with its leading
dashes). Spell the option without them.
"@
}

# 9. The standalone README is the one variant whose content cannot be checked by building anything:
#    it is prose handed to an adopter who has no AppHost. A copy that kept the orchestration
#    instructions is worse than no README, because it tells them to run a project that is not there.
$standaloneReadme = Join-Path $appStaging 'README.standalone.md'
$standaloneLeaks = @(Select-String -Path $standaloneReadme -Pattern 'AppHost' -SimpleMatch -CaseSensitive |
    Where-Object { $_.Line -notmatch 'no AppHost|Aspire AppHost later|there is no' } |
    ForEach-Object { "line $($_.LineNumber): $($_.Line.Trim())" })

if ($standaloneLeaks) {
    throw @"
README.standalone.md is the README of a solution generated WITHOUT an orchestration project, and it
still instructs the reader to use one:
  $($standaloneLeaks -join "`n  ")
Reword those lines, or move them back into the default README.md.
"@
}

# 10. The adopter's agent files. They are prose ABOUT the scaffold, naming the very flags and words the
#     rename tokens replace (--title, --child, "comment"), so they are copyOnly for the add-module.ps1
#     reason, and the same inverted leak check follows: no rename reaches them, so a seed noun written
#     into one ships verbatim and tells the adopter's agent about a module that does not exist. They
#     speak in <App> / <Module> / <Aggregate> placeholders and discover the real names from the tree.
$agentFiles = @('AGENTS.md', 'CLAUDE.md', '.claude/skills/slice/SKILL.md') +
    @($tenancyVariantFiles | Where-Object { $_ -like '*.md' } | ForEach-Object { Get-TenancyVariantPath $_ }) +
    @($brokerVariantFiles | ForEach-Object { $_, (Get-TenancyVariantPath $_) } | ForEach-Object { Get-BrokerVariantPath $_ }) +
    @($notificationsVariantFiles | ForEach-Object { $_, (Get-TenancyVariantPath $_) } | ForEach-Object { $_, (Get-BrokerVariantPath $_) } | ForEach-Object { Get-NotificationsVariantPath $_ })

foreach ($agentFile in $agentFiles) {
    $stagedAgentFile = Join-Path $appStaging $agentFile
    if (-not (Test-Path $stagedAgentFile)) {
        throw "$agentFile did not reach mmca-app staging. Generated apps would ship without the agent guidance; check build/templates/overlay/mmca-app/."
    }

    $agentLeaks = @(Select-String -Path $stagedAgentFile -Pattern 'MMCA\.Helpdesk|Helpdesk|Ticket|ticket' -CaseSensitive |
        ForEach-Object { "line $($_.LineNumber): $($_.Line.Trim())" })

    if ($agentLeaks) {
        throw @"
$agentFile names the seed, and it is copyOnly so no rename reaches it:
  $($agentLeaks -join "`n  ")
Write the placeholder (<App>, <Module>, <Aggregate>) instead.
"@
    }

    if ($appTemplateJson -notmatch "(?s)`"copyOnly`"\s*:\s*\[[^\]]*`"$([regex]::Escape($agentFile))`"") {
        throw "mmca-app's template.json no longer declares $agentFile under a copyOnly modifier. Without it --title / --child / --event-verb rewrite the flag names and words in the agent guidance."
    }
}

# 11. The tenant-free copies of the copy-only files ship verbatim into an app without tenancy, where no
#     tenant exists to speak of: a sentence left outside a 'tenancy' region in the one source would
#     tell that app's reader (or its agent) about a feature it does not have.
$variantLeaks = @(
    foreach ($tenantFree in @($tenancyVariantFiles | ForEach-Object { Get-TenancyVariantPath $_ }) +
        @($brokerVariantFiles | ForEach-Object { Get-BrokerVariantPath (Get-TenancyVariantPath $_) }) +
        @($notificationsVariantFiles | ForEach-Object { Get-TenancyVariantPath $_ } | ForEach-Object { $_, (Get-BrokerVariantPath $_) } | ForEach-Object { Get-NotificationsVariantPath $_ })) {
        $lines = @(Get-Content (Join-Path $appStaging $tenantFree))
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '(?i)tenant|acme|globex' -or $lines[$i] -cmatch 'Tenancy') {
                "$tenantFree line $($i + 1): $($lines[$i].Trim())"
            }
        }
    })
if ($variantLeaks) {
    throw @"
The tenant-free copy of a copy-only file still names tenancy. Put those lines in a 'tenancy' region of
the one source under build/templates/overlay/mmca-app/ (with a 'noTenancy' region where the app
without tenancy needs other words):
  $($variantLeaks -join "`n  ")
"@
}

# 12. The copies of the agent guidance WITHOUT a broker ship into an app that has none, so neither may
#     name the broker's wiring (the consumer declarations, the transport registration, the selector).
#     A sentence left outside a 'broker' region in the one source would send that app's agent looking
#     for a class that does not exist.
$brokerLeaks = @(
    foreach ($withoutBroker in @($brokerVariantFiles | ForEach-Object { $_, (Get-TenancyVariantPath $_) }) +
        @($notificationsVariantFiles | ForEach-Object { $_, (Get-TenancyVariantPath $_) } | ForEach-Object { Get-NotificationsVariantPath $_ })) {
        $lines = @(Get-Content (Join-Path $appStaging $withoutBroker))
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match 'BrokerConsumers|RegisterIntegrationEventConsumer|AddAzureServiceBusTransport|SelectedBroker|_BROKER|MessageBus__') {
                "$withoutBroker line $($i + 1): $($lines[$i].Trim())"
            }
        }
    })
if ($brokerLeaks) {
    throw @"
The copy of the agent guidance without a broker still names the broker's wiring. Put those lines in a
'broker' region of the one source under build/templates/overlay/mmca-app/ (with a 'noBroker' region
where the app without a broker needs other words):
  $($brokerLeaks -join "`n  ")
"@
}

# 13. The copies of the agent guidance WITHOUT live messages ship into an app that has none, so none
#     may name the option's wiring (the hub, the sender, the listener, the replica ceiling). A sentence
#     left outside a 'notifications' region in the one source would send that app's agent looking for
#     a hub that does not exist.
$notificationsLeaks = @(
    foreach ($withoutNotifications in @($notificationsVariantFiles | ForEach-Object { $_, (Get-TenancyVariantPath $_) } | ForEach-Object { $_, (Get-BrokerVariantPath $_) })) {
        $lines = @(Get-Content (Join-Path $appStaging $withoutNotifications))
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match 'PushNotification|NotificationHub|NotificationUI|NotificationListener|hubs/notifications|SendToUserAsync|apiMaxReplicas|SignalR|ApiAddress|(?i:live message|backplane)') {
                "$withoutNotifications line $($i + 1): $($lines[$i].Trim())"
            }
        }
    })
if ($notificationsLeaks) {
    throw @"
The copy of the agent guidance without live messages still names the option's wiring. Put those lines
in a 'notifications' region of the one source under build/templates/overlay/mmca-app/:
  $($notificationsLeaks -join "`n  ")
"@
}

Write-Host "Guards passed: no surviving markers, no 'comment' / 'title' / 'opened' prose hazards, copyOnly declared for .editorconfig, both razor wrappers, $wireUpLeaf and the $($agentFiles.Count) agent files, none of them names a seed noun, and all $($variantRenames.Count) whole-file variants are declared and renamed."
Write-Host "Staging complete."
