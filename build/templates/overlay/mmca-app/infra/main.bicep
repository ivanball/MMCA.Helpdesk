// Everything the app needs beyond foundation.bicep: a virtual network, the Container Apps environment
// template:begin tenancySwap
// inside it, the API and UI container apps, one Azure SQL database per module (and per dedicated
// tenant) on one server, the Key Vault holding the two runtime secrets, the storage account holding
// template:end tenancySwap
// the DataProtection key ring, Application Insights, and a monthly budget.
//
// Posture: SQL, storage and the vault are closed to the public network and reached through private
// endpoints only. SQL has no password at all (Entra-only); the apps sign in as one user-assigned
// managed identity. That identity and every role grant are created by bootstrap.ps1, never here: the
// deploy principal is Contributor without role-assignment rights. Order of first deployment, and why
// it is staged: DEPLOYMENT.md.
// template:begin broker
//
// The message broker is an Azure Service Bus namespace on the Standard tier. Standard has no private
// endpoint, so it is reached over the public network, with Entra alone: its shared access keys are
// switched off, and the apps' identity holds a data role on it that bootstrap.ps1 grants.
// template:end broker
targetScope = 'resourceGroup'

// ---- set in main.bicepparam --------------------------------------------------------------------

// The app's short name, PascalCase, as the solution names it. It names every resource (lower-cased)
// and the first module's database (as is), exactly as the local orchestration names that database.
@minLength(1)
@maxLength(20)
param appName string

param location string = resourceGroup().location

// The modules, first one first. The first module's database is the Default source (named after the
// app); every later module gets its own database, <AppName>_<Module>. build/add-module.ps1 appends here.
@minLength(1)
param modules string[]

// template:begin tenancySwap
// Tenants routed onto a database of their own (Tenancy:Tenants:<id>:DataSources in the API host's
// appsettings.json), each one named <AppName>_<Tenant>. Tenants without an override share the pool.
param dedicatedTenants string[] = [ 'globex' ]

// A browser host name and the tenant it stands for.
type hostTenant = {
  // The bare host name, for example support.contoso.com: no scheme, port, path or white space.
  host: string
  // The tenant identifier, as the API host's Tenancy settings know it.
  tenant: string
}

// The organisations the UI serves, by address. The UI host names the tenant of every API call from
// the host name the visitor used, so each organisation is one custom domain bound to the UI app plus
// one entry here. A host name with no entry reaches no tenant: the API refuses its calls.
param customDomainTenants hostTenant[] = []

// The tenant the UI app's own generated address (<app>-ui.<environment domain>) stands for. Empty
// leaves that address with no tenant, once every organisation has a custom domain; the UI refuses to
// start when this is empty and customDomainTenants is too.
param generatedAddressTenant string = 'acme'
// template:end tenancySwap

// Who administers the SQL server: an Entra group (its display name and object id) or one user (the
// sign-in name and object id). bootstrap.ps1 prints all three; whoever runs its database phase must
// be that user or a member of that group.
param sqlEntraAdminName string
param sqlEntraAdminObjectId string
@allowed([ 'Group', 'User' ])
param sqlEntraAdminType string = 'Group'

// Sizing. The database tier applies to every database; the container sizing to both apps. A quarter
// core and half a gigabyte is the smallest pairing the Consumption profile offers and carries a
// small app; each replica is billed for every second it runs, so raise it on measurement.
param sqlDatabaseSku string = 'Basic'
param containerCpu string = '0.25'
param containerMemory string = '0.5Gi'
@minValue(1)
param maxReplicas int = 2
// template:begin notifications
// The API app's own ceiling, pinned to one replica: live messages are delivered by in-process SignalR,
// so a person connected to one replica never receives a message another replica sends. A second API
// replica needs a backplane (Redis), a later addition; DEPLOYMENT.md, "Live messages".
@minValue(1)
@maxValue(1)
param apiMaxReplicas int = 1
// template:end notifications

// Monthly budget in the billing currency; 0 creates none. The start date is the first of a month
// and is fixed at creation: Azure refuses to move it on an existing budget.
param monthlyBudgetAmount int = 100
param budgetStartDate string
// Where budget alerts go besides the resource group owners; empty notifies the owners only.
param alertEmail string = ''

// ---- set by deploy.yml (main.bicepparam reads them from the environment) -----------------------

param acrName string
param logAnalyticsName string

