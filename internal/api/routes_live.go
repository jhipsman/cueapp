package api

// Live TV: channels, the guide (and extra guides), playing, pausing
// (time-shift), catch-up, recordings, reminders, follows, lists, picks,
// and its settings (the IPTV login).
//
// Registered from protectedRoutes (server.go): member routes are open to
// every account; releases, manage, play and subs are member routes that a
// basic account needs that permission for; admin routes are the owner's.
func (s *Server) liveRoutes(member, admin, releases, manage, play, subs routeGroup) {
	// Live TV (live.go).
	play.HandleFunc("GET /api/live/channels", s.handleLiveChannels)
	play.HandleFunc("GET /api/live/guide", s.handleLiveGuide)
	play.HandleFunc("GET /api/live/search", s.handleLiveSearch)
	play.HandleFunc("GET /api/live/sports", s.handleLiveSportsKept)
	play.HandleFunc("GET /api/live/sports/teams", s.handleSportsTeams)
	play.HandleFunc("PUT /api/live/sports/teams/{league}/{id}", s.handleSportsTeam)
	play.HandleFunc("DELETE /api/live/sports/teams/{league}/{id}", s.handleSportsTeam)
	play.HandleFunc("PUT /api/live/favorites/{id}", s.handleLiveFavorite)
	play.HandleFunc("DELETE /api/live/favorites/{id}", s.handleLiveFavorite)
	play.HandleFunc("PUT /api/live/favorites-order", s.handleLiveFavoriteOrder)
	play.HandleFunc("PUT /api/live/hidden/{id}", s.handleLiveHidden)
	play.HandleFunc("DELETE /api/live/hidden/{id}", s.handleLiveHidden)
	play.HandleFunc("GET /api/live/play/{id}", s.handleLivePlay)
	play.HandleFunc("GET /api/live/picks", s.handleLivePicks)
	play.HandleFunc("POST /api/live/lists", s.handleCreateLiveList)
	play.HandleFunc("PUT /api/live/lists/{id}", s.handleUpdateLiveList)
	play.HandleFunc("DELETE /api/live/lists/{id}", s.handleUpdateLiveList)
	play.HandleFunc("PUT /api/live/channels/{id}/name", s.handleRenameChannel)
	play.HandleFunc("GET /api/live/catchup/{id}", s.handleLiveCatchup)
	play.HandleFunc("GET /api/live/recordings", s.handleLiveRecordings)
	play.HandleFunc("PUT /api/live/recordings", s.handleAddLiveRecording)
	play.HandleFunc("DELETE /api/live/recordings/{id}", s.handleDeleteLiveRecording)
	play.HandleFunc("GET /api/live/recordings/{id}/play", s.handlePlayLiveRecording)
	play.HandleFunc("GET /api/live/planner", s.handleLivePlanner)
	play.HandleFunc("PUT /api/live/recording-rules", s.handlePutRecordingRule)
	play.HandleFunc("DELETE /api/live/recording-rules/{id}", s.handleDeleteRecordingRule)
	play.HandleFunc("GET /api/live/follows", s.handleLiveFollows)
	play.HandleFunc("PUT /api/live/follows", s.handleSetLiveFollow)
	play.HandleFunc("DELETE /api/live/follows", s.handleSetLiveFollow)
	play.HandleFunc("GET /api/live/reminders", s.handleLiveReminders)
	play.HandleFunc("PUT /api/live/reminders", s.handleAddLiveReminder)
	play.HandleFunc("DELETE /api/live/reminders", s.handleRemoveLiveReminder)
	play.HandleFunc("GET /api/live/hls", s.handleLiveHLS)
	play.HandleFunc("GET /api/live/timeshift/{id}", s.handleLiveTimeshift)
	play.HandleFunc("DELETE /api/live/timeshift", s.handleLeaveTimeshift)
	play.HandleFunc("GET /api/live/logo/{id}", s.handleLiveLogo)
	admin.HandleFunc("GET /api/settings/iptv", s.handleGetIPTV)
	admin.HandleFunc("PUT /api/settings/iptv", s.handlePutIPTV)
	admin.HandleFunc("PUT /api/settings/iptv/timeshift", s.handlePutTimeshift)
	admin.HandleFunc("GET /api/live/guide-setup", s.handleGetGuideSetup)
	admin.HandleFunc("PUT /api/live/guide-setup", s.handlePutGuideSetup)
	admin.HandleFunc("GET /api/live/guide-channels", s.handleGuideChannels)
	admin.HandleFunc("PUT /api/live/channels/{id}/guide", s.handleMatchGuide)
}
