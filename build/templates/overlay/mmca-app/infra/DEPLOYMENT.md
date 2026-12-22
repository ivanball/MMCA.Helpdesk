# Deploying to Azure

This folder deploys the solution to Azure Container Apps: the API host (internal ingress) and the
<!-- template:begin tenancySwap -->
Blazor UI (public), one Azure SQL database per module and per dedicated tenant, a Key Vault, a
<!-- template:end tenancySwap -->
storage account for the DataProtection key ring, Application Insights and a monthly budget.
<!-- template:begin broker -->
It also creates the Azure Service Bus namespace the integration events travel through ("Message
broker" below).
<!-- template:end broker -->

- `foundation.bicep`: the container registry and the Log Analytics workspace.
- `main.bicep`: everything else. `main.bicepparam` holds the values you choose.
- `bootstrap.ps1`: the one-time steps that need rights the pipeline never holds.
- `../.github/workflows/deploy.yml`: builds the images with the .NET SDK (no Dockerfile), deploys,
  probes, and rolls both apps back to their previous revision when the probe fails.

The posture: SQL, storage and the vault are closed to the public network and reached through
private endpoints from the apps' virtual network. SQL accepts Microsoft Entra sign-in only, and the
apps sign in as one user-assigned managed identity, so no password exists anywhere. GitHub signs in
through OIDC with no stored credential, as a deploy principal (a managed identity of the resource
group) that is Contributor on the resource group and cannot grant roles. The workflow runs only when someone starts it.

## Before you start

- An Azure subscription where you can create a resource group and grant roles on it (Owner, or
  Contributor plus User Access Administrator). Nothing else is needed in the directory, unless a
  group is to administer SQL: creating that group needs the right to create groups in the Microsoft
  Entra directory. Without it (a guest account, or a directory that reserves it to administrators), add
  `-SqlAdmin Me` to the identity phase and you alone administer SQL.
- The Azure CLI, signed in (`az login`), and the Go `sqlcmd` (`winget install sqlcmd`, or
  <https://aka.ms/go-sqlcmd>). Where the older ODBC `sqlcmd` is installed too, the Go one has to
  come first on `PATH`: the database phase says so when it finds the wrong one.
- The GitHub CLI, signed in (`gh auth login`): the identity phase asks GitHub which subject the
  repository presents when it signs in to Azure, because a recent repository's carries its ids.
- A first migration in the repository, when the solution was scaffolded without the sample ones
  (the README, "Before the first run"). The API host migrates at startup, so a deployment without
  one serves an empty database.
- The repository on GitHub, with an environment named `production` (Settings, Environments). Add
  required reviewers there if a deployment should wait for approval.

## First deployment

It is staged, because two things cannot happen in one pass: the database users can only be created
once the databases exist, and the apps cannot start until those users exist.

<!-- template:begin tenancySwap -->
1. **Fill in `infra/main.bicepparam`**: the app name, the modules, the dedicated tenants, the tenant
   the UI's own address stands for (`generatedAddressTenant`), sizing, the budget and its start date
   (the first of a month; fixed once created). Leave `customDomainTenants` empty for now: a custom
   domain is added once the UI app exists (see "Adding an organisation"). The resource group's
   region is the deployment region.
<!-- template:end tenancySwap -->
2. **Run the identity phase**, then set the seven values it prints as variables of the `production`
   environment:

   ```bash
   pwsh infra/bootstrap.ps1 -Phase Identity -ResourceGroup <rg> -Location <region> -GitHubRepository <owner>/<repo>
   ```

3. **Run the Deploy workflow with `deploy_apps` off.** It creates the infrastructure and the two
   runtime secrets, and no container app, so it needs no image.
4. **Run the database phase.** It grants the apps' roles on the new registry, vault and storage
   account, and creates the managed identity as a user of every database. The SQL server is opened
   for your address alone and closed again whatever happens:

   ```bash
   pwsh infra/bootstrap.ps1 -Phase Database -ResourceGroup <rg> -OperatorIpAddress <your public IPv4>
   ```

<!-- template:begin broker -->
   The same phase grants the apps' identity its role on the Service Bus namespace, which the API host
   needs before it first starts ("Message broker" below).

<!-- template:end broker -->
5. **Run the Deploy workflow with `deploy_apps` on.** The API host migrates every database at
   startup. The UI's address is the `uiUrl` output of the `main` deployment.

## Every later release

Run the Deploy workflow with `deploy_apps` on. If the newest revision of either app does not become
ready, or the UI does not answer `/health/ready` and `/`, both apps return to the revision that served
before the run, and the run fails. A first full deployment has nothing to return to.

<!-- template:begin tenancySwap -->
**A new module or dedicated tenant** needs a database and a database user before the app is told
about it. `build/add-module.ps1` adds the module to `main.bicepparam`; add a tenant there by hand. Then
repeat steps 3 to 5: an infrastructure-only run creates the database, the database phase creates the
user (every step it takes is safe to repeat), and a full run deploys the app.
<!-- template:end tenancySwap -->

<!-- template:begin tenancySwap -->
## Organisations and addresses

The UI names the tenant of every API call from the host name the visitor used: the UI app receives
the list of addresses it serves as `BrowserHostTenants__Hosts__<n>__Host` and
`BrowserHostTenants__Hosts__<n>__Tenant` settings, and an address with no entry reaches no tenant (the
API refuses its calls). `main.bicep` builds that list from two parameters: the app's own generated
address (`<app>-ui.<environment domain>`, the `uiGeneratedHost` output) stands for
`generatedAddressTenant`, and each entry of `customDomainTenants` adds one custom domain. The UI app
refuses to start when the list is empty, so keep `generatedAddressTenant` set until at least one
custom domain is in place. The tenant is chosen by address, not by identity: it is safe because the
API's ingress is internal, so the UI app is its only caller.

### Adding an organisation

A new organisation needs a custom domain bound to the UI app and one more list entry. Run these
after the first full deployment, since a domain can only be added to an app that exists.

1. **If the tenant has a database of its own**, add it to `dedicatedTenants` and to the API host's
   `Tenancy:Tenants` first, and create its database and database user as "Every later release"
   describes. A tenant that shares the pool needs nothing on the API side.
2. **Create two DNS records** for the domain (a subdomain such as `globex.example.com`): a CNAME to
   the `uiGeneratedHost` output, and a TXT record named `asuid.<the domain>` holding the
   `customDomainVerificationId` output.
3. **Add the host name to the UI app**, without a certificate (the deployment creates that):

   ```bash
   az containerapp hostname add --resource-group <rg> --name <app>-ui --hostname <the domain>
   ```

4. **Add one entry to `customDomainTenants`** in `infra/main.bicepparam`, for example
   `{ host: 'globex.example.com', tenant: 'globex' }`, and run the Deploy workflow with `deploy_apps`
   on. The deployment issues a free managed certificate for the domain, binds it to the UI app, and
   restarts the UI with the longer list.

Every domain the UI serves has to stay in `customDomainTenants`: each deployment replaces the UI
app's ingress, so a domain bound by hand and missing from the list is unbound by the next run. To
retire the generated address once every organisation has a domain, set `generatedAddressTenant` to
`''`.
<!-- template:end tenancySwap -->

## Secrets

Two values are secret: the origin-signing key the API host signs its outbox and internal-command rows
with, and the trusted-caller secret the UI presents to the API. The workflow generates each one only
when the vault does not hold it yet (it checks through Azure Resource Manager, since the vault's data
plane is closed), so a redeploy never rotates the signing key under rows still waiting to run. To
rotate one on purpose, add a new version in the vault from inside the network, then deploy.

<!-- template:begin signIn -->
## Sign-in

The API host issues its own access tokens (the Identity module) and signs them with an RS256 key pair
in a deployment. The local stack signs with a generated HS256 secret instead, which a deployment never
sets. The Identity module's accounts live in a database of their own: `Identity` is the second entry
of the modules array in `infra/main.bicepparam`, so it gets its database and its database user like
any other module.

- **The key pair** is generated by the workflow, as one unit, only while the vault holds neither half
  (`jwt-private-key`, `jwt-public-key`), so a redeploy never signs every person out. A vault holding
  only one half stops the run: delete that one from inside the network and rerun.
<!-- template:end signIn -->
<!-- template:begin signInTenancySwap -->
- **The first administrator** is created by the API host at start-up, in the tenant named by
  `firstAdministratorTenant`, when that tenant has no active administrator. Before the first full
<!-- template:end signInTenancySwap -->
<!-- template:begin signIn -->
  deployment (step 5), fill in `firstAdministratorEmail` and `firstAdministratorName` in
  `infra/main.bicepparam` and store the password as a secret of the `production` environment, from
  the clipboard so it never reaches a file or the shell history (PowerShell):

  ```powershell
  Get-Clipboard | gh secret set FIRST_ADMINISTRATOR_PASSWORD --env production
  ```

  The workflow writes it to the vault and the API host reads it only on a run that has it. Once the
  administrator has signed in, delete the secret
  (`gh secret delete FIRST_ADMINISTRATOR_PASSWORD --env production`): later runs neither write nor
  read the password, and the administrator stays as it is. The vault keeps the copy it was given
  (`first-administrator-password`), which nothing reads from then on; delete it from inside the
  network if you do not want it kept.

<!-- template:end signIn -->
<!-- template:begin broker -->
## Message broker

The integration events travel through one Azure Service Bus namespace on the **Standard** tier, the
smallest one with topics; its base charge is about $10 a month (USD), plus a small charge per million
operations beyond the first 13 million a month. Standard has no private endpoint, so the namespace is
reached over the public network, with Microsoft Entra alone: local (shared access key) authentication
is switched off, so no connection string or key exists. The API app signs in as the apps' managed
identity (`MessageBus__AzureServiceBus__FullyQualifiedNamespace` and `__ManagedIdentityClientId`),
publishes through the outbox, and prefixes every topic with `Application__Namespace`.

The API host creates its own topics, queue and subscriptions at startup, so its identity holds
**Azure Service Bus Data Owner** on the namespace, which includes those management rights. Nothing
here grants it: the deploy principal cannot. The database phase of `bootstrap.ps1` grants it (step 4),
after the infrastructure-only run has created the namespace (step 3) and before the first full run
starts the API app (step 5), so you run nothing extra. A role grant can take a few minutes to apply,
so leave a few minutes between steps 4 and 5. Locally the AppHost starts RabbitMQ instead, or the
Service Bus emulator when the `<APP>_BROKER` environment variable (the app's short name in capitals)
reads `servicebus`.

<!-- template:end broker -->
<!-- template:begin notifications -->
## Live messages (one API replica)

The API app delivers live messages through in-process SignalR: a signed-in person's connection is
held by the one replica it reached, and a message leaves from the replica that handled the change.
So the API app runs a single replica: its ceiling is `apiMaxReplicas` in `main.bicep`, pinned to 1
with `@maxValue(1)`, apart from the shared `maxReplicas` the UI app scales on. More than one API
replica needs a backplane that carries each message to every replica (Redis, for example Azure Cache
for Redis), a later addition this recipe does not provision. The UI app scales as before: each of
its circuits opens its own connection to the API's hub.

<!-- template:end notifications -->
## Your own settings and secrets

What the application needs beyond what the recipe sets (a mail relay, a payment provider, a feature
switch) goes through five parameters of `infra/main.bicepparam`, so `main.bicep` itself stays as it
is. A configuration key is written in its environment-variable spelling: `Smtp:Host` is `Smtp__Host`.

A plain setting is one entry in `apiSettings` (the API host) or `uiSettings` (the UI host). Its value
is readable in the portal, so never put a secret there:

```bicep
param apiSettings = [
  { name: 'Smtp__Host', value: 'smtp.example.com' }
  { name: 'Smtp__Port', value: '587' }
]
```

A secret takes three lines, and its value is never written in a file:

1. In `infra/main.bicepparam`, name the setting and the vault secret that will hold it, and read the
   value from an environment variable:

   ```bicep
   param apiSecretSettings = [
     { name: 'Smtp__Password', secretName: 'smtp-password' }
   ]
   param secretValues = {
     'smtp-password': readEnvironmentVariable('SMTP_PASSWORD', '')
   }
   ```

2. Store the value as a secret of the `production` environment, from the clipboard so it never
   reaches a file or the shell history (PowerShell):

   ```powershell
   Get-Clipboard | gh secret set SMTP_PASSWORD --env production
   ```

3. In `.github/workflows/deploy.yml`, hand it to the `Deploy main` step:

   ```yaml
         - name: Deploy main
           env:
             SMTP_PASSWORD: ${{ secrets.SMTP_PASSWORD }}
   ```

The deployment writes the value to the vault through Azure Resource Manager and the container app
reads it as a vault reference. A secret whose value arrives empty is left as the vault holds it, so
removing the environment secret later does not clear it; the first deployment that names a secret
must supply it, because a container app that references a vault secret that does not exist is
refused. Do not repeat a setting the recipe already sets.
To change a secret, update the environment secret and deploy again.

## Worth knowing

- The hosts call `AddAzureKeyVaultConfiguration()`, `AddAzureMonitorExporter()` and
  `AddAzureDataProtection()`. Each does nothing until its setting is present, so a local run is
  unchanged. The recipe sets the last two. It leaves `KeyVault:Uri` unset, so the vault serves only the
  two secret references; set it on an app to read further vault secrets as configuration (a secret
  named `Section--Key` arrives as `Section:Key`).
- The key ring is stored in blob storage but not encrypted with a Key Vault key, so each host logs
  one startup warning naming `DataProtection:KeyVaultKeyUri`. Adding the key and its grant is yours.
<!-- template:begin brokerSwap -->
- Not included: alert rules beyond the budget, a runbook, a workbook, Redis, a gateway and the
  mobile head.
<!-- template:end brokerSwap -->
- `minReplicas` is 1 for both apps, each a quarter core and half a gigabyte; change the size, the
  ceiling and the database tier in `main.bicepparam`. Two always-on replicas are the largest line of
  the bill, and Container Apps rates differ between regions by tens of percent, so compare the
  regions you would accept before creating the resource group.
<!-- template:begin notifications -->
- The API app's ceiling is its own `apiMaxReplicas`, which `@maxValue(1)` keeps at 1: a parameter
  file that raises it fails the deployment (see "Live messages" above).
<!-- template:end notifications -->
- Three settings hold the bill down, each one line to change: the workspace takes at most
  `logDailyCapGb` a day (1 GB, in `foundation.bicep`) and drops everything after that until midnight
  UTC, and both apps run with Live Metrics off and without the ASP.NET Core meter family
  (`sharedEnv` in `main.bicep`).
- Purge protection keeps a deleted vault, and its name, for 90 days.
