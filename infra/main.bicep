targetScope = 'subscription'

param environmentName string
param location string
param principalId string
param githubRepository string = ''
param githubSubject string = ''
@allowed(['B1', 'P1v3'])
param appServiceSku string = 'B1'

resource labGroup 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: 'rg-${environmentName}'
  location: location
  tags: {
    'azd-env-name': environmentName
  }
}

module lab './lab.json' = {
  name: 'caldova-lab'
  scope: labGroup
  params: {
    environmentName: environmentName
    principalId: principalId
    appServiceSku: appServiceSku
  }
}

module pipeline './pipeline.bicep' = if (!empty(githubRepository)) {
  name: 'caldova-pipeline'
  scope: labGroup
  params: {
    webAppName: lab.outputs.webAppName
    githubSubject: githubSubject
  }
}

output AZURE_RESOURCE_GROUP string = labGroup.name
output AZURE_WEB_APP_NAME string = lab.outputs.webAppName
output SERVICE_WEB_ENDPOINT_URL string = lab.outputs.webAppUrl
output AZURE_SRE_AGENT_NAME string = lab.outputs.sreAgentName
output AZURE_SRE_AGENT_URL string = lab.outputs.sreAgentAccessUrl
output AZURE_GITHUB_CLIENT_ID string = !empty(githubRepository) ? pipeline!.outputs.clientId : ''
output AZURE_TENANT_ID string = tenant().tenantId
