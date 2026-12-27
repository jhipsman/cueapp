package api

import (
	"crypto/sha1"
	"encoding/hex"
	"net/http"
	"regexp"
	"strconv"
	"strings"

	"github.com/jhipsman/cueapp/internal/parser"
)

// The version list: every version found for a film or an episode, in the
// order Play tries them, each with what its name says about it (picture,
// HDR, sound, size, where it came from), so a person can pick one, as in
// apps like Omni. Play with ?pick=<id> plays the one picked (pickPlay).
// A profile's "Pick version myself" setting (StreamPrefs.PickVersion) makes
// the apps open this list when Play is pressed; otherwise it's in the
// player and on the title page.

type versionRow struct {
	// Option is its place in Play's order (1 = what Play picks by itself).
	Option int `json:"option"`
	// ID names the version across searches: play it with ?pick=ID.
	ID        string `json:"id"`
	Release   string `json:"release"`
	SizeBytes int64  `json:"sizeBytes,omitempty"`
	// Source is the add-on it came from ("Comet"), "Cue" for Cue's own
	// search, or the Internet Archive or YouTube.
	Source string `json:"source"`
	// Resolution: "4K", "1080p", "720p", "480p" or "".
	Resolution string `json:"resolution,omitempty"`
	// HDR: "Dolby Vision", "HDR10+", "HDR" or "".
	HDR string `json:"hdr,omitempty"`
	// Audio: like "Atmos", "TrueHD 7.1", "DD+ 5.1", "AAC 2.0", or "".
	Audio string `json:"audio,omitempty"`
	// Video: like "HEVC", "AV1", "H.264", or "".
	Video string `json:"video,omitempty"`
	// Kind: like "WEB-DL", "BluRay", "Remux", or "".
	Kind    string `json:"kind,omitempty"`
	Edition string `json:"edition,omitempty"`
	// Languages it's tagged with when that isn't just English.
	Languages []string `json:"languages,omitempty"`
	// YouTube: plays in YouTube's player.
	YouTube bool `json:"youtube,omitempty"`
}

type versionList struct {
	Title    string       `json:"title"`
	Versions []versionRow `json:"versions"`
}

// versionID names a version by what it is: its torrent, or its add-on,
// name and size (an add-on's link can change from one search to the next).
func versionID(c playCandidate) string {
	key := c.Hash
	if key == "" {
		key = c.Source + "|" + c.Release + "|" + strconv.FormatInt(c.Size, 10) + "|" + c.YouTube
	}
	sum := sha1.Sum([]byte(key))
	return hex.EncodeToString(sum[:6])
}

// GET /api/play/versions/movie/{tmdbId}: every version of a film.
func (s *Server) handleVersionsMovie(w http.ResponseWriter, r *http.Request) {
	tmdbID, err := strconv.Atoi(r.PathValue("tmdbId"))
	if err != nil || tmdbID <= 0 {
		writeError(w, http.StatusBadRequest, "That isn't a valid TMDB id.")
		return
	}
	if s.ageBlocked(w, r, "movie", tmdbID) {
		return
	}
	t, status, msg := s.tmdbMovieTarget(r.Context(), tmdbID)
	if status != 0 {
		writeError(w, status, msg)
		return
	}
	s.serveVersions(w, r, t)
}

// GET /api/play/versions/tv/{tmdbId}/{season}/{episode}: every version of
// an episode.
func (s *Server) handleVersionsEpisode(w http.ResponseWriter, r *http.Request) {
	tmdbID, err1 := strconv.Atoi(r.PathValue("tmdbId"))
	season, err2 := strconv.Atoi(r.PathValue("season"))
	episode, err3 := strconv.Atoi(r.PathValue("episode"))
	if err1 != nil || err2 != nil || err3 != nil || tmdbID <= 0 || season < 0 || episode < 1 {
		writeError(w, http.StatusBadRequest, "That isn't a valid episode.")
		return
	}
	if s.ageBlocked(w, r, "tv", tmdbID) {
		return
	}
	t, status, msg := s.tmdbEpisodeTarget(r.Context(), tmdbID, season, episode)
	if status != 0 {
		writeError(w, status, msg)
		return
	}
	s.serveVersions(w, r, t)
}

func (s *Server) serveVersions(w http.ResponseWriter, r *http.Request, t playTarget) {
	pm := s.premiumizeClient()
	if pm == nil && len(s.savedAddons()) == 0 {
		writeError(w, http.StatusConflict, "Playing needs Premiumize. Add your API key in Settings > Downloading > Usenet and torrents, under Cloud downloader.")
		return
	}
	ctx := r.Context()
	entry, _, ok := s.playList(ctx, w, t, pm, r.URL.Query().Get("fresh") == "1")
	if !ok {
		return
	}
	entry, status, msg := s.orderCandidates(ctx, r, t, pm, entry)
	if status != 0 {
		writeError(w, status, msg)
		return
	}
	out := versionList{Title: t.label, Versions: make([]versionRow, 0, len(entry.candidates))}
	for i, c := range entry.candidates {
		out.Versions = append(out.Versions, describeVersion(c, i+1))
	}
	writeJSON(w, http.StatusOK, out)
}