// Both empty on an infrastructure-only run: the container apps are then left out entirely.
param apiImage string = ''
param uiImage string = ''

// Written to the vault only when given. deploy.yml generates a value only when the vault has no such
// secret yet, so a redeploy never rotates the signing key under messages still in flight.
@secure()
param originSigningKey string = ''
@secure()
param trustedCallerSecret string = ''
// template:begin signIn

// Sign-in: the API host's token signing key pair (RS256, PEM). Written only when given, under the same
// rule: deploy.yml generates a pair only while the vault holds neither half, so a redeploy never signs
// every person out.
@secure()
param jwtPrivateKeyPem string = ''
@secure()
param jwtPublicKeyPem string = ''

// template:end signIn
// template:begin signInTenancySwap
// The first administrator, created by the API host at start-up in this tenant when the tenant has no
// active administrator. The password arrives from the production environment's
// template:end signInTenancySwap
// template:begin signIn
// FIRST_ADMINISTRATOR_PASSWORD secret; once the administrator has signed in, delete that secret, and a
// run without it neither writes nor reads the password (DEPLOYMENT.md, "Sign-in").
param firstAdministratorEmail string = ''
param firstAdministratorName string = ''
// template:end signIn
// template:begin signInTenancy
param firstAdministratorTenant string = ''
// template:end signInTenancy
// template:begin signIn
@secure()
param firstAdministratorPassword string = ''
// template:end signIn

// ---- your own settings and secrets ---------------------------------------------------------------
// What the app needs beyond what this recipe knows about (a mail relay, a payment provider, a
// feature switch) goes through these five parameters, so no resource below has to be edited.

// One plain setting of a container app: the configuration key in its environment-variable spelling
// (Smtp__Host for Smtp:Host) and its value. Never a secret: the value is readable in the portal.
type appSetting = {
  name: string
  value: string
}

// One secret setting of a container app: the configuration key in its environment-variable spelling
// and the name of the vault secret that holds its value (lower case, digits and hyphens).
type appSecretSetting = {
  name: string
  secretName: string
}

param apiSettings appSetting[] = []
param uiSettings appSetting[] = []
param apiSecretSettings appSecretSetting[] = []
param uiSecretSettings appSecretSetting[] = []

// Vault secret name to value, for the secrets named above. A secret is written only when its value
// is not empty, so a run that supplies none leaves the vault as it is. The first full deployment
// must supply every one: a container app that names a vault secret that does not exist is refused.
@secure()
param secretValues object = {}

// ---- names -------------------------------------------------------------------------------------

var prefix = toLower(appName)
var resourceToken = uniqueString(resourceGroup().id)
var deployApps = !empty(apiImage) && !empty(uiImage)

var commonTags = {
  application: prefix
  managedBy: 'bicep'
}

// bootstrap.ps1 creates the identity under this same name.
var appIdentityName = '${prefix}-apps-identity'
var sqlServerName = '${prefix}-sql-${resourceToken}'
var sqlServerFqdn = '${sqlServerName}${environment().suffixes.sqlServerHostname}'
var apiAppName = '${prefix}-api'
var uiAppName = '${prefix}-ui'

// The address Container Apps generates for the UI app: its name under the environment's own domain
// (external ingress in a non-internal environment). Known before the app exists, which is what lets
// the app's own settings name it.
var uiGeneratedHost = '${uiAppName}.${appsEnvironment.properties.defaultDomain}'

// template:begin tenancy
// Every address the UI serves and its tenant: the generated address first (unless its tenant is
// empty), then one entry per custom domain. The UI host reads them as BrowserHostTenants:Hosts.
var browserHostTenants = concat(
  empty(generatedAddressTenant) ? [] : [ { host: uiGeneratedHost, tenant: generatedAddressTenant } ],
  customDomainTenants
)

// template:end tenancy
// template:begin tenancySwap
// One database per module, as the local orchestration declares them, then one per dedicated tenant.
// template:end tenancySwap
var moduleDatabaseNames = [for (module, index) in modules: index == 0 ? appName : '${appName}_${module}']
// template:begin tenancySwap
var tenantDatabaseNames = [for tenant in dedicatedTenants: '${appName}_${toUpper(take(tenant, 1))}${skip(tenant, 1)}']
var databaseNames = concat(moduleDatabaseNames, tenantDatabaseNames)
// template:end tenancySwap

