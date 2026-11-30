package api

import (
	"net/http"
	"os"
	"strings"
)

// defaultTVAppURL is where GitHub publishes the latest TV app build (see
// .github/workflows/android.yml). CUE_TV_APK_URL points elsewhere.
const defaultTVAppURL = "https://github.com/jhipsman/cueapp/releases/download/tv-latest/cue-tv.apk"

// GET /tv.apk: forwards to the latest TV app, so a Fire TV's Downloader app
// only needs http://<server>:8264/tv.apk. Public: Downloader can't sign in,
// and the app itself is public.
func (s *Server) handleTVApp(w http.ResponseWriter, r *http.Request) {
	http.Redirect(w, r, tvAppURL(), http.StatusFound)
}

// GET /tv.version: forwards to the build number of that APK, a small text
// file published beside it (cue-tv.version next to cue-tv.apk). The TV app
// reads it to offer its own update. Public, like /tv.apk.
func (s *Server) handleTVAppVersion(w http.ResponseWriter, r *http.Request) {
	target := tvAppURL()
	if !strings.HasSuffix(target, ".apk") {
		http.NotFound(w, r)
		return
	}
	http.Redirect(w, r, strings.TrimSuffix(target, ".apk")+".version", http.StatusFound)
}

func tvAppURL() string {
	target := strings.TrimSpace(os.Getenv("CUE_TV_APK_URL"))
	if !strings.HasPrefix(target, "https://") {
		return defaultTVAppURL
	}
	return target
}

// defaultHomeAppURL is the latest Cue Home build: the same app as the TV's
// home screen, published beside it (.github/workflows/android.yml).
// CUE_HOME_APK_URL points elsewhere.
const defaultHomeAppURL = "https://github.com/jhipsman/cueapp/releases/download/home-latest/cue-home.apk"

// GET /home.apk and /home.version: as /tv.apk and /tv.version, for Cue Home.
func (s *Server) handleHomeApp(w http.ResponseWriter, r *http.Request) {
	http.Redirect(w, r, homeAppURL(), http.StatusFound)
}

func (s *Server) handleHomeAppVersion(w http.ResponseWriter, r *http.Request) {
	target := homeAppURL()
	if !strings.HasSuffix(target, ".apk") {
		http.NotFound(w, r)
		return
	}
	http.Redirect(w, r, strings.TrimSuffix(target, ".apk")+".version", http.StatusFound)
}

func homeAppURL() string {
	target := strings.TrimSpace(os.Getenv("CUE_HOME_APK_URL"))
	if !strings.HasPrefix(target, "https://") {
		return defaultHomeAppURL
	}
	return target
}
