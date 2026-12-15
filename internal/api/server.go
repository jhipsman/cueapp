// Package api serves the REST API the web UI talks to
// ("REST API served to the web UI") and, in production, the embedded
// frontend build alongside it so the whole app is one binary/one port.
package api

import (
	"database/sql"
	"fmt"
	"net/http"
	"path/filepath"
	"sync"
	"time"

	"github.com/jhipsman/cueapp/internal/auth"
	"github.com/jhipsman/cueapp/internal/blocklist"
	"github.com/jhipsman/cueapp/internal/books"
	"github.com/jhipsman/cueapp/internal/config"
	"github.com/jhipsman/cueapp/internal/crashes"
	"github.com/jhipsman/cueapp/internal/crypto"
	"github.com/jhipsman/cueapp/internal/download"
	"github.com/jhipsman/cueapp/internal/indexers"
	"github.com/jhipsman/cueapp/internal/library"
	"github.com/jhipsman/cueapp/internal/mediaservers"
	"github.com/jhipsman/cueapp/internal/metadata"
	"github.com/jhipsman/cueapp/internal/migrate"
	"github.com/jhipsman/cueapp/internal/monitor"
	"github.com/jhipsman/cueapp/internal/music"
	"github.com/jhipsman/cueapp/internal/musicbrainz"
	"github.com/jhipsman/cueapp/internal/notify"
	"github.com/jhipsman/cueapp/internal/problems"
	"github.com/jhipsman/cueapp/internal/quality"
	"github.com/jhipsman/cueapp/internal/queue"
	"github.com/jhipsman/cueapp/internal/requests"
	"github.com/jhipsman/cueapp/internal/settings"
	"github.com/jhipsman/cueapp/internal/smoothness"
	"github.com/jhipsman/cueapp/internal/subtitles"
	"github.com/jhipsman/cueapp/internal/trakt"
	"github.com/jhipsman/cueapp/internal/usage"
	"github.com/jhipsman/cueapp/internal/vpn"
	"github.com/jhipsman/cueapp/internal/watch"
)