// The two runtime secrets. deploy.yml checks for these exact names before generating a value.
var originSigningSecretName = 'origin-signing-key'
var trustedCallerSecretName = 'trusted-caller-secret'
// template:begin signIn
// The token signing pair (deploy.yml checks for both names the same way) and the first
// administrator's password, written from the production environment's secret when a run gives one.
var jwtPrivateKeySecretName = 'jwt-private-key'
var jwtPublicKeySecretName = 'jwt-public-key'
var firstAdministratorPasswordSecretName = 'first-administrator-password'
// template:end signIn

// Origin signing (MMCA.Common): the key id this deployment signs with, and the instant from which an
// unsigned or altered origin is refused. A fixed literal, never the deploy time, which would restart
// the grace window on every deployment; a new database holds no unsigned row to wait for.
var originSigningKeyId = 'azure1'
var originSigningEnforceAfterUtc = '2026-12-12T18:00:00Z'

// Managed-identity sign-in, no password: the SqlClient Entra provider comes with MMCA.Common.Azure.
func sqlConnection(serverFqdn string, database string, clientId string) string =>
  'Server=tcp:${serverFqdn},1433;Database=${database};Authentication=Active Directory Managed Identity;User Id=${clientId};Encrypt=True;TrustServerCertificate=False;Connection Timeout=30;'

// ---- existing resources -------------------------------------------------------------------------

resource registry 'Microsoft.ContainerRegistry/registries@2023-07-01' existing = {
  name: acrName
}

resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2023-09-01' existing = {
  name: logAnalyticsName
}

resource appIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = {
  name: appIdentityName
}

// ---- network -----------------------------------------------------------------------------------

// Two subnets: the Container Apps environment (delegated, workload-profiles environment) and the
// private endpoints of SQL, storage and the vault.
resource vnet 'Microsoft.Network/virtualNetworks@2024-01-01' = {
  name: '${prefix}-vnet'
  location: location
  tags: commonTags
  properties: {
    addressSpace: { addressPrefixes: [ '10.40.0.0/16' ] }
    subnets: [
      {
        name: 'apps'
        properties: {
          addressPrefix: '10.40.0.0/23'
          delegations: [
            {
              name: 'container-apps'
              properties: { serviceName: 'Microsoft.App/environments' }
            }
          ]
        }
      }
      {
        name: 'private-endpoints'
        properties: { addressPrefix: '10.40.2.0/24' }
      }
    ]
  }
}

resource appsSubnet 'Microsoft.Network/virtualNetworks/subnets@2024-01-01' existing = {
  parent: vnet
  name: 'apps'
}

resource endpointsSubnet 'Microsoft.Network/virtualNetworks/subnets@2024-01-01' existing = {
  parent: vnet
  name: 'private-endpoints'
}

// ---- SQL ---------------------------------------------------------------------------------------

resource sqlServer 'Microsoft.Sql/servers@2023-08-01-preview' = {
  name: sqlServerName
  location: location
  tags: commonTags
  properties: {
    minimalTlsVersion: '1.2'
    // Reached through its private endpoint only. bootstrap.ps1 opens it for the operator's own
    // address for the one-time database users and closes it again; the next deployment closes it too.
    publicNetworkAccess: 'Disabled'
    // Entra-only: no SQL login and no password exist. The apps connect as their managed identity, a
    // contained user of each database (bootstrap.ps1, database phase), never a server administrator.
    administrators: {
      administratorType: 'ActiveDirectory'
      azureADOnlyAuthentication: true
      login: sqlEntraAdminName
      sid: sqlEntraAdminObjectId
      principalType: sqlEntraAdminType
      tenantId: subscription().tenantId
    }
  }
}

// The API host migrates each database at startup, so the databases only have to exist. The managed
// identity cannot create one: it is a user of each database, not of the server.
resource databases 'Microsoft.Sql/servers/databases@2023-08-01-preview' = [
  for name in databaseNames: {
    parent: sqlServer
    name: name
    location: location
    tags: commonTags
    sku: { name: sqlDatabaseSku }
  }
]

// ---- key ring storage --------------------------------------------------------------------------

// The DataProtection key ring of both hosts (webhook secrets in the API, the circuit and antiforgery
// data of the Blazor UI). Shared-key access off: only Entra identities reach it.
resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: 'st${take(prefix, 9)}${resourceToken}'
  location: location
  tags: commonTags
  kind: 'StorageV2'
  sku: { name: 'Standard_LRS' }
  properties: {
    publicNetworkAccess: 'Disabled'
    allowBlobPublicAccess: false
    allowSharedKeyAccess: false
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    networkAcls: {
      defaultAction: 'Deny'
      bypass: 'AzureServices'
    }
  }
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storage
  name: 'default'
}

