// Long-lived resources of the deploy recipe: the container registry the two images are pushed to,
// and the Log Analytics workspace every container log and telemetry record lands in. They outlive
// any one release, so main.bicep only reads them. deploy.yml applies this file at the start of every
// run (it is idempotent, so a run with nothing to change changes nothing). Steps: DEPLOYMENT.md.
targetScope = 'resourceGroup'

// The app's short name, exactly as main.bicepparam sets it (deploy.yml reads it from there).
@minLength(1)
@maxLength(20)
param appName string

param location string = resourceGroup().location

// The most the workspace takes in one day (UTC), in GB; -1 for no ceiling. It is a guard against a
// runaway bill (a log loop, an error storm), not a right-sized allowance: once it is reached Azure
// STOPS taking logs and telemetry until midnight UTC, so keep it several times above a normal day,
// and raise it before adding alert rules that read this workspace.
@minValue(-1)
param logDailyCapGb int = 1

var prefix = toLower(appName)
var resourceToken = uniqueString(resourceGroup().id)

// Cost attribution: the same tag set main.bicep puts on everything it creates, so Cost Analysis can
// group the whole app by one tag.
var commonTags = {
  application: prefix
  managedBy: 'bicep'
}

resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: '${prefix}-logs-${resourceToken}'
  location: location
  tags: commonTags
  properties: {
    sku: { name: 'PerGB2018' }
    // Retention is a cost lever: keep it to the shortest window your own obligations allow.
    retentionInDays: 30
    workspaceCapping: {
      dailyQuotaGb: logDailyCapGb
    }
  }
}

// Admin user off: the apps pull with their managed identity (AcrPull) and the workflow pushes with
// its own (AcrPush), both granted by bootstrap.ps1, so no registry password exists anywhere.
resource registry 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: '${prefix}${resourceToken}'
  location: location
  tags: commonTags
  sku: { name: 'Basic' }
  properties: {
    adminUserEnabled: false
  }
}

output acrName string = registry.name
output acrLoginServer string = registry.properties.loginServer
output logAnalyticsName string = logAnalytics.name