type Server struct {
	titleBook titleBook // well-known titles, for search's spelling help (search_spell.go)
	cfg       config.Config
	db        *sql.DB // for backups (VACUUM INTO); repos hold their own handles

	Auth              *auth.Service
	Settings          *settings.Store
	IndexerRepo       *indexers.Repo
	Definitions       *indexers.DefinitionStore  // cached community indexer definitions
	Cardigann         *indexers.CardigannManager // runs definition-based indexers
	ClientRepo        *download.Repo
	MovieRepo         *library.Repo
	WatchRepo         *watch.Repo // Watch: progress and My List per account (watch_api.go)
	QueueRepo         *queue.Repo
	VPNRepo           *vpn.Repo
	VPNManager        *vpn.Manager
	NotifyRepo        *notify.Repo
	QualityRepo       *quality.Repo
	Blocklist         *blocklist.Repo
	SubtitleAttempts  *subtitles.AttemptRepo
	SubtitleFiles     *subtitles.FileRepo
	SubtitleDismissed *subtitles.DismissRepo
	SubtitleQuota     *subtitles.QuotaRepo
	Usage             *usage.Tracker    // requests and limit hits per third-party service
	Problems          *problems.Log     // the log of real problems shown under Settings > System > Logs and errors (handlers_problems.go)
	Crashes           *crashes.Store    // crashes of the TV and web apps, under Settings > System > Problems (tv_crash.go)
	Smoothness        *smoothness.Store // how smoothly the TV apps draw, from the TVs themselves (tv_frames.go)
	MediaServers      *mediaservers.Repo
	MusicRepo         *music.Repo // artists, albums, tracks (the music module, music*.go)
	BookRepo          *books.Repo // ebooks and audiobooks (books_api.go)
	OpenLibrary       *books.Client
	Requests          *requests.Repo
	Audnexus          *books.Audnexus
	bookImport        bookImports      // the "import books already on disk" job (books_import.go)
	authorCheck       authorCheck      // when followed authors were last checked (books_authors.go)
	seriesCheck       authorCheck      // when followed series were last checked (books_series.go)
	hc                hardcoverState   // the Hardcover client for the saved token (books_series.go)
	premiumizeBase    string           // tests point Premiumize elsewhere; "" = the real one (premiumize.go)
	omdb              omdbState        // the OMDb client for the saved key (watch_api.go)
	fallback          fallbackState    // Internet Archive and YouTube, when nothing else is found (play_fallback.go)
	recorder          recorderState    // Live TV recordings running (live_record.go)
	shift             timeshiftState   // Live TV kept a while, for pausing and going back (live_timeshift.go)
	profileBox        *crypto.Box      // seals profile tokens (watch_profiles.go)
	live              liveState        // Live TV's channel list and guide (live.go)
	sportsCache       sportsCacheState // the Sports answer, kept a moment per profile (live_sports_cache.go)

	mediaClient    *mediaservers.Client
	mediaRefresher *mediaservers.Refresher // rescans Plex/Jellyfin/Emby after imports
	mediaFinder    *mediaservers.Finder    // "Watch in" lookups, cached briefly
	mediaSignIn    mediaSignIn             // discovery and sign-ins in progress (handlers_media_servers_signin.go)

	LoginLimiter *auth.LoginLimiter
	version      string
	security     securityState // trusted proxies, allowed origins, per-account sign-in limit (security.go)

	tmdbMu sync.RWMutex
	tmdb   *metadata.Client

	subsMu sync.RWMutex
	subs   *subtitles.Client

	traktMu sync.RWMutex
	trakt   *trakt.Client

	mbMu  sync.RWMutex
	mb    *musicbrainz.Client // one client, so its one-request-per-second limit is shared
	music musicState          // music hunt position and library scan jobs (music*.go)

	statsCache statsCache
	builtin    BuiltinKeys // app-wide keys baked into official releases (see keys.go)

	importMu         sync.Mutex
	importJobs       map[string]*importJob
	importRegisterMu sync.Mutex  // one import is confirmed at a time (handleRunImport)
	importWork       importState // the worker that fills in details after an import (import_worker.go)

	migrator *migrate.Importer // moving over from Radarr/Sonarr/Prowlarr/SABnzbd (handlers_migrate.go)
	held     heldNotices       // messages waiting for the quiet hours to end

	torrents torrentRegistry // live torrent clients, so the on/off switch can stop them

	grabMu sync.Mutex     // makes "is this already being downloaded?" and "queue it" one step (see grab_claim.go)
	bg     sync.WaitGroup // download pipelines and automatic retries still running (see grab_claim.go)

	pipelines pipelineRegistry  // running download pipelines, so removing a title can cancel its downloads
	dispatch  *queue.Dispatcher // the download line: starts the next waiting download when a place is free (dispatch.go)
	bulk      bulkState         // whether a batch search from the Library page is running (handlers_bulk.go)

	offered    offeredURLs       // download URLs recently handed out in search results (see grab_urls.go)
	flareProbe flareSolverrProbe // last answer from the Cloudflare helper (see flaresolverr.go)
	stats      sysinfoSampler    // CPU and memory readings for the server card (see handlers_stats.go)

	Monitor *monitor.Monitor // connectivity monitor (Usenet servers, indexers)

	restoreMu    sync.Mutex    // one restore upload at a time
	exitFn       func()        // what to do once a restore is staged (see SetExitFunc)
	restartDelay time.Duration // zero means defaultRestartDelay

	upd updateRuntime // the new-version notice, pushed and downloaded updates, and the self-restart marker (update_*.go, watchdog.go)
}