resource keyRingContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobService
  name: 'dataprotection'
}

// ---- Key Vault ---------------------------------------------------------------------------------

// RBAC-authorized and closed to the public network. The secrets below are written through Azure
// Resource Manager, not the vault's data plane, which is why a closed vault can still receive them.
// Purge protection keeps a deleted vault recoverable for the retention window, and its name reserved.
resource keyVault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: 'kv${take(prefix, 9)}${resourceToken}'
  location: location
  tags: commonTags
  properties: {
    sku: { family: 'A', name: 'standard' }
    tenantId: subscription().tenantId
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 90
    enablePurgeProtection: true
    publicNetworkAccess: 'Disabled'
    networkAcls: {
      defaultAction: 'Deny'
      bypass: 'AzureServices'
    }
  }
}

resource originSigningSecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = if (!empty(originSigningKey)) {
  parent: keyVault
  name: originSigningSecretName
  properties: { value: originSigningKey }
}

resource trustedCallerVaultSecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = if (!empty(trustedCallerSecret)) {
  parent: keyVault
  name: trustedCallerSecretName
  properties: { value: trustedCallerSecret }
}
// template:begin signIn

resource jwtPrivateKeyVaultSecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = if (!empty(jwtPrivateKeyPem)) {
  parent: keyVault
  name: jwtPrivateKeySecretName
  properties: { value: jwtPrivateKeyPem }
}

resource jwtPublicKeyVaultSecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = if (!empty(jwtPublicKeyPem)) {
  parent: keyVault
  name: jwtPublicKeySecretName
  properties: { value: jwtPublicKeyPem }
}

resource firstAdministratorPasswordVaultSecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = if (!empty(firstAdministratorPassword)) {
  parent: keyVault
  name: firstAdministratorPasswordSecretName
  properties: { value: firstAdministratorPassword }
}
// template:end signIn

// Your own secrets (secretValues), each written only when a value came with this run.
resource ownVaultSecrets 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = [
  for secret in items(secretValues): if (!empty(secret.value)) {
    parent: keyVault
    name: secret.key
    properties: { value: secret.value }
  }
]

// ---- private endpoints -------------------------------------------------------------------------

// One endpoint and one private DNS zone per closed resource. The zone names come from the cloud's own
// suffixes; the vault's private-link zone is its DNS suffix with "vault" spelled "vaultcore".
var privateLinks = [
  {
    name: 'sql'
    groupId: 'sqlServer'
    zone: 'privatelink${environment().suffixes.sqlServerHostname}'
    target: sqlServer.id
  }
  {
    name: 'blob'
    groupId: 'blob'
    zone: 'privatelink.blob.${environment().suffixes.storage}'
    target: storage.id
  }
  {
    name: 'vault'
    groupId: 'vault'
    zone: 'privatelink${replace(environment().suffixes.keyvaultDns, '.vault.', '.vaultcore.')}'
    target: keyVault.id
  }
]

resource privateDnsZones 'Microsoft.Network/privateDnsZones@2020-06-01' = [
  for link in privateLinks: {
    name: link.zone
    location: 'global'
    tags: commonTags
  }
]

resource privateDnsZoneLinks 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2020-06-01' = [
  for (link, index) in privateLinks: {
    parent: privateDnsZones[index]
    name: vnet.name
    location: 'global'
    tags: commonTags
    properties: {
      registrationEnabled: false
      virtualNetwork: { id: vnet.id }
    }
  }
]

resource privateEndpoints 'Microsoft.Network/privateEndpoints@2024-01-01' = [
  for link in privateLinks: {
    name: '${prefix}-pe-${link.name}'
    location: location
    tags: commonTags
    properties: {
      subnet: { id: endpointsSubnet.id }
      privateLinkServiceConnections: [
        {
          name: link.name
          properties: {
            privateLinkServiceId: link.target
            groupIds: [ link.groupId ]
          }
        }
      ]
    }
  }
]

