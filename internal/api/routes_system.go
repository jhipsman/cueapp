package api

// The system: Cue's own settings, health, problems and crashes, updates,
// backups, notifications, the connectivity monitor and metrics.
//
// Registered from protectedRoutes (server.go): member routes are open to
// every account; releases, manage, play and subs are member routes that a
// basic account needs that permission for; admin routes are the owner's.
func (s *Server) systemRoutes(member, admin, releases, manage, play, subs routeGroup) {
	// Overview (members get a trimmed view: no setup problems, no folder paths).
	member.HandleFunc("GET /api/health", s.handleHealth)
	member.HandleFunc("GET /api/modules", s.handleModules)
	// Settings.
	admin.HandleFunc("GET /api/settings", s.handleGetSettings)
	admin.HandleFunc("PUT /api/settings", s.handlePutSettings)
	admin.HandleFunc("POST /api/settings/test-service", s.handleTestService)
	admin.HandleFunc("PUT /api/modules", s.handlePutModules)
	// Moving over from Radarr, Sonarr, Prowlarr and SABnzbd (read-only on their side).
	admin.HandleFunc("GET /api/system/backups", s.handleListSavedBackups)
	admin.HandleFunc("POST /api/system/backups", s.handleSaveBackupNow)
	admin.HandleFunc("GET /api/system/backups/{name}", s.handleDownloadSavedBackup)
	admin.HandleFunc("GET /api/usage", s.handleUsage)
	// Notifications.
	admin.HandleFunc("GET /api/notifications", s.handleListNotifyTargets)
	admin.HandleFunc("POST /api/notifications", s.handleCreateNotifyTarget)
	admin.HandleFunc("PUT /api/notifications/{id}", s.handleUpdateNotifyTarget)
	admin.HandleFunc("DELETE /api/notifications/{id}", s.handleDeleteNotifyTarget)
	admin.HandleFunc("GET /api/notifications/types", s.handleNotifyTypes)
	admin.HandleFunc("GET /api/notifications/events", s.handleNotifyEvents)
	admin.HandleFunc("POST /api/notifications/test", s.handleTestNotifyTarget)
	// Connectivity monitor, metrics, backup and restore.
	admin.HandleFunc("GET /api/monitor/status", s.handleMonitorStatus)
	admin.HandleFunc("POST /api/monitor/run", s.handleMonitorRun)
	admin.HandleFunc("GET /api/metrics", s.handleMetrics)
	admin.HandleFunc("GET /api/system/info", s.handleSystemInfo)
	admin.HandleFunc("GET /api/system/backup", s.handleBackup)
	admin.HandleFunc("POST /api/system/restore", s.handleRestore)
	admin.HandleFunc("GET /api/system/stats", s.handleSystemStats)
	admin.HandleFunc("GET /api/system/diagnostics", s.handleDiagnostics)
	admin.HandleFunc("GET /api/system/problems", s.handleProblems)
	admin.HandleFunc("POST /api/system/problems/read", s.handleProblemsRead)
	admin.HandleFunc("GET /api/system/problems/export", s.handleProblemsExport)
	admin.HandleFunc("PUT /api/system/problems/notify", s.handleProblemsNotify)
	admin.HandleFunc("GET /api/system/crashes", s.handleCrashes)
	admin.HandleFunc("GET /api/system/smoothness", s.handleSmoothness)
	admin.HandleFunc("POST /api/system/crashes/{id}/fixed", s.handleCrashFixed)
	admin.HandleFunc("DELETE /api/system/crashes/{id}", s.handleCrashDelete)
	admin.HandleFunc("PUT /api/system/crashes/alerts", s.handleCrashAlerts)
	admin.HandleFunc("GET /api/system/update", s.handleUpdateState)
	admin.HandleFunc("POST /api/system/update", s.handlePushUpdate)
	admin.HandleFunc("DELETE /api/system/update", s.handleRemoveUpdate)
	admin.HandleFunc("GET /api/system/update/latest", s.handleUpdateLatest)
	admin.HandleFunc("POST /api/system/update/check", s.handleUpdateCheck)
	admin.HandleFunc("GET /api/system/update/install", s.handleInstallStatus)
	admin.HandleFunc("POST /api/system/update/install", s.handleInstallUpdate)
	admin.HandleFunc("GET /api/system/options", s.handleGetOptions)
	admin.HandleFunc("PUT /api/system/options", s.handlePutOptions)
	admin.HandleFunc("POST /api/system/restart", s.handleRestart)
	admin.HandleFunc("POST /api/system/shutdown", s.handleShutdown)
	admin.HandleFunc("GET /api/system/cleanup", s.handleCleanupStatus)
	admin.HandleFunc("POST /api/system/cleanup", s.handleCleanupRun)
}