// New wires every module's repo/service together (api depends on the
// feature packages, not the reverse) and loads the current TMDB key
// from settings, if one's been configured.
//
// defaultTMDBAPIKey is a fallback used only when the user hasn't set one
// in Settings — see cmd/app/main.go's buildDefaultTMDBAPIKey doc comment
// for why this exists (matching Radarr/Sonarr's "just works" experience
// without committing a real key to source control).
func New(db *sql.DB, cfg config.Config, box *crypto.Box, defaultTMDBAPIKey, version string) (*Server, error) {
	settingsStore := settings.New(db, box)
	tmdbKey, err := settingsStore.Get(settings.KeyTMDBAPIKey)
	if err != nil {
		return nil, err
	}
	if tmdbKey == "" {
		tmdbKey = defaultTMDBAPIKey
	}
	subsKey, err := settingsStore.Get(settings.KeyOpenSubtitlesAPIKey)
	if err != nil {
		return nil, err
	}
	traktClientID, err := settingsStore.Get(settings.KeyTraktClientID)
	if err != nil {
		return nil, err
	}

	tracker, err := usage.NewTracker(db)
	if err != nil {
		return nil, err
	}

	s := &Server{
		cfg:               cfg,
		db:                db,
		Auth:              auth.New(db),
		Settings:          settingsStore,
		IndexerRepo:       indexers.NewRepo(db, box),
		ClientRepo:        download.NewRepo(db, box),
		MovieRepo:         library.NewRepo(db),
		WatchRepo:         watch.NewRepo(db),
		profileBox:        box,
		QueueRepo:         queue.NewRepo(db),
		VPNRepo:           vpn.NewRepo(db, box),
		VPNManager:        vpn.NewManager(),
		NotifyRepo:        notify.NewRepo(db, box),
		QualityRepo:       quality.NewRepo(db),
		Blocklist:         blocklist.NewRepo(db),
		SubtitleAttempts:  subtitles.NewAttemptRepo(db),
		SubtitleFiles:     subtitles.NewFileRepo(db),
		SubtitleDismissed: subtitles.NewDismissRepo(db),
		SubtitleQuota:     subtitles.NewQuotaRepo(db),
		tmdb:              metadata.New(tmdbKey),
		subs:              subtitles.New(subsKey),
		trakt:             trakt.New(traktClientID),
		// "A handful of attempts per IP/window" — 5 tries per 15
		// minutes blunts brute-force without punishing a genuine typo.
		LoginLimiter: auth.NewLoginLimiter(5, 15*time.Minute),
		version:      version,
		Usage:        tracker,
	}
	s.QueueRepo.SetBox(box) // download addresses carry indexer keys: kept encrypted
	s.startProblems()
	s.Crashes = crashes.Open(db)
	s.Smoothness = smoothness.Open(db)
	s.Definitions = indexers.NewDefinitionStore(filepath.Join(cfg.ConfigDir, "indexer-definitions"))
	s.Cardigann = indexers.NewCardigannManager(s.Definitions, s.flareSolverrURL)
	s.IndexerRepo.SetCardigann(s.Cardigann)
	s.instrumentTMDB(s.tmdb)
	s.instrumentTrakt(s.trakt)
	s.Monitor = s.newMonitor()
	s.MediaServers = mediaservers.NewRepo(db, box)
	s.mediaClient = mediaservers.NewClient(version)
	s.mediaFinder = mediaservers.NewFinder(s.mediaClient)
	s.mediaRefresher = mediaservers.NewRefresher(s.MediaServers, s.mediaClient)
	s.mediaRefresher.OnDone = s.mediaFinder.Invalidate
	s.rebuildSubtitles() // picks up a saved OpenSubtitles account
	s.migrator = s.newMigrator()
	if err := s.initProfiles(); err != nil {
		return nil, fmt.Errorf("init quality profiles: %w", err)
	}
	s.MusicRepo = music.NewRepo(db)
	s.BookRepo = books.NewRepo(db)
	s.OpenLibrary = books.NewClient("Cue/" + version + " (https://github.com/jhipsman/cueapp)")
	s.Audnexus = books.NewAudnexus(s.OpenLibrary.UserAgent)
	s.Requests = requests.NewRepo(db)
	s.mb = musicbrainz.New(version)
	if err := s.MusicRepo.SeedPresets(); err != nil {
		return nil, fmt.Errorf("init music profiles: %w", err)
	}
	s.dispatch = s.newDispatcher()
	s.recoverAtStartup() // downloads that were running come back paused; stuck titles are put right
	return s, nil
}

// TMDB returns the current metadata client, safe to call concurrently with
// SetTMDBAPIKey (settings changes take effect immediately without a
// restart).
func (s *Server) TMDB() *metadata.Client {
	s.tmdbMu.RLock()
	defer s.tmdbMu.RUnlock()
	return s.tmdb
}

// SetTMDBAPIKey updates both the persisted setting and the live client.
func (s *Server) SetTMDBAPIKey(key string) error {
	if err := s.Settings.Set(settings.KeyTMDBAPIKey, key, true); err != nil {
		return err
	}
	s.tmdbMu.Lock()
	s.tmdb.SetAPIKey(key)
	s.tmdbMu.Unlock()
	return nil
}

// Subtitles returns the current OpenSubtitles client, safe to call
// concurrently with SetOpenSubtitlesAPIKey.
func (s *Server) Subtitles() *subtitles.Client {
	s.subsMu.RLock()
	defer s.subsMu.RUnlock()
	return s.subs
}

// SetOpenSubtitlesAPIKey updates both the persisted setting and the live client.
func (s *Server) SetOpenSubtitlesAPIKey(key string) error {
	if err := s.Settings.Set(settings.KeyOpenSubtitlesAPIKey, key, true); err != nil {
		return err
	}
	s.rebuildSubtitles()
	return nil
}

// Trakt returns the current Trakt client, safe to call concurrently with
// SetTraktClientID.
func (s *Server) Trakt() *trakt.Client {
	s.traktMu.RLock()
	defer s.traktMu.RUnlock()
	return s.trakt
}

// SetTraktClientID updates both the persisted setting and the live client. An
// empty id clears the person's own client ID and puts the built-in one (if this
// release ships one) back in use.
func (s *Server) SetTraktClientID(id string) error {
	if err := s.Settings.Set(settings.KeyTraktClientID, id, true); err != nil {
		return err
	}
	if id == "" {
		id = s.builtin.TraktClientID
	}
	s.traktMu.Lock()
	s.trakt.SetClientID(id)
	s.traktMu.Unlock()
	return nil
}