resource privateDnsZoneGroups 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-01-01' = [
  for (link, index) in privateLinks: {
    parent: privateEndpoints[index]
    name: 'default'
    properties: {
      privateDnsZoneConfigs: [
        {
          name: link.name
          properties: { privateDnsZoneId: privateDnsZones[index].id }
        }
      ]
    }
  }
]

// template:begin broker
// ---- message broker ----------------------------------------------------------------------------

// The integration events between the API host's replicas (and, after an extraction, its services).
// Standard is the smallest tier with topics, which the framework publishes to. Local (key)
// authentication is off, so only an Entra token reaches the namespace: no connection string or key
// exists to leak. The API host creates its own topics and subscriptions at startup, which is why the
// role bootstrap.ps1 grants on this namespace includes management rights.
resource serviceBus 'Microsoft.ServiceBus/namespaces@2024-01-01' = {
  name: '${prefix}-sb-${resourceToken}'
  location: location
  tags: commonTags
  sku: { name: 'Standard', tier: 'Standard' }
  properties: {
    disableLocalAuth: true
    minimumTlsVersion: '1.2'
  }
}

// The namespace's host name, which the framework wants on its own: the endpoint the resource reports
// is an https address with a port, read here so the cloud's own domain suffix comes with it.
var serviceBusHost = split(split(serviceBus.properties.serviceBusEndpoint, '/')[2], ':')[0]

// template:end broker
// ---- observability -----------------------------------------------------------------------------

// Workspace-based Application Insights. Both hosts export to it through AddAzureMonitorExporter(),
// gated on APPLICATIONINSIGHTS_CONNECTION_STRING.
resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: '${prefix}-appi'
  location: location
  tags: commonTags
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: logAnalytics.id
  }
}

// ---- container apps ----------------------------------------------------------------------------

// VNet-integrated, workload-profiles environment (Consumption profile). Not internal: the UI app has
// external ingress; the API app's ingress is internal to the environment.
resource appsEnvironment 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: '${prefix}-cae'
  location: location
  tags: commonTags
  properties: {
    vnetConfiguration: {
      infrastructureSubnetId: appsSubnet.id
      internal: false
    }
    workloadProfiles: [
      {
        name: 'Consumption'
        workloadProfileType: 'Consumption'
      }
    ]
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: logAnalytics.properties.customerId
        sharedKey: logAnalytics.listKeys().primarySharedKey
      }
    }
  }
}

// Settings both hosts take. AZURE_CLIENT_ID tells DefaultAzureCredential which identity to use (the
// key ring), the blob URI turns on AddAzureDataProtection(), the connection string turns on
// AddAzureMonitorExporter().
// The last two are cost settings; delete either line to get the signal back.
// - Live Metrics is on by default in the Azure Monitor exporter and keeps every replica talking to
//   that service with nobody watching, which holds an idle replica above the line where Container
//   Apps bills at the idle rate.
// - The ASP.NET Core meter family (http.server.*, kestrel.*, aspnetcore.*) was most of what the
//   framework's own production apps wrote to their workspace, exported on every interval by replicas
//   serving nothing. Requests, their latency and their failures are still recorded as traces.
var sharedEnv = [
  { name: 'APPLICATIONINSIGHTS_CONNECTION_STRING', value: appInsights.properties.ConnectionString }
  { name: 'AZURE_CLIENT_ID', value: appIdentity.properties.clientId }
  { name: 'AzureMonitor__EnableLiveMetrics', value: 'false' }
  { name: 'Telemetry__DisableAspNetCoreMetrics', value: 'true' }
]

// Startup and liveness read /alive (the process only, so a database outage never restarts a replica);
// readiness reads /health/ready (the dependencies too, so a new revision takes traffic only once it
// can serve). Startup allows about 2.5 minutes for a cold start and the first migration.
var probes = [
  {
    type: 'Startup'
    httpGet: { path: '/alive', port: 8080, scheme: 'HTTP' }
    initialDelaySeconds: 5
    periodSeconds: 5
    timeoutSeconds: 3
    failureThreshold: 30
  }
  {
    type: 'Liveness'
    httpGet: { path: '/alive', port: 8080, scheme: 'HTTP' }
    periodSeconds: 30
    timeoutSeconds: 3
    failureThreshold: 3
  }
  {
    type: 'Readiness'
    httpGet: { path: '/health/ready', port: 8080, scheme: 'HTTP' }
    initialDelaySeconds: 3
    periodSeconds: 30
    timeoutSeconds: 6
    successThreshold: 1
    failureThreshold: 3
  }
]

