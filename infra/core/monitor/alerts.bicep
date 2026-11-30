metadata description = 'Creates an Action Group and Metric Alert for Azure Container Apps.'
param name string
param location string = 'global'
param tags object = {}
param containerAppId string
param alertEmail string

resource actionGroup 'Microsoft.Insights/actionGroups@2023-01-01' = {
  name: '${name}-ag'
  location: location
  tags: tags
  properties: {
    groupShortName: 'aca-alerts'
    enabled: true
    emailReceivers: !empty(alertEmail) ? [
      {
        name: 'CloudAdminEmail'
        emailAddress: alertEmail
        useCommonAlertSchema: true
      }
    ] : []
  }
}

resource restartAlert 'Microsoft.Insights/metricAlerts@2018-03-01' = {
  name: '${name}-restart-alert'
  location: location
  tags: tags
  properties: {
    description: 'Triggers when the Azure Container App experiences unexpected container restarts.'
    severity: 2
    enabled: true
    scopes: [
      containerAppId
    ]
    evaluationFrequency: 'PT5M'
    windowSize: 'PT15M'
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.SingleResourceMultipleMetricCriteria'
      allOf: [
        {
          name: 'HighRestartCount'
          metricName: 'RestartCount'
          metricNamespace: 'Microsoft.App/containerApps'
          operator: 'GreaterThan'
          threshold: 2
          timeAggregation: 'Total'
          criterionType: 'StaticThresholdCriterion'
        }
      ]
    }
    actions: [
      {
        actionGroupId: actionGroup.id
      }
    ]
  }
}

output actionGroupName string = actionGroup.name
output alertRuleName string = restartAlert.name
