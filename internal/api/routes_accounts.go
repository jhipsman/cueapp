package api

// Accounts: signing in, two-step, the account's own settings and API keys,
// the family's accounts and invites, and Who's watching (profiles).
//
// Registered from protectedRoutes (server.go): member routes are open to
// every account; releases, manage, play and subs are member routes that a
// basic account needs that permission for; admin routes are the owner's.
func (s *Server) accountRoutes(member, admin, releases, manage, play, subs routeGroup) {
	// Their own account.
	member.HandleFunc("GET /api/auth/me", s.handleMe)
	// Two-step sign-in, each account its own (handlers_two_step.go).
	// The account's own settings, and signing out its other devices (account_prefs.go).
	member.HandleFunc("GET /api/me/prefs", s.handleGetAccountPrefs)
	member.HandleFunc("PUT /api/me/prefs", s.handlePutAccountPrefs)
	member.HandleFunc("POST /api/auth/sign-out-others", s.handleSignOutOthers)
	member.HandleFunc("GET /api/auth/two-step", s.handleGetTwoStep)
	member.HandleFunc("POST /api/auth/two-step/start", s.handleStartTwoStep)
	member.HandleFunc("GET /api/auth/two-step/qr", s.handleTwoStepQR)
	member.HandleFunc("POST /api/auth/two-step/confirm", s.handleConfirmTwoStep)
	member.HandleFunc("POST /api/auth/two-step/off", s.handleTwoStepOff)
	member.HandleFunc("POST /api/auth/two-step/backup", s.handleNewBackupCodes)
	member.HandleFunc("PUT /api/auth/profile", s.handleUpdateUserProfile)
	member.HandleFunc("POST /api/auth/change-password", s.handleChangePassword)
	member.HandleFunc("GET /api/auth/api-keys", s.handleListAPIKeys)
	member.HandleFunc("POST /api/auth/api-keys", s.handleCreateAPIKey)
	member.HandleFunc("DELETE /api/auth/api-keys/{id}", s.handleRevokeAPIKey)
	play.HandleFunc("GET /api/profiles", s.handleListWatchProfiles)
	play.HandleFunc("POST /api/profiles/{id}/select", s.handleSelectWatchProfile)
	play.HandleFunc("GET /api/push/key", s.handlePushKey)
	play.HandleFunc("POST /api/push/subscribe", s.handlePushSubscribe)
	play.HandleFunc("POST /api/push/unsubscribe", s.handlePushUnsubscribe)
	play.HandleFunc("POST /api/push/pending", s.handlePushPending)
	play.HandleFunc("POST /api/push/test", s.handlePushTest)
	// Accounts.
	admin.HandleFunc("GET /api/users", s.handleListUsers)
	admin.HandleFunc("POST /api/users", s.handleCreateUser)
	admin.HandleFunc("PUT /api/users/{id}", s.handleUpdateUser)
	admin.HandleFunc("DELETE /api/users/{id}", s.handleDeleteUser)
	admin.HandleFunc("GET /api/users/invite", s.handleGetInvite)
	admin.HandleFunc("POST /api/users/invite", s.handlePostInvite)
	admin.HandleFunc("DELETE /api/users/invite", s.handleDeleteInvite)
	admin.HandleFunc("GET /api/users/family-code", s.handleGetFamilyCode)
	admin.HandleFunc("POST /api/users/family-code", s.handleNewFamilyCode)
	admin.HandleFunc("PUT /api/users/family-code", s.handleSetFamilyCode)
	admin.HandleFunc("DELETE /api/users/family-code", s.handleEndFamilyCode)
	admin.HandleFunc("GET /api/auth/proxy-signin", s.handleGetProxySignIn)
	admin.HandleFunc("PUT /api/auth/proxy-signin", s.handlePutProxySignIn)
	// Each account manages its own profiles (a family member's too: their
	// account's, never anyone else's), from its main profile.
	member.HandleFunc("POST /api/auth/tv-link/approve", s.handleTVLinkApprove)
	play.HandleFunc("POST /api/profiles", s.handleAddWatchProfile)
	play.HandleFunc("PUT /api/profiles/{id}", s.handleUpdateWatchProfile)
	play.HandleFunc("DELETE /api/profiles/{id}", s.handleRemoveWatchProfile)
}