// Routes builds the full handler: public onboarding/auth endpoints, then
// everything else behind session/API-key auth, then (in production) the
// embedded frontend for anything not under /api/.
func (s *Server) Routes() http.Handler {
	public := http.NewServeMux()
	public.HandleFunc("GET /api/version", s.handleVersion)
	public.HandleFunc("GET /api/onboarding/status", s.handleOnboardingStatus)
	public.HandleFunc("POST /api/onboarding/admin", s.handleCreateAdmin)
	public.HandleFunc("POST /api/auth/login", s.handleLogin)
	public.HandleFunc("POST /api/auth/logout", s.handleLogout)
	public.HandleFunc("POST /api/auth/login/code", s.handleLoginCode)
	// Signing a TV in from a signed-in phone (handlers_tvlink.go).
	public.HandleFunc("POST /api/auth/tv-link", s.handleTVLinkStart)
	public.HandleFunc("GET /api/auth/tv-link/{token}", s.handleTVLinkPoll)
	public.HandleFunc("GET /api/auth/tv-link/qr/{code}", s.handleTVLinkQR)
	// The family invite link: check it, and make an account from it.
	public.HandleFunc("GET /api/join/family-code", s.handleFamilyCodeOpen)
	public.HandleFunc("POST /api/join/family-code", s.handleJoinWithCode)
	public.HandleFunc("GET /api/join/{token}", s.handleCheckJoin)
	public.HandleFunc("POST /api/join/{token}", s.handleJoin)
	// Calendar apps read the feed without signing in; the secret address is the key.
	public.HandleFunc("GET /api/calendar/feed/{file}", s.handleCalendarFeed)
	// A subtitle the player was handed: the signed address is the key, so
	// the TV app's player can fetch it (watch_subtitles.go).
	public.HandleFunc("GET /api/subs", s.handleSubsFile)
	public.HandleFunc("GET /api/recording", s.handleRecordingFile)
	public.HandleFunc("GET /api/thumb", s.handleThumb)
	// Conversion for Safari: the sealed token, then a long random session
	// id, are the key (play_convert_hls.go).
	public.HandleFunc("GET /api/play/convert/hls", s.handleConvertHLS)
	public.HandleFunc("GET /api/play/convert/hls/{id}/{file}", s.handleConvertHLSFile)
	// Live TV's copy for pausing (live_timeshift.go): its long random id is the key.
	public.HandleFunc("GET /api/live/ts/{id}/{file}", s.handleTimeshiftFile)

	public.Handle("/api/", s.signedIn(s.protectedRoutes()))

	root := http.NewServeMux()
	root.Handle("/api/", s.busyGuard(noStore(public)))
	root.HandleFunc("GET /robots.txt", robotsTxt)
	// The TV app, for the Downloader app on a Fire TV: a short address that
	// forwards to the latest build (watch_tv.go). Outside /api/, so here.
	root.HandleFunc("GET /tv.apk", s.handleTVApp)
	root.HandleFunc("GET /tv.version", s.handleTVAppVersion)
	root.HandleFunc("GET /home.apk", s.handleHomeApp)
	root.HandleFunc("GET /home.version", s.handleHomeAppVersion)
	root.Handle("/", frontendHandler())
	return s.harden(root)
}

// protectedRoutes is the one table of every signed-in route and who may call
// it. member routes are open to every account (family members included):
// finding, adding and following titles. admin routes are everything that
// shows or changes how Cue is set up. A new route has to be put in one
// of the two lists; routes_access_test.go fails if the member list changes
// without the test being updated too.
func (s *Server) protectedRoutes() *routeTable {
	t := newRouteTable()
	t.gate = s.moduleRouteOpen           // /api/music/ and /api/books/ answer 404 while their module is off
	t.adminProfile = s.mainProfileActive // settings only from the main profile (watch_profiles.go)
	t.permsOf = s.Auth.PermissionsOf
	member := t.group(accessMember)
	admin := t.group(accessAdmin)
	// What a basic account needs for a route (Settings > Accounts).
	releases := member.Need(auth.PermReleases)
	manage := member.Need(auth.PermManage)
	play := member.Need(auth.PermPlay)
	subs := member.Need(auth.PermSubtitles)

	// Each area's routes, in its own file (routes_<area>.go).
	s.accountRoutes(member, admin, releases, manage, play, subs)
	s.watchRoutes(member, admin, releases, manage, play, subs)
	s.liveRoutes(member, admin, releases, manage, play, subs)
	s.systemRoutes(member, admin, releases, manage, play, subs)
	// The library manager, walled off: everything else works without it.
	s.libraryRoutes(member, admin, releases, manage, play, subs)

	return t
}

// noStore tells browsers and any proxy in front of the app never to keep an
// API response: settings, queue and library data change constantly, and a
// stale copy would show a switch or a list as it used to be, not as the
// server has it now.
func noStore(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		next.ServeHTTP(w, r)
	})
}
