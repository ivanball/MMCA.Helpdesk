// The values of this deployment. The first block is yours to fill in; the second is supplied by
// deploy.yml at run time through environment variables, so it stays as it is. Steps: DEPLOYMENT.md.
using './main.bicep'

// ---- yours --------------------------------------------------------------------------------------

// The app's short name, PascalCase. The resource group's region is the deployment region.
param appName = 'Helpdesk'

// One entry per module, first module first. build/add-module.ps1 appends each module it adds.
param modules = [
  'Tickets'
  // template:begin signIn
  'Identity'
  // template:end signIn
]

// template:begin tenancySwap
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
// template:end tenancySwap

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

// Your own settings and secrets: what the app needs beyond what this recipe sets. A setting is its
// configuration key in the environment-variable spelling (Smtp__Host for Smtp:Host) and a value,
// for example { name: 'Smtp__Host', value: 'smtp.example.com' }. A secret setting names the vault
// secret that holds its value, for example { name: 'Smtp__Password', secretName: 'smtp-password' },
// and gets one line under secretValues further down. Steps: DEPLOYMENT.md, "Your own settings and
// secrets".
param apiSettings = []
param uiSettings = []
param apiSecretSettings = []
param uiSecretSettings = []
// template:begin signIn

// template:end signIn
// template:begin signInTenancySwap
// The first administrator, created at start-up in this tenant when it has none. Fill in the address
// template:end signInTenancySwap
// template:begin signIn
// and the name before the first deployment; the password is the FIRST_ADMINISTRATOR_PASSWORD secret of
// the production environment (DEPLOYMENT.md, "Sign-in"), never a value in this file.
param firstAdministratorEmail = ''
param firstAdministratorName = ''
// template:end signIn
// template:begin signInTenancy
param firstAdministratorTenant = 'acme'
// template:end signInTenancy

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
// template:begin signIn
param jwtPrivateKeyPem = readEnvironmentVariable('JWT_PRIVATE_KEY_PEM', '')
param jwtPublicKeyPem = readEnvironmentVariable('JWT_PUBLIC_KEY_PEM', '')
param firstAdministratorPassword = readEnvironmentVariable('FIRST_ADMINISTRATOR_PASSWORD', '')
// template:end signIn

// Your own secrets: vault secret name to the environment variable deploy.yml fills from a secret of
// the production environment (its "Deploy main" step), for example
//   'smtp-password': readEnvironmentVariable('SMTP_PASSWORD', '')
// A value is never written here, and an empty one leaves the vault's secret as it is.
param secretValues = {}