// The API host. Internal ingress: only the UI app, inside the environment, reaches it.
//
// It receives every setting the local orchestration gives it: the top-level connection string and
// one data source per module (equal values for the first module, which is what collapses it onto
// template:begin tenancySwap
// the Default source), one override per dedicated tenant, the origin-signing key and its mode, and
// template:end tenancySwap
// the trusted-caller secret the UI presents.
// template:begin broker
// Where the local stack attaches its broker (WithSelectedBroker), a deployment names the Service Bus
// namespace, the identity that signs in to it, and the same Application__Namespace the AppHost sets.
// template:end broker
resource api 'Microsoft.App/containerApps@2024-03-01' = if (deployApps) {
  name: apiAppName
  location: location
  tags: commonTags
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${appIdentity.id}': {} }
  }
  properties: {
    managedEnvironmentId: appsEnvironment.id
    workloadProfileName: 'Consumption'
    configuration: {
      activeRevisionsMode: 'Single'
      ingress: {
        external: false
        targetPort: 8080
        transport: 'http'
        allowInsecure: false
      }
      registries: [ { server: registry.properties.loginServer, identity: appIdentity.id } ]
      // Key Vault references, resolved by the platform with the app identity at revision start.
      secrets: concat(
        [
          {
            name: originSigningSecretName
            keyVaultUrl: '${keyVault.properties.vaultUri}secrets/${originSigningSecretName}'
            identity: appIdentity.id
          }
          {
            name: trustedCallerSecretName
            keyVaultUrl: '${keyVault.properties.vaultUri}secrets/${trustedCallerSecretName}'
            identity: appIdentity.id
          }
        ],
        // template:begin signIn
        // The token signing pair, and the first administrator's password only on a run that gives
        // one: a reference to a vault secret that does not exist refuses the revision.
        map([ jwtPrivateKeySecretName, jwtPublicKeySecretName ], secretName => {
          name: secretName
          keyVaultUrl: '${keyVault.properties.vaultUri}secrets/${secretName}'
          identity: appIdentity.id
        }),
        empty(firstAdministratorPassword) ? [] : [
          {
            name: firstAdministratorPasswordSecretName
            keyVaultUrl: '${keyVault.properties.vaultUri}secrets/${firstAdministratorPasswordSecretName}'
            identity: appIdentity.id
          }
        ],
        // template:end signIn
        // Your own secrets (apiSecretSettings), one vault reference per distinct secret.
        map(union(map(apiSecretSettings, setting => setting.secretName), []), secretName => {
          name: secretName
          keyVaultUrl: '${keyVault.properties.vaultUri}secrets/${secretName}'
          identity: appIdentity.id
        })
      )
    }
    template: {
      containers: [
        {
          name: 'api'
          image: apiImage
          resources: { cpu: json(containerCpu), memory: containerMemory }
          env: concat(
            sharedEnv,
            [
              { name: 'DataProtection__BlobStorageUri', value: '${storage.properties.primaryEndpoints.blob}${keyRingContainer.name}/api-keys.xml' }
              {
                name: 'ConnectionStrings__SQLServerConnectionString'
                value: sqlConnection(sqlServerFqdn, moduleDatabaseNames[0], appIdentity.properties.clientId)
              }
              { name: 'MessageBus__OriginSigning__Keys__${originSigningKeyId}', secretRef: originSigningSecretName }
              { name: 'MessageBus__OriginSigning__CurrentKeyId', value: originSigningKeyId }
              { name: 'MessageBus__OriginSigning__Mode', value: 'Enforce' }
              { name: 'MessageBus__OriginSigning__EnforceAfterUtc', value: originSigningEnforceAfterUtc }
              { name: 'RateLimiting__TrustedCallerSecret', secretRef: trustedCallerSecretName }
              // template:begin broker
              // The broker: the Service Bus transport, signing in to the namespace as the apps'
              // identity. Every topic is prefixed with the application namespace.
              { name: 'MessageBus__Provider', value: 'AzureServiceBus' }
              { name: 'MessageBus__AzureServiceBus__FullyQualifiedNamespace', value: serviceBusHost }
              { name: 'MessageBus__AzureServiceBus__ManagedIdentityClientId', value: appIdentity.properties.clientId }
              { name: 'Application__Namespace', value: prefix }
              // template:end broker
              // template:begin signIn
              // Sign-in. A deployment signs its tokens with the RS256 pair from the vault; the local
              // stack signs with a generated HS256 secret instead (the AppHost's Jwt__SecretForKey),
              // which is never set here.
              { name: 'Jwt__SigningAlgorithm', value: 'RS256' }
              { name: 'Jwt__RsaPrivateKeyPem', secretRef: jwtPrivateKeySecretName }
              { name: 'Jwt__RsaPublicKeyPem', secretRef: jwtPublicKeySecretName }
              { name: 'FirstAdministrator__Email', value: firstAdministratorEmail }
              { name: 'FirstAdministrator__Name', value: firstAdministratorName }
              // template:end signIn
              // template:begin signInTenancy
              { name: 'FirstAdministrator__Tenant', value: firstAdministratorTenant }
              // template:end signInTenancy
            ],
            // template:begin signIn
            // Read only on a run that gives the password; the seeder leaves an existing administrator alone.
            empty(firstAdministratorPassword) ? [] : [
              { name: 'FirstAdministrator__Password', secretRef: firstAdministratorPasswordSecretName }
            ],
            // template:end signIn
            map(range(0, length(modules)), index => {
              name: 'DataSources__${modules[index]}__SQLServerConnectionString'
              value: sqlConnection(sqlServerFqdn, moduleDatabaseNames[index], appIdentity.properties.clientId)
            }),
            // template:begin tenancy
            map(range(0, length(dedicatedTenants)), index => {
              name: 'Tenancy__Tenants__${dedicatedTenants[index]}__DataSources__Default__SQLServerConnectionString'
              value: sqlConnection(sqlServerFqdn, tenantDatabaseNames[index], appIdentity.properties.clientId)
            }),
            // template:end tenancy
            // Your own settings and secrets (apiSettings / uiSettings and the secret settings beside them).
            apiSettings,
            map(apiSecretSettings, setting => { name: setting.name, secretRef: setting.secretName })
          )
          probes: probes
        }
      ]
      // One replica at least, so the migration at startup has a single applier on a cold start
      // (EF serializes concurrent appliers in any case).
      // template:begin notificationsSwap
      scale: { minReplicas: 1, maxReplicas: apiMaxReplicas }
      // template:end notificationsSwap
    }
  }
  dependsOn: [
    databases
    originSigningSecret
    trustedCallerVaultSecret
    // template:begin signIn
    jwtPrivateKeyVaultSecret
    jwtPublicKeyVaultSecret
    firstAdministratorPasswordVaultSecret
    // template:end signIn
    ownVaultSecrets
    privateDnsZoneGroups
    privateDnsZoneLinks
  ]
}

