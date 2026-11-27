// Creates (idempotently) the dedicated runtime identity for the ServiceIQ agent:
//   Einstein Agent User profile + Agentforce Service Agent User and Data Cloud PSLs
//   + AgentforceServiceAgentUser, SIQ_Agent_Runtime, SIQ_Agent_Data_Access permission sets (those that exist).
// Username is derived from the org Id so the script is portable. Run:
//   sf apex run -o <org> -f scripts/apex/create_agent_user.apex
String username = 'serviceiq_agent@' + UserInfo.getOrganizationId().toLowerCase() + '.ext';
List<User> existing = [SELECT Id FROM User WHERE Username = :username LIMIT 1];
User agentUser;
if (existing.isEmpty()) {
    Profile p = [SELECT Id FROM Profile WHERE Name = 'Einstein Agent User' LIMIT 1];
    agentUser = new User(Username = username, LastName = 'ServiceIQ Agent', Alias = 'siqagent',
        Email = UserInfo.getUserEmail(), ProfileId = p.Id, TimeZoneSidKey = 'America/Los_Angeles',
        LocaleSidKey = 'en_US', LanguageLocaleKey = 'en_US', EmailEncodingKey = 'UTF-8');
    insert agentUser;
} else {
    agentUser = existing[0];
}
Set<Id> heldLicenses = new Set<Id>();
for (PermissionSetLicenseAssign a : [SELECT PermissionSetLicenseId FROM PermissionSetLicenseAssign WHERE AssigneeId = :agentUser.Id]) heldLicenses.add(a.PermissionSetLicenseId);
List<PermissionSetLicenseAssign> licenses = new List<PermissionSetLicenseAssign>();
for (PermissionSetLicense psl : [SELECT Id FROM PermissionSetLicense WHERE DeveloperName IN ('AgentforceServiceAgentUserPsl', 'GenieDataPlatformStarterPsl')]) {
    if (!heldLicenses.contains(psl.Id)) licenses.add(new PermissionSetLicenseAssign(AssigneeId = agentUser.Id, PermissionSetLicenseId = psl.Id));
}
insert licenses;
Set<Id> heldSets = new Set<Id>();
for (PermissionSetAssignment a : [SELECT PermissionSetId FROM PermissionSetAssignment WHERE AssigneeId = :agentUser.Id]) heldSets.add(a.PermissionSetId);
List<PermissionSetAssignment> sets = new List<PermissionSetAssignment>();
for (PermissionSet ps : [SELECT Id FROM PermissionSet WHERE Name IN ('AgentforceServiceAgentUser', 'SIQ_Agent_Runtime', 'SIQ_Agent_Data_Access')]) {
    if (!heldSets.contains(ps.Id)) sets.add(new PermissionSetAssignment(AssigneeId = agentUser.Id, PermissionSetId = ps.Id));
}
insert sets;
System.debug('SIQ agent user: ' + username + ' (' + agentUser.Id + '); licenses added ' + licenses.size() + ', permission sets added ' + sets.size());