var (
	reAtmos    = regexp.MustCompile(`(?i)\batmos\b`)
	reTrueHD   = regexp.MustCompile(`(?i)\btrue[ -]?hd\b`)
	reDTSX     = regexp.MustCompile(`(?i)\bdts[ -:]?x\b`)
	reDTSHD    = regexp.MustCompile(`(?i)\bdts[ -]?(hd|ma)\b`)
	reDTS      = regexp.MustCompile(`(?i)\bdts\b`)
	reDDP      = regexp.MustCompile(`(?i)\b(ddp|dd\+|eac3|e-ac-3)`)
	reDD       = regexp.MustCompile(`(?i)\b(dd|ac3)(\b|[ ]?[257][ .][01])`)
	reAAC      = regexp.MustCompile(`(?i)\baac`)
	reFLAC     = regexp.MustCompile(`(?i)\b(flac|lpcm|pcm)\b`)
	reOpus     = regexp.MustCompile(`(?i)\bopus\b`)
	reChannels = regexp.MustCompile(`(?i)(?:ddp|dd\+|dd|ac3|eac3|aac|dts|truehd|flac|opus|atmos|\b)[ ]?([2578])[ .]([01])\b`)
	reHDR10P   = regexp.MustCompile(`(?i)\bhdr10(\+|plus|p)`)
	reAV1      = regexp.MustCompile(`(?i)\bav1\b`)
	reHEVC     = regexp.MustCompile(`(?i)\b(x265|h[ .]?265|hevc)\b`)
	reAVC      = regexp.MustCompile(`(?i)\b(x264|h[ .]?264|avc)\b`)
)

// describeVersion is what a version's name says about it, for the list.
func describeVersion(c playCandidate, option int) versionRow {
	n := strings.NewReplacer("_", " ", ".", " ").Replace(c.Release)
	// "DDP5.1" reads "DDP5 1" once dots are spaces; channels are read from
	// the name with its dots.
	dotted := strings.NewReplacer("_", " ").Replace(c.Release)
	p := parser.Parse(c.Release)
	tr := readTraits(c.Release)
	row := versionRow{
		Option: option, ID: versionID(c), Release: c.Release, SizeBytes: c.Size,
		Source: c.Source, Edition: p.Edition, YouTube: c.YouTube != "",
	}
	if row.Source == "" {
		row.Source = "Cue"
	}
	switch tr.res {
	case 2160:
		row.Resolution = "4K"
	case 1080, 720, 480:
		row.Resolution = strconv.Itoa(tr.res) + "p"
	}
	switch {
	case tr.dv:
		row.HDR = "Dolby Vision"
	case reHDR10P.MatchString(n):
		row.HDR = "HDR10+"
	case tr.hdr:
		row.HDR = "HDR"
	}
	switch {
	case reAV1.MatchString(n):
		row.Video = "AV1"
	case reHEVC.MatchString(n):
		row.Video = "HEVC"
	case reAVC.MatchString(n):
		row.Video = "H.264"
	}
	row.Audio = audioLabel(n, dotted)
	switch {
	case tr.remux:
		row.Kind = "Remux"
	case p.Source != "" && !parser.IsPreRelease(p.Source):
		row.Kind = p.Source
	case p.Source != "":
		row.Kind = "Camera"
	}
	if len(p.Languages) > 0 && !(len(p.Languages) == 1 && p.Languages[0] == "English") {
		row.Languages = p.Languages
	}
	return row
}

// audioLabel names a version's sound: its format, then Atmos, then the
// channels ("TrueHD Atmos 7.1", "DD+ 5.1").
func audioLabel(spaced, dotted string) string {
	var format string
	switch {
	case reTrueHD.MatchString(spaced):
		format = "TrueHD"
	case reDTSX.MatchString(spaced):
		format = "DTS:X"
	case reDTSHD.MatchString(spaced):
		format = "DTS-HD MA"
	case reDTS.MatchString(spaced):
		format = "DTS"
	case reDDP.MatchString(spaced):
		format = "DD+"
	case reDD.MatchString(spaced):
		format = "DD"
	case reFLAC.MatchString(spaced):
		format = "Lossless"
	case reAAC.MatchString(spaced):
		format = "AAC"
	case reOpus.MatchString(spaced):
		format = "Opus"
	}
	parts := []string{}
	if format != "" {
		parts = append(parts, format)
	}
	if reAtmos.MatchString(spaced) {
		parts = append(parts, "Atmos")
	}
	if m := reChannels.FindStringSubmatch(dotted); m != nil && len(parts) > 0 {
		parts = append(parts, m[1]+"."+m[2])
	}
	return strings.Join(parts, " ")
}