// One managed (free, auto-renewed) certificate per custom domain, validated by the domain's CNAME
// to the generated address. Azure issues one only for a host name already added to the UI app,
// template:begin tenancySwap
// which is why DEPLOYMENT.md adds the host name before the entry reaches customDomainTenants.
// template:end tenancySwap
resource customDomainCertificates 'Microsoft.App/managedEnvironments/managedCertificates@2024-03-01' = [
  // template:begin tenancySwap
  for entry in customDomainTenants: if (deployApps) {
  // template:end tenancySwap
    parent: appsEnvironment
    // template:begin tenancySwap
    name: '${prefix}-${replace(entry.host, '.', '-')}'
    // template:end tenancySwap
    location: location
    tags: commonTags
    properties: {
      // template:begin tenancySwap
      subjectName: entry.host
      // template:end tenancySwap
      domainControlValidation: 'CNAME'
    }
  }
]

// The Blazor Server UI. External ingress with sticky sessions: a circuit lives on one replica.
// Its custom domains are declared here rather than only bound by hand: every deployment replaces
// the app's ingress, so a domain this template does not name would be unbound by the next run.
resource ui 'Microsoft.App/containerApps@2024-03-01' = if (deployApps) {
  name: uiAppName
  location: location
  tags: commonTags
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${appIdentity.id}': {} }
  }
  properties: {
    managedEnvironmentId: appsEnvironment.id
    workloadProfileName: 'Consumption'
    configuration: {
      activeRevisionsMode: 'Single'
      ingress: {
        external: true
        targetPort: 8080
        transport: 'http'
        allowInsecure: false
        stickySessions: { affinity: 'sticky' }
        customDomains: [
          // template:begin tenancySwap
          for (entry, index) in customDomainTenants: {
            name: entry.host
          // template:end tenancySwap
            bindingType: 'SniEnabled'
            certificateId: customDomainCertificates[index].id
          }
        ]
      }
      registries: [ { server: registry.properties.loginServer, identity: appIdentity.id } ]
      secrets: concat(
        [
          {
            name: trustedCallerSecretName
            keyVaultUrl: '${keyVault.properties.vaultUri}secrets/${trustedCallerSecretName}'
            identity: appIdentity.id
          }
        ],
        // Your own secrets (uiSecretSettings), one vault reference per distinct secret.
        map(union(map(uiSecretSettings, setting => setting.secretName), []), secretName => {
          name: secretName
          keyVaultUrl: '${keyVault.properties.vaultUri}secrets/${secretName}'
          identity: appIdentity.id
        })
      )
    }
    template: {
      containers: [
        {
          name: 'ui'
          image: uiImage
          resources: { cpu: json(containerCpu), memory: containerMemory }
          env: concat(
            sharedEnv,
            [
              { name: 'DataProtection__BlobStorageUri', value: '${storage.properties.primaryEndpoints.blob}${keyRingContainer.name}/ui-keys.xml' }
              // The API's internal address, over the environment's own TLS. A plain address passes
              // through service discovery unchanged, and it is also the origin the trusted-caller
              // secret is presented to.
              { name: 'Api__BaseAddress', value: 'https://${api!.properties.configuration.ingress.fqdn}' }
              { name: 'GatewayRateLimiting__TrustedCallerSecret', secretRef: trustedCallerSecretName }
            ],
            // template:begin tenancy
            // The organisation of each address the UI serves (AddTenantFromBrowserHost): entry n
            // of the list as BrowserHostTenants__Hosts__<n>__Host and BrowserHostTenants__Hosts__<n>__Tenant.
            flatten(map(range(0, length(browserHostTenants)), index => [
              { name: 'BrowserHostTenants__Hosts__${index}__Host', value: browserHostTenants[index].host }
              { name: 'BrowserHostTenants__Hosts__${index}__Tenant', value: browserHostTenants[index].tenant }
            ])),
            // template:end tenancy
            // Your own settings and secrets (apiSettings / uiSettings and the secret settings beside them).
            uiSettings,
            map(uiSecretSettings, setting => { name: setting.name, secretRef: setting.secretName })
          )
          probes: probes
        }
      ]
      scale: { minReplicas: 1, maxReplicas: maxReplicas }
    }
  }
  dependsOn: [
    trustedCallerVaultSecret
    ownVaultSecrets
    privateDnsZoneGroups
    privateDnsZoneLinks
  ]
}

