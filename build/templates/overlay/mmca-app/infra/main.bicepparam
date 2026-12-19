// The values of this deployment. The first block is yours to fill in; the second is supplied by
// deploy.yml at run time through environment variables, so it stays as it is. Steps: DEPLOYMENT.md.
using './main.bicep'

// ---- yours --------------------------------------------------------------------------------------

// The app's short name, PascalCase. The resource group's region is the deployment region.
param appName = 'Helpdesk'

// One entry per module, first module first. build/add-module.ps1 appends each module it adds.
param modules = [
  'Tickets'
]

// Tenants with a database of their own: every tenant the API host's appsettings.json routes with a
// Tenancy:Tenants:<id>:DataSources override. Empty when every tenant shares the pooled database.
param dedicatedTenants = [
  'globex'
]

// The organisations the UI serves, by address. The UI's own generated address stands for
// generatedAddressTenant (empty for none). Each further organisation is a custom domain bound to the
// UI app plus one entry here, for example { host: 'globex.example.com', tenant: 'globex' }: steps in
// DEPLOYMENT.md, "Adding an organisation". An address with no entry reaches no tenant.
param generatedAddressTenant = 'acme'
param customDomainTenants = []

// Sizing. Both apps keep one replica running at all times, billed by the second at this size.
param sqlDatabaseSku = 'Basic'
param containerCpu = '0.25'
param containerMemory = '0.5Gi'
param maxReplicas = 2

// Cost: the monthly budget (0 for none), the first of the month it starts (fixed once created), and
// an address for its alerts besides the resource group owners (empty for the owners only).
param monthlyBudgetAmount = 100
param budgetStartDate = '2027-01-01'
param alertEmail = ''

// ---- supplied by deploy.yml (repository variables and generated values) -------------------------

param sqlEntraAdminName = readEnvironmentVariable('SQL_ADMIN_NAME', '')
param sqlEntraAdminObjectId = readEnvironmentVariable('SQL_ADMIN_OBJECT_ID', '')
param sqlEntraAdminType = readEnvironmentVariable('SQL_ADMIN_TYPE', 'Group')
param acrName = readEnvironmentVariable('ACR_NAME', '')
param logAnalyticsName = readEnvironmentVariable('LOG_ANALYTICS_NAME', '')
param apiImage = readEnvironmentVariable('API_IMAGE', '')
param uiImage = readEnvironmentVariable('UI_IMAGE', '')
param originSigningKey = readEnvironmentVariable('ORIGIN_SIGNING_KEY', '')
param trustedCallerSecret = readEnvironmentVariable('TRUSTED_CALLER_SECRET', '')