// ---- cost --------------------------------------------------------------------------------------

resource budget 'Microsoft.Consumption/budgets@2023-11-01' = if (monthlyBudgetAmount > 0) {
  name: '${prefix}-monthly'
  properties: {
    category: 'Cost'
    amount: monthlyBudgetAmount
    timeGrain: 'Monthly'
    timePeriod: { startDate: budgetStartDate }
    notifications: {
      actual80: {
        enabled: true
        operator: 'GreaterThanOrEqualTo'
        threshold: 80
        thresholdType: 'Actual'
        contactRoles: [ 'Owner' ]
        contactEmails: empty(alertEmail) ? [] : [ alertEmail ]
      }
      forecast100: {
        enabled: true
        operator: 'GreaterThanOrEqualTo'
        threshold: 100
        thresholdType: 'Forecasted'
        contactRoles: [ 'Owner' ]
        contactEmails: empty(alertEmail) ? [] : [ alertEmail ]
      }
    }
  }
}

// ---- read by bootstrap.ps1 and deploy.yml -------------------------------------------------------

output sqlServerName string = sqlServer.name
output databaseNames string[] = databaseNames
output keyVaultName string = keyVault.name
output storageAccountName string = storage.name
// template:begin broker
output serviceBusNamespaceName string = serviceBus.name
// template:end broker
output appIdentityName string = appIdentity.name
output apiAppName string = apiAppName
output uiAppName string = uiAppName
output uiUrl string = deployApps ? 'https://${ui!.properties.configuration.ingress.fqdn}' : ''
// For a custom domain: the CNAME target, and the value of its asuid TXT record (DEPLOYMENT.md).
output uiGeneratedHost string = uiGeneratedHost
output customDomainVerificationId string = appsEnvironment.properties.customDomainConfiguration.customDomainVerificationId
